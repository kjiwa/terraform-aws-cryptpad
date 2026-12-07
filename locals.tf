locals {
  app_port = 3000

  # A name, not the module's output: compute needs it to grant the invoke.
  memory_floor_function = "${var.name}-memory-floor"

  # The data volume is mounted here by the instance's boot script.
  data_dir = "/var/lib/cryptpad"

  # The vendored keel checks ship beside the instance files and install as
  # keel-rightsize-check and keel-memory-fit-check.
  instance_files = merge(
    {
      for file in fileset("${path.module}/build/app/instance", "*") :
      "instance/${file}" => file("${path.module}/build/app/instance/${file}")
    },
    {
      "instance/keel-rightsize-check.sh"  = file("${path.module}/scripts/keel/rightsize-check.sh")
      "instance/keel-memory-fit-check.sh" = file("${path.module}/scripts/keel/memory-fit-check.sh")
    },
  )

  sso_drive_key_flags = {
    required = { cpPassword = true, forceCpPassword = true }
    optional = { cpPassword = true, forceCpPassword = false }
    off      = { cpPassword = false, forceCpPassword = false }
  }

  # The OIDC client secret is not rendered: the converge script reads it from
  # Cognito and adds it to sso.base.json to produce the plugin's sso.js.
  sso_base = {
    enabled         = true
    enforced        = true
    cpPassword      = local.sso_drive_key_flags[var.sso_drive_key].cpPassword
    forceCpPassword = local.sso_drive_key_flags[var.sso_drive_key].forceCpPassword
    list = [{
      name           = var.oidc.provider_name
      type           = "oidc"
      url            = var.oidc.issuer
      client_id      = var.oidc.client_id
      username_claim = "cognito:username"
      username_scope = "profile"
    }]
  }

  config_objects = merge(local.instance_files, {
    "infra.js" = templatefile("${path.module}/templates/infra.js.tftpl", {
      origin         = "https://${var.hosts.main}"
      sandbox_origin = "https://${var.hosts.sandbox}"
      port           = local.app_port
    })
    "config.js" = templatefile("${path.module}/templates/config.js.tftpl", {
      data_dir    = local.data_dir
      enforce_mfa = var.enforce_mfa
      admin_keys  = var.admin_keys
    })
    "messages.js" = templatefile("${path.module}/templates/messages.js.tftpl", {
      override_register_hint = var.sso_drive_key == "required"
    })
    "sso.base.json" = jsonencode(local.sso_base)
  })

  # Comments go first so a commented-out declaration is not read.
  theme_declarations = regexall("--([A-Za-z0-9_-]+)\\s*:\\s*([^;{}]+)", var.theme_css == null ? "" : replace(var.theme_css, "/(?s)/\\*.*?\\*//", ""))
  theme_tokens       = { for name, values in { for d in local.theme_declarations : d[0] => trimspace(d[1])... } : name => values[length(values) - 1] }

  # A plain colour has one match and serves both schemes; light-dark() has two.
  theme_colors = {
    for scheme, index in { light = 0, dark = 1 } : scheme => {
      for name in ["bg", "surface", "text", "muted", "border", "accent", "on-accent"] :
      name => try(element(regexall("#[0-9a-fA-F]{6}", local.theme_tokens[name]), index), "")
    }
  }

  # Keyed by path under the instance's customize directory, base64 content. The
  # converge script appends each .less.append to the bundle's file.
  brand_files = merge(
    {
      for file, scheme in { "colortheme.less" = "light", "colortheme-dark.less" = "dark" } :
      "src/less2/include/${file}.append" => base64encode(templatefile("${path.module}/templates/colortheme.less.tftpl", {
        scheme = scheme
        color  = local.theme_colors[scheme]
        font   = lookup(local.theme_tokens, "font-body", null)
      })) if var.theme_css != null
    },
    {
      for file in ["CryptPad_logo.svg", "CryptPad_logo_grey.svg", "CryptPad_logo_hero.svg"] :
      file => base64encode(var.icon_svg) if var.icon_svg != null
    },
    {
      for type in ["png", "ico"] :
      "favicon.${type}" => var.favicon["${type}_base64"] if var.favicon != null
    },
  )

  # Base64 because the favicons are not UTF-8.
  delivery_objects = merge(
    { for name, content in local.config_objects : name => base64encode(content) },
    { for name, content in local.brand_files : "app/customize/${name}" => content },
  )

  # The error pages name two tokens differently, and need a focus colour.
  error_page_aliases = join(" ", concat(
    ["--fg: var(--text);", "--accent-fg: var(--on-accent);"],
    contains(keys(local.theme_tokens), "focus") ? [] : ["--focus: var(--accent);"],
  ))
  error_pages = {
    title     = var.error_pages.title
    theme_css = var.error_pages.theme_css != null || var.theme_css == null ? var.error_pages.theme_css : "${var.theme_css}\n:root { ${local.error_page_aliases} }\n"
  }
}
