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

run "config_names_the_page_after_the_title" {
  command = plan

  assert {
    condition     = strcontains(local.config_js, "title: \"Docs status\"") && strcontains(local.config_js, "suite: null")
    error_message = "Without a suite the page is titled and shows no bar."
  }
}

run "fonts_add_their_paths" {
  command = plan
  variables {
    fonts     = [{ family = "Plex Mono", weight = 400, woff2_base64 = "d09GMgABAAA=" }]
    suite     = { name = "example", url = "https://example.com/" }
    suite_css = "/* suite-kit 1 */\n"
    theme     = { surface = "#fafafa" }
  }

  assert {
    condition     = toset([for b in output.behaviors : b.path_pattern]) == toset(["/_status", "/_status/", "/_status/config.js", "/_status/icon.svg", "/_status/fonts/plex-mono-400.woff2", "/_status/suite.css", "/_status/data", "/_status/series", "/_status/public"])
    error_message = "Each font and the kit are one more exact path."
  }
  assert {
    condition     = strcontains(local.config_js, "\"surface\":\"#fafafa\"") && strcontains(local.config_js, "\"url\":\"https://example.com/\"")
    error_message = "The config carries the suite and the theme tokens."
  }
}

run "the_kit_is_served_beside_the_config" {
  command = plan
  variables {
    suite     = { name = "example", url = "https://example.com/" }
    suite_css = "/* suite-kit 1 */\n"
  }

  assert {
    condition     = contains([for b in output.behaviors : b.path_pattern], "/_status/suite.css") && !contains([for b in output.behaviors : b.path_pattern], "/_status/fonts/plex-mono-400.woff2")
    error_message = "suite_css adds the kit's own exact path and nothing else."
  }
}
