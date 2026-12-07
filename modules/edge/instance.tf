data "aws_instances" "app" {
  filter {
    name   = "tag:aws:autoscaling:groupName"
    values = [var.asg_name]
  }

  instance_state_names = ["running"]
}

# The origin's domain_name must be the instance's private DNS name, which the
# repoint Lambda writes, so a plan matches the live distribution. With no
# running instance the apply would write a dead name, so it stops here instead.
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
