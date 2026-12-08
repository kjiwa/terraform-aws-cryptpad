# CryptPad has no session API to validate a caller against, so the plugin
# rejects every gated route and the page serves the public reliability view
# only: uptime, incidents, changes and Spot warnings, with instance detail
# redacted. It works while CryptPad is down. The root attaches the origins and
# behaviors outputs to the distribution in modules/edge.
locals {
  path_prefix = "/_status"

  config_js = templatefile("${path.module}/config.js.tftpl", {
    path_prefix = local.path_prefix
    title       = "${var.title} status"
    suite       = var.suite
    tokens      = var.theme
  })
}

module "core" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/status?ref=a5253bbc2d1d8170b87cc0bf6b3b6d93ae572428" # v0.15.0

  name_prefix      = var.name
  path_prefix      = local.path_prefix
  bucket_name      = "${replace(var.primary_domain, ".", "-")}-status"
  auth_header      = "X-Status-Token"
  distribution_arn = var.distribution_arn
  asg_name         = var.asg_name

  episodes_log_group           = var.episodes_log_group
  spot_interruptions_log_group = var.spot_interruptions_log_group
  siteup_metric_namespace      = var.name

  spot_enabled       = var.spot_enabled
  public_reliability = true

  # The account's Lambda concurrency quota can be 10, which AWS requires to
  # stay unreserved in full; -1 reserves nothing.
  reserved_concurrency = -1

  plugin_dir = "${path.module}/plugin"
  config_js  = local.config_js
  suite_css  = var.suite_css
  icon_svg   = var.icon_svg
  fonts      = var.fonts
}
