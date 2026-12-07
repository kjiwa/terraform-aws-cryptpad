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

run "sso_drive_key_required" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  variables {
    sso_drive_key = "required"
  }

  assert {
    condition = (
      jsondecode(local.config_objects["sso.base.json"]).cpPassword == true
      && jsondecode(local.config_objects["sso.base.json"]).forceCpPassword == true
    )
    error_message = "The required mode sets cpPassword true and forceCpPassword true."
  }
  assert {
    condition     = strcontains(local.config_objects["messages.js"], "ssoauth_form_hint_register")
    error_message = "Only required mode replaces the registration hint, and the other modes leave CryptPad's own text."
  }
  assert {
    condition     = strcontains(local.config_objects["messages.js"], "return Messages;")
    error_message = "Every mode renders a module that returns the translations, so CryptPad can load it."
  }
}

run "sso_drive_key_optional" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  variables {
    sso_drive_key = "optional"
  }

  assert {
    condition = (
      jsondecode(local.config_objects["sso.base.json"]).cpPassword == true
      && jsondecode(local.config_objects["sso.base.json"]).forceCpPassword == false
    )
    error_message = "The optional mode sets cpPassword true and forceCpPassword false."
  }
  assert {
    condition     = !strcontains(local.config_objects["messages.js"], "ssoauth_form_hint_register")
    error_message = "Only required mode replaces the registration hint, and the other modes leave CryptPad's own text."
  }
  assert {
    condition     = strcontains(local.config_objects["messages.js"], "return Messages;")
    error_message = "Every mode renders a module that returns the translations, so CryptPad can load it."
  }
}

run "sso_drive_key_off" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  variables {
    sso_drive_key = "off"
  }

  assert {
    condition = (
      jsondecode(local.config_objects["sso.base.json"]).cpPassword == false
      && jsondecode(local.config_objects["sso.base.json"]).forceCpPassword == false
    )
    error_message = "The off mode sets cpPassword false and forceCpPassword false."
  }
  assert {
    condition     = !strcontains(local.config_objects["messages.js"], "ssoauth_form_hint_register")
    error_message = "Only required mode replaces the registration hint, and the other modes leave CryptPad's own text."
  }
  assert {
    condition     = strcontains(local.config_objects["messages.js"], "return Messages;")
    error_message = "Every mode renders a module that returns the translations, so CryptPad can load it."
  }
}

run "sso_drive_key_rejects_unknown_modes" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  variables {
    sso_drive_key = "sometimes"
  }

  expect_failures = [var.sso_drive_key]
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

run "rejects_a_memory_bound_that_is_not_a_power_of_two" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    memory_mib = { min = 1500, max = 8192 }
  }

  expect_failures = [var.memory_mib]
}

run "rejects_a_memory_floor_above_the_ceiling" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    memory_mib = { min = 4096, max = 2048 }
  }

  expect_failures = [var.memory_mib]
}

run "memory_bounds_default_to_micro_through_large" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = var.memory_mib.min == 1024 && var.memory_mib.max == 8192
    error_message = "The default bounds span t4g.micro to t4g.large."
  }
}

run "admin_keys_are_rendered_into_the_server_config" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    admin_keys = ["[admin@docs.example.com/AAAA=]"]
  }

  assert {
    condition     = strcontains(local.config_objects["config.js"], "adminKeys: [\"[admin@docs.example.com/AAAA=]\"],")
    error_message = "admin_keys must reach adminKeys in config.js."
  }
}

run "no_admin_keys_by_default" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = strcontains(local.config_objects["config.js"], "adminKeys: [],")
    error_message = "adminKeys is empty unless admin_keys is set."
  }
}

run "keel_memory_fit_check_is_delivered" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = contains(keys(local.config_objects), "instance/keel-memory-fit-check.sh") && contains(keys(local.config_objects), "instance/cryptpad-fit-watchdog.timer")
    error_message = "The fit check and the watchdog units ship in the delivery bucket."
  }
}

run "memory_floor_function_is_named_for_the_stack" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = local.memory_floor_function == "${var.name}-memory-floor"
    error_message = "The function name derives from the stack name."
  }
}

run "launch_url_is_the_login_page_of_the_main_host" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = output.launch_url == "https://docs.example.com/login/"
    error_message = "launch_url must be the main host's /login/ page."
  }
}

run "error_pages_default_to_a_neutral_title" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = var.error_pages.title == "Documents" && var.error_pages.theme_css == null
    error_message = "Without error_pages the pages are titled Documents and use the bundled theme."
  }
}

run "error_pages_accept_a_partial_object" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  variables {
    error_pages = { theme_css = ":root{--bg:#fff}" }
  }

  assert {
    condition     = var.error_pages.title == "Documents" && var.error_pages.theme_css == ":root{--bg:#fff}"
    error_message = "An omitted title keeps the default, and theme_css is accepted."
  }
}
