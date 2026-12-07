module "error_pages" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/error-pages?ref=5a03e06b14ebc305d72ae0c1e8f739e0474dab51" # v0.9.1

  name             = var.name
  distribution_arn = aws_cloudfront_distribution.this.arn
  title            = var.error_pages.title
  theme_css        = var.error_pages.theme_css
  status_url       = "/_status/"
}
