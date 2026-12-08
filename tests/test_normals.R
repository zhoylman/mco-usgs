# Three-period empirical normals and percentiles, on a synthetic record:
#   A  1990–2025; every day of year y is y - 1989 (1 … 36), plus a leap day
#   B  2020–2025 only (too short for any normal)
#   C  1996–2025, always zero (an ephemeral stream)
wd <- file.path(tempdir(), "normals"); unlink(wd, recursive = TRUE)
Sys.setenv(S3_BUCKET = "", WORK_DIR = wd)
suppressPackageStartupMessages(library(dplyr))
for (f in c("config", "layout", "store", "waterdata", "archive", "normals")) source(file.path("R", paste0(f, ".R")))

days <- function(y1, y2) seq(as.Date(paste0(y1, "-01-01")), as.Date(paste0(y2, "-12-31")), by = "day")
mk <- function(site, y1, y2, f) { d <- days(y1, y2)
  tibble::tibble(site_id = site, date = d, discharge_cfs = f(as.integer(format(d, "%Y"))), approval = "A") }
x <- rbind(mk("A", 1990, 2025, \(y) y - 1989), mk("B", 2020, 2025, \(y) 5), mk("C", 1996, 2025, \(y) 0))
p <- settings()$clim_periods
rec <- flow_record(x)
stopifnot(identical(rec$subjects, c("A", "B", "C")))

one <- function(n, site, date = "2026-07-04") n[n$site_id == site & n$date == as.Date(date), ]

# rolling-30 for 2026 is 1996–2025: A's values are 7 … 36.
r30 <- calc_normals(rec, 2026L, p[["rolling-30"]], first_year = 1990L)
stopifnot(identical(r30$years, 1996:2025), all(r30$normals$flavor == "empirical"),
          nrow(r30$normals) == 3 * 365,
          all(c("flavor", "date", "site_id", "n_valid", "ref_first_year", "ref_last_year", "mean",
                "q0000", "q0020", "q0500", "q0980", "q1000") %in% names(r30$normals)))
a <- one(r30$normals, "A")
stopifnot(a$n_valid == 30L, a$q0500 == 21.5, a$ref_first_year == 1996L, a$ref_last_year == 2025L,
          abs(a$q0100 - unname(quantile(7:36, 0.10))) < 1e-9)
# fixed-1991-2020 and full.
fx <- calc_normals(rec, 2026L, p[["fixed-1991-2020"]], first_year = 1990L)
fl <- calc_normals(rec, 2026L, p[["full"]], first_year = 1990L)
stopifnot(one(fx$normals, "A")$q0500 == median(2:31), identical(fx$years, 1991:2020),
          one(fl$normals, "A")$n_valid == 36L, identical(fl$years, 1990:2025),
          one(fl$normals, "A")$q0500 == median(1:36))
# A hard minimum of 10 years in every period: B never has a normal.
for (r in list(r30, fx, fl)) stopifnot(is.na(one(r$normals, "B")$q0500), one(r$normals, "B")$n_valid <= 6L)
# An always-dry gauge has normals, all zero.
stopifnot(one(r30$normals, "C")$n_valid == 30L, one(r30$normals, "C")$q0500 == 0)

# Feb 29 of a leap normals year draws on every reference year (Feb 28 where
# there was no leap day), so it has as many valid years as its neighbors.
x28 <- rbind(x, mk("A", 2026, 2027, \(y) y - 1989))
n28 <- calc_normals(flow_record(x28), 2028L, p[["rolling-30"]], first_year = 1990L)$normals
stopifnot(nrow(n28) == 3 * 366, one(n28, "A", "2028-02-29")$n_valid == 30L,
          one(n28, "A", "2028-02-29")$q0500 == one(n28, "A", "2028-02-28")$q0500)

# Percentiles of this year's daily means against the frozen record.
obs <- tibble::tibble(site_id = c("A", "A", "A", "C", "B", "Z"),
                      date = as.Date(c("2026-07-04", "2026-07-05", "2026-07-06", "2026-07-04", "2026-07-04", "2026-07-04")),
                      discharge_cfs = c(21.5, 1000, 0.5, 0, 5, 3))
pc <- calc_percentiles(rec, obs, r30$normals, r30$years)
at <- function(site, date) pc[pc$site_id == site & pc$date == as.Date(date), ]
stopifnot(identical(names(pc), c("flavor", "date", "site_id", "discharge_cfs", "flow_ptile", "flow_standardized")),
          nrow(pc) == nrow(obs),                         # every observation is kept
          at("A", "2026-07-04")$flow_ptile == 50, abs(at("A", "2026-07-04")$flow_standardized) < 1e-6,
          at("A", "2026-07-05")$flow_ptile == 100,       # above every year on record
          at("A", "2026-07-06")$flow_ptile == 0,         # below every year on record
          at("C", "2026-07-04")$flow_ptile == 50,        # zero on an always-dry gauge: the middle of the zero mass
          is.na(at("B", "2026-07-04")$flow_ptile),       # too short a record
          is.na(at("Z", "2026-07-04")$flow_ptile),       # a gauge the reference has never seen
          at("Z", "2026-07-04")$discharge_cfs == 3)
stopifnot(is.null(calc_percentiles(rec, obs[0, ], r30$normals, r30$years)))

# build_normals: from the archive, for every role missing this year's normals.
archive_write(x)
built <- build_normals(2026L)
stopifnot(identical(built, names(p)))
for (k in c("cy1996-2025", "cy1991-2020", "cypor-2025"))
  stopifnot(file.exists(file.path(wd, "normals", k, paste0("normals_", k, ".parquet"))),
            file.exists(file.path(wd, "normals", k, paste0("reference_", k, ".parquet"))),
            file.exists(file.path(wd, "normals", k, paste0("provenance_", k, ".json"))))
n <- read_pq(layout_key("normals_table", period = "cy1996-2025"))
stopifnot(isTRUE(all.equal(as.data.frame(n), as.data.frame(r30$normals))))
ref <- read_pq(layout_key("reference", period = "cy1996-2025"))
stopifnot(identical(names(ref), c("site_id", "date", "discharge_cfs")),
          min(ref$date) == as.Date("1996-01-01"), max(ref$date) == as.Date("2025-12-31"))
prov <- jsonlite::read_json(file.path(wd, layout_key("provenance", period = "cypor-2025")), simplifyVector = TRUE)
stopifnot(prov$role == "full", prov$period == "cypor-2025", prov$min_valid_years == 10,
          prov$flavor == "empirical", identical(as.integer(prov$reference_years), c(1990L, 2025L)))
# Frozen: a second run builds nothing, even after the archive changes.
archive_write(mk("A", 2025, 2025, \(y) 9999))
stopifnot(identical(build_normals(2026L), character()))
# Chunked building gives the same tables as one pass.
unlink(file.path(wd, "normals"), recursive = TRUE); archive_write(mk("A", 2025, 2025, \(y) 36))
build_normals(2026L, chunk = 1L)
stopifnot(isTRUE(all.equal(as.data.frame(read_pq(layout_key("normals_table", period = "cy1996-2025"))),
                           as.data.frame(r30$normals))))

# year_percentiles: the year's observations against each role's frozen record.
archive_write(tibble::tibble(site_id = c("A", "Z"), date = as.Date("2026-07-04"), discharge_cfs = c(21.5, 3), approval = "P"))
yp <- year_percentiles(2026L, "rolling-30", chunk = 1L)
stopifnot(nrow(yp) == 2, yp$flow_ptile[yp$site_id == "A"] == 50, is.na(yp$flow_ptile[yp$site_id == "Z"]))
cat("PASS normals\n")
