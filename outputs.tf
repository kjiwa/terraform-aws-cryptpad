output "dns_records" {
  description = "Records to publish at the DNS host: the certificate validation records and a CNAME from each host to the distribution."
  value       = module.edge.dns_records
}

output "asg_name" {
  description = "Auto Scaling group name, for instance refreshes and break-glass access."
  value       = module.compute.asg_name
}

output "instance_role_arn" {
  description = "ARN of the instance's IAM role."
  value       = module.compute.instance_role_arn
}

output "volume_id" {
  description = "ID of the data volume holding every user's data."
  value       = module.data_volume.volume_id
}

output "build_project_name" {
  description = "CodeBuild project that builds the bundle, for starting a rebuild by hand."
  value       = module.app_delivery.build_project_name
}

output "launch_url" {
  description = "The portal tile target: with single sign-on forced and one provider, CryptPad's login page starts SSO without a click and sends an already signed-in browser to the drive."
  value       = "https://${var.hosts.main}/login/"
}

output "chat_url" {
  description = "The portal tile target for team chat: CryptPad's Teams page, where each team has its chat. A signed-out visitor is asked to log in, then returned there."
  value       = "https://${var.hosts.main}/teams/"
}

output "status_url" {
  description = "URL of the public status page, served while CryptPad is down."
  value       = "https://${var.hosts.main}${module.status.path}"
}

output "alarm_topic_arn" {
  description = "ARN of the alarm topic: the site-down alarm, the AMI updater, the watchdogs and the backup-failure rule notify it, and the callers' own alarms may too."
  value       = module.monitoring.alarm_topic_arn
}
