data "aws_region" "current" {}

module "network" {
  source = "./modules/network"

  name     = var.name
  app_port = local.app_port
}

# The data volume and its backups come straight from keel. The module has no
# wrapper because it would add nothing but a second copy of the variables.
module "data_volume" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/data-volume?ref=b7d8e4f0efdb6e5808dbe3cab99af880b4345d72" # v0.12.0

  name_prefix   = var.name
  az            = module.network.az
  size_gib      = var.data_volume_size_gib
  snapshot_id   = var.data_volume_snapshot_id
  backup        = merge(var.backup, { dest_vault_name = coalesce(var.backup.dest_vault_name, "${var.name}-backup") })
  backup_region = var.backup_region
}

module "app_delivery" {
  source = "./modules/app-delivery"

  name = var.name

  desired_state = {
    cryptpad_version   = var.cryptpad_version
    sso_plugin_version = var.sso_plugin_version
    node_version       = var.node_version
  }

  config_objects = local.delivery_objects
}

module "compute" {
  source = "./modules/compute"

  name                       = var.name
  region                     = data.aws_region.current.region
  spot_enabled               = var.spot_enabled
  memory_mib                 = var.memory_mib
  ami_id                     = var.ami_id
  subnet_id                  = module.network.subnet_id
  app_sg_id                  = module.network.app_sg_id
  app_port                   = local.app_port
  ebs_volume_id              = module.data_volume.volume_id
  ebs_volume_arn             = module.data_volume.volume_arn
  ebs_kms_key_arn            = module.data_volume.volume_kms_key_arn
  config_bucket_name         = module.app_delivery.bucket_name
  config_bucket_arn          = module.app_delivery.bucket_arn
  config_hash                = module.app_delivery.config_hash
  user_pool_id               = var.oidc.user_pool_id
  rightsize_schedule         = var.rightsize_schedule
  rightsize_min_uptime_hours = var.rightsize_min_uptime_hours
  alarm_topic_arn            = module.monitoring.alarm_topic_arn
  memory_floor_function_name = local.memory_floor_function
}

module "edge" {
  source = "./modules/edge"

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  name      = var.name
  region    = data.aws_region.current.region
  hosts     = var.hosts
  http_port = local.app_port

  error_pages      = local.error_pages
  home_url         = local.home_url
  status_url       = module.status.path
  status_origins   = module.status.origins
  status_behaviors = module.status.behaviors

  # CloudFront rejects a VPC origin that targets no real instance. The group's
  # id is unknown until it exists, so on the first apply the edge waits for it
  # to launch one.
  asg_name = module.compute.asg_name
}

# The one alarm topic: the uptime recorder's, which the watchdogs and the AMI
# updater notify too.
module "monitoring" {
  source = "./modules/monitoring"

  name           = var.name
  primary_domain = var.hosts.main
  asg_name       = module.compute.asg_name
  alert_email    = var.alarm_email

  backup_enabled   = var.backup.mode != "disabled"
  alarm_publishers = flatten(module.ami_updater[*].alarm_names)
}

# The status page at /_status on the main host, attached to the distribution
# by modules/edge.
module "status" {
  source = "./modules/status"

  name                         = var.name
  primary_domain               = var.hosts.main
  distribution_arn             = module.edge.distribution_arn
  asg_name                     = module.compute.asg_name
  episodes_log_group           = module.monitoring.episodes_log_group_name
  spot_interruptions_log_group = module.monitoring.spot_interruptions_log_group_name
  spot_enabled                 = var.spot_enabled
  icon_svg                     = var.icon_svg
  fonts                        = var.fonts
  title                        = var.title
  suite                        = var.suite == null ? null : { name = var.suite.name, url = var.suite.url }
  suite_css                    = var.suite == null ? null : var.suite_css
  theme                        = local.status_theme
}

# Not with ami_id: a pin is the operator's, so nothing may move it.
module "ami_updater" {
  count  = var.ami_id == null ? 1 : 0
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/ami-updater?ref=b7d8e4f0efdb6e5808dbe3cab99af880b4345d72" # v0.12.0

  name_prefix         = var.name
  asg_name            = module.compute.asg_name
  launch_template_ids = module.compute.launch_template_ids
  instance_role_arns  = [module.compute.instance_role_arn]
  ami_max_age_days    = var.ami_max_age_days
  alarm_topic_arn     = module.monitoring.alarm_topic_arn

  # The group's own instance_refresh, so a forced refresh is the same in-place
  # replacement as any other.
  refresh_preferences = module.compute.refresh_preferences
}

# The instance may only invoke this function; it holds the permissions that
# rewrite the group's memory floor.
module "memory_floor" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/memory-floor?ref=b7d8e4f0efdb6e5808dbe3cab99af880b4345d72" # v0.12.0

  function_name       = local.memory_floor_function
  asg_name            = module.compute.asg_name
  launch_template_ids = module.compute.launch_template_ids
  instance_role_arns  = [module.compute.instance_role_arn]
  memory_mib          = var.memory_mib
}
