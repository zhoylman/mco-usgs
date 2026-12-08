# Streamflow normals and percentiles: the mco-snotel procedure (the normals
# package, pinned in the Dockerfile) applied to each gauge's daily mean
# discharge, with the empirical flavor only.
#
#   - A day's reference values are the same calendar day in each reference
#     year (Feb 29 uses Feb 28 where there was no leap day). No pooling of
#     neighboring days.
#   - The distribution is the zero-inflated type-7 empirical CDF, so a dry day
#     on an often-dry stream ranks in the middle of the zero mass.
#   - A gauge-day needs MIN_VALID_YEARS valid years, in every period, or it
#     has no normal and no percentile.
#   - Normals year Y is the current calendar year; every period ends at Y - 1.
#     Normals are built once, when Y starts, and frozen with the record they
#     were built from (normals/{period}/reference_{period}.parquet). Daily
#     percentiles are computed against that record, so later USGS revisions
#     of past years do not move the bands mid-year.
#
# A parametric flavor would be a second value of `flavor` in the same tables.

MIN_VALID_YEARS <- 10L
NORMALS_CHUNK   <- 1000L   # gauges in memory at once (bounds the `full` record)
NO_FALLBACK     <- c(fitted = "none", smoothed = "none")   # unused by the empirical flavor

#' A record as a normals::record_matrix(): gauges as rows, in C order.
#' @param x site_id, date, discharge_cfs. Negative discharge is missing.
flow_record <- function(x) {
  x$discharge_cfs[!is.na(x$discharge_cfs) & x$discharge_cfs < 0] <- NA_real_
  normals::record_matrix(x, "site_id", "date", "discharge_cfs",
                         subjects = sort(unique(x$site_id), method = "radix"))
}

normals_version <- function() {
  d <- utils::packageDescription("normals")
  paste0(d$Version, if (!is.null(d$RemoteSha)) paste0(" (", d$RemoteSha, ")"))
}

#' Normals for every gauge of a record and every day of `year`, one period.
#' @param first_year First year of the archive (the start of "full").
#' @return list(normals, years): normals has one row per day and gauge.
calc_normals <- function(record, year, role_spec, first_year, cores = 1L) {
  years <- role_years(role_spec, year, first_year)
  res <- normals::normals_table(
    ref           = function(d) normals::reference_record(record, d, years, "cy"),
    dates         = normals::year_dates(as.integer(year), "cy"),
    subjects      = tibble::tibble(site_id = record$subjects),
    family        = normals::family_empirical(),
    year_type     = "cy",
    min_valid     = MIN_VALID_YEARS,
    fallback      = NO_FALLBACK,
    smoothed_mask = "none",
    flavors       = FLAVOR,
    cores         = as.integer(cores)
  )
  n <- dplyr::select(res$normals, flavor, date, site_id, n_valid,
                     ref_first_year = ref_first_wy, ref_last_year = ref_last_wy, mean,
                     dplyr::all_of(names(normals::NORMALS_QUANTILES)))
  list(normals = n, years = years)
}

#' Percentiles of observed discharge against a frozen record, one period.
#' @param obs site_id, date, discharge_cfs. Every row is returned; one with no
#'   normal (short record, unknown gauge, missing value) has NA percentiles.
#' @return flavor, date, site_id, discharge_cfs, flow_ptile (0–100, to 0.01),
#'   flow_standardized; NULL when `obs` is empty.
calc_percentiles <- function(record, obs, normals, years) {
  if (!nrow(obs)) return(NULL)
  obs <- tibble::tibble(site_id = obs$site_id, date = obs$date, value = obs$discharge_cfs)
  obs$value[!is.na(obs$value) & obs$value < 0] <- NA_real_
  pc <- NULL
  ok <- obs[!is.na(obs$value) & obs$site_id %in% record$subjects, ]
  if (nrow(ok)) pc <- normals::percentiles_table(
    normals      = normals,
    ref          = function(d) normals::reference_record(record, d, years, "cy"),
    subjects     = tibble::tibble(site_id = record$subjects),
    obs          = ok,
    family       = normals::family_empirical(),
    min_valid    = MIN_VALID_YEARS,
    fallback     = NO_FALLBACK,
    ptile_digits = 2L,
    flavors      = FLAVOR
  )
  if (is.null(pc) || !nrow(pc))
    pc <- tibble::tibble(site_id = character(), date = as.Date(character()), ptile = numeric(), standardized = numeric())
  out <- dplyr::left_join(obs, pc[c("site_id", "date", "ptile", "standardized")], by = c("site_id", "date"))
  out <- dplyr::arrange(out, date, site_id)
  tibble::tibble(flavor = FLAVOR, date = out$date, site_id = out$site_id, discharge_cfs = out$value,
                 flow_ptile = out$ptile, flow_standardized = out$standardized)
}

# Append tables to one Parquet file without holding them all in memory.
pq_appender <- function(path, schema) {
  sink <- arrow::FileOutputStream$create(path)
  writer <- arrow::ParquetFileWriter$create(
    schema, sink,
    properties = arrow::ParquetWriterProperties$create(column_names = names(schema), compression = "zstd"))
  list(write = function(x) writer$WriteTable(arrow::arrow_table(x, schema = schema), chunk_size = 1e6L),
       close = function() { writer$Close(); sink$close() })
}

REFERENCE_SCHEMA <- function() arrow::schema(site_id = arrow::utf8(), date = arrow::date32(),
                                             discharge_cfs = arrow::float64())

#' Build and freeze the normals of `year` for every role that has none yet.
#' Reads the archive before `year` a chunk of gauges at a time.
#' @return The roles built (none on every run but a year's first).
build_normals <- function(year, roles = settings()$clim_periods, cores = settings()$cores,
                          chunk = NORMALS_CHUNK) {
  year <- as.integer(year)
  keys <- vapply(roles, period_key, "", year = year)
  todo <- names(roles)[vapply(keys, function(k) is.null(store_fetch(layout_key("normals_table", period = k))), NA)]
  if (!length(todo)) return(character())

  prior <- archive_years(); prior <- prior[prior < year]
  if (!length(prior)) stop("No archive before ", year, ": run `init` first")
  first_year <- min(prior)
  ds <- arrow::open_dataset(vapply(prior, function(y) store_path(layout_key("raw", year = y)), "")) |>
    dplyr::select(site_id, date, discharge_cfs)
  ids <- ds |> dplyr::distinct(site_id) |> dplyr::collect() |> dplyr::pull(site_id) |> sort(method = "radix")
  message("Normals for ", year, ": ", paste(todo, collapse = ", "), "; ", length(ids), " gauges, ",
          first_year, "–", max(prior))

  tables <- stats::setNames(vector("list", length(todo)), todo)
  refs <- lapply(stats::setNames(todo, todo), function(r)
    pq_appender(store_path(layout_key("reference", period = keys[[r]])), REFERENCE_SCHEMA()))
  years_of <- list()
  for (part in split(ids, (seq_along(ids) - 1L) %/% chunk)) {
    x <- ds |> dplyr::filter(site_id %in% part) |> dplyr::collect() |> dplyr::arrange(site_id, date)
    rec <- flow_record(x)
    x_year <- as.integer(format(x$date, "%Y"))
    for (r in todo) {
      res <- calc_normals(rec, year, roles[[r]], first_year, cores)
      tables[[r]][[length(tables[[r]]) + 1L]] <- res$normals
      years_of[[r]] <- res$years
      refs[[r]]$write(x[x_year %in% res$years, ])
    }
  }
  for (r in todo) {
    k <- keys[[r]]
    refs[[r]]$close()
    store_put(layout_key("reference", period = k))
    prov <- layout_key("provenance", period = k)
    jsonlite::write_json(
      list(role = r, period = k, normals_year = year, year_type = "cy", flavor = FLAVOR,
           reference_years = range(years_of[[r]]), min_valid_years = MIN_VALID_YEARS,
           method = "zero-inflated type-7 empirical CDF of the same calendar day in each reference year",
           n_gauges = length(ids), normals_version = normals_version(),
           built = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
      store_path(prov), auto_unbox = TRUE, pretty = TRUE)
    store_put(prov, content_type = "application/json")
    # The normals table last: its presence marks the period as built.
    write_pq(dplyr::arrange(dplyr::bind_rows(tables[[r]]), date, site_id),
             layout_key("normals_table", period = k))
  }
  todo
}

#' A role's reference years for `year`, as frozen in its provenance.
frozen_years <- function(role, year) {
  prov <- store_fetch(layout_key("provenance", period = period_key(settings()$clim_periods[[role]], year)))
  if (is.null(prov)) return(NULL)
  y <- jsonlite::read_json(prov, simplifyVector = TRUE)$reference_years
  as.integer(y[1]):as.integer(y[2])
}

#' Percentiles of observations against one role's frozen record, a chunk of
#' gauges at a time. `obs` has site_id, date, discharge_cfs.
role_percentiles <- function(obs, year, role, chunk = NORMALS_CHUNK) {
  k <- period_key(settings()$clim_periods[[role]], year)
  years <- frozen_years(role, year)
  np <- store_fetch(layout_key("normals_table", period = k)); rp <- store_fetch(layout_key("reference", period = k))
  if (is.null(years) || is.null(np) || is.null(rp)) stop("No normals for ", role, " in ", year)
  normals <- arrow::read_parquet(np, col_select = c("flavor", "date", "site_id"), as_data_frame = FALSE)
  ref <- arrow::open_dataset(rp)
  ids <- sort(unique(obs$site_id), method = "radix")
  out <- lapply(split(ids, (seq_along(ids) - 1L) %/% chunk), function(part) {
    r <- ref |> dplyr::filter(site_id %in% part) |> dplyr::collect()
    o <- obs[obs$site_id %in% part, ]
    # A gauge the frozen record has never seen still gets its rows, with NA.
    rec <- if (nrow(r)) flow_record(r) else list(subjects = character())
    n <- normals |> dplyr::filter(site_id %in% part) |> dplyr::collect()
    calc_percentiles(rec, o, n, years)
  })
  dplyr::arrange(dplyr::bind_rows(out), date, site_id)
}

#' The year's daily means, with percentiles, for one role.
year_percentiles <- function(year, role, chunk = NORMALS_CHUNK) {
  obs <- archive_read(as.integer(year), columns = c("site_id", "date", "discharge_cfs"))
  if (is.null(obs) || !nrow(obs)) return(NULL)
  role_percentiles(obs, year, role, chunk)
}
