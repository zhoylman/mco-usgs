# The image carries the pinned normals package, the R packages the pipeline
# loads, the AWS CLI and the plot fonts.
stopifnot(identical(utils::packageDescription("normals")$RemoteSha,
                    "5633296a7aedd101d15059f29ab20ef7fdd0c144"))
for (p in c("arrow", "sf", "httr2", "dplyr", "tidyr", "purrr", "jsonlite", "yaml",
            "ggplot2", "ragg", "png", "lubridate", "glue", "dataRetrieval"))
  stopifnot(requireNamespace(p, quietly = TRUE))
stopifnot(nzchar(Sys.which("aws")))
normals::register_plot_fonts()
cat("PASS image\n")
