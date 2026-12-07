# The page's status link stays unset until a status page exists.
module "error_pages" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/error-pages?ref=4fb2a0bf8dc87242c002ff27d7d5007d307cabb6" # v0.9.0

  name             = var.name
  distribution_arn = aws_cloudfront_distribution.this.arn
  title            = var.error_pages.title
  theme_css        = var.error_pages.theme_css
  status_url       = null
}
