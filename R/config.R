# Settings, from the environment. Read where they are used (settings() is
# cheap), so a test or a task override takes effect without re-sourcing.

REF_DATE_URL_DEFAULT <-
  "https://data.climate.umt.edu/share/hhp_v2_test/hhp-kgml-test/huc10-current-percentiles_latest.json"

#' Reference periods from a GHCNd-style CLIM_PERIODS string.
#'
#' "rolling:N" is the N complete years before the normals year,
#' "fixed:YYYY:YYYY" those years, "full" each gauge's whole record before the
#' normals year. Roles are named as mco-GHCNd labels them.
#'
#' @return Named list, by role: list(rule = "rolling", length = ),
#'   list(rule = "fixed", first = , last = ) or list(rule = "por").
parse_clim_periods <- function(x) {
  specs <- trimws(strsplit(x, ",", fixed = TRUE)[[1]])
  out <- lapply(specs, function(p) {
    if (grepl("^rolling:[0-9]+$", p)) {
      n <- as.integer(sub("rolling:", "", p))
      list(role = paste0("rolling-", n), rule = "rolling", length = n)
    } else if (grepl("^fixed:[0-9]{4}:[0-9]{4}$", p)) {
      y <- as.integer(strsplit(p, ":", fixed = TRUE)[[1]][2:3])
      if (y[2] < y[1]) stop("CLIM_PERIODS: `", p, "` ends before it starts")
      list(role = paste0("fixed-", y[1], "-", y[2]), rule = "fixed", first = y[1], last = y[2])
    } else if (identical(p, "full")) {
      list(role = "full", rule = "por")
    } else {
      stop("CLIM_PERIODS: unknown period `", p, "` (rolling:N, fixed:YYYY:YYYY or full)")
    }
  })
  roles <- vapply(out, `[[`, "", "role")
  if (anyDuplicated(roles)) stop("CLIM_PERIODS: `", roles[duplicated(roles)][1], "` is given twice")
  stats::setNames(lapply(out, function(o) o[names(o) != "role"]), roles)
}

env_int <- function(name, default) {
  v <- Sys.getenv(name, "")
  if (!nzchar(v)) return(default)
  n <- suppressWarnings(as.integer(v))
  if (is.na(n)) stop(name, " must be a whole number, not `", v, "`")
  n
}

settings <- function() {
  list(
    bucket        = Sys.getenv("S3_BUCKET", ""),          # "" = local only
    work_dir      = Sys.getenv("WORK_DIR", "/data"),
    clim_periods  = parse_clim_periods(Sys.getenv("CLIM_PERIODS", "rolling:30,fixed:1991:2020,full")),
    plot_roles    = trimws(strsplit(Sys.getenv("PLOT_ROLES", "rolling-30"), ",", fixed = TRUE)[[1]]),
    map_role      = "rolling-30",
    refresh_days  = env_int("REFRESH_DAYS", 45L),
    cores         = env_int("CORES", 1L),
    ref_date_url  = Sys.getenv("REF_DATE_URL", REF_DATE_URL_DEFAULT),
    station_limit = env_int("STATION_LIMIT", NA_integer_),
    api_key       = Sys.getenv("API_USGS_PAT", "")
  )
}
