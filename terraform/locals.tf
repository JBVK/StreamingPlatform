locals {
  name_prefix = "${var.project_name}-${var.environment}"

  bucket_suffix = var.bucket_name_suffix == "" ? "" : "-${var.bucket_name_suffix}"

  ingest_bucket_name   = "${local.name_prefix}-ingest${local.bucket_suffix}"
  delivery_bucket_name = "${local.name_prefix}-delivery${local.bucket_suffix}"

  lambda_function_name = "${local.name_prefix}-job-submit"
}
