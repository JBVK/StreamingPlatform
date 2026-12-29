output "ingest_bucket_name" {
  value = aws_s3_bucket.ingest.id
}

output "video_bucket_name" {
  value = aws_s3_bucket.video.id
}

output "signing_secret_arn" {
  value = aws_secretsmanager_secret.signing_private_key.arn
}

output "signing_key_pair_id" {
  value = aws_cloudfront_public_key.signing.id
}

output "user_pool_id" {
  value = aws_cognito_user_pool.users.id
}

output "player_url" {
  value = "https://${aws_cloudfront_distribution.platform.domain_name}/"
}
