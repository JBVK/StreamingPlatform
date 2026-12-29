data "archive_file" "ingest" {
  type        = "zip"
  source_dir  = "${path.module}/lambda/ingest"
  output_path = "${path.module}/.build/ingest.zip"
}

resource "aws_lambda_function" "ingest" {
  function_name = local.ingest_function_name
  role          = aws_iam_role.ingest.arn

  filename         = data.archive_file.ingest.output_path
  source_code_hash = data.archive_file.ingest.output_base64sha256

  runtime = "python3.13"
  handler = "handler.handler"
  timeout = var.lambda_timeout_seconds

  environment {
    variables = {
      VIDEO_BUCKET             = aws_s3_bucket.video.id
      OUTPUT_PREFIX            = var.output_prefix
      SEGMENT_DURATION_SECONDS = var.segment_duration_seconds
      MEDIACONVERT_ROLE_ARN    = aws_iam_role.mediaconvert.arn
      QUEUE_ARN                = var.mediaconvert_queue_arn == null ? "" : var.mediaconvert_queue_arn
    }
  }

  depends_on = [
    aws_iam_role_policy_attachment.ingest_basic_execution,
    aws_cloudwatch_log_group.ingest,
  ]
}

resource "aws_cloudwatch_log_group" "ingest" {
  name              = "/aws/lambda/${local.ingest_function_name}"
  retention_in_days = var.lambda_log_retention_days
}

resource "aws_s3_bucket_notification" "ingest" {
  bucket = aws_s3_bucket.ingest.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.ingest.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = var.upload_prefix
  }

  depends_on = [aws_lambda_permission.allow_ingest_bucket]
}

resource "aws_lambda_permission" "allow_ingest_bucket" {
  statement_id   = "AllowExecutionFromIngestBucket"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.ingest.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.ingest.arn
  source_account = data.aws_caller_identity.current.account_id
}

resource "aws_iam_role" "ingest" {
  name               = local.ingest_function_name
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

resource "aws_iam_role_policy_attachment" "ingest_basic_execution" {
  role       = aws_iam_role.ingest.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

data "aws_iam_policy_document" "ingest" {
  statement {
    sid    = "SubmitTranscodeJobs"
    effect = "Allow"

    actions   = ["mediaconvert:CreateJob"]
    resources = ["*"]
  }

  statement {
    sid       = "PassMediaConvertRole"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.mediaconvert.arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["mediaconvert.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "ingest" {
  name   = "submit-transcode-job"
  role   = aws_iam_role.ingest.id
  policy = data.aws_iam_policy_document.ingest.json
}

data "aws_iam_policy_document" "mediaconvert_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["mediaconvert.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "mediaconvert" {
  name               = "${local.name_prefix}-mediaconvert"
  assume_role_policy = data.aws_iam_policy_document.mediaconvert_assume_role.json
}

data "aws_iam_policy_document" "mediaconvert" {
  statement {
    sid       = "ReadSourceFiles"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.ingest.arn}/${var.upload_prefix}*"]
  }

  statement {
    sid       = "WriteRenditions"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.video.arn}/${var.output_prefix}*"]
  }
}

resource "aws_iam_role_policy" "mediaconvert" {
  name   = "transcode-access"
  role   = aws_iam_role.mediaconvert.id
  policy = data.aws_iam_policy_document.mediaconvert.json
}
