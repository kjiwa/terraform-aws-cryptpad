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
  name                         = "cryptpad"
  primary_domain               = "docs.example.com"
  distribution_arn             = "arn:aws:cloudfront::123456789012:distribution/E1EXAMPLE"
  asg_name                     = "cryptpad"
  episodes_log_group           = "/cryptpad/availability/episodes"
  spot_interruptions_log_group = "/cryptpad/availability/spot-interruptions"
  spot_enabled                 = true
}

run "page_mounts_under_status_and_serves_the_public_view" {
  command = plan

  assert {
    condition = (
      toset([for b in output.behaviors : b.path_pattern]) == toset(["/_status", "/_status/", "/_status/config.js", "/_status/icon.svg", "/_status/data", "/_status/series", "/_status/public"])
    )
    error_message = "The page, its assets, the gated routes and the public route all sit under /_status."
  }
}

run "shell_and_function_url_are_the_two_origins" {
  command = plan

  assert {
    condition     = length(output.origins) == 2 && length([for o in output.origins : o if o.custom_origin]) == 1
    error_message = "The shell bucket and the Function URL are the only origins, and only the Function URL is custom."
  }
}
