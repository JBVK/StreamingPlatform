data "archive_file" "job_submit" {
  type        = "zip"
  source_dir  = "${path.module}/lambda/job_submit"
  output_path = "${path.module}/.build/job_submit.zip"
}

resource "aws_lambda_function" "job_submit" {
  function_name = local.lambda_function_name
  role          = aws_iam_role.lambda.arn

  filename         = data.archive_file.job_submit.output_path
  source_code_hash = data.archive_file.job_submit.output_base64sha256

  runtime = "python3.13"
  handler = "handler.handler"
  timeout = var.lambda_timeout_seconds

  environment {
    variables = {
      DELIVERY_BUCKET          = aws_s3_bucket.delivery.id
      OUTPUT_PREFIX            = var.output_prefix
      SEGMENT_DURATION_SECONDS = var.segment_duration_seconds
      MEDIACONVERT_ROLE_ARN    = aws_iam_role.mediaconvert.arn
      QUEUE_ARN                = var.mediaconvert_queue_arn == null ? "" : var.mediaconvert_queue_arn
    }
  }

  depends_on = [
    aws_iam_role_policy_attachment.lambda_basic_execution,
    aws_cloudwatch_log_group.job_submit,
  ]
}

resource "aws_cloudwatch_log_group" "job_submit" {
  name              = "/aws/lambda/${local.lambda_function_name}"
  retention_in_days = var.lambda_log_retention_days
}
