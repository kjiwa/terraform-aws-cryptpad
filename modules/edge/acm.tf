# CloudFront only accepts certificates issued in us-east-1. One certificate
# covers both hostnames, so the validation records are published by the caller
# from the dns_records output.
resource "aws_acm_certificate" "this" {
  provider = aws.us_east_1

  domain_name               = var.hosts.main
  subject_alternative_names = [var.hosts.sandbox]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    Name = "${var.name}-${var.hosts.main}"
  }
}

# Waits for the caller to publish the validation records.
resource "aws_acm_certificate_validation" "this" {
  provider = aws.us_east_1

  certificate_arn = aws_acm_certificate.this.arn
}
