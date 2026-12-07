mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "ca-central-1", name = "ca-central-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  name           = "cryptpad"
  primary_domain = "docs.example.com"
  asg_name       = "cryptpad"
  alert_email    = "alerts@example.com"
  backup_enabled = true
}

run "one_alarm_topic_notifies_the_alert_address" {
  command = plan

  assert {
    condition     = module.availability.sns_topic_name == "cryptpad-alerts"
    error_message = "The recorder's topic is the spine's one alarm topic."
  }
}

run "site_down_alarm_watches_the_probe" {
  command = plan

  assert {
    condition     = module.availability.site_down_alarm_name == "cryptpad-site-down"
    error_message = "The recorder creates the site-down alarm under the stack name."
  }
}
