# Only HSTS: CryptPad's server sets its own CSP, frame and cross-origin
# headers per origin, and a second set here would fight them. includeSubDomains
# binds every subdomain of each hostname, so each must serve HTTPS.
resource "aws_cloudfront_response_headers_policy" "this" {
  name    = "${var.name}-security-headers"
  comment = "HSTS for ${var.name} (${var.hosts.main})."

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = 63072000
      include_subdomains         = true
      preload                    = true
      override                   = true
    }
  }
}
