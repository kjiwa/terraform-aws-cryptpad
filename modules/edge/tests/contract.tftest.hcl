mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_instances" {
    defaults = { ids = ["i-0123456789abcdef0"] }
  }
  mock_data "aws_instance" {
    defaults = { private_dns = "ip-10-0-1-23.ca-central-1.compute.internal" }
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

override_resource {
  target          = aws_acm_certificate_validation.this
  override_during = plan
  values = {
    certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/11111111-aaaa-bbbb-cccc-dddddddddddd"
  }
}

override_resource {
  target          = aws_cloudfront_response_headers_policy.this
  override_during = plan
  values          = { id = "rhp-0123456789" }
}

override_module {
  target = module.repoint
  outputs = {
    vpc_origin_ids = { app = "vo_0123456789abcdef" }
  }
}

override_module {
  target = module.error_pages
  outputs = {
    origin = {
      id                       = "cryptpad-error-pages"
      domain_name              = "cryptpad-error-pages.s3.ca-central-1.amazonaws.com"
      origin_access_control_id = "E2EXAMPLE"
    }
    path_pattern = "/_errors/*"
    custom_error_responses = [
      for code in [502, 503, 504] : {
        error_code            = code
        response_code         = code
        response_page_path    = "/_errors/${code}.html"
        error_caching_min_ttl = 10
      }
    ]
  }
}

variables {
  name     = "cryptpad"
  asg_name = "cryptpad"
  region   = "ca-central-1"
  hosts = {
    main    = "docs.example.com"
    sandbox = "docs-sandbox.example.com"
  }
  error_pages = { title = "Documents" }
  status_url  = "/_status/"
  status_origins = [
    {
      origin_id                = "status-s3"
      domain_name              = "status.s3.ca-central-1.amazonaws.com"
      origin_access_control_id = "E3EXAMPLE"
      custom_origin            = false
    },
    {
      origin_id                = "status-lambda"
      domain_name              = "abcdefghij.lambda-url.ca-central-1.on.aws"
      origin_access_control_id = "E4EXAMPLE"
      custom_origin            = true
    },
  ]
  status_behaviors = [
    {
      path_pattern             = "/_status"
      origin_id                = "status-s3"
      cache_policy_id          = "658327ea-f89d-4fab-a63d-7e88639e58f6"
      origin_request_policy_id = null
      function_arn             = "arn:aws:cloudfront::123456789012:function/rewrite"
      rewrite                  = true
    },
    {
      path_pattern             = "/_status/public"
      origin_id                = "status-lambda"
      cache_policy_id          = "658327ea-f89d-4fab-a63d-7e88639e58f6"
      origin_request_policy_id = null
      function_arn             = null
      rewrite                  = false
    },
  ]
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
    condition     = aws_cloudfront_response_headers_policy.this.security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 63072000 && length(aws_cloudfront_response_headers_policy.this.security_headers_config[0].content_security_policy) == 0
    error_message = "CryptPad sets its own CSP, so the policy adds HSTS only."
  }
  assert {
    condition     = aws_cloudfront_response_headers_policy.this.security_headers_config[0].strict_transport_security[0].include_subdomains && !coalesce(aws_cloudfront_response_headers_policy.this.security_headers_config[0].strict_transport_security[0].preload, false)
    error_message = "HSTS covers subdomains and does not ask to be preloaded."
  }
}

run "vpc_origin_targets_the_running_instance_through_the_ssm_id" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition = (
      one([for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "cryptpad"]).domain_name == "ip-10-0-1-23.ca-central-1.compute.internal"
      && length(one([for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "cryptpad"]).vpc_origin_config) == 1
      && one([for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "cryptpad"]).vpc_origin_config[0].vpc_origin_id == module.repoint.vpc_origin_ids["app"]
    )
    error_message = "Terraform owns the VPC origin's domain and keeps the SSM-sourced id, so the plan equals the live origin."
  }
}

run "error_pages_are_served_from_their_own_origin" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = toset([for o in aws_cloudfront_distribution.this.origin : o.origin_id]) == toset(["cryptpad", "cryptpad-error-pages", "status-s3", "status-lambda"])
    error_message = "The distribution has the VPC origin, the error pages origin and the status page origins."
  }
  assert {
    condition = (
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].path_pattern == module.error_pages.path_pattern
      && aws_cloudfront_distribution.this.ordered_cache_behavior[0].target_origin_id == module.error_pages.origin.id
      && aws_cloudfront_distribution.this.ordered_cache_behavior[0].allowed_methods == toset(["GET", "HEAD"])
      && aws_cloudfront_distribution.this.ordered_cache_behavior[0].viewer_protocol_policy == "redirect-to-https"
      && aws_cloudfront_distribution.this.ordered_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
      && aws_cloudfront_distribution.this.ordered_cache_behavior[0].response_headers_policy_id == aws_cloudfront_response_headers_policy.this.id
    )
    error_message = "The pages path is a GET and HEAD behavior on the errors origin, uncached, with the same response headers as the default behavior."
  }
}

run "status_page_is_served_from_exact_paths_with_its_own_origins" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition = (
      [for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern] == ["/_errors/*", "/_status", "/_status/public"]
      && alltrue([for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.viewer_protocol_policy == "redirect-to-https"])
    )
    error_message = "The status behaviors follow the error pages behavior in order, over HTTPS and with exact paths, so a wildcard never folds /_status/public/ into the public payload."
  }
  assert {
    condition = (
      length(one([for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "status-lambda"]).custom_origin_config) == 1
      && length(one([for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "status-s3"]).custom_origin_config) == 0
    )
    error_message = "Only the Function URL origin is a custom origin."
  }
  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior[1].function_association) == 1 && length(aws_cloudfront_distribution.this.ordered_cache_behavior[2].function_association) == 0
    error_message = "A viewer-request function attaches only where the behavior asks to rewrite."
  }
}

run "bad_gateway_unavailable_and_timeout_keep_their_status" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition = (
      toset([for r in aws_cloudfront_distribution.this.custom_error_response : r.error_code]) == toset([502, 503, 504])
      && alltrue([for r in aws_cloudfront_distribution.this.custom_error_response : r.response_code == r.error_code])
    )
    error_message = "Three custom error responses return the real status, so monitors still see the failure."
  }
}

run "no_distribution_without_a_running_instance" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  override_data {
    target = data.aws_instances.app
    values = { ids = [] }
  }

  expect_failures = [data.aws_instance.app]
}

run "root_is_not_redirected_without_a_home_url" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = length(aws_cloudfront_function.home_redirect) == 0 && length(aws_cloudfront_distribution.this.default_cache_behavior[0].function_association) == 0
    error_message = "Without home_url the default behavior runs no function."
  }
}

run "home_url_redirects_from_the_default_behavior_only" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    home_url = "https://example.com/"
  }

  assert {
    condition     = strcontains(aws_cloudfront_function.home_redirect[0].code, "var HOST = \"docs.example.com\";") && strcontains(aws_cloudfront_function.home_redirect[0].code, "var HOME_URL = \"https://example.com/\";")
    error_message = "The function knows the main host and the home url."
  }
  assert {
    condition     = one(aws_cloudfront_distribution.this.default_cache_behavior[0].function_association).event_type == "viewer-request" && length(aws_cloudfront_distribution.this.ordered_cache_behavior[2].function_association) == 0
    error_message = "The redirect runs on viewer requests of the default behavior, and the other behaviors keep their own."
  }
}
