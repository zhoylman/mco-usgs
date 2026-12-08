# USGS Water Data API, daily values (OGC API "daily" collection):
#   https://api.waterdata.usgs.gov/ogcapi/v0/collections/daily/items
#
# Measured 2026-12-08 with an API key (X-Api-Key; 1,000 requests an hour):
#   - limit = 50000 rows a page is accepted; a further page is the `next` link
#     (a cursor URL) in the response, absent on the last page.
#   - One CONUS bounding box works: a week of every gauge's daily mean
#     discharge is about 58,000 rows (8,300 gauges), two pages, ~3 s a page.
#     A 45-day refresh is therefore ~14 requests.
#   - monitoring_location_id takes a comma-separated list. One gauge's whole
#     record (USGS-06192500, 1897 on, 37,260 rows) is one page in ~2 s, so
#     the one-time pull of ~8,500 gauges is a few thousand requests: hours,
#     well inside the 12 hours the design allows before falling back to the
#     legacy NWIS service. The legacy service is not used anywhere.
#   - value is a string or null; approval_status is "Approved" or "Provisional".
# Mean daily discharge is parameter 00060, statistic 00003, in ft3/s.

WD_URL   <- "https://api.waterdata.usgs.gov/ogcapi/v0/collections/daily/items"
WD_LIMIT <- 50000L
WD_CONUS <- c(-125, 24, -66, 50)   # west, south, east, north
WD_WINDOW_DAYS <- 7L               # one refresh request's span
WD_MIN_INTERVAL <- 3.7             # seconds between requests: under 1,000 an hour

# Wait until `min_interval` seconds have passed since the last request. The
# one-time pull is a few thousand requests, more than an hour's allowance, so
# every request is paced rather than run into the limit and retried.
.wd <- new.env(parent = emptyenv())
wd_pace <- function(min_interval = WD_MIN_INTERVAL) {
  if (!is.null(.wd$last)) {
    wait <- min_interval - as.numeric(difftime(Sys.time(), .wd$last, units = "secs"))
    if (wait > 0) Sys.sleep(wait)
  }
  .wd$last <- Sys.time()
  invisible()
}

#' GET one page as a parsed list, paced by wd_pace(). Retries 429, 5xx and
#' failed connections up to 8 times (waits doubling from 2 s to 5 min; a
#' 429's Retry-After is honored), then stops with the status.
wd_get <- function(url) {
  key <- settings()$api_key
  wd_pace()
  req <- httr2::request(url) |>
    httr2::req_timeout(300) |>
    httr2::req_retry(max_tries = 8, retry_on_failure = TRUE,
                     backoff = function(i) min(2^i, 300),
                     is_transient = function(resp) httr2::resp_status(resp) %in% c(429L, 500L, 502L, 503L, 504L)) |>
    httr2::req_error(body = function(resp) paste("Water Data API, HTTP", httr2::resp_status(resp)))
  if (nzchar(key)) req <- httr2::req_headers(req, `X-Api-Key` = key, .redact = "X-Api-Key")
  httr2::resp_body_json(httr2::req_perform(req), simplifyVector = FALSE)
}

#' One page of daily values as a table.
#' @return site_id, date, discharge_cfs (NA for null or negative), approval ("A"/"P").
wd_parse_daily <- function(page) {
  props <- lapply(page$features, `[[`, "properties")
  chr <- function(name) vapply(props, function(p) { v <- p[[name]]; if (is.null(v)) NA_character_ else as.character(v) }, "")
  value <- suppressWarnings(as.numeric(chr("value")))
  value[!is.na(value) & value < 0] <- NA_real_
  tibble::tibble(
    site_id       = chr("monitoring_location_id"),
    date          = as.Date(substr(chr("time"), 1, 10)),
    discharge_cfs = value,
    approval      = c("P", "A")[(chr("approval_status") %in% "Approved") + 1L]
  )
}

#' Daily mean discharge, every page.
#' @param start,end Dates, or both NULL for the whole record.
#' @param site_ids  Gauges ("USGS-06192500"), or NULL.
#' @param bbox      c(west, south, east, north), or NULL.
wd_daily <- function(start = NULL, end = NULL, site_ids = NULL, bbox = NULL) {
  query <- c(
    f = "json", parameter_code = "00060", statistic_id = "00003",
    if (!is.null(start)) c(time = paste0(format(start), "/", format(end))),
    if (!is.null(site_ids)) c(monitoring_location_id = paste(site_ids, collapse = ",")),
    if (!is.null(bbox)) c(bbox = paste(bbox, collapse = ",")),
    limit = WD_LIMIT, skipGeometry = "true",
    properties = "monitoring_location_id,time,value,approval_status"
  )
  url <- paste0(WD_URL, "?", paste0(names(query), "=", query, collapse = "&"))
  out <- list()
  while (!is.null(url)) {
    page <- wd_get(url)
    out[[length(out) + 1L]] <- wd_parse_daily(page)
    nxt <- Filter(function(l) identical(l$rel, "next"), page$links)
    url <- if (length(nxt)) nxt[[1]]$href else NULL
  }
  x <- dplyr::bind_rows(out)
  x[!duplicated(x[c("site_id", "date")]) & !is.na(x$site_id) & !is.na(x$date), ]
}

#' Every CONUS gauge's daily means for a span of dates, a week a request.
#' @return list(data, failed): `failed` names the windows ("start/end") that
#'   still failed after their retries; their rows are simply absent.
wd_daily_conus <- function(start, end) {
  starts <- seq(start, end, by = WD_WINDOW_DAYS)
  data <- list(); failed <- character()
  for (i in seq_along(starts)) {
    s <- starts[i]; e <- min(s + WD_WINDOW_DAYS - 1L, end)
    r <- tryCatch(wd_daily(s, e, bbox = WD_CONUS), error = function(err) {
      message("  window ", format(s), "/", format(e), " failed: ", conditionMessage(err))
      NULL
    })
    if (is.null(r)) failed <- c(failed, paste0(format(s), "/", format(e))) else data[[length(data) + 1L]] <- r
  }
  list(data = dplyr::bind_rows(c(list(wd_parse_daily(list(features = list()))), data)), failed = failed)
}

#' The whole daily record of a few gauges (one request plus its pages).
wd_site_history <- function(site_ids) wd_daily(site_ids = site_ids)
