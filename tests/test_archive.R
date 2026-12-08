# The archive: one Parquet file per calendar year, a resumable one-time pull of
# every gauge's record, and a nightly bulk refresh of the trailing window.
wd <- file.path(tempdir(), "archive"); unlink(wd, recursive = TRUE)
Sys.setenv(S3_BUCKET = "", WORK_DIR = wd, REFRESH_DAYS = "45")
source("R/config.R"); source("R/layout.R"); source("R/store.R")
source("R/waterdata.R"); source("R/archive.R")

rows <- function(site, dates, v, approval = "P")
  tibble::tibble(site_id = site, date = as.Date(dates), discharge_cfs = as.numeric(v), approval = approval)

# --- archive_merge: new rows replace old ones with the same gauge and date.
old <- rbind(rows("USGS-1", c("2026-01-01", "2026-01-02"), c(10, 11)), rows("USGS-2", "2026-01-01", 5))
new <- rbind(rows("USGS-1", c("2026-01-02", "2026-01-03"), c(99, 12), "A"))
m <- archive_merge(old, new)
stopifnot(nrow(m) == 4, !anyDuplicated(m[c("site_id", "date")]),
          m$discharge_cfs[m$site_id == "USGS-1" & m$date == as.Date("2026-01-02")] == 99,
          m$approval[m$site_id == "USGS-1" & m$date == as.Date("2026-01-02")] == "A",
          m$discharge_cfs[m$site_id == "USGS-2"] == 5,
          !is.unsorted(m$site_id), identical(archive_merge(NULL, new), dplyr::arrange(new, site_id, date)))

# --- archive_write / archive_read: split by year, merged into what is there.
archive_write(rbind(rows("USGS-1", c("2025-12-31", "2026-01-01"), c(1, 2))))
archive_write(rows("USGS-1", "2026-01-01", 3))
stopifnot(file.exists(file.path(wd, "raw/streamflow_cy2025.parquet")),
          file.exists(file.path(wd, "raw/streamflow_cy2026.parquet")))
a <- archive_read(2024:2026)
stopifnot(nrow(a) == 2, a$discharge_cfs[a$date == as.Date("2026-01-01")] == 3)
stopifnot(is.null(archive_read(1900L)))

# --- archive_init: resumable. 450 gauges; the fetch dies after 200.
unlink(wd, recursive = TRUE)
ids <- sprintf("USGS-%04d", 1:450); fetched <- character(); die_after <- 200L
wd_site_history <- function(site_ids) {
  if (length(fetched) >= die_after) stop("task killed")
  fetched <<- c(fetched, site_ids)
  # Gauge 7 has no record at all; the others have two days in two years.
  s <- setdiff(site_ids, "USGS-0007")
  rbind(rows(s, "2024-06-01", 1), rows(s, "2025-06-01", 2))
}
stopifnot(inherits(try(archive_init(ids), silent = TRUE), "try-error"))
stopifnot(length(fetched) == 200)
stopifnot(!archive_init_complete())      # a stopped pull is not a finished one
die_after <- Inf; first <- fetched; fetched <- character()
n <- archive_init(ids)
stopifnot(length(fetched) == 250, !any(fetched %in% first), n == 450)
a <- archive_read(2024:2025)
stopifnot(length(unique(a$site_id)) == 449, nrow(a) == 898, !anyDuplicated(a[c("site_id", "date")]))
# A gauge with no record is still done: it is not refetched every night.
stopifnot("USGS-0007" %in% archive_done())
fetched <- character(); archive_init(ids); stopifnot(length(fetched) == 0)
stopifnot(archive_init_complete())

# --- archive_refresh: a window across New Year rewrites both year files
# (2025-12-10 … 2026-01-23 for a run on 2026-01-24 with 45 days).
unlink(wd, recursive = TRUE)
archive_done_add(c("USGS-1", "USGS-2"))
archive_write(rbind(rows("USGS-1", c("2025-12-20", "2026-01-10"), c(1, 1)),
                    rows("USGS-2", c("2025-12-20", "2026-01-10"), c(7, 7))))
seen <- NULL
wd_daily_conus <- function(start, end) {
  seen <<- c(start, end)
  list(data = rbind(rows("USGS-1", c("2025-12-20", "2026-01-10", "2026-01-23"), c(2, 2, 2)),
                    rows("USGS-9", "2026-01-23", 50)),      # not an active gauge: dropped
       failed = "2026-01-10/2026-01-16")
}
wd_site_history <- function(site_ids) rows(site_ids, c("1999-05-05", "2026-01-23"), c(4, 4))
r <- archive_refresh(c("USGS-1", "USGS-2", "USGS-3"), date = as.Date("2026-01-24"))
stopifnot(identical(seen, as.Date(c("2025-12-10", "2026-01-23"))),
          all(c(2025L, 2026L) %in% r$years), identical(r$failed, "2026-01-10/2026-01-16"),
          identical(r$new_sites, "USGS-3"))
a <- archive_read(c(1999L, 2025L, 2026L))
# Revised values replaced; a gauge missing from the response keeps its rows
# (its window failed); the new gauge has its whole record; USGS-9 is absent.
stopifnot(all(a$discharge_cfs[a$site_id == "USGS-1"] == 2), sum(a$site_id == "USGS-1") == 3,
          all(a$discharge_cfs[a$site_id == "USGS-2"] == 7), sum(a$site_id == "USGS-2") == 2,
          sum(a$site_id == "USGS-3") == 2, !"USGS-9" %in% a$site_id,
          "USGS-3" %in% archive_done())
# A known gauge that is off tonight's active list still has its window refreshed
# (so it has no gap when it comes back).
wd_daily_conus <- function(start, end) list(data = rows("USGS-2", "2026-01-22", 8), failed = character())
archive_refresh(c("USGS-1", "USGS-3"), date = as.Date("2026-01-24"))
a2 <- archive_read(2026L)
stopifnot(a2$discharge_cfs[a2$site_id == "USGS-2" & a2$date == as.Date("2026-01-22")] == 8)

# A new gauge whose history cannot be fetched does not stop the run: it is
# reported, left out of the done list, and tried again the next night.
wd_site_history <- function(site_ids) stop("HTTP 503")
r3 <- archive_refresh(c("USGS-1", "USGS-4"), date = as.Date("2026-01-24"))
stopifnot(identical(r3$new_failed, "USGS-4"), !"USGS-4" %in% archive_done())
wd_site_history <- function(site_ids) rows(site_ids, "2026-01-23", 4)
r4 <- archive_refresh(c("USGS-1", "USGS-4"), date = as.Date("2026-01-24"))
stopifnot(length(r4$new_failed) == 0, "USGS-4" %in% archive_done())

# archive_latest_date: the newest day with a value, NA when there is none.
stopifnot(identical(archive_latest_date(2025:2026), as.Date("2026-01-23")),
          is.na(archive_latest_date(1950L)))
archive_write(rows("USGS-1", "2030-01-01", NA))
stopifnot(is.na(archive_latest_date(2030L)))

# init is complete only once archive_init has run to its end.
stopifnot(!archive_init_complete())

# A response with no rows at all leaves the archive as it was.
before <- archive_read(2025:2026)
wd_daily_conus <- function(start, end) list(data = rows(character(), character(), numeric()), failed = "all")
r2 <- archive_refresh(c("USGS-1", "USGS-2", "USGS-3"), date = as.Date("2026-01-24"))
stopifnot(identical(archive_read(2025:2026), before), r2$n_rows == 0)
cat("PASS archive\n")
