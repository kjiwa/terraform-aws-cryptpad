module "error_pages" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/error-pages?ref=32d789eb440be1518fc2fb38e6349cca4c3c06f3" # v0.10.2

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
