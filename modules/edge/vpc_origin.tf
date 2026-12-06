# Looks up the running instance only to give the VPC origin a real target on
# the first apply. The repoint Lambda owns the target afterwards, so nothing
# here may be read back into the distribution.
data "aws_instances" "this" {
  filter {
    name   = "tag:aws:autoscaling:groupName"
    values = [var.asg_name]
  }

  instance_state_names = ["running"]
}

locals {
  instance_id  = try(data.aws_instances.this.ids[0], null)
  instance_arn = local.instance_id == null ? null : "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:instance/${local.instance_id}"
}

# VPC origins carry no hourly charge.
resource "aws_cloudfront_vpc_origin" "this" {
  vpc_origin_endpoint_config {
    name                   = "${var.name}-${var.vpc_origin_generation}"
    arn                    = local.instance_arn
    http_port              = var.http_port
    https_port             = 443
    origin_protocol_policy = "http-only"

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }

  lifecycle {
    precondition {
      condition     = local.instance_id != null
      error_message = "Auto Scaling group ${var.asg_name} has no running instance, and CloudFront rejects a VPC origin without a real target. Wait for the Auto Scaling group to launch one and apply again."
    }

    # The repoint Lambda owns the target ARN after creation (lambda/repoint.py).
    ignore_changes = [vpc_origin_endpoint_config[0].arn]

    # CloudFront refuses DeleteVpcOrigin while a distribution still references
    # it, so a destroy-then-create replacement always fails outright.
    create_before_destroy = true
  }

  tags = {
    Name = "${var.name}-vpc-origin"
  }
}

# The repoint Lambda moves the distribution to a new VPC origin out of band and
# publishes the live id here; the distribution reads it, so Terraform never
# reverts a repoint. The VPC origin above only supplies the initial value.
resource "aws_ssm_parameter" "vpc_origin" {
  name  = "/${var.name}/edge/vpc-origin"
  type  = "String"
  value = aws_cloudfront_vpc_origin.this.id

  lifecycle {
    ignore_changes = [value]
  }
}
