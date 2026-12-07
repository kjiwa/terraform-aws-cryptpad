mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012", arn = "arn:aws:iam::123456789012:user/test" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { value = "ami-0123456789abcdef0", insecure_value = "ami-0123456789abcdef0" }
  }
}

variables {
  name                       = "cryptpad"
  region                     = "us-east-1"
  memory_mib                 = { min = 1024, max = 8192 }
  subnet_id                  = "subnet-0123456789abcdef0"
  app_sg_id                  = "sg-0123456789abcdef0"
  app_port                   = 3000
  ebs_volume_id              = "vol-0123456789abcdef0"
  ebs_volume_arn             = "arn:aws:ec2:us-east-1:123456789012:volume/vol-0123456789abcdef0"
  config_bucket_name         = "cryptpad-delivery-123456789012"
  config_hash                = "0123456789abcdef"
  config_bucket_arn          = "arn:aws:s3:::cryptpad-delivery-123456789012"
  user_pool_id               = "us-east-1_AbCdEf123"
  rightsize_schedule         = "daily"
  rightsize_min_uptime_hours = 24
  alarm_topic_arn            = "arn:aws:sns:us-east-1:123456789012:cryptpad-alarms"
  memory_floor_function_name = "cryptpad-memory-floor"
}

run "one_arm64_template_enforcing_imdsv2" {
  command = plan

  assert {
    condition     = keys(aws_launch_template.this) == ["arm64"]
    error_message = "Exactly one launch template, keyed arm64."
  }
  assert {
    condition     = aws_launch_template.this["arm64"].metadata_options[0].http_tokens == "required" && aws_launch_template.this["arm64"].metadata_options[0].http_put_response_hop_limit == 1
    error_message = "IMDSv2 must be required with a hop limit of 1."
  }
  assert {
    condition     = aws_launch_template.this["arm64"].ebs_optimized == "true" && aws_launch_template.this["arm64"].key_name == null
    error_message = "EBS-optimized and no key pair."
  }
  assert {
    condition     = aws_launch_template.this["arm64"].credit_specification[0].cpu_credits == "standard"
    error_message = "Burst credits must be standard, not unlimited."
  }
  assert {
    condition     = output.launch_template_ids != null && length(output.launch_template_ids) == 1
    error_message = "launch_template_ids has the arm64 entry only."
  }
}

run "group_holds_exactly_one_instance" {
  command = plan

  assert {
    condition     = aws_autoscaling_group.this.min_size == 1 && aws_autoscaling_group.this.max_size == 1 && aws_autoscaling_group.this.desired_capacity == 1
    error_message = "The group must hold exactly one instance."
  }
  assert {
    condition     = aws_autoscaling_group.this.name == "cryptpad"
    error_message = "The group is named after the stack."
  }
  assert {
    condition     = output.refresh_preferences.min_healthy_percentage == 0 && output.refresh_preferences.max_healthy_percentage == 100
    error_message = "The refresh replaces the one instance in place."
  }
}

run "memory_bounds_reach_the_group_requirements" {
  command = plan

  assert {
    condition = (
      aws_autoscaling_group.this.mixed_instances_policy[0].launch_template[0].override[0].instance_requirements[0].memory_mib[0].min == 1024
      && aws_autoscaling_group.this.mixed_instances_policy[0].launch_template[0].override[0].instance_requirements[0].memory_mib[0].max == 8192
    )
    error_message = "The override's memory_mib must start at the input's min and end at its max."
  }
  assert {
    condition = (
      aws_autoscaling_group.this.mixed_instances_policy[0].launch_template[0].override[0].instance_requirements[0].cpu_manufacturers == toset(["amazon-web-services"])
      && aws_autoscaling_group.this.mixed_instances_policy[0].launch_template[0].override[0].instance_requirements[0].burstable_performance == "required"
    )
    error_message = "The override must stay on Graviton burstable types."
  }
  assert {
    condition     = aws_autoscaling_group.this.mixed_instances_policy[0].launch_template[0].override[0].instance_requirements[0].allowed_instance_types == null
    error_message = "The group must not carry a type list; the memory bounds select the types."
  }
}

run "on_demand_by_default" {
  command = plan

  assert {
    condition     = aws_autoscaling_group.this.mixed_instances_policy[0].instances_distribution[0].on_demand_percentage_above_base_capacity == 100
    error_message = "Spot off means 100% On-Demand."
  }
}

run "spot_toggle_selects_spot_only" {
  command = plan
  variables {
    spot_enabled = true
  }

  assert {
    condition     = aws_autoscaling_group.this.mixed_instances_policy[0].instances_distribution[0].on_demand_percentage_above_base_capacity == 0
    error_message = "Spot on means 0% On-Demand."
  }
}

run "instance_and_group_carry_the_project_tag" {
  command = plan

  assert {
    condition = anytrue([
      for t in aws_autoscaling_group.this.tag : t.key == "Project" && t.value == "cryptpad" && t.propagate_at_launch
    ])
    error_message = "The group must propagate Project to instances."
  }
  assert {
    condition = anytrue([
      for s in aws_launch_template.this["arm64"].tag_specifications :
      s.resource_type == "instance" && s.tags["Project"] == "cryptpad" && s.tags["Name"] == "cryptpad"
    ])
    error_message = "Instances are tagged Name and Project."
  }
}

run "cognito_read_is_scoped_to_the_one_pool" {
  command = plan

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      s.actions == toset(["cognito-idp:DescribeUserPoolClient"])
      && s.resources == toset(["arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_AbCdEf123"])
    ])
    error_message = "DescribeUserPoolClient must be scoped to exactly the one user pool."
  }
}

run "attach_volume_is_scoped_to_the_one_volume" {
  command = plan

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      contains(s.actions, "ec2:AttachVolume")
      && s.resources == toset([var.ebs_volume_arn])
      && length(s.condition) == 0
    ])
    error_message = "AttachVolume must name the one volume, without a tag condition that the caller's default tags could break."
  }
  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      contains(s.actions, "ec2:AttachVolume")
      && s.resources == toset(["arn:aws:ec2:us-east-1:123456789012:instance/*"])
      && anytrue([for c in s.condition : c.variable == "aws:ResourceTag/Project" && toset(c.values) == toset(["cryptpad"])])
    ])
    error_message = "The instance side of AttachVolume must be tag-conditioned."
  }
}

run "self_terminate_is_tag_conditioned" {
  command = plan

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      contains(s.actions, "ec2:TerminateInstances") && s.effect == "Allow"
      && anytrue([for c in s.condition : c.test == "StringEquals" && c.variable == "aws:ResourceTag/Project" && toset(c.values) == toset(["cryptpad"])])
    ])
    error_message = "TerminateInstances must be conditioned on aws:ResourceTag/Project == the stack name."
  }
}

run "s3_reads_are_prefix_scoped_and_read_only" {
  command = plan

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.instance.statement :
      !anytrue([for a in s.actions : startswith(a, "s3:Put") || startswith(a, "s3:Delete")])
    ])
    error_message = "The instance may not write to S3."
  }
  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      s.actions == toset(["s3:GetObject"])
      && s.resources == toset(["arn:aws:s3:::cryptpad-delivery-123456789012/config/*", "arn:aws:s3:::cryptpad-delivery-123456789012/artifacts/*"])
    ])
    error_message = "GetObject is limited to config/* and artifacts/*."
  }
}

run "instance_may_call_every_api_the_rightsize_check_makes" {
  command = plan

  assert {
    condition = alltrue([
      for action in [
        "autoscaling:DescribeAutoScalingGroups",
        "ec2:GetInstanceTypesFromInstanceRequirements",
        "ec2:DescribeSpotPriceHistory",
        "ec2:GetSpotPlacementScores",
      ] :
      anytrue([
        for s in data.aws_iam_policy_document.instance.statement :
        contains(s.actions, action) && s.effect == "Allow" && s.resources == toset(["*"])
      ])
    ])
    error_message = "The instance policy must allow every API rightsize-check.sh calls."
  }
}

run "fit_watchdog_grants_are_scoped_to_the_function_and_topic" {
  command = plan

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      s.actions == toset(["lambda:InvokeFunction"]) && s.effect == "Allow"
      && s.resources == toset(["arn:aws:lambda:us-east-1:123456789012:function:cryptpad-memory-floor"])
    ])
    error_message = "InvokeFunction must name the memory-floor function only."
  }
  assert {
    condition = !anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      anytrue([for a in s.actions : contains(["autoscaling:UpdateAutoScalingGroup", "ec2:RunInstances", "iam:PassRole"], a)])
    ])
    error_message = "The instance must not update the group, launch instances or pass roles; the function does."
  }
  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.instance.statement :
      s.actions == toset(["sns:Publish"]) && s.effect == "Allow"
      && s.resources == toset(["arn:aws:sns:us-east-1:123456789012:cryptpad-alarms"])
    ])
    error_message = "sns:Publish must name the alarms topic only."
  }
}

run "no_kms_statements_without_a_cmk" {
  command = plan

  assert {
    condition     = !anytrue([for s in data.aws_iam_policy_document.instance.statement : anytrue([for a in s.actions : startswith(a, "kms:")])])
    error_message = "KMS grants exist only for a CMK-encrypted volume."
  }
}

run "kms_grants_target_the_cmk" {
  command = plan
  variables {
    ebs_kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-abcdefabcdef"
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.instance.statement :
      s.resources == toset([var.ebs_kms_key_arn])
      if anytrue([for a in s.actions : startswith(a, "kms:")])
    ]) && anytrue([for s in data.aws_iam_policy_document.instance.statement : contains(s.actions, "kms:CreateGrant")])
    error_message = "KMS grants must name only the volume's CMK, including CreateGrant."
  }
}

run "user_data_fetches_every_delivered_config_object" {
  command = plan

  assert {
    condition     = strcontains(base64decode(aws_launch_template.this["arm64"].user_data), "infra.js config.js messages.js sso.base.json")
    error_message = "Boot must fetch each top-level config object, including the translation override."
  }
  assert {
    condition     = strcontains(base64decode(aws_launch_template.this["arm64"].user_data), "\"s3://$CONFIG_BUCKET/$CONFIG_PREFIX/app/customize/\" \\\n    \"$CONFIG_DIR/customize/\" --recursive")
    error_message = "Boot must fetch every brand file, however many there are."
  }
  assert {
    condition     = length(base64decode(aws_launch_template.this["arm64"].user_data)) <= 16384
    error_message = "EC2 rejects user data over 16 KB."
  }
}

run "user_data_writes_instance_env" {
  command = plan

  assert {
    condition = (alltrue([
      for line in [
        "REGION=$REGION", "BUCKET=$CONFIG_BUCKET", "ASG_NAME=$ASG_NAME", "USER_POOL_ID=$USER_POOL_ID",
        "DATA_DIR=$DATA_DIR", "APP_PORT=$APP_PORT", "RIGHTSIZE_MIN_UPTIME_HOURS=$RIGHTSIZE_MIN_UPTIME_HOURS",
        "MEMORY_MIB_MIN=$MEMORY_MIB_MIN", "MEMORY_MIB_MAX=$MEMORY_MIB_MAX", "ALARM_TOPIC_ARN=$ALARM_TOPIC_ARN",
        "MEMORY_FLOOR_FUNCTION=$MEMORY_FLOOR_FUNCTION",
      ] : strcontains(base64decode(aws_launch_template.this["arm64"].user_data), line)
      ])
      && strcontains(base64decode(aws_launch_template.this["arm64"].user_data), "readonly ASG_NAME=\"cryptpad\"")
      && strcontains(base64decode(aws_launch_template.this["arm64"].user_data), "readonly MEMORY_MIB_MAX=\"8192\"")
      && strcontains(base64decode(aws_launch_template.this["arm64"].user_data), "readonly MEMORY_FLOOR_FUNCTION=\"cryptpad-memory-floor\"")
      && strcontains(base64decode(aws_launch_template.this["arm64"].user_data), "cryptpad-fit-watchdog.timer")
    )
    error_message = "user_data must write the instance.env keys the on-instance scripts read."
  }
}
