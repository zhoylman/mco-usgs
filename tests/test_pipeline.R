# The whole pipeline, offline: init then update on five synthetic gauges, and
# the first run of a new year.
wd <- file.path(tempdir(), "pipeline"); unlink(wd, recursive = TRUE)
Sys.setenv(S3_BUCKET = "", WORK_DIR = wd, CORES = "2", REFRESH_DAYS = "45")
source("R/pipeline.R")

# stations_table: the published station list.
sf_in <- sf::st_as_sf(tibble::tibble(STAID = "USGS-1", STANAME = "One", current_value = 3.5,
                                     current_time = "2026-12-08T09:00:00", lon = -110.5, lat = 45.25),
                      coords = c("lon", "lat"), crs = 4326)
stopifnot(identical(as.list(stations_table(sf_in)),
                    list(site_id = "USGS-1", name = "One", latitude = 45.25, longitude = -110.5,
                         current_cfs = 3.5, current_time = "2026-12-08T09:00:00")))

# Five gauges: three with long records, one six years old, one always dry.
ids <- sprintf("USGS-%02d", 1:5)
truth <- function(through) do.call(rbind, lapply(seq_along(ids), function(i) {
  first <- if (i == 4) 2020 else 1990
  d <- seq(as.Date(paste0(first, "-01-01")), through, by = "day")
  doy <- as.integer(format(d, "%j")); y <- as.integer(format(d, "%Y"))
  v <- if (i == 5) rep(0, length(d)) else i * (50 + 40 * sin(doy / 58)) * (1 + ((y * 7 + i) %% 11) / 10)
  tibble::tibble(site_id = ids[i], date = d, discharge_cfs = round(v, 2), approval = "A")
}))
today <- as.Date("2026-12-08"); all_rows <- truth(today - 1)
get_conus_states <- function() NULL
get_active_stations <- function(states) sf::st_as_sf(
  tibble::tibble(STAID = ids, STANAME = paste("Gauge", 1:5), current_value = c(60, 120, 400, 5, 0),
                 current_time = "2026-12-08T09:00:00", lon = -110 - 1:5, lat = 44 + 1:5),
  coords = c("lon", "lat"), crs = 4326)
wd_site_history <- function(site_ids) all_rows[all_rows$site_id %in% site_ids, ]
wd_daily_conus <- function(start, end) list(data = all_rows[all_rows$date >= start & all_rows$date <= end, ], failed = character())
reference_date <- function(url = NULL) "2026-12-06"

# The nightly run refuses to start before the one-time pull has finished
# (it would freeze the year's normals on a partial archive).
e <- try(run_pipeline("update", today = today), silent = TRUE)
stopifnot(inherits(e, "try-error"), grepl("init", as.character(e)),
          !dir.exists(file.path(wd, "normals")), !file.exists(file.path(wd, "daily/latest/manifest.json")))

run_pipeline("init", today = today)
stopifnot(file.exists(file.path(wd, "raw/streamflow_cy1990.parquet")),
          file.exists(file.path(wd, "normals/cy1996-2025/normals_cy1996-2025.parquet")),
          !file.exists(file.path(wd, "daily/latest/manifest.json")))   # init publishes nothing
run_pipeline("update", today = today)

expect <- c("stations.parquet", "raw/streamflow_cy2026.parquet",
            unlist(lapply(c("cy1996-2025", "cy1991-2020", "cypor-2025"), function(k)
              c(sprintf("normals/%s/%s_%s.%s", k, c("normals", "reference", "provenance"), k, c("parquet", "parquet", "json")),
                sprintf("daily/percentiles/%s/percentiles_%s_cy2026.parquet", k, k)))),
            sprintf("daily/latest/percentiles_%s.parquet", c("rolling-30", "fixed-1991-2020", "full")),
            "daily/latest/manifest.json", "daily/latest/usgs_current_percentiles.geojson",
            "daily/latest/usgs_current_realtime_percentiles.geojson", "daily/plots/latest/index.json",
            sprintf("daily/plots/latest/empirical/%s_flow_rolling-30_empirical.png", ids))
missing <- expect[!file.exists(file.path(wd, expect))]
if (length(missing)) stop("Missing: ", paste(missing, collapse = ", "))

man <- jsonlite::read_json(file.path(wd, "daily/latest/manifest.json"), simplifyVector = TRUE)
stopifnot(man$layout_version == 1, man$date == "2026-12-07", man$year == 2026,
          identical(names(man$normals), c("rolling-30", "fixed-1991-2020", "full")),
          man$normals[["rolling-30"]] == "normals/cy1996-2025", man$normals[["full"]] == "normals/cypor-2025",
          man$plots[["rolling-30"]] == "daily/plots/latest", length(man$refresh_failed) == 0,
          "daily/latest/usgs_current_percentiles.geojson" %in% man$files)
idx <- jsonlite::read_json(file.path(wd, "daily/plots/latest/index.json"), simplifyVector = TRUE)
stopifnot(idx$date == "2026-12-07", idx$n_plots == 5, idx$n_stations == 5, length(idx$failed) == 0,
          idx$period[["rolling-30"]] == "cy1996-2025", idx$flavor == "empirical")
g  <- sf::st_read(file.path(wd, "daily/latest/usgs_current_percentiles.geojson"), quiet = TRUE)
gr <- sf::st_read(file.path(wd, "daily/latest/usgs_current_realtime_percentiles.geojson"), quiet = TRUE)
stopifnot(nrow(g) == 5, nrow(gr) == 5, all(g$time == "2026-12-06"), all(gr$time == "2026-12-08"),
          !anyNA(g$value[g$STAID %in% ids[1:3]]), is.na(g$value[g$STAID == ids[4]]),
          g$value[g$STAID == ids[5]] == 50)
lp <- arrow::read_parquet(file.path(wd, "daily/latest/percentiles_rolling-30.parquet"))
stopifnot(max(lp$date) == as.Date("2026-12-07"), length(unique(lp$site_id)) == 5,
          all(is.na(lp$flow_ptile[lp$site_id == ids[4]])), !anyNA(lp$flow_ptile[lp$site_id == ids[1]]))
st <- arrow::read_parquet(file.path(wd, "stations.parquet"))
stopifnot(identical(names(st), c("site_id", "name", "latitude", "longitude", "current_cfs", "current_time")), nrow(st) == 5)

# A failed refresh window is reported in the manifest, and the run still publishes.
wd_daily_conus <- function(start, end) list(data = all_rows[all_rows$date >= start & all_rows$date <= end, ], failed = "2026-11-01/2026-11-07")
run_pipeline("update", today = today)
stopifnot(identical(jsonlite::read_json(file.path(wd, "daily/latest/manifest.json"), simplifyVector = TRUE)$refresh_failed,
                    "2026-11-01/2026-11-07"))
wd_daily_conus <- function(start, end) list(data = all_rows[all_rows$date >= start & all_rows$date <= end, ], failed = character())

# A stale plot of a gauge that left the active list is not kept.
stale <- file.path(wd, "daily/plots/latest/empirical/USGS-99_flow_rolling-30_empirical.png"); file.create(stale)
run_pipeline("update", today = today); stopifnot(!file.exists(stale))

# New Year. On Jan 1 the newest data is Dec 31, so the run is still the old
# year's; the map ranks today's flow against Jan 1 of the frozen record.
today <- as.Date("2027-01-01"); all_rows <- truth(today - 1)
run_pipeline("update", today = today)
man <- jsonlite::read_json(file.path(wd, "daily/latest/manifest.json"), simplifyVector = TRUE)
g <- sf::st_read(file.path(wd, "daily/latest/usgs_current_realtime_percentiles.geojson"), quiet = TRUE)
stopifnot(man$year == 2026, man$date == "2026-12-31", !dir.exists(file.path(wd, "normals/cy1997-2026")),
          all(g$time == "2027-01-01"), !anyNA(g$value[g$STAID %in% ids[1:3]]))
# On Jan 2, if USGS has no Jan 1 values yet, the run still publishes the old year.
today <- as.Date("2027-01-02"); all_rows <- truth(today - 2)
run_pipeline("update", today = today)
man <- jsonlite::read_json(file.path(wd, "daily/latest/manifest.json"), simplifyVector = TRUE)
stopifnot(man$year == 2026, man$date == "2026-12-31", !dir.exists(file.path(wd, "normals/cy1997-2026")))
# Once the new year has data its normals are built first, then published; and
# the old year's percentiles follow USGS's revisions of December.
all_rows <- truth(today - 1)
all_rows$discharge_cfs[all_rows$site_id == ids[1] & all_rows$date == as.Date("2026-12-30")] <- 12345
run_pipeline("update", today = today)
old <- arrow::read_parquet(file.path(wd, "daily/percentiles/cy1996-2025/percentiles_cy1996-2025_cy2026.parquet"))
stopifnot(old$discharge_cfs[old$site_id == ids[1] & old$date == as.Date("2026-12-30")] == 12345,
          old$flow_ptile[old$site_id == ids[1] & old$date == as.Date("2026-12-30")] == 100)
man <- jsonlite::read_json(file.path(wd, "daily/latest/manifest.json"), simplifyVector = TRUE)
nt <- file.path(wd, "normals/cy1997-2026/normals_cy1997-2026.parquet")
stopifnot(man$year == 2027, man$date == "2027-01-01", man$normals[["rolling-30"]] == "normals/cy1997-2026",
          file.exists(nt), file.mtime(nt) <= file.mtime(file.path(wd, "daily/latest/manifest.json")),
          file.exists(file.path(wd, "daily/percentiles/cy1997-2026/percentiles_cy1997-2026_cy2027.parquet")))
idx <- jsonlite::read_json(file.path(wd, "daily/plots/latest/index.json"), simplifyVector = TRUE)
stopifnot(idx$date == "2027-01-01", idx$n_plots == 5)

# An unknown mode is refused before anything runs.
stopifnot(inherits(try(run_pipeline("delete", today = today), silent = TRUE), "try-error"))
cat("PASS pipeline\n")
