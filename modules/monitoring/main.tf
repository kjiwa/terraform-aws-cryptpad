# The recorder (probe, alarm topic, episodes and Spot logs) and the backup
# alert live in the status-page modules. The topic they create is the spine's
# one alarm topic.
module "availability" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/availability?ref=33bc7732ec1bf9600567c9ab28d8daf1fd7f7d33" # v0.13.1

  name_prefix      = var.name
  metric_namespace = var.name
  primary_domain   = var.primary_domain
  asg_name         = var.asg_name
  alert_email      = var.alert_email
  active           = true

  alarm_publishers = concat(var.alarm_publishers, module.host_alarms.alarm_names)
}

# The instance publishes no disk metrics, so only the backup-failure rule and
# the dashboard apply.
module "host_alarms" {
  source = "git::https://github.com/kjiwa/terraform-aws-status-page.git//modules/host-alarms?ref=33bc7732ec1bf9600567c9ab28d8daf1fd7f7d33" # v0.13.1

  name_prefix      = var.name
  metric_namespace = var.name
  alarm_topic_arn  = module.availability.sns_topic_arn
  backup_enabled   = var.backup_enabled

  episodes_log_group_name           = module.availability.episodes_log_group_name
  spot_interruptions_log_group_name = module.availability.spot_interruptions_log_group_name

  host_metrics_enabled = false
}
