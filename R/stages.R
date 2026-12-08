# The pipeline's stages. Each reads and writes bucket keys through the local
# mirror (R/store.R) and can be run on its own.

#' Active CONUS gauges with their latest discharge; writes stations.parquet.
stage_stations <- function() {
  message("Fetching current conditions...")
  stations <- get_active_stations(get_conus_states())
  stations <- stations[order(stations$STAID), ]
  limit <- settings()$station_limit
  if (!is.na(limit)) stations <- utils::head(stations, limit)
  if (!nrow(stations)) stop("USGS current conditions returned no CONUS gauges")
  message(nrow(stations), " active gauges")
  write_pq(stations_table(stations), layout_key("subjects"))
  stations
}

#' Daily percentiles of `year` for every role.
#' @param latest Also write the daily/latest/ copies (the year in hand). FALSE
#'   rewrites a past year's dated tables only, after USGS revised its last days.
stage_percentiles <- function(year, latest = TRUE) {
  for (role in names(settings()$clim_periods)) {
    # A past year whose normals were never built here has nothing to redo.
    if (!latest && is.null(frozen_years(role, year))) next
    pc <- year_percentiles(year, role)
    if (is.null(pc)) stop("The archive has no data for ", year)
    period <- period_key(settings()$clim_periods[[role]], year)
    write_pq(pc, layout_key("percentiles", period = period, year = year))
    if (latest) write_pq(pc, layout_key("latest_copy", role = role))
    message("  ", year, " ", role, ": ", nrow(pc), " gauge-days, ", sum(!is.na(pc$flow_ptile)), " with a percentile")
  }
  invisible(year)
}

#' The two legacy GeoJSONs: one stamped with the HHP model's date, one with today.
stage_current <- function(stations, today, year) {
  r <- current_percentiles(stations, settings()$map_role, date = today, year = year)
  message("Map: ", sum(!is.na(r$percentile)), " of ", nrow(r), " gauges with a percentile")
  c(write_geojson(r, reference_date(), layout_key("geojson")),
    write_geojson(r, as.character(today), layout_key("geojson_realtime")))
}

#' One plot per active gauge and plotted role, replacing last night's.
stage_plots <- function(date, year, stations) {
  s <- settings()
  meta <- tibble::tibble(site_id = stations$STAID, name = stations$STANAME)
  plot_dir <- file.path(s$work_dir, layout_key("plot_dir"))
  unlink(plot_dir, recursive = TRUE)        # gauges no longer active lose their plot
  dates <- tibble::tibble(date = normals::year_dates(as.integer(year), "cy"))
  errors <- character(); periods <- list(); ref_years <- list()
  for (role in intersect(s$plot_roles, names(s$clim_periods))) {
    period <- period_key(s$clim_periods[[role]], year)
    periods[[role]] <- period
    normals <- read_pq(layout_key("normals_table", period = period),
                       col_select = c("date", "site_id", "ref_first_year", "ref_last_year", dplyr::all_of(PLOT_Q_COLS)))
    observed <- read_pq(layout_key("latest_copy", role = role), col_select = c("date", "site_id", "discharge_cfs", "flow_ptile"))
    observed <- observed[observed$date <= date, ]
    role_years_all <- frozen_years(role, year)
    ref_years[[role]] <- range(role_years_all)
    normals  <- split(normals[normals$site_id %in% meta$site_id, ], normals$site_id[normals$site_id %in% meta$site_id])
    observed <- split(observed[observed$site_id %in% meta$site_id, ], observed$site_id[observed$site_id %in% meta$site_id])

    plot_gauge <- function(id) {
      x <- dates
      n <- normals[[id]]; o <- observed[[id]]
      x <- if (is.null(n)) { x[c("ref_first_year", "ref_last_year", PLOT_Q_COLS)] <- NA_real_; x }
           else dplyr::left_join(x, dplyr::select(n, -site_id), by = "date")
      x <- if (is.null(o)) { x$discharge_cfs <- NA_real_; x$flow_ptile <- NA_real_; x }
           else dplyr::left_join(x, dplyr::select(o, -site_id), by = "date")
      # The gauge's own reference years; the period's if it has no normals.
      yrs <- if (all(is.na(x$q0500))) ref_years[[role]]
             else c(min(x$ref_first_year, na.rm = TRUE), max(x$ref_last_year, na.rm = TRUE))
      normals::plot_save_png(
        plot_streamflow(x, meta[meta$site_id == id, ], ref_years = yrs),
        store_path(layout_key("plot", flavor = FLAVOR, subject = id, role = role)))
      invisible(TRUE)
    }

    # Forked workers inherit the data. A gauge that fails is logged, not
    # fatal; a worker that dies (out of memory) stops the run.
    t0 <- Sys.time()
    cores <- max(1L, s$cores)
    chunks <- split(meta$site_id, (seq_along(meta$site_id) - 1L) %% cores)
    results <- parallel::mclapply(chunks, function(ids)
      vapply(ids, function(id) tryCatch({ plot_gauge(id); "" },
                                        error = function(e) paste0(id, ": ", conditionMessage(e))), ""),
      mc.cores = cores, mc.preschedule = FALSE)
    if (any(vapply(results, function(r) is.null(r) || inherits(r, "try-error"), NA)))
      stop("A plotting worker died (likely out of memory)")
    errs <- unlist(results, use.names = FALSE); errs <- errs[nzchar(errs)]
    errors <- c(errors, errs)
    message("  ", role, ": ", nrow(meta), " gauges in ", round(difftime(Sys.time(), t0, units = "mins"), 1),
            " min; ", length(errs), " failed", if (length(errs)) paste0(" (e.g. ", errs[1], ")"))
  }

  # The index is written and uploaded after the plots: its date says which
  # day the plots in the folder show.
  index_key <- layout_key("plot_index")
  n_plots <- length(list.files(plot_dir, pattern = "\\.png$", recursive = TRUE))
  if (!n_plots) stop("No plots were drawn")
  jsonlite::write_json(
    list(date = format(date), year = as.integer(year), flavor = FLAVOR, period = periods,
         reference_years = ref_years, n_stations = nrow(meta), n_plots = n_plots,
         path = "{flavor}/{site_id}_flow_{role}_{flavor}.png",
         failed = I(errors), created = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
    store_path(index_key), auto_unbox = TRUE, pretty = TRUE)
  store_sync_up(layout_key("plot_dir"), delete = TRUE, exclude = basename(index_key))
  store_put(index_key, content_type = "application/json", cache_control = "public, max-age=300")
  invisible(n_plots)
}

#' The manifest, written last: what a consumer reads first.
stage_publish <- function(date, year, files, refresh_failed = character()) {
  s <- settings()
  roles <- names(s$clim_periods)
  folder <- function(role) dirname(layout_key("normals_table", period = period_key(s$clim_periods[[role]], year)))
  key <- layout_key("latest_manifest")
  jsonlite::write_json(
    list(layout_version = layout_config()$layout_version, date = format(date), year = as.integer(year),
         updated = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
         files = I(c(vapply(roles, function(r) layout_key("latest_copy", role = r), ""), files)),
         normals = stats::setNames(lapply(roles, folder), roles),
         plots = stats::setNames(lapply(intersect(s$plot_roles, roles), function(r) sub("/$", "", layout_key("plot_dir"))),
                                 intersect(s$plot_roles, roles)),
         refresh_failed = I(as.character(refresh_failed))),
    store_path(key), auto_unbox = TRUE, pretty = TRUE)
  store_put(key, content_type = "application/json", cache_control = "public, max-age=300")
}
