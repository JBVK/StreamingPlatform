output "ingest_bucket_name" {
  description = "Upload source files to s3://<this>/<upload_prefix>."
  value       = aws_s3_bucket.ingest.id
}

output "ingest_bucket_arn" {
  value = aws_s3_bucket.ingest.arn
}

output "upload_prefix" {
  value = var.upload_prefix
}

output "delivery_bucket_name" {
  value = aws_s3_bucket.delivery.id
}

output "delivery_bucket_arn" {
  value = aws_s3_bucket.delivery.arn
}

output "delivery_bucket_regional_domain_name" {
  value = aws_s3_bucket.delivery.bucket_regional_domain_name
}

output "player_url" {
  description = "Open this, then enter a video id."
  value       = "https://${aws_cloudfront_distribution.platform.domain_name}/"
}

output "cloudfront_domain_name" {
  value = aws_cloudfront_distribution.platform.domain_name
}

output "output_prefix" {
  description = "Delivery bucket prefix holding one folder per video."
  value       = var.output_prefix
}

output "mediaconvert_role_arn" {
  value = aws_iam_role.mediaconvert.arn
}

output "job_submit_function_name" {
  value = aws_lambda_function.job_submit.function_name
}

output "signing_secret_arn" {
  description = "Put the PEM private key here before anyone tries to play a video."
  value       = aws_secretsmanager_secret.signing_private_key.arn
}

output "user_pool_id" {
  value = aws_cognito_user_pool.users.id
}

output "hosted_ui_domain" {
  value = "${aws_cognito_user_pool_domain.users.domain}.auth.${data.aws_region.current.region}.amazoncognito.com"
}

output "playback_api_endpoint" {
  value = aws_apigatewayv2_api.playback.api_endpoint
}
