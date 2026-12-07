locals {
  origin_id = var.name
}

# The repoint Lambda rewrites only the VPC origin's domain name and VPC origin
# id, and round-trips every other origin, behavior and error response.
# Terraform owns all of it and reads those two values from the running instance
# and SSM, so a plan matches the live distribution.
resource "aws_cloudfront_distribution" "this" {
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100"
  comment         = "${var.name} (${var.hosts.main})"

  aliases = [var.hosts.main, var.hosts.sandbox]

  origin {
    origin_id = local.origin_id
    # Not used to route traffic: the vpc_origin_id does that over the private
    # connection. It is the running instance's private DNS name, the value the
    # repoint Lambda writes, so a plan shows no change to the origin.
    domain_name = local.instance_private_dns

    vpc_origin_config {
      vpc_origin_id            = module.repoint.vpc_origin_ids["app"]
      origin_read_timeout      = 60
      origin_keepalive_timeout = 60
    }
  }

  origin {
    origin_id                = module.error_pages.origin.id
    domain_name              = module.error_pages.origin.domain_name
    origin_access_control_id = module.error_pages.origin.origin_access_control_id
  }

  # Status page origins, reached through OAC. A Lambda Function URL is a custom
  # origin, so it needs its own protocol config.
  dynamic "origin" {
    for_each = var.status_origins
    content {
      origin_id                = origin.value.origin_id
      domain_name              = origin.value.domain_name
      origin_access_control_id = origin.value.origin_access_control_id

      dynamic "custom_origin_config" {
        for_each = origin.value.custom_origin ? [1] : []
        content {
          http_port                = 80
          https_port               = 443
          origin_protocol_policy   = "https-only"
          origin_ssl_protocols     = ["TLSv1.2"]
          origin_keepalive_timeout = 5
          origin_read_timeout      = 30
        }
      }
    }
  }

  default_cache_behavior {
    target_origin_id       = local.origin_id
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    # CachingDisabled and AllViewer. CryptPad tells its main and sandbox
    # origins apart by the Host header, so the viewer's Host must reach it
    # untouched, and the WebSocket handshake needs every viewer header.
    cache_policy_id          = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    origin_request_policy_id = "216adef6-5c7f-47e4-b989-5492eafa07d3"

    response_headers_policy_id = aws_cloudfront_response_headers_policy.this.id

    dynamic "function_association" {
      for_each = aws_cloudfront_function.home_redirect[*].arn
      content {
        event_type   = "viewer-request"
        function_arn = function_association.value
      }
    }
  }

  ordered_cache_behavior {
    path_pattern           = module.error_pages.path_pattern
    target_origin_id       = module.error_pages.origin.id
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    cache_policy_id            = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # CachingDisabled
    response_headers_policy_id = aws_cloudfront_response_headers_policy.this.id
  }

  # Exact path patterns, not "/_status*": first match wins, and a wildcard
  # would match /_status/public/, which the Lambda folds into /_status/public
  # and serves from an uncached behavior. Anything else under /_status/ falls
  # through to CryptPad.
  dynamic "ordered_cache_behavior" {
    for_each = var.status_behaviors
    content {
      path_pattern             = ordered_cache_behavior.value.path_pattern
      target_origin_id         = ordered_cache_behavior.value.origin_id
      viewer_protocol_policy   = "redirect-to-https"
      allowed_methods          = ["GET", "HEAD", "OPTIONS"]
      cached_methods           = ["GET", "HEAD"]
      compress                 = true
      cache_policy_id          = ordered_cache_behavior.value.cache_policy_id
      origin_request_policy_id = ordered_cache_behavior.value.origin_request_policy_id

      response_headers_policy_id = aws_cloudfront_response_headers_policy.this.id

      dynamic "function_association" {
        for_each = ordered_cache_behavior.value.rewrite ? [ordered_cache_behavior.value.function_arn] : []
        content {
          event_type   = "viewer-request"
          function_arn = function_association.value
        }
      }
    }
  }

  dynamic "custom_error_response" {
    for_each = module.error_pages.custom_error_responses
    content {
      error_code            = custom_error_response.value.error_code
      response_code         = custom_error_response.value.response_code
      response_page_path    = custom_error_response.value.response_page_path
      error_caching_min_ttl = custom_error_response.value.error_caching_min_ttl
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.this.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  tags = {
    Name = var.name
  }
}
