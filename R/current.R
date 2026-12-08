# The map layer: each gauge's latest instantaneous discharge ranked against
# today's calendar-day distribution, written as the GeoJSON the drought
# dashboard has always read (STAID, STANAME, time, value, fillColor).

#' Map percentile values to fill colors
#'
#' Uses the same color ramp and bins as the old mt-climate-office/usgs-discharge package.
#' Bins: 0-2-5-10-20-30-70-80-90-95-98-100
#' Colors: dark red (low) -> white (normal) -> dark blue (high)
#'
#' @param percentile Numeric vector of percentile values (0-100)
#' @return Character vector of hex color strings (NA -> "#7f7f7f")
percentile_to_color <- function(percentile) {
  breaks <- c(0, 2, 5, 10, 20, 30, 70, 80, 90, 95, 98, 100)
  colors <- c(
    "#730000",  # 0-2
    "#E60000",  # 2-5
    "#FFAA00",  # 5-10
    "#FCD37F",  # 10-20
    "#FFFF00",  # 20-30
    "#FFFFFF",  # 30-70
    "#82FCF9",  # 70-80
    "#32E1FA",  # 80-90
    "#325CFE",  # 90-95
    "#4030E3",  # 95-98
    "#303B83"   # 98-100
  )

  idx <- findInterval(percentile, breaks, rightmost.closed = TRUE)
  idx[idx == 0] <- NA
  result <- colors[idx]
  result[is.na(percentile)] <- "#7f7f7f"
  result
}

#' The date the HHP streamflow model's latest percentiles are for
#' (`target_date` in its huc10-current-percentiles_latest.json), which the
#' legacy GeoJSON carries as `time` so the gauges line up with the basins.
#' Yesterday on any failure: the file is on the old file share, and the
#' pipeline must not depend on it.
reference_date <- function(url = settings()$ref_date_url) {
  fallback <- as.character(Sys.Date() - 1)
  tryCatch({
    old <- options(timeout = 120); on.exit(options(old))
    d <- jsonlite::fromJSON(url, simplifyVector = FALSE)$target_date
    ok <- is.character(d) && length(d) == 1L && grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", d) &&
      !is.na(as.Date(d, format = "%Y-%m-%d"))
    if (!ok) stop("no usable target_date")
    d
  }, error = function(e) {
    message("Reference date unavailable (", conditionMessage(e), "); using ", fallback)
    fallback
  })
}

#' Percentile of each gauge's current discharge on `date`, for one role.
#' @param stations sf with STAID, STANAME, current_value.
#' @param year The normals year to rank against. On Jan 1 it is still last
#'   year's (the new year's normals are built once it has a day of data), so
#'   the date is ranked as the same calendar day of `year`.
#' @return `stations` with `percentile` (NA without a normal or a value).
current_percentiles <- function(stations, role, date = Sys.Date(),
                                year = as.integer(format(as.Date(date), "%Y"))) {
  day <- as.Date(paste0(year, format(as.Date(date), "-%m-%d")), format = "%Y-%m-%d")
  if (is.na(day)) day <- as.Date(paste0(year, "-02-28"))   # Feb 29 in a year without one
  obs <- tibble::tibble(site_id = stations$STAID, date = day, discharge_cfs = stations$current_value)
  obs <- obs[!duplicated(obs$site_id), ]
  pc <- role_percentiles(obs, as.integer(year), role)
  stations$percentile <- pc$flow_ptile[match(stations$STAID, pc$site_id)]
  stations
}

#' Write the legacy GeoJSON at a key and upload it.
write_geojson <- function(result, time, key) {
  out <- sf::st_transform(result, 4326)
  out <- sf::st_sf(STAID = out$STAID, STANAME = out$STANAME, time = as.character(time),
                   value = out$percentile, fillColor = percentile_to_color(out$percentile),
                   geometry = sf::st_geometry(out))
  path <- store_path(key)
  sf::st_write(out, path, driver = "GeoJSON", delete_dsn = TRUE, quiet = TRUE)
  store_put(key, content_type = "application/geo+json", cache_control = "public, max-age=300")
}
