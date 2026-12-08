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
#' The year in hand is that of the newest possible daily value, yesterday's.
run_pipeline <- function(mode = c("update", "init"), today = Sys.Date()) {
  mode <- match.arg(mode)
  normals::register_plot_fonts()
  year <- as.integer(format(today - 1L, "%Y"))
  message("=== ", toupper(mode), " ", format(today), " (normals year ", year, ") ===")
  stations <- stage_stations()

  if (mode == "init") {
    n <- archive_init(stations$STAID)
    build_normals(year)
    message("init complete: ", n, " gauges")
    return(invisible(n))
  }

  refresh <- archive_refresh(stations$STAID, date = today)
  message("Refreshed ", refresh$n_rows, " gauge-days; ", length(refresh$new_sites), " new gauges; ",
          length(refresh$failed), " failed windows")
  build_normals(year)
  date  <- stage_percentiles(year)
  files <- stage_current(stations, today, year)
  stage_plots(date, year, stations)
  stage_publish(date, year, files, refresh$failed)
  message("update complete: data through ", format(date))
  invisible(date)
}
