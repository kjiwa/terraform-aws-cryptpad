module "error_pages" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/error-pages?ref=6b23abfdbdf410ff8f61351375926a6a440e0868" # v0.15.0

  name             = var.name
  distribution_arn = aws_cloudfront_distribution.this.arn
  title            = var.error_pages.title
  theme_css        = var.error_pages.theme_css
  status_url       = var.status_url
  suite            = var.error_pages.suite
  suite_css        = var.error_pages.suite_css
  icon_svg         = var.error_pages.icon_svg
  fonts            = var.error_pages.fonts
}
