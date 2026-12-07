# CryptPad has no session API to validate a caller against, so the plugin
# rejects every gated route and the page serves the public reliability view
# only: uptime, incidents, changes and Spot warnings, with instance detail
# redacted. It works while CryptPad is down. The root attaches the origins and
# behaviors outputs to the distribution in modules/edge.
locals {
  config_js = templatefile("${path.module}/config.js.tftpl", {
    title       = "${var.title} status"
    suite       = var.suite
    current_app = var.current_app
    tokens      = var.theme
  })
}

module "core" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/status?ref=636c4b87a50ea42b8fb62b3f5a496f2867e179b2" # v0.14.1

  name_prefix      = var.name
  path_prefix      = "/_status"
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
  icon_svg   = var.icon_svg
  fonts      = var.fonts
}
