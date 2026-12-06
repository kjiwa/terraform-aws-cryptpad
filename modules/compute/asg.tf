resource "aws_autoscaling_group" "this" {
  name = var.name

  # Never launch before the instance role's policy is current: Terraform
  # infers no ordering from the launch template to the policy, and a stale
  # AttachVolume grant wedges boot.
  depends_on = [aws_iam_role_policy.instance]

  min_size            = 1
  max_size            = 1
  desired_capacity    = 1
  vpc_zone_identifier = [var.subnet_id]
  capacity_rebalance  = false

  mixed_instances_policy {
    launch_template {
      launch_template_specification {
        launch_template_id = aws_launch_template.this[local.architecture].id
        version            = aws_launch_template.this[local.architecture].latest_version
      }

      override {
        launch_template_specification {
          launch_template_id = aws_launch_template.this[local.architecture].id
          version            = aws_launch_template.this[local.architecture].latest_version
        }
        instance_requirements {
          memory_mib {
            min = var.memory_mib.min
            max = var.memory_mib.max
          }
          vcpu_count {
            min = local.vcpu_min
          }
          cpu_manufacturers     = ["amazon-web-services"]
          burstable_performance = "required"
        }
      }
    }

    instances_distribution {
      spot_allocation_strategy                 = "price-capacity-optimized"
      on_demand_base_capacity                  = 0
      on_demand_percentage_above_base_capacity = var.spot_enabled ? 0 : 100
    }
  }

  tag {
    key                 = "Name"
    value               = var.name
    propagate_at_launch = true
  }

  # The watchdogs' self-terminate call is IAM-gated on aws:ResourceTag/Project
  # (iam.tf); this tag satisfies that condition.
  tag {
    key                 = "Project"
    value               = var.name
    propagate_at_launch = true
  }

  # The fit watchdog on the instance moves the memory floor between the
  # memory_mib bounds and writes it with UpdateAutoScalingGroup; Terraform sets
  # only the starting value.
  lifecycle {
    ignore_changes = [mixed_instances_policy[0].launch_template[0].override[0].instance_requirements[0].memory_mib[0].min]
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = local.refresh_preferences.min_healthy_percentage
      max_healthy_percentage = local.refresh_preferences.max_healthy_percentage
    }
  }
}
