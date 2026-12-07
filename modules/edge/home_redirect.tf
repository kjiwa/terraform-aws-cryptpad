resource "aws_cloudfront_function" "home_redirect" {
  count = var.home_url == null ? 0 : 1

  name    = "${var.name}-home-redirect"
  runtime = "cloudfront-js-2.0"
  code = join("", [
    "var HOST = ${jsonencode(var.hosts.main)};\nvar HOME_URL = ${jsonencode(var.home_url)};\n",
    file("${path.module}/functions/home-redirect.js"),
  ])
  publish = true
}
