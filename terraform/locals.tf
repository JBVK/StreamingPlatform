locals {
  name_prefix = var.project_name

  # Account regional namespace: only this account can ever own these names.
  bucket_namespace_suffix = "${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}-an"

  ingest_bucket_name   = "${local.name_prefix}-ingest-${local.bucket_namespace_suffix}"
  delivery_bucket_name = "${local.name_prefix}-delivery-${local.bucket_namespace_suffix}"
  web_bucket_name      = "${local.name_prefix}-web-${local.bucket_namespace_suffix}"

  lambda_function_name   = "${local.name_prefix}-job-submit"
  playback_function_name = "${local.name_prefix}-playback"

  player_template_vars = {
    output_prefix  = var.output_prefix
    cognito_domain = "${var.user_pool_domain_prefix}.auth.${data.aws_region.current.region}.amazoncognito.com"
    client_id      = aws_cognito_user_pool_client.spa.id
    api_endpoint   = aws_apigatewayv2_api.playback.api_endpoint
  }
}
