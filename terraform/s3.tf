# ============================================================================
# s3.tf — The public bucket
#
# Holds everything: the archive, the normals, the daily percentiles, the map
# GeoJSONs, the plots and the pipeline's state (cache/). Laid out like
# data2.climate.umt.edu/snotel/ (see CONSUMERS.md). Public read with open
# CORS, so web apps fetch from it directly, as they do from mco-ghcnd.
# ============================================================================

resource "aws_s3_bucket" "output" {
  bucket = var.s3_bucket_name
  tags   = local.common_tags
}

resource "aws_s3_bucket_public_access_block" "output" {
  bucket = aws_s3_bucket.output.id

  block_public_acls       = false
  block_public_policy     = false
  ignore_public_acls      = false
  restrict_public_buckets = false
}

resource "aws_s3_bucket_policy" "public_read" {
  bucket     = aws_s3_bucket.output.id
  depends_on = [aws_s3_bucket_public_access_block.output]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "PublicRead"
      Effect    = "Allow"
      Principal = "*"
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.output.arn}/*"
    }]
  })
}

resource "aws_s3_bucket_cors_configuration" "output" {
  bucket = aws_s3_bucket.output.id

  cors_rule {
    allowed_methods = ["GET", "HEAD"]
    allowed_origins = ["*"]
    allowed_headers = ["*"]
    expose_headers  = ["Content-Range", "Content-Length", "Accept-Ranges", "ETag"]
    max_age_seconds = 3600
  }
}
