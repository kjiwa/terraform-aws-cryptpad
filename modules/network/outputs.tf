output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "subnet_id" {
  description = "Subnet ID. The ASG and the CloudFront VPC origin both launch ENIs here."
  value       = aws_subnet.this.id
}

output "az" {
  description = "Resolved availability zone."
  value       = local.az
}

output "app_sg_id" {
  description = "Security group attached to the instance."
  value       = aws_security_group.app.id
}

output "route_table_id" {
  description = "Subnet route table ID."
  value       = aws_route_table.this.id
}
