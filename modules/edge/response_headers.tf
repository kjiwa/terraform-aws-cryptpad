# Only HSTS: CryptPad's server sets its own CSP, frame and cross-origin
# headers per origin, and a second set here would fight them. HSTS omits
# includeSubdomains and preload because they bind every subdomain of the apex,
# which this module does not own.
resource "aws_cloudfront_response_headers_policy" "this" {
  name    = "${var.name}-security-headers"
  comment = "HSTS for ${var.name} (${var.hosts.main})."

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = false
      preload                    = false
      override                   = true
    }
  }
}
