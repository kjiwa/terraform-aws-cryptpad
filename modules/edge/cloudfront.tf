locals {
  origin_id = var.name
}

resource "aws_cloudfront_distribution" "this" {
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100"
  comment         = "${var.name} (${var.hosts.main})"

  aliases = [var.hosts.main, var.hosts.sandbox]

  origin {
    origin_id = local.origin_id
    # Required even for a VPC origin, and not used to route traffic: the
    # vpc_origin_id does that over the private connection. A placeholder until
    # the repoint Lambda writes the instance's private DNS name.
    domain_name = "origin.${var.name}.invalid"

    vpc_origin_config {
      vpc_origin_id            = module.repoint.vpc_origin_ids["app"]
      origin_read_timeout      = 60
      origin_keepalive_timeout = 60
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

  # The repoint Lambda owns the origin's domain name and VPC origin id after
  # creation (the module's vpc_origin_ids output only seeds the latter), so
  # Terraform must not revert either.
  lifecycle {
    ignore_changes = [origin]
  }
}
