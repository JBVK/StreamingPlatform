resource "aws_s3_bucket_notification" "ingest" {
  bucket = aws_s3_bucket.ingest.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.job_submit.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = var.upload_prefix
  }

  depends_on = [aws_lambda_permission.allow_ingest_bucket]
}

resource "aws_lambda_permission" "allow_ingest_bucket" {
  statement_id   = "AllowExecutionFromIngestBucket"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.job_submit.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.ingest.arn
  source_account = data.aws_caller_identity.current.account_id
}
