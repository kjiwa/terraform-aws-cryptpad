mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_instances" {
    defaults = { ids = ["i-0123456789abcdef0"] }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

mock_provider "aws" {
  alias = "us_east_1"
}

variables {
  name     = "cryptpad"
  asg_name = "cryptpad"
  region   = "ca-central-1"
  hosts = {
    main    = "docs.example.com"
    sandbox = "docs-sandbox.example.com"
  }
}

run "one_distribution_answers_for_both_hosts" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = aws_cloudfront_distribution.this.aliases == toset(["docs.example.com", "docs-sandbox.example.com"])
    error_message = "The distribution answers for the main and the sandbox host."
  }
  assert {
    condition     = aws_acm_certificate.this.domain_name == "docs.example.com" && aws_acm_certificate.this.subject_alternative_names == toset(["docs-sandbox.example.com"])
    error_message = "One certificate covers both hosts."
  }
}

run "host_header_reaches_the_origin_and_nothing_is_cached" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = aws_cloudfront_distribution.this.default_cache_behavior[0].origin_request_policy_id == "216adef6-5c7f-47e4-b989-5492eafa07d3" && aws_cloudfront_distribution.this.default_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    error_message = "CryptPad tells its two origins apart by Host, so AllViewer must reach it, and CachingDisabled keeps the WebSocket and the HTML uncached."
  }
}

run "only_hsts_is_added_to_responses" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = aws_cloudfront_response_headers_policy.this.security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 31536000 && length(aws_cloudfront_response_headers_policy.this.security_headers_config[0].content_security_policy) == 0
    error_message = "CryptPad sets its own CSP, so the policy adds HSTS only."
  }
}

run "the_origin_is_plain_http_on_the_app_port" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = aws_cloudfront_vpc_origin.this.vpc_origin_endpoint_config[0].http_port == 3000 && aws_cloudfront_vpc_origin.this.vpc_origin_endpoint_config[0].origin_protocol_policy == "http-only"
    error_message = "CloudFront reaches the instance over HTTP on CryptPad's port."
  }
}

run "fails_clearly_without_a_running_instance" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  override_data {
    target = data.aws_instances.this
    values = { ids = [] }
  }

  expect_failures = [aws_cloudfront_vpc_origin.this]
}
