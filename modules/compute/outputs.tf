output "asg_name" {
  description = "Auto Scaling Group name. Read from the group's id, which is unknown until the group exists, so anything that looks up its instances waits for the first one."
  value       = aws_autoscaling_group.this.id
}

output "instance_role_name" {
  description = "IAM role name attached to the instance."
  value       = aws_iam_role.instance.name
}

output "instance_role_arn" {
  description = "IAM role ARN attached to the instance."
  value       = aws_iam_role.instance.arn
}

output "launch_template_ids" {
  description = "Launch template ID per architecture."
  value       = { for architecture, template in aws_launch_template.this : architecture => template.id }
}

output "refresh_preferences" {
  description = "Healthy percentages of the group's instance refresh."
  value       = local.refresh_preferences
}
