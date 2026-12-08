# Seasonal streamflow for one gauge against its normals: mco-snotel's
# plot_snotel() (itself plot_snodas() from mco-snodas) with discharge on a
# log axis over a calendar year. The frame, USDM classes, keys, logos and
# palette are the normals package's plot_*() helpers, so the plots match.

FLOW_FLOOR <- 0.01   # ft3/s; anything lower (zero included) is drawn here

# Quantile columns the plot draws.
PLOT_Q_COLS <- c("q0010", "q0020", "q0050", "q0100", "q0200", "q0300", "q0500",
                 "q0700", "q0800", "q0900", "q0950", "q0980", "q0990")

# The newest observed row, or a zero-row table.
latest_obs <- function(x) {
  x <- x[!is.na(x$discharge_cfs), ]
  x[which.max(x$date), ]
}

# Conditions sentence for the subtitle (normals::plot_conditions(), without
# its snow wording for a dry day on a usually dry stream).
flow_conditions <- function(value, median, ptile) {
  if (isTRUE(value == 0) && isTRUE(median == 0)) return("No flow (typical for this date)")
  normals::plot_conditions(value, median, ptile)
}

#' Title, subtitle, caption and legend title of a gauge's plot.
#' @inheritParams plot_streamflow
streamflow_labels <- function(x, station, ref_years, normals_label = "Empirical History") {
  the_record <- latest_obs(x)
  no_normals <- all(is.na(x$q0500))
  no_data    <- !nrow(the_record)
  conditions <-
    if (no_data) NULL
    else if (no_normals) "Too short a record for normals"
    else flow_conditions(the_record$discharge_cfs, the_record$q0500, the_record$flow_ptile)
  drawn <- c(x$discharge_cfs, unlist(x[intersect(PLOT_Q_COLS, names(x))], use.names = FALSE))
  floored <- any(drawn < FLOW_FLOOR, na.rm = TRUE)
  list(
    title    = paste0("Streamflow for ", station$name, " (", station$site_id, ")"),
    subtitle = if (no_data) "No data this year"
               else paste0(format(the_record$date, "%B %d, %Y"), " — ", conditions),
    caption  = paste0(c(normals_label, paste0("USGS ", sub("^USGS-", "", station$site_id)),
                        if (floored) paste0("flows below ", FLOW_FLOOR, " ft³/s drawn at ", FLOW_FLOOR)),
                      collapse = " · "),
    legend   = if (length(ref_years) == 2L && !anyNA(ref_years))
                 paste0("Historical Conditions ", ref_years[1], "–", ref_years[2])
               else "Historical Conditions"
  )
}

#' Seasonal streamflow for one gauge.
#'
#' @param x One gauge's rows for every date of the calendar year: date,
#'   discharge_cfs and flow_ptile (observed dates), and quantile columns
#'   q0010 … q0990, in ft3/s.
#' @param station One row of stations.parquet (site_id, name).
#' @param ref_years First and last reference years, for the legend title.
#' @param normals_label Caption naming the normals.
#' @return The plot, wrapped by normals::plot_legend_row().
plot_streamflow <- function(x, station, ref_years, normals_label = "Empirical History") {
  `%>%` <- magrittr::`%>%`
  x <- dplyr::arrange(x, date)
  labels <- streamflow_labels(x, station, ref_years, normals_label)

  # Zeros (and anything under the floor) sit on the floor of the log axis.
  floor_at <- function(v) ifelse(!is.na(v) & v < FLOW_FLOOR, FLOW_FLOOR, v)
  x <- dplyr::mutate(x, dplyr::across(dplyr::all_of(c("discharge_cfs", PLOT_Q_COLS)), floor_at))

  b <- normals::plot_bands(usdm = TRUE)
  ribbons <-
    purrr::imap_dfr(b$bands, \(cols, nm) x %>%
                      dplyr::transmute(date, ribbon = nm,
                                       ymin = .data[[cols[1]]], ymax = .data[[cols[2]]])) %>%
    dplyr::mutate(ribbon = factor(ribbon, levels = rev(names(b$bands)), ordered = TRUE))
  lines <- x %>%
    dplyr::select(date, `1st percentile` = q0010, `99th percentile` = q0990) %>%
    tidyr::pivot_longer(-date)
  obs <- x %>% dplyr::filter(!is.na(discharge_cfs))

  # With nothing to draw, a fixed decade keeps the frame and its gridlines.
  drawn <- c(obs$discharge_cfs, ribbons$ymin, ribbons$ymax)
  y_limits <- if (any(is.finite(drawn))) range(drawn, na.rm = TRUE) else c(1, 10)
  if (y_limits[1] == y_limits[2]) y_limits <- y_limits * c(0.5, 2)

  (ggplot() +
    labs(title = labels$title, subtitle = labels$subtitle, caption = labels$caption) +

    ## HISTORICAL CONDITIONS
    geom_ribbon(data = ribbons,
                mapping = aes(x = date, ymin = ymin, ymax = ymax, fill = ribbon),
                alpha = 0.7, colour = "white", linewidth = 0.15,
                key_glyph = "rect", na.rm = TRUE) +
    geom_line(data = lines, mapping = aes(x = date, y = value, color = name), na.rm = TRUE) +
    geom_line(data = x, mapping = aes(x = date, y = q0500, linetype = "Median"),
              colour = "gray50", na.rm = TRUE) +
    scale_fill_manual(name = labels$legend,
                      values = rev(b$colors),
                      limits = rev(b$legend),
                      breaks = c("D4", "D3", "D2", "D1", "D0", "W4", "W3", "W2", "W1", "W0"),
                      na.value = "#FFFFFF80",
                      guide = guide_legend(order = 1, nrow = 2, byrow = TRUE,
                                           title.position = "top",
                                           override.aes = list(alpha = 0.7))) +
    scale_color_manual(name = NULL,
                       values = c(`99th percentile` = dplyr::last(b$colors),
                                  `1st percentile` = dplyr::first(b$colors)),
                       breaks = c("99th percentile", "1st percentile"),
                       guide = "none") +
    scale_y_log10(limits = y_limits,
                  expand = expansion(c(0.03, 0.05), 0),
                  labels = scales::label_number(big.mark = ",", drop0trailing = TRUE),
                  name = "Streamflow (ft³/s)") +
    scale_x_date(limits = range(x$date),
                 breaks = normals::plot_month_breaks, labels = normals::plot_month_labels,
                 expand = expansion(0, 0),
                 name = NULL) +

    ## CURRENT CONDITIONS
    # A single day (early January) has no line to draw: it is a point.
    {if (nrow(obs) == 1L) list(
      geom_point(data = obs, mapping = aes(x = date, y = discharge_cfs), color = "white", size = 3.2),
      geom_point(data = obs, mapping = aes(x = date, y = discharge_cfs), color = "black", size = 2),
      geom_line(data = obs[0, ], mapping = aes(x = date, y = discharge_cfs, linetype = "Observed"))
    ) else list(
      geom_line(data = obs, mapping = aes(x = date, y = discharge_cfs),
                color = "white", linewidth = 1.8, lineend = "round"),
      geom_line(data = obs, mapping = aes(x = date, y = discharge_cfs, linetype = "Observed"),
                color = "black", linewidth = 1, lineend = "round")
    )} +
    normals::plot_current_legend(obs_lwd = 1) +

    theme_bw(base_family = "Helvetica") +
    theme(legend.margin = margin(),
          panel.grid.minor = element_blank(),
          legend.position = "bottom",
          plot.title.position = "plot",
          plot.title = element_text(face = "bold", size = normals::PLOT_TITLE_SIZE, hjust = 0.0),
          plot.subtitle = element_text(face = "bold", hjust = 0.0),
          plot.caption = element_text(hjust = 0, color = "gray40"),
          plot.caption.position = "plot",
          axis.title = element_text(face = "bold")) +
    normals::plot_legend_theme()) %>%
    ggplot2::ggplotGrob() %>%
    normals::plot_fix_frame(xlab_height = grid::unit(5, "pt")) %>%
    normals::plot_legend_row()
}
