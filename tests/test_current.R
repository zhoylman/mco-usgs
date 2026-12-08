# The map value (latest instantaneous discharge against today's calendar-day
# distribution) and the legacy GeoJSON the dashboard reads.
wd <- file.path(tempdir(), "current"); unlink(wd, recursive = TRUE)
Sys.setenv(S3_BUCKET = "", WORK_DIR = wd)
suppressPackageStartupMessages({ library(dplyr); library(sf) })
for (f in c("config", "layout", "store", "waterdata", "archive", "normals", "current")) source(file.path("R", paste0(f, ".R")))

# Colour bins, unchanged from the old pipeline.
stopifnot(identical(percentile_to_color(c(0, 1, 3, 7, 15, 25, 50, 75, 85, 92, 96, 99, 100, NA)),
                    c("#730000", "#730000", "#E60000", "#FFAA00", "#FCD37F", "#FFFF00", "#FFFFFF",
                      "#82FCF9", "#32E1FA", "#325CFE", "#4030E3", "#303B83", "#303B83", "#7f7f7f")))

# reference_date: the HHP file's target_date, or yesterday on any failure.
yesterday <- as.character(Sys.Date() - 1)
f <- tempfile(fileext = ".json")
writeLines('{"target_date":"2026-12-06","records":{}}', f); stopifnot(identical(reference_date(f), "2026-12-06"))
writeLines('{}', f);                         stopifnot(identical(reference_date(f), yesterday))
writeLines('{"target_date":"soon"}', f);     stopifnot(identical(reference_date(f), yesterday))
writeLines('{"target_date":["2026-12-06","2026-12-07"]}', f); stopifnot(identical(reference_date(f), yesterday))
writeLines('not json', f);                   stopifnot(identical(reference_date(f), yesterday))
stopifnot(identical(reference_date("http://127.0.0.1:9/none.json"), yesterday))

# Normals for A (1 … 36 by year, so rolling-30 is 7 … 36) and B (too short).
days <- function(y1, y2) seq(as.Date(paste0(y1, "-01-01")), as.Date(paste0(y2, "-12-31")), by = "day")
mk <- function(site, y1, y2, f) { d <- days(y1, y2)
  tibble::tibble(site_id = site, date = d, discharge_cfs = f(as.integer(format(d, "%Y"))), approval = "A") }
archive_write(rbind(mk("USGS-A", 1990, 2025, \(y) y - 1989), mk("USGS-B", 2020, 2025, \(y) 5)))
build_normals(2026L)

st <- sf::st_as_sf(tibble::tibble(
  STAID = c("USGS-A", "USGS-B", "USGS-N", "USGS-M"), STANAME = c("A River", "B Creek", "New Gauge", "Missing"),
  current_value = c(21.5, 5, 3, NA), lon = c(-110, -111, -112, -113), lat = c(45, 46, 47, 48)),
  coords = c("lon", "lat"), crs = 4326)
r <- current_percentiles(st, "rolling-30", date = as.Date("2026-12-08"))
stopifnot(inherits(r, "sf"), nrow(r) == 4, identical(r$STAID, st$STAID),
          r$percentile[1] == 50, all(is.na(r$percentile[2:4])))

key <- write_geojson(r, "2026-12-06", layout_key("geojson"))
g <- sf::st_read(file.path(wd, key), quiet = TRUE)
stopifnot(identical(sort(setdiff(names(g), "geometry")), sort(c("STAID", "STANAME", "time", "value", "fillColor"))),
          nrow(g) == 4, sf::st_crs(g)$epsg == 4326, all(g$time == "2026-12-06"),
          g$value[g$STAID == "USGS-A"] == 50, g$fillColor[g$STAID == "USGS-A"] == "#FFFFFF",
          is.na(g$value[g$STAID == "USGS-B"]), g$fillColor[g$STAID == "USGS-B"] == "#7f7f7f",
          abs(sf::st_coordinates(g)[g$STAID == "USGS-A", "X"] + 110) < 1e-9)
cat("PASS current\n")
