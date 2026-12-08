# The Water Data API client, on two saved pages of collections/daily/items.
Sys.setenv(S3_BUCKET = "", WORK_DIR = tempdir())
source("R/config.R"); source("R/waterdata.R")
p1 <- jsonlite::read_json("tests/fixtures/daily_page1.json")
p2 <- jsonlite::read_json("tests/fixtures/daily_page2.json")

x <- wd_parse_daily(p1)
stopifnot(identical(names(x), c("site_id", "date", "discharge_cfs", "approval")),
          is.character(x$site_id), inherits(x$date, "Date"), is.double(x$discharge_cfs),
          nrow(x) == length(p1$features), all(grepl("^USGS-", x$site_id)),
          all(x$approval %in% c("A", "P")))
# A null value is NA, and so is a negative one.
nulls <- vapply(p1$features, \(f) is.null(f$properties$value), logical(1))
stopifnot(any(nulls), all(is.na(x$discharge_cfs[nulls])), !anyNA(x$discharge_cfs[!nulls]))
neg <- p1; i <- which(!nulls)[1]; neg$features[[i]]$properties$value <- "-5"
stopifnot(is.na(wd_parse_daily(neg)$discharge_cfs[i]))
ok <- p1; ok$features[[i]]$properties$approval_status <- "Approved"
stopifnot(identical(wd_parse_daily(ok)$approval[i], "A"))
# An empty page parses to zero rows of the same shape.
empty <- p1; empty$features <- list()
stopifnot(nrow(wd_parse_daily(empty)) == 0, identical(names(wd_parse_daily(empty)), names(x)))

# Paging: wd_daily follows `next` links until there is none.
pages <- list(p1, p2); calls <- 0L
wd_get <- function(url) { calls <<- calls + 1L; pages[[calls]] }
all_rows <- wd_daily(as.Date("2026-12-01"), as.Date("2026-12-07"), bbox = c(-116, 44, -104, 49))
stopifnot(calls == 2L, nrow(all_rows) == length(p1$features) + length(p2$features))

# A window that fails after its retries is reported, and the others are kept.
wd_get <- function(url) if (grepl("2026-11-0", url)) stop("HTTP 503") else { p <- p2; p$links <- list(); p }
r <- wd_daily_conus(as.Date("2026-11-01"), as.Date("2026-11-20"))
stopifnot(length(r$failed) >= 1, all(grepl("^2026-11-0", r$failed)), nrow(r$data) >= length(p2$features))

# Requests are paced to stay under the API's hourly limit.
stopifnot(WD_MIN_INTERVAL >= 3600 / 1000)
wd_pace(0); t0 <- Sys.time(); wd_pace(0.3); wd_pace(0.3)
stopifnot(as.numeric(difftime(Sys.time(), t0, units = "secs")) >= 0.55)

if (nzchar(Sys.getenv("LIVE"))) {
  source("R/waterdata.R")   # the real wd_get
  live <- wd_daily(Sys.Date() - 3, Sys.Date() - 1, site_ids = "USGS-06192500")
  stopifnot(nrow(live) >= 1, nrow(live) <= 3, all(live$site_id == "USGS-06192500"))
  h <- wd_site_history(c("USGS-06192500", "USGS-06191500"))
  stopifnot(length(unique(h$site_id)) == 2, min(h$date) < as.Date("1950-01-01"), !anyDuplicated(h[c("site_id", "date")]))
  cat("PASS waterdata (live)\n")
}
cat("PASS waterdata\n")
