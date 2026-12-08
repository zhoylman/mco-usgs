# The local mirror: bucket keys are paths under WORK_DIR, and with no bucket
# set nothing calls the AWS CLI.
wd <- file.path(tempdir(), "store"); unlink(wd, recursive = TRUE)
Sys.setenv(S3_BUCKET = "", WORK_DIR = wd)
source("R/config.R"); source("R/layout.R"); source("R/store.R")

write_pq(data.frame(a = 1:3), "x/y.parquet")
stopifnot(file.exists(file.path(wd, "x/y.parquet")),
          identical(read_pq("x/y.parquet")$a, 1:3))
stopifnot(is.null(store_fetch("missing.parquet")), is.null(read_pq("missing.parquet")))
stopifnot(identical(store_fetch("x/y.parquet"), file.path(wd, "x/y.parquet")))

# No bucket: put and sync are no-ops that start no process.
old <- Sys.getenv("PATH"); Sys.setenv(PATH = "")
stopifnot(identical(store_put("x/y.parquet"), "x/y.parquet"))
store_sync_up("x/")
Sys.setenv(PATH = old)

# With a bucket, a failing AWS CLI call is an error carrying its output.
Sys.setenv(S3_BUCKET = "no-such-bucket-for-tests", AWS_EC2_METADATA_DISABLED = "true",
           AWS_ACCESS_KEY_ID = "x", AWS_SECRET_ACCESS_KEY = "x", AWS_DEFAULT_REGION = "us-west-2")
e <- try(store_put("x/y.parquet"), silent = TRUE)
stopifnot(inherits(e, "try-error"), grepl("aws s3 cp", as.character(e)))
cat("PASS store\n")
