data "aws_instances" "app" {
  filter {
    name   = "tag:aws:autoscaling:groupName"
    values = [var.asg_name]
  }

  instance_state_names = ["running"]
}

# The plural data source exposes ids, not the private DNS name the origin's
# domain_name needs. The count is fixed because the ids are unknown on the
# first apply, and the precondition runs before the read, which would
# otherwise fail with the provider's own message. A placeholder would be
# written to the live distribution, so there is none: the VPC origin cannot be
# created without an instance either.
data "aws_instance" "app" {
  instance_id = try(data.aws_instances.app.ids[0], null)

  lifecycle {
    precondition {
      condition     = length(data.aws_instances.app.ids) > 0
      error_message = "Auto Scaling group ${var.asg_name} has no running instance. Wait for the Auto Scaling group to launch an instance and apply again."
    }
  }
}

locals {
  instance_private_dns = data.aws_instance.app.private_dns
}
