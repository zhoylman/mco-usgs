# The gauge plot: draws for every kind of gauge, at 1500 x 1000 px.
suppressPackageStartupMessages({ library(ggplot2); library(dplyr) })
source("R/plot_streamflow.R")
normals::register_plot_fonts()
out <- file.path("tests", "out"); dir.create(out, showWarnings = FALSE)

dates <- seq(as.Date("2026-01-01"), as.Date("2026-12-31"), by = "day")
doy <- as.integer(format(dates, "%j"))
season <- 200 * exp(-((doy - 150) / 40)^2) + 20             # a snowmelt hydrograph
probs <- c(q0010 = .35, q0020 = .4, q0050 = .5, q0100 = .6, q0200 = .7, q0300 = .8, q0500 = 1,
           q0700 = 1.3, q0800 = 1.5, q0900 = 1.9, q0950 = 2.3, q0980 = 2.9, q0990 = 3.4)
normal <- tibble::tibble(date = dates, !!!lapply(probs, \(m) season * m))
obs_through <- as.Date("2026-12-07")
flow <- ifelse(dates <= obs_through, season * (0.8 + 0.5 * sin(doy / 9)), NA)
st <- tibble::tibble(site_id = "USGS-06192500", name = "Yellowstone River near Livingston MT")

cases <- list(
  normal     = dplyr::mutate(normal, discharge_cfs = flow, flow_ptile = ifelse(is.na(flow), NA, 42)),
  no_normals = dplyr::mutate(normal, dplyr::across(dplyr::starts_with("q"), ~ NA_real_), discharge_cfs = flow, flow_ptile = NA_real_),
  all_zero   = dplyr::mutate(normal, dplyr::across(dplyr::starts_with("q"), ~ 0), discharge_cfs = ifelse(dates <= obs_through, 0, NA),
                             flow_ptile = ifelse(dates <= obs_through, 50, NA)),
  no_data    = dplyr::mutate(normal, discharge_cfs = NA_real_, flow_ptile = NA_real_),
  ephemeral  = dplyr::mutate(normal, dplyr::across(c(q0010, q0020, q0050, q0100), ~ 0),
                             discharge_cfs = ifelse(doy %% 50 < 10, 0, flow), flow_ptile = ifelse(is.na(flow), NA, 30))
)

labs_of <- lapply(cases, streamflow_labels, station = st, ref_years = c(1996L, 2025L))
stopifnot(labs_of$normal$title == "Streamflow for Yellowstone River near Livingston MT (USGS-06192500)",
          grepl("^December 07, 2026 — .*% of Median \\(~42nd Percentile\\)$", labs_of$normal$subtitle),
          labs_of$normal$caption == "Empirical History · USGS 06192500",
          labs_of$normal$legend == "Historical Conditions 1996–2025",
          grepl("Too short a record for normals$", labs_of$no_normals$subtitle),
          labs_of$no_data$subtitle == "No data this year",
          grepl("No flow \\(typical for this date\\)$", labs_of$all_zero$subtitle),
          !grepl("snow", labs_of$all_zero$subtitle, ignore.case = TRUE),
          # Zeros cannot be drawn on a log axis: the caption says where they are.
          grepl("flows below 0.01 ft³/s drawn at 0.01", labs_of$all_zero$caption, fixed = TRUE),
          grepl("drawn at 0.01", labs_of$ephemeral$caption, fixed = TRUE),
          !grepl("drawn at", labs_of$normal$caption, fixed = TRUE))

for (nm in names(cases)) {
  file <- file.path(out, paste0(nm, ".png"))
  unlink(file)
  p <- plot_streamflow(cases[[nm]], st, ref_years = c(1996L, 2025L))
  normals::plot_save_png(p, file)
  d <- dim(png::readPNG(file))
  stopifnot(file.exists(file), d[1] == 1000, d[2] == 1500)
}
# One day of data (the first days of January) is drawn as a point, without
# geom_line's "only one observation" warning.
one_day <- dplyr::mutate(normal, discharge_cfs = ifelse(dates == dates[1], 25, NA), flow_ptile = ifelse(dates == dates[1], 60, NA))
strict <- function(expr) withCallingHandlers(expr,
  message = function(m) stop("unexpected message: ", conditionMessage(m)),
  warning = function(w) stop("unexpected warning: ", conditionMessage(w)))
strict(normals::plot_save_png(plot_streamflow(one_day, st, ref_years = c(1996L, 2025L)), file.path(out, "one_day.png")))
cat("PASS plot\n")
