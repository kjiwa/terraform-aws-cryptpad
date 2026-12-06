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
  mock_data "aws_availability_zones" {
    defaults = { names = ["ca-central-1a", "ca-central-1b"] }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { value = "ami-0123456789abcdef0", insecure_value = "ami-0123456789abcdef0" }
  }
}

mock_provider "aws" {
  alias = "us_east_1"
}

override_resource {
  target          = module.edge.aws_acm_certificate_validation.this
  override_during = plan
  values = {
    certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/11111111-aaaa-bbbb-cccc-dddddddddddd"
  }
}

variables {
  hosts = {
    main    = "docs.example.com"
    sandbox = "docs-sandbox.example.com"
  }
  oidc = {
    issuer       = "https://cognito-idp.ca-central-1.amazonaws.com/ca-central-1_example"
    client_id    = "exampleclientid"
    user_pool_id = "ca-central-1_example"
  }
  node_version = "24.11.1"
  alarm_email  = "alerts@example.com"
}

run "single_sign_on_is_mandatory_and_carries_no_secret" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition = (
      jsondecode(local.config_objects["sso.base.json"]).forceCpPassword == true
      && jsondecode(local.config_objects["sso.base.json"]).enforced == true
      && jsondecode(local.config_objects["sso.base.json"]).list[0].username_claim == "cognito:username"
    )
    error_message = "Every account needs its own CryptPad password and registration is single sign-on only, so the server never holds a usable seed."
  }
  assert {
    condition     = !contains(keys(jsondecode(local.config_objects["sso.base.json"]).list[0]), "client_secret")
    error_message = "The client secret is read from the identity provider on the instance, never rendered into the delivery bucket."
  }
}

run "both_hosts_are_origins_on_one_port" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = strcontains(local.config_objects["infra.js"], "https://docs.example.com") && strcontains(local.config_objects["infra.js"], "https://docs-sandbox.example.com") && !strcontains(local.config_objects["infra.js"], "httpSafePort: ")
    error_message = "The main and sandbox origins are rendered without a separate sandbox port, so one listener serves both."
  }
}

run "build_and_instance_files_are_delivered" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = contains(keys(local.config_objects), "instance/cryptpad-converge.sh") && contains(keys(local.config_objects), "instance/cryptpad.service")
    error_message = "The converge script and the service unit ship in the delivery bucket."
  }
}

run "rejects_sandbox_equal_to_main" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    hosts = { main = "docs.example.com", sandbox = "docs.example.com" }
  }

  expect_failures = [var.hosts]
}

run "rejects_a_non_https_issuer" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    oidc = { issuer = "http://idp.example.com", client_id = "x", user_pool_id = "p" }
  }

  expect_failures = [var.oidc]
}

run "rejects_an_x86_instance_type" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    instance_types = ["t3.small"]
  }

  expect_failures = [var.instance_types]
}
