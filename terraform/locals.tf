locals {
  name_prefix = var.project_name

  default_tags = merge(
    {
      Project   = var.project_name
      ManagedBy = "terraform"
    },
    var.tags,
  )

  bucket_namespace_suffix = "${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}-an"

  ingest_bucket_name = "${local.name_prefix}-ingest-${local.bucket_namespace_suffix}"
  video_bucket_name  = "${local.name_prefix}-video-${local.bucket_namespace_suffix}"
  spa_bucket_name    = "${local.name_prefix}-spa-${local.bucket_namespace_suffix}"

  ingest_function_name   = "${local.name_prefix}-ingest"
  playback_function_name = "${local.name_prefix}-playback"

  player_template_vars = {
    output_prefix  = var.output_prefix
    cognito_domain = "${var.user_pool_domain_prefix}.auth.${data.aws_region.current.region}.amazoncognito.com"
    client_id      = aws_cognito_user_pool_client.spa.id
  }

  waf_managed_rule_groups = [
    "AWSManagedRulesAmazonIpReputationList",
    "AWSManagedRulesCommonRuleSet",
    "AWSManagedRulesKnownBadInputsRuleSet",
  ]
}
