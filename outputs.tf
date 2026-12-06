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
