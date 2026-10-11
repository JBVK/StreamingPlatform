resource "aws_cloudfront_public_key" "signing" {
  name = "${local.name_prefix}-signing"

  # A trailing newline is required, or every apply recreates the key.
  encoded_key = "${trimspace(var.signing_public_key)}\n"
}

resource "aws_cloudfront_key_group" "playback" {
  name  = "${local.name_prefix}-playback"
  items = [aws_cloudfront_public_key.signing.id]
}
