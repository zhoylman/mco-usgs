# Loads the pipeline and defines its two modes.
suppressPackageStartupMessages({
  library(dplyr)
  library(ggplot2)
  library(sf)
})
for (f in c("config", "layout", "store", "stations", "waterdata", "archive", "normals",
            "current", "plot_streamflow", "stages"))
  source(file.path("R", paste0(f, ".R")))

#' Run the pipeline.
#'
#' init    One time: pull every active gauge's whole daily record, then build
#'         the current year's normals. Resumable; publishes nothing.
#' update  Nightly: refresh the trailing window, build the year's normals if
#'         they are missing (the year's first run), then percentiles, the map
#'         GeoJSONs, the plots and the manifest.
#'
#' The year in hand is that of the newest daily value the archive holds:
#' yesterday's year, or the year before on the first days of January, until
#' USGS has published a value for the new year.
run_pipeline <- function(mode = c("update", "init"), today = Sys.Date()) {
  mode <- match.arg(mode)
  normals::register_plot_fonts()
  message("=== ", toupper(mode), " ", format(today), " ===")

  if (mode == "init") {
    stations <- stage_stations()
    n <- archive_init(stations$STAID)
    build_normals(as.integer(format(today - 1L, "%Y")))
    message("init complete: ", n, " gauges")
    return(invisible(n))
  }

  if (!archive_init_complete())
    stop("The one-time history pull has not finished: run `init` (again) until it ",
         "reports `init complete` before the nightly update")
  stations <- stage_stations()
  refresh <- archive_refresh(stations$STAID, date = today)
  message("Refreshed ", refresh$n_rows, " gauge-days; ", length(refresh$new_sites), " new gauges (",
          length(refresh$new_failed), " failed); ", length(refresh$failed), " failed windows")

  newest <- as.integer(format(today - 1L, "%Y"))
  date <- archive_latest_date(c(newest - 1L, newest))
  if (is.na(date)) stop("The archive has no daily values for ", newest - 1L, " or ", newest)
  year <- as.integer(format(date, "%Y"))
  message("Data through ", format(date), "; normals year ", year)

  build_normals(year)
  # December is revised into January: keep last year's tables in step.
  if ((year - 1L) %in% refresh$years) stage_percentiles(year - 1L, latest = FALSE)
  stage_percentiles(year)
  files <- stage_current(stations, today, year)
  stage_plots(date, year, stations)
  stage_publish(date, year, files, c(refresh$failed, refresh$new_failed))
  message("update complete: data through ", format(date))
  invisible(date)
}
