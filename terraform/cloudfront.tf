resource "aws_cloudfront_origin_access_control" "delivery" {
  name                              = "${local.name_prefix}-delivery"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_origin_access_control" "web" {
  name                              = "${local.name_prefix}-web"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

# The listing request carries its arguments in the query string, which
# CachingOptimized strips.
data "aws_cloudfront_cache_policy" "query_string" {
  name = "UseOriginCacheControlHeaders-QueryStrings"
}

# OAC signs with the origin's Host header, so the viewer's must not be forwarded.
data "aws_cloudfront_origin_request_policy" "all_viewer_except_host" {
  name = "Managed-AllViewerExceptHostHeader"
}

resource "aws_cloudfront_distribution" "platform" {
  enabled     = true
  comment     = local.name_prefix
  price_class = var.cloudfront_price_class

  origin {
    origin_id                = "web"
    domain_name              = aws_s3_bucket.web.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.web.id
  }

  origin {
    origin_id                = "delivery"
    domain_name              = aws_s3_bucket.delivery.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.delivery.id
  }

  # A bare "/" with query strings reaches the delivery bucket root, which is how
  # the player lists the available videos.
  default_cache_behavior {
    target_origin_id         = "delivery"
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["GET", "HEAD"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.query_string.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer_except_host.id
  }

  ordered_cache_behavior {
    path_pattern           = "/index.html"
    target_origin_id       = "web"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
  }

  # Phase 2 restricts this behaviour with signed cookies and a key group.
  ordered_cache_behavior {
    path_pattern           = "/${trimsuffix(var.output_prefix, "/")}/*"
    target_origin_id       = "delivery"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}
