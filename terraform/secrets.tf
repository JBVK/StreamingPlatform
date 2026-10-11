resource "aws_secretsmanager_secret" "signing_private_key" {
  name                    = "${local.name_prefix}/cloudfront-signing-key"
  description             = "RSA private key used to sign CloudFront playback cookies"
  recovery_window_in_days = 0
}
