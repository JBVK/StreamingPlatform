data "archive_file" "playback" {
  type        = "zip"
  source_dir  = "${path.module}/lambda/playback"
  output_path = "${path.module}/.build/playback.zip"
}

resource "aws_lambda_function" "playback" {
  function_name = local.playback_function_name
  role          = aws_iam_role.playback.arn

  filename         = data.archive_file.playback.output_path
  source_code_hash = data.archive_file.playback.output_base64sha256

  runtime = "nodejs22.x"
  handler = "handler.handler"
  timeout = 10

  environment {
    variables = {
      DISTRIBUTION_DOMAIN = aws_cloudfront_distribution.platform.domain_name
      KEY_PAIR_ID         = aws_cloudfront_public_key.signing.id
      SECRET_ARN          = aws_secretsmanager_secret.signing_private_key.arn
      OUTPUT_PREFIX       = var.output_prefix
      DELIVERY_BUCKET     = aws_s3_bucket.delivery.id
      COOKIE_TTL_SECONDS  = var.signed_cookie_ttl_seconds
    }
  }

  depends_on = [
    aws_iam_role_policy_attachment.playback_basic_execution,
    aws_cloudwatch_log_group.playback,
  ]
}

resource "aws_cloudwatch_log_group" "playback" {
  name              = "/aws/lambda/${local.playback_function_name}"
  retention_in_days = var.lambda_log_retention_days
}

resource "aws_iam_role" "playback" {
  name               = local.playback_function_name
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

resource "aws_iam_role_policy_attachment" "playback_basic_execution" {
  role       = aws_iam_role.playback.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

data "aws_iam_policy_document" "playback" {
  statement {
    sid       = "ReadSigningKey"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.signing_private_key.arn]
  }

  statement {
    sid       = "ListVideos"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.delivery.arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["${var.output_prefix}*"]
    }
  }
}

resource "aws_iam_role_policy" "playback" {
  name   = "read-signing-key"
  role   = aws_iam_role.playback.id
  policy = data.aws_iam_policy_document.playback.json
}
