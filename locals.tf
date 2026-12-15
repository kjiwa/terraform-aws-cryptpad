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

      storage_limit_bytes = var.storage_limit_mib * 1024 * 1024
    })
    "messages.js" = templatefile("${path.module}/templates/messages.js.tftpl", {
      override_register_hint = var.sso_drive_key == "required"
      product                = var.suite == null ? "CryptPad" : var.title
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

  font_files = {
    for font in var.fonts :
    "fonts/${replace(lower(font.family), "/[^a-z0-9]+/", "-")}-${font.weight}.woff2" => font
  }
  font_faces = join("", [
    for file, font in local.font_files :
    "@font-face { font-family: \"${font.family}\"; font-weight: ${font.weight}; font-display: swap; src: url(\"/customize/${file}\") format(\"woff2\"); }\n"
  ])
  # The loading screen sets its own font and loads before the apps' stylesheets.
  loading_font = contains(keys(local.theme_tokens), "font-body") ? "#cp-loading { font-family: ${local.theme_tokens["font-body"]} !important; }\n" : ""

  # An SVG with no size of its own adds no width to the logo's flex row, which then sits off centre.
  loading_logo = var.icon_svg == null ? "" : "#cp-loading .cp-loading-logo img { height: 60px; }\n"

  # CryptPad's LESS variables cannot read custom properties, so they restate the
  # kit's control text size and radius. tests/chrome holds the result to the kit.
  kit_scale = { control_text = "0.875rem", radius = "0.5rem" }

  # Keyed by path under the instance's customize directory, base64 content. The
  # converge script appends each .less.append to the bundle's file.
  brand_files = merge(
    {
      for file, scheme in { "colortheme.less" = "light", "colortheme-dark.less" = "dark" } :
      "src/less2/include/${file}.append" => base64encode(join("", [
        var.theme_css == null ? "" : templatefile("${path.module}/templates/colortheme.less.tftpl", {
          scheme  = scheme
          color   = local.theme_colors[scheme]
          focus   = try(element(regexall("#[0-9a-fA-F]{6}", local.theme_tokens["focus"]), scheme == "light" ? 0 : 1), local.theme_colors[scheme]["accent"])
          font    = lookup(local.theme_tokens, "font-body", null)
          display = lookup(local.theme_tokens, "font-display", null)
          radius  = lookup(local.theme_tokens, "radius", null)
        }),
        var.suite == null ? "" : "@colortheme_app-font-size: ${local.kit_scale.control_text};\n",
      ])) if var.theme_css != null || var.suite != null
    },
    {
      for file, content in {
        "font.less"    = local.font_faces
        "loading.less" = "${local.font_faces}${local.loading_font}${local.loading_logo}"
      } : "src/less2/include/${file}.append" => base64encode(content) if content != ""
    },
    { for file, font in local.font_files : file => font.woff2_base64 },
    {
      for file in ["CryptPad_logo.svg", "CryptPad_logo_grey.svg", "CryptPad_logo_hero.svg"] :
      file => base64encode(var.icon_svg) if var.icon_svg != null
    },
    {
      for type in ["png", "ico"] :
      "favicon.${type}" => var.favicon["${type}_base64"] if var.favicon != null
    },
    {
      for file in fileset("${path.module}/build/app/customize", "*") :
      file => filebase64("${path.module}/build/app/customize/${file}") if var.suite != null
    },
    { for file in ["suite-kit.css"] : file => base64encode(var.suite_css) if var.suite != null },
    # The kit's control size for CryptPad's own buttons and corners.
    {
      for file in ["src/less2/include/variables.less.append"] :
      file => base64encode("@variables_radius: ${lookup(local.theme_tokens, "radius", local.kit_scale.radius)};\n@variables_button-font-size: ${local.kit_scale.control_text};\n") if var.suite != null
    },
    # suite.less also styles pages that load none of the apps' stylesheets.
    {
      for file in ["suite-fonts.less"] :
      file => base64encode("// The suite's font faces.\n${local.font_faces}") if var.suite != null
    },
    {
      for file in ["suite.json"] :
      file => base64encode(jsonencode(merge(var.suite, { title = var.title }))) if var.suite != null
    },
  )

  # Base64 because the favicons and fonts are not UTF-8.
  delivery_objects = merge(
    { for name, content in local.config_objects : name => base64encode(content) },
    { for name, content in local.brand_files : "app/customize/${name}" => content },
  )

  home_url = try(var.suite.url, null)

  error_pages = {
    title = coalesce(var.error_pages.title, var.title)
    # The pages need --focus, which theme_css may leave out and may replace.
    theme_css = var.error_pages.theme_css != null || var.theme_css == null ? var.error_pages.theme_css : "${var.theme_css}\n:where(:root) { --focus: var(--accent); }\n"
    suite     = var.suite == null ? null : { name = var.suite.name, url = var.suite.url }
    suite_css = var.suite == null ? null : var.suite_css
    icon_svg  = var.icon_svg
    fonts     = var.fonts
  }

  # The status page's token names, with theme_css values passed through, so
  # light-dark() still follows the visitor's scheme.
  status_theme = {
    for token, name in {
      "surface"      = "bg"
      "card"         = "surface"
      "on-surface"   = "text"
      "muted"        = "muted"
      "border"       = "border"
      "secondary"    = "accent"
      "on-secondary" = "on-accent"
      "chart-1"      = "accent"
      "font"         = "font-body"
    } : token => local.theme_tokens[name] if contains(keys(local.theme_tokens), name)
  }
}
