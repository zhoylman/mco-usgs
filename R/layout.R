# The bucket layout (config/layout.yml) and the reference periods' years and
# keys. Normals are calendar-year ("cy"): the normals year is the current
# year, and every period ends the year before it.

FLAVOR <- "empirical"

.layout <- new.env(parent = emptyenv())
layout_config <- function() {
  if (is.null(.layout$cfg))
    .layout$cfg <- yaml::read_yaml(Sys.getenv("LAYOUT_CONFIG", "config/layout.yml"))
  .layout$cfg
}

#' A bucket key, by artifact: layout_key("raw", year = 2026).
layout_key <- function(id, ...) {
  template <- layout_config()$artifacts[[id]]
  if (is.null(template)) stop("layout: no artifact `", id, "`")
  vars <- list(...)
  need <- regmatches(template, gregexpr("(?<=\\{)[a-z_]+(?=\\})", template, perl = TRUE))[[1]]
  missing <- setdiff(need, names(vars))
  if (length(missing)) stop("layout: `", id, "` needs ", paste(missing, collapse = ", "))
  for (v in need) template <- gsub(paste0("{", v, "}"), as.character(vars[[v]]), template, fixed = TRUE)
  template
}

#' A role's reference years for normals year `year`.
#' @param first_year First year of the record (for "por").
role_years <- function(role_spec, year, first_year = NULL) {
  year <- as.integer(year)
  switch(role_spec$rule,
         rolling = normals::period_years("rolling", year, length = role_spec$length),
         fixed   = role_spec$first:role_spec$last,
         por     = normals::period_years("por", year, first_year = as.integer(first_year)),
         stop("Unknown period rule: ", role_spec$rule))
}

#' A role's period key for normals year `year`: cy1996-2025, cypor-2025.
period_key <- function(role_spec, year) {
  if (role_spec$rule == "por")
    return(normals::period_key(NA_integer_, as.integer(year) - 1L, "cy", por = TRUE))
  y <- role_years(role_spec, year)
  normals::period_key(min(y), max(y), "cy")
}
