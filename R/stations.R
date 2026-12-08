#' Fetch active USGS streamflow stations, filtered to CONUS
#'
#' @param states sf object of state boundaries for spatial filtering
#' @return sf tibble with columns: STAID, STANAME, current_value, current_time
get_active_stations <- function(states) {
  url <- paste0(
    "https://dashboard.waterdata.usgs.gov/service/cwis/1.0/odata/",
    "CurrentConditions?$top=15000",
    "&$filter=(AccessLevelCode%20eq%20%27P%27)",
    "%20and%20(1%20eq%201%20and%20true)%20and%20(true)",
    "%20and%20(SiteTypeCode%20%20in%20(%27ST%27%2C%27ST-CA%27%2C%27ST-DCH%27%2C%27ST-TS%27))",
    "%20and%20(ParameterCode%20in%20(%2700060%27))",
    "&$select=AgencyCode,SiteNumber,SiteName,Latitude,Longitude,",
    "ParameterCode,TimeLocal,Value,StatisticStatusCode",
    "&$orderby=SiteNumber,AgencyCode,ParameterCode,TimeLocal%20desc",
    "&caller=National%20Water%20Dashboard%20default"
  )

  httr2::request(url) |>
    httr2::req_perform() |>
    httr2::resp_body_json(simplifyVector = TRUE) |>
    purrr::pluck("value") |>
    tibble::as_tibble() |>
    dplyr::filter(ParameterCode == "00060") |>
    dplyr::group_by(SiteNumber) |>
    dplyr::slice(1) |>
    dplyr::ungroup() |>
    dplyr::mutate(STAID = paste0("USGS-", SiteNumber)) |>
    dplyr::rename(STANAME = SiteName, current_value = Value, current_time = TimeLocal) |>
    dplyr::mutate(current_value = as.numeric(current_value), current_time = as.character(current_time)) |>
    dplyr::select(STAID, STANAME, current_value, current_time, Longitude, Latitude) |>
    sf::st_as_sf(coords = c("Longitude", "Latitude"), crs = 4326) |>
    sf::st_filter(states)
}

#' Load CONUS state boundaries
#'
#' @return sf object of CONUS state boundaries in EPSG:4326
get_conus_states <- function() {
  sf::st_read(
    "https://eric.clst.org/assets/wiki/uploads/Stuff/gz_2010_us_040_00_20m.json",
    quiet = TRUE
  ) |>
    sf::st_make_valid() |>
    dplyr::filter(
      !NAME %in% c("Virgin Islands", "Hawaii", "Alaska", "Puerto Rico")
    )
}

#' The published station list (stations.parquet), from the active stations.
#' @return site_id, name, latitude, longitude, current_cfs, current_time.
stations_table <- function(stations) {
  xy <- sf::st_coordinates(sf::st_transform(stations, 4326))
  tibble::tibble(site_id = stations$STAID, name = stations$STANAME,
                 latitude = unname(xy[, "Y"]), longitude = unname(xy[, "X"]),
                 current_cfs = stations$current_value, current_time = stations$current_time)
}
