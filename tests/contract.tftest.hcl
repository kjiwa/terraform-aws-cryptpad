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
  suite_css    = "/* suite-kit 1 */\n:root { --bar: 3.5rem; --nav-current: #e0e8f0; }\n"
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

run "storage_limit_defaults_to_one_gib_per_person" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = strcontains(local.config_objects["config.js"], "defaultStorageLimit: 1073741824,")
    error_message = "config.js must set defaultStorageLimit to 1 GiB, or CryptPad caps each drive at 50 MB."
  }
}

run "storage_limit_is_rendered_in_bytes" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  variables {
    storage_limit_mib = 2048
  }

  assert {
    condition     = strcontains(local.config_objects["config.js"], "defaultStorageLimit: 2147483648,")
    error_message = "storage_limit_mib must reach defaultStorageLimit as bytes."
  }
}

run "rejects_a_storage_limit_of_zero" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  variables {
    storage_limit_mib = 0
  }

  expect_failures = [var.storage_limit_mib]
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

run "status_url_is_the_status_page_of_the_main_host" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = output.status_url == "https://docs.example.com/_status/"
    error_message = "status_url must be the main host's /_status/ page."
  }
}

run "error_pages_default_to_a_neutral_title" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = local.error_pages.title == "Docs" && local.error_pages.theme_css == null
    error_message = "Without error_pages the pages take the title and use the bundled theme."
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
    condition     = local.error_pages.title == "Docs" && local.error_pages.theme_css == ":root{--bg:#fff}"
    error_message = "An omitted title follows title, and theme_css is accepted."
  }
}

run "theme_tokens_with_plain_values_colour_both_schemes" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css = "/* --accent: #000000; */ :root { --bg: #fafafa; --surface: #ffffff; --text: #111111; --muted: #666666; --border: #cccccc; --accent: #0a7d4b; --on-accent: #fffffe; --font-body: ui-monospace, monospace; }"
  }

  assert {
    condition     = strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme.less.append"]), "@cryptpad_color_brand: #0a7d4b;") && strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme-dark.less.append"]), "@cryptpad_color_brand: #0a7d4b;") && strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme.less.append"]), "@cp_buttons-primary-text: #fffffe;") && strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme.less.append"]), "@colortheme_font: ui-monospace, monospace;")
    error_message = "A plain token applies to both schemes, a commented-out one is ignored, and --font-body sets the font."
  }
}

run "light_dark_tokens_split_by_scheme" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css = ":root { --bg: light-dark(#fafafa, #101010); --surface: light-dark(#ffffff, #1a1a1a); --text: light-dark(#111111, #eeeeee); --muted: light-dark(#666666, #999999); --border: light-dark(#cccccc, #333333); --accent: light-dark(#0a7d4b, #3ddc91); --on-accent: light-dark(#fffffe, #000001); }"
  }

  assert {
    condition = (
      strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme.less.append"]), "@cryptpad_color_brand: #0a7d4b;")
      && strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme-dark.less.append"]), "@cryptpad_color_brand: #3ddc91;")
      && strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme.less.append"]), "@cryptpad_color_grey_100: #fafafa;")
      && strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme-dark.less.append"]), "@cryptpad_color_grey_950: #101010;")
      && !strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme.less.append"]), "@colortheme_font")
    )
    error_message = "light-dark() gives the first colour to the light theme and the second to the dark one, and the font stays upstream's without --font-body."
  }
}

run "rejects_a_theme_missing_a_token" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css = "/* --accent: #000000; */ :root { --bg: #fafafa; --surface: #ffffff; --text: #111111; --border: #cccccc; --accent: #0a7d4b; --on-accent: #fffffe; --font-body: ui-monospace, monospace; }"
  }

  expect_failures = [var.theme_css]
}

run "rejects_a_theme_with_a_non_hex_token" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css = "/* --accent: #000000; */ :root { --bg: #fafafa; --surface: #ffffff; --text: #111111; --muted: grey; --border: #cccccc; --accent: #0a7d4b; --on-accent: #fffffe; --font-body: ui-monospace, monospace; }"
  }

  expect_failures = [var.theme_css]
}

run "rejects_a_theme_that_sets_a_token_twice" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css = ":root { --bg: #fafafa; --surface: #ffffff; --text: #111111; --muted: #666666; --border: #cccccc; --accent: #0a7d4b; --on-accent: #fffffe; } @media (prefers-color-scheme: dark) { :root { --bg: #000000; } }"
  }

  expect_failures = [var.theme_css]
}

run "theme_without_a_final_semicolon_gets_a_focus_colour" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css = ":root { --bg: #fafafa; --surface: #ffffff; --text: #111111; --muted: #666666; --border: #cccccc; --accent: #0a7d4b; --on-accent: #fffffe }"
  }

  assert {
    condition     = strcontains(local.error_pages.theme_css, "--focus: var(--accent);")
    error_message = "A theme without --focus gives the error pages the accent as their focus ring."
  }
}

run "no_brand_objects_by_default" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = length([for key in keys(local.delivery_objects) : key if startswith(key, "app/customize/")]) == 0
    error_message = "Without theme_css, icon_svg and favicon nothing is delivered to the customize directory."
  }
  assert {
    condition     = base64decode(local.delivery_objects["infra.js"]) == local.config_objects["infra.js"]
    error_message = "Text config is delivered unchanged, as base64."
  }
  assert {
    condition     = local.error_pages.theme_css == null
    error_message = "Without a theme the error pages keep their bundled one."
  }
}

run "icon_and_favicon_are_delivered" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    icon_svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"/>"
    favicon  = { png_base64 = "iVBORw0KGgo=", ico_base64 = "AAABAA==" }
  }

  assert {
    condition     = alltrue([for name in ["CryptPad_logo.svg", "CryptPad_logo_grey.svg", "CryptPad_logo_hero.svg"] : base64decode(local.delivery_objects["app/customize/${name}"]) == var.icon_svg])
    error_message = "All three logos are the icon."
  }
  assert {
    condition     = local.delivery_objects["app/customize/favicon.png"] == "iVBORw0KGgo=" && local.delivery_objects["app/customize/favicon.ico"] == "AAABAA=="
    error_message = "The favicons are delivered byte for byte."
  }
}

run "rejects_an_icon_with_a_script" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    icon_svg = "<svg><Script/></svg>"
  }

  expect_failures = [var.icon_svg]
}

run "rejects_an_icon_with_a_foreign_object" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    icon_svg = "<svg><foreignobject/></svg>"
  }

  expect_failures = [var.icon_svg]
}

run "rejects_an_icon_with_an_event_handler" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    icon_svg = "<svg onLoad=\"x()\"/>"
  }

  expect_failures = [var.icon_svg]
}

run "rejects_a_favicon_that_is_not_base64" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    favicon = { png_base64 = "iVBORw0KGgo=", ico_base64 = "not base64" }
  }

  expect_failures = [var.favicon]
}

run "error_pages_take_the_theme" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css = "/* --accent: #000000; */ :root { --bg: #fafafa; --surface: #ffffff; --text: #111111; --muted: #666666; --border: #cccccc; --accent: #0a7d4b; --on-accent: #fffffe; --font-body: ui-monospace, monospace; }"
  }

  assert {
    condition     = local.error_pages.theme_css == "${var.theme_css}\n:where(:root) { --focus: var(--accent); }\n" && local.error_pages.title == "Docs"
    error_message = "The error pages use the theme, then a focus colour with no specificity, so the theme keeps its own."
  }
}

run "error_pages_theme_overrides_the_derived_one" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    theme_css   = "/* --accent: #000000; */ :root { --bg: #fafafa; --surface: #ffffff; --text: #111111; --muted: #666666; --border: #cccccc; --accent: #0a7d4b; --on-accent: #fffffe; --font-body: ui-monospace, monospace; }"
    error_pages = { theme_css = ":root{--bg:#fff}" }
  }

  assert {
    condition     = local.error_pages.theme_css == ":root{--bg:#fff}"
    error_message = "error_pages.theme_css wins over theme_css."
  }
}

run "rejects_a_namespaced_script_in_the_icon" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    icon_svg = "<svg><s:script/></svg>"
  }

  expect_failures = [var.icon_svg]
}

run "without_a_suite_nothing_is_renamed_or_redirected" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  assert {
    condition     = local.home_url == null && local.error_pages.suite == null && local.error_pages.suite_css == null
    error_message = "Without a suite there is no redirect and no bar."
  }
  assert {
    condition     = length([for key in keys(local.delivery_objects) : key if startswith(key, "app/customize/")]) == 0 && strcontains(local.config_objects["messages.js"], "Choose a CryptPad password")
    error_message = "Without a suite CryptPad keeps its own names and pages."
  }
  assert {
    condition     = strcontains(local.config_objects["config.js"], "removeDonateButton: true")
    error_message = "Donation buttons and the donation popup are always off."
  }
}

run "suite_files_are_delivered" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite = {
      name = "example"
      url  = "https://example.com/"
      apps = [
        { name = "Docs", url = "https://docs.example.com/login/" },
        { name = "Mail", url = "https://mail.example.com/" },
      ]
    }
    theme_css = ":root { --bg: light-dark(#fafafa, #101010); --surface: light-dark(#ffffff, #1a1a1a); --text: light-dark(#111111, #eeeeee); --muted: light-dark(#666666, #999999); --border: light-dark(#cccccc, #333333); --accent: light-dark(#0a7d4b, #3ddc91); --on-accent: light-dark(#fffffe, #000001); --font-body: \"Mono\", monospace; }"
    fonts     = [{ family = "Plex Mono", weight = 400, woff2_base64 = "d09GMgABAAA=" }]
  }

  assert {
    condition     = jsondecode(base64decode(local.delivery_objects["app/customize/suite.json"])) == { name = "example", url = "https://example.com/", title = "Docs", apps = [{ name = "Docs", url = "https://docs.example.com/login/" }, { name = "Mail", url = "https://mail.example.com/" }] }
    error_message = "suite.json carries the suite and the title to the pages and the converge script."
  }
  assert {
    condition     = alltrue([for name in ["suite.js", "suite.less", "suite-404.js"] : contains(keys(local.delivery_objects), "app/customize/${name}")])
    error_message = "The bar, its styles and the not-found page ship with the suite."
  }
  assert {
    condition     = alltrue([for name in ["brand-patches.json", "brand-patch.jq", "brand-messages.jq"] : contains(keys(local.config_objects), "instance/${name}")])
    error_message = "The converge script needs its patch list and filters."
  }
  assert {
    condition     = strcontains(local.config_objects["messages.js"], "Choose a Docs password")
    error_message = "The registration hint names the product by title."
  }
  assert {
    condition     = local.home_url == "https://example.com/"
    error_message = "The root redirects to the suite home."
  }
}

run "suite_reaches_the_error_and_status_pages" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite = {
      name = "example"
      url  = "https://example.com/"
      apps = [
        { name = "Docs", url = "https://docs.example.com/login/" },
        { name = "Mail", url = "https://mail.example.com/" },
      ]
    }
    theme_css = ":root { --bg: light-dark(#fafafa, #101010); --surface: light-dark(#ffffff, #1a1a1a); --text: light-dark(#111111, #eeeeee); --muted: light-dark(#666666, #999999); --border: light-dark(#cccccc, #333333); --accent: light-dark(#0a7d4b, #3ddc91); --on-accent: light-dark(#fffffe, #000001); --font-body: \"Mono\", monospace; }"
    fonts     = [{ family = "Plex Mono", weight = 400, woff2_base64 = "d09GMgABAAA=" }]
  }

  assert {
    condition     = local.error_pages.suite == { name = "example", url = "https://example.com/" } && startswith(local.error_pages.suite_css, "/* suite-kit 1 */") && length(local.error_pages.fonts) == 1
    error_message = "The error pages take the suite's name and home and the kit, and show the bar with the home link only."
  }
  assert {
    condition     = local.status_theme.surface == "light-dark(#fafafa, #101010)" && local.status_theme.card == "light-dark(#ffffff, #1a1a1a)" && local.status_theme["on-surface"] == "light-dark(#111111, #eeeeee)" && local.status_theme.secondary == "light-dark(#0a7d4b, #3ddc91)" && local.status_theme.font == "\"Mono\", monospace"
    error_message = "The status page takes its tokens from theme_css."
  }
}

run "fonts_are_served_and_declared" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite = {
      name = "example"
      url  = "https://example.com/"
      apps = [
        { name = "Docs", url = "https://docs.example.com/login/" },
        { name = "Mail", url = "https://mail.example.com/" },
      ]
    }
    theme_css = ":root { --bg: light-dark(#fafafa, #101010); --surface: light-dark(#ffffff, #1a1a1a); --text: light-dark(#111111, #eeeeee); --muted: light-dark(#666666, #999999); --border: light-dark(#cccccc, #333333); --accent: light-dark(#0a7d4b, #3ddc91); --on-accent: light-dark(#fffffe, #000001); --font-body: \"Mono\", monospace; }"
    fonts     = [{ family = "Plex Mono", weight = 400, woff2_base64 = "d09GMgABAAA=" }]
  }

  assert {
    condition     = local.delivery_objects["app/customize/fonts/plex-mono-400.woff2"] == "d09GMgABAAA="
    error_message = "Font files are delivered byte for byte."
  }
  assert {
    condition     = alltrue([for name in ["font", "loading"] : strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/${name}.less.append"]), "url(\"/customize/fonts/plex-mono-400.woff2\")")])
    error_message = "Apps and the loading screen declare each face."
  }
  assert {
    condition     = strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/loading.less.append"]), "font-family: \"Mono\", monospace !important;")
    error_message = "The loading screen uses the theme font."
  }
  assert {
    condition     = strcontains(base64decode(local.delivery_objects["app/customize/suite-fonts.less"]), "url(\"/customize/fonts/plex-mono-400.woff2\")") && strcontains(base64decode(local.delivery_objects["app/customize/suite.less"]), "@import \"/customize/suite-fonts.less\";")
    error_message = "Every page with the suite bar declares each face."
  }
  assert {
    condition     = strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/colortheme-dark.less.append"]), "@suite_surface: #1a1a1a;")
    error_message = "The bar takes its colours from the theme."
  }
}

run "the_kit_is_delivered_beside_the_suite" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite = {
      name = "example"
      url  = "https://example.com/"
      apps = [{ name = "Docs", url = "https://docs.example.com/login/" }]
    }
    theme_css = ":root { --bg: light-dark(#fafafa, #101010); --surface: light-dark(#ffffff, #1a1a1a); --text: light-dark(#111111, #eeeeee); --muted: light-dark(#666666, #999999); --border: light-dark(#cccccc, #333333); --accent: light-dark(#0a7d4b, #3ddc91); --on-accent: light-dark(#fffffe, #000001); }"
  }

  assert {
    condition     = base64decode(local.delivery_objects["app/customize/suite-kit.css"]) == var.suite_css
    error_message = "The kit reaches the instance byte for byte."
  }
  assert {
    condition     = strcontains(base64decode(local.delivery_objects["app/customize/suite.less"]), "@import (inline) \"/customize/suite-kit.css\";")
    error_message = "The stylesheet takes the kit in whole."
  }
  assert {
    condition     = strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/variables.less.append"]), "@variables_radius")
    error_message = "The scale reaches CryptPad's own variables."
  }
}

run "a_suite_without_a_theme_takes_the_kit_scale" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite = {
      name = "example"
      url  = "https://example.com/"
      apps = [{ name = "Docs", url = "https://docs.example.com/login/" }]
    }
  }

  assert {
    condition     = alltrue([for file in ["colortheme.less", "colortheme-dark.less"] : base64decode(local.delivery_objects["app/customize/src/less2/include/${file}.append"]) == "@colortheme_app-font-size: 0.875rem;\n"])
    error_message = "Without a theme the apps still take the kit's control text size, and nothing else."
  }
}

run "rejects_a_suite_without_the_kit" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite     = { name = "example", url = "https://example.com/", apps = [{ name = "Docs", url = "https://docs.example.com/login/" }] }
    suite_css = null
  }

  expect_failures = [var.suite_css]
}

run "rejects_a_kit_of_another_version" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite_css = "/* suite-kit 2 */\n"
  }

  expect_failures = [var.suite_css]
}

run "rejects_a_kit_without_the_sidebar_row_colours" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite_css = "/* suite-kit 1 */\n:root { --bar: 3.5rem; }\n"
  }

  expect_failures = [var.suite_css]
}

run "rejects_a_plaintext_suite_url" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite = { name = "example", url = "http://example.com/" }
  }

  expect_failures = [var.suite]
}

run "rejects_a_fragment_in_the_suite_home" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    suite = { name = "example", url = "https://example.com/#home" }
  }

  expect_failures = [var.suite]
}

run "rejects_a_title_with_markup" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    title = "<b>Docs</b>"
  }

  expect_failures = [var.title]
}

run "rejects_a_font_family_with_a_quote" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    fonts = [{ family = "a\"b", weight = 400, woff2_base64 = "AAAA" }]
  }

  expect_failures = [var.fonts]
}

run "rejects_a_suite_home_on_the_documents_host" {
  command = plan

  variables {
    suite = { name = "example", url = "https://docs.example.com/", apps = [{ name = "Docs", url = "https://docs.example.com/login/" }] }
  }

  expect_failures = [var.suite]
}

run "rejects_a_suite_with_no_way_back_to_the_documents" {
  command = plan

  variables {
    suite = { name = "example", url = "https://example.com/", apps = [{ name = "Mail", url = "https://mail.example.com/" }] }
  }

  expect_failures = [var.suite]
}

run "the_loading_logo_has_a_height" {
  command = plan
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  variables {
    icon_svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"/>"
  }

  assert {
    condition     = strcontains(base64decode(local.delivery_objects["app/customize/src/less2/include/loading.less.append"]), ".cp-loading-logo img { height: 60px; }")
    error_message = "An icon with only a viewBox needs a height, so its flex row counts its width."
  }
}
