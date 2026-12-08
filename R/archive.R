# The archive: daily mean discharge for every gauge, one Parquet file per
# calendar year (raw/streamflow_cy{YYYY}.parquet: site_id, date,
# discharge_cfs, approval). `init` pulls every gauge's whole record once;
# the nightly refresh replaces the trailing REFRESH_DAYS, since USGS revises
# provisional values.

INIT_BATCH <- 10L    # gauges a history request
INIT_FLUSH <- 200L   # gauges a part file (and a step of the done list)

empty_flows <- function()
  tibble::tibble(site_id = character(), date = as.Date(character()),
                 discharge_cfs = numeric(), approval = character())

#' `old` with every gauge-day in `new` replaced by `new`'s row.
archive_merge <- function(old, new) {
  x <- dplyr::bind_rows(new, old)
  x <- x[!duplicated(x[c("site_id", "date")]), ]
  dplyr::arrange(tibble::as_tibble(x), site_id, date)
}

#' Merge rows into their years' files. Returns the years written.
archive_write <- function(x) {
  if (!nrow(x)) return(integer())
  years <- as.integer(format(x$date, "%Y"))
  for (y in sort(unique(years))) {
    key <- layout_key("raw", year = y)
    write_pq(archive_merge(read_pq(key), x[years == y, ]), key)
  }
  sort(unique(years))
}

#' The archive's rows for some years (NULL when none of them has a file).
archive_read <- function(years, columns = NULL) {
  parts <- lapply(years, function(y) {
    if (is.null(columns)) read_pq(layout_key("raw", year = y))
    else read_pq(layout_key("raw", year = y), col_select = dplyr::all_of(columns))
  })
  parts <- Filter(Negate(is.null), parts)
  if (!length(parts)) return(NULL)
  dplyr::bind_rows(parts)
}

#' The years the archive holds, from the bucket (or the local mirror).
archive_years <- function() {
  if (nzchar(settings()$bucket)) store_sync_down("raw/")
  files <- list.files(file.path(settings()$work_dir, "raw"), pattern = "^streamflow_cy[0-9]{4}\\.parquet$")
  sort(as.integer(sub("^streamflow_cy([0-9]{4})\\.parquet$", "\\1", files)))
}

#' Gauges whose whole record has been pulled (including those with none).
archive_done <- function() {
  path <- store_fetch(layout_key("init_done"))
  if (is.null(path)) character() else unique(readLines(path))
}
archive_done_add <- function(site_ids) {
  key <- layout_key("init_done")
  writeLines(unique(c(archive_done(), site_ids)), store_path(key))
  store_put(key)
  invisible(site_ids)
}

#' Pull the whole record of every gauge not pulled yet. Resumable: every
#' INIT_FLUSH gauges the rows go to a part file and the gauges to the done
#' list, so a stopped task starts again where it left off. When no gauge is
#' left, the parts are folded into the year files and removed.
#' @return The number of `site_ids` done.
archive_init <- function(site_ids) {
  todo <- setdiff(site_ids, archive_done())
  message(length(todo), " gauges to pull of ", length(site_ids))
  batches <- split(todo, (seq_along(todo) - 1L) %/% INIT_BATCH)
  held <- list(); held_ids <- character()
  flush <- function() {
    if (!length(held_ids)) return(invisible())
    x <- dplyr::bind_rows(c(list(empty_flows()), held))
    if (nrow(x)) write_pq(x, layout_key("init_part", n = format(as.numeric(Sys.time()) * 1000, scientific = FALSE, nsmall = 0)))
    archive_done_add(held_ids)
    message("  ", length(archive_done()), " gauges done")
    held <<- list(); held_ids <<- character()
  }
  for (b in batches) {
    held[[length(held) + 1L]] <- wd_site_history(b)
    held_ids <- c(held_ids, b)
    if (length(held_ids) >= INIT_FLUSH) flush()
  }
  flush()
  archive_consolidate()
  sum(site_ids %in% archive_done())
}

# Fold the init part files into the year files, a year at a time.
archive_consolidate <- function() {
  store_sync_down(layout_key("init_dir"))
  dir <- file.path(settings()$work_dir, layout_key("init_dir"))
  if (!length(list.files(dir, pattern = "\\.parquet$"))) return(invisible())
  ds <- arrow::open_dataset(dir)
  years <- ds |> dplyr::mutate(year = lubridate::year(date)) |> dplyr::distinct(year) |>
    dplyr::collect() |> dplyr::pull(year) |> sort()
  message("Writing ", length(years), " year files (", min(years), "–", max(years), ")")
  for (y in years) {
    x <- ds |> dplyr::filter(lubridate::year(date) == y) |> dplyr::collect()
    archive_write(tibble::as_tibble(x))
  }
  store_rm_prefix(layout_key("init_dir"))
  invisible(years)
}

#' The nightly refresh: the trailing REFRESH_DAYS of every gauge in bulk, and
#' the whole record of any gauge new to the active list. A gauge-day the
#' response does not carry keeps the row it had.
#' @return list(years, n_rows, failed, new_sites).
archive_refresh <- function(site_ids, date = Sys.Date()) {
  start <- date - settings()$refresh_days
  r <- wd_daily_conus(start, date - 1L)
  new <- r$data[r$data$site_id %in% site_ids, ]
  years <- archive_write(new)

  new_sites <- setdiff(site_ids, archive_done())
  for (b in split(new_sites, (seq_along(new_sites) - 1L) %/% INIT_BATCH)) {
    years <- union(years, archive_write(wd_site_history(b)))
    archive_done_add(b)
  }
  list(years = sort(as.integer(years)), n_rows = nrow(new), failed = r$failed, new_sites = new_sites)
}
