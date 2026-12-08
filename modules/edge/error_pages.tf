module "error_pages" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/error-pages?ref=dc7a0653a1e1eece9a34391fe245face03f3f59a" # v0.11.0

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
