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
}
