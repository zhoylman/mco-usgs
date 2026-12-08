# Period rules (GHCNd CLIM_PERIODS syntax) and bucket keys.
source("R/config.R"); source("R/layout.R")
p <- parse_clim_periods("rolling:30,fixed:1991:2020,full")
stopifnot(identical(names(p), c("rolling-30", "fixed-1991-2020", "full")))
stopifnot(identical(role_years(p[["rolling-30"]], 2026L), 1996:2025))
stopifnot(identical(role_years(p[["fixed-1991-2020"]], 2026L), 1991:2020))
stopifnot(identical(role_years(p[["full"]], 2026L, first_year = 1902L), 1902:2025))
stopifnot(identical(period_key(p[["rolling-30"]], 2026L), "cy1996-2025"),
          identical(period_key(p[["fixed-1991-2020"]], 2026L), "cy1991-2020"),
          identical(period_key(p[["full"]], 2026L), "cypor-2025"))
stopifnot(identical(layout_key("raw", year = 2026), "raw/streamflow_cy2026.parquet"),
          identical(layout_key("normals_table", period = "cy1996-2025"),
                    "normals/cy1996-2025/normals_cy1996-2025.parquet"),
          identical(layout_key("plot", flavor = "empirical", subject = "USGS-06192500", role = "rolling-30"),
                    "daily/plots/latest/empirical/USGS-06192500_flow_rolling-30_empirical.png"),
          identical(layout_key("latest_manifest"), "daily/latest/manifest.json"),
          identical(layout_key("subjects"), "stations.parquet"))
stopifnot(inherits(try(layout_key("nope"), silent = TRUE), "try-error"),
          inherits(try(layout_key("raw"), silent = TRUE), "try-error"),
          inherits(try(parse_clim_periods("weekly:3"), silent = TRUE), "try-error"))

# Settings come from the environment, with the spec's defaults.
Sys.unsetenv(c("S3_BUCKET", "REFRESH_DAYS", "PLOT_ROLES", "CLIM_PERIODS", "STATION_LIMIT"))
s <- settings()
stopifnot(identical(s$bucket, ""), identical(s$refresh_days, 45L),
          identical(s$plot_roles, "rolling-30"), identical(s$map_role, "rolling-30"),
          identical(names(s$clim_periods), c("rolling-30", "fixed-1991-2020", "full")),
          is.na(s$station_limit), grepl("huc10-current-percentiles_latest.json$", s$ref_date_url))
Sys.setenv(STATION_LIMIT = "25", REFRESH_DAYS = "10")
stopifnot(identical(settings()$station_limit, 25L), identical(settings()$refresh_days, 10L))
cat("PASS layout\n")
