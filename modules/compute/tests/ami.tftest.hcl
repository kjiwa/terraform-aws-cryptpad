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

run "unpinned_seeds_the_template_from_the_arm64_release" {
  command = plan

  assert {
    condition     = aws_launch_template.this["arm64"].image_id == "ami-0123456789abcdef0"
    error_message = "With ami_id null, the template starts from the latest release."
  }
  assert {
    condition     = data.aws_ssm_parameter.al2023[0].name == "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
    error_message = "The seed is the arm64 AL2023 parameter."
  }
  assert {
    condition     = terraform_data.image_pin.input == null
    error_message = "An unpinned stack has no pin to track."
  }
}

run "pin_is_used_as_given_and_reads_no_parameter" {
  command = plan
  variables {
    ami_id = "ami-00000000000000001"
  }

  assert {
    condition     = aws_launch_template.this["arm64"].image_id == "ami-00000000000000001"
    error_message = "A pin must be used as given."
  }
  assert {
    condition     = length(data.aws_ssm_parameter.al2023) == 0
    error_message = "A pin must not read the SSM parameter."
  }
  assert {
    condition     = terraform_data.image_pin.input == var.ami_id
    error_message = "The pin must reach terraform_data.image_pin, which replaces the template when it changes."
  }
}
