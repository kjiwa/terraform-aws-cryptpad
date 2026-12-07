resource "aws_launch_template" "this" {
  for_each = toset([local.architecture])

  name_prefix   = "${var.name}-"
  image_id      = var.ami_id == null ? data.aws_ssm_parameter.al2023[0].insecure_value : var.ami_id
  ebs_optimized = true

  iam_instance_profile {
    arn = aws_iam_instance_profile.instance.arn
  }

  vpc_security_group_ids = [var.app_sg_id]

  # No key_name: the network module's EICE pushes ephemeral keys per session.

  # AL2023's root device is /dev/xvda; the stock root volume is overridden
  # for gp3/encrypted/8GB.
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", {
    region                     = var.region
    ebs_volume_id              = var.ebs_volume_id
    config_bucket              = var.config_bucket_name
    config_hash                = var.config_hash
    asg_name                   = var.name
    user_pool_id               = var.user_pool_id
    app_port                   = var.app_port
    rightsize_schedule         = var.rightsize_schedule
    rightsize_min_uptime_hours = var.rightsize_min_uptime_hours
    memory_mib_min             = var.memory_mib.min
    memory_mib_max             = var.memory_mib.max
    alarm_topic_arn            = var.alarm_topic_arn
    memory_floor_function      = var.memory_floor_function_name
  }))

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  monitoring {
    enabled = false
  }

  # CryptPad idles; a burst beyond the baseline is throttled, not billed.
  credit_specification {
    cpu_credits = "standard"
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name    = var.name
      Project = var.name
    }
  }

  tag_specifications {
    resource_type = "volume"
    tags = {
      Name = "${var.name}-root"
    }
  }

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [image_id]
    replace_triggered_by  = [terraform_data.image_pin]
  }
}
