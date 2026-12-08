# Storage. A bucket key is also a path under WORK_DIR: stages read and write
# the local file, and the object is fetched or uploaded only when S3_BUCKET is
# set. With no bucket the pipeline runs entirely on local files (tests, smoke
# runs). A Fargate task starts with an empty WORK_DIR, so what it reads is
# always the bucket's copy; locally, a file already in WORK_DIR is used as is.

s3_uri <- function(key) paste0("s3://", settings()$bucket, "/", key)

# Run the AWS CLI; any failure stops with the command and its output.
aws_cli <- function(args, ok_status = 0L) {
  out <- suppressWarnings(system2("aws", args, stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status"); if (is.null(status)) status <- 0L
  if (!status %in% ok_status)
    stop("aws ", paste(args, collapse = " "), " failed (", status, "): ",
         paste(utils::tail(out, 5), collapse = " | "), call. = FALSE)
  structure(out, status = status)
}

#' Local path of a key, with its folder created.
store_path <- function(key) {
  path <- file.path(settings()$work_dir, key)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  path
}

#' Local path of an object, downloaded if it is not there yet; NULL when it
#' does not exist.
store_fetch <- function(key) {
  path <- store_path(key)
  if (file.exists(path)) return(path)
  if (!nzchar(settings()$bucket)) return(NULL)
  # `aws s3 ls` exits 1 with no output for a missing key.
  ls <- aws_cli(c("s3", "ls", s3_uri(key)), ok_status = c(0L, 1L))
  if (attr(ls, "status") == 1L) {
    if (length(ls) && any(nzchar(ls))) stop("aws s3 ls ", s3_uri(key), ": ", paste(ls, collapse = " | "))
    return(NULL)
  }
  aws_cli(c("s3", "cp", s3_uri(key), path, "--only-show-errors"))
  path
}

#' Upload a key's local file.
store_put <- function(key, content_type = NULL, cache_control = NULL) {
  if (!nzchar(settings()$bucket)) return(key)
  aws_cli(c("s3", "cp", store_path(key), s3_uri(key), "--only-show-errors",
            if (!is.null(content_type)) c("--content-type", content_type),
            if (!is.null(cache_control)) c("--cache-control", shQuote(cache_control))))
  key
}

#' Sync a local folder up to the same prefix, or the prefix down to it.
store_sync_up <- function(prefix, delete = FALSE, exclude = NULL) {
  if (!nzchar(settings()$bucket)) return(invisible(prefix))
  aws_cli(c("s3", "sync", store_path(file.path(prefix, ".")), s3_uri(prefix), "--only-show-errors",
            if (delete) "--delete", if (!is.null(exclude)) c("--exclude", shQuote(exclude))))
  invisible(prefix)
}
store_sync_down <- function(prefix) {
  if (!nzchar(settings()$bucket)) return(invisible(prefix))
  aws_cli(c("s3", "sync", s3_uri(prefix), store_path(file.path(prefix, ".")), "--only-show-errors"))
  invisible(prefix)
}

#' Remove a prefix, locally and in the bucket.
store_rm_prefix <- function(prefix) {
  unlink(file.path(settings()$work_dir, prefix), recursive = TRUE)
  if (nzchar(settings()$bucket))
    aws_cli(c("s3", "rm", s3_uri(prefix), "--recursive", "--only-show-errors"))
  invisible(prefix)
}

#' Parquet at a key: write (and upload), or read (NULL when absent).
write_pq <- function(x, key, upload = TRUE) {
  arrow::write_parquet(x, store_path(key), compression = "zstd")
  if (upload) store_put(key)
  invisible(key)
}
read_pq <- function(key, ...) {
  path <- store_fetch(key)
  if (is.null(path)) return(NULL)
  arrow::read_parquet(path, ...)
}
