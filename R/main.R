#!/usr/bin/env Rscript
# Usage: Rscript R/main.R [init|update]      (see run_pipeline(), R/pipeline.R)
# RUN_DATE=YYYY-MM-DD runs as if on that day.
source("R/pipeline.R")
args <- commandArgs(trailingOnly = TRUE)
mode <- if (length(args)) args[1] else "update"
if (!mode %in% c("init", "update")) stop("Usage: Rscript R/main.R [init|update]")
today <- Sys.getenv("RUN_DATE", "")
run_pipeline(mode, today = if (nzchar(today)) as.Date(today) else Sys.Date())
