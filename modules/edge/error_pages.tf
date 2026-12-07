module "error_pages" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/error-pages?ref=7069b110ff1a6300ceb1f25c659e129f76cc2bea" # v0.10.1

  name             = var.name
  distribution_arn = aws_cloudfront_distribution.this.arn
  title            = var.error_pages.title
  theme_css        = var.error_pages.theme_css
  status_url       = "/_status/"
  suite            = var.error_pages.suite
  current_app      = var.error_pages.current_app
  icon_svg         = var.error_pages.icon_svg
  fonts            = var.error_pages.fonts
}
