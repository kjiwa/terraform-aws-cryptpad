# CryptPad has no session API to validate a caller against, so the plugin
# rejects every gated route and the page serves the public reliability view
# only: uptime, incidents, changes and Spot warnings, with instance detail
# redacted. It works while CryptPad is down. The root attaches the origins and
# behaviors outputs to the distribution in modules/edge.
module "core" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/status?ref=33bc7732ec1bf9600567c9ab28d8daf1fd7f7d33" # v0.13.1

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
  config_js  = file("${path.module}/config.js")
  icon_svg   = var.icon_svg
}
