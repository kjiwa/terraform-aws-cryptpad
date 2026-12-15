variable "name" {
  description = "Prefix for resource names, and the Project tag value the instance, its IAM conditions and the repoint Lambda key on."
  type        = string
  default     = "cryptpad"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,23}$", var.name))
    error_message = "name must be lowercase letters, digits and hyphens, start with a letter and have at most 24 characters, because it prefixes names with tight length limits such as IAM roles and the delivery bucket."
  }
}

variable "hosts" {
  description = "Fully qualified hostnames CryptPad serves: the main origin and the sandbox origin it isolates untrusted content on. The sandbox must be a different hostname, and one certificate covers both."
  type = object({
    main    = string
    sandbox = string
  })

  validation {
    condition     = alltrue([for host in values(var.hosts) : can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9]$", host))]) && var.hosts.main != var.hosts.sandbox
    error_message = "hosts.main and hosts.sandbox must be different lowercase hostnames, because CryptPad's security model depends on serving untrusted documents from an origin other than the main one."
  }
}

variable "oidc" {
  description = "OIDC client CryptPad signs people in with. issuer is the identity provider's issuer URL, client_id its app client and user_pool_id the Cognito pool the instance reads the client secret from at boot, so no secret passes through this module's inputs."
  type = object({
    provider_name = optional(string, "Single sign-on")
    issuer        = string
    client_id     = string
    user_pool_id  = string
  })

  validation {
    condition     = startswith(var.oidc.issuer, "https://")
    error_message = "oidc.issuer must be an https:// URL, because OpenID Connect discovery over an unencrypted link lets anyone on the path substitute the signing keys."
  }
}

variable "cryptpad_version" {
  description = "CryptPad git tag the build installs."
  type        = string
  default     = "2026.10.2"
}

variable "sso_plugin_version" {
  description = "cryptpad/sso git tag the build installs. It must support the CryptPad version."
  type        = string
  default     = "1.0.0"
}

variable "sso_drive_key" {
  description = "Whether sign-in needs a personal CryptPad password: required (the default, so the server holds nothing that opens a drive), optional, or off (the server holds a per-account seed that opens the drive)."
  type        = string
  default     = "required"

  validation {
    condition     = contains(["required", "optional", "off"], var.sso_drive_key)
    error_message = "sso_drive_key must be one of required, optional or off, because those are the only modes the CryptPad single sign-on plugin's password settings can express."
  }
}

variable "node_version" {
  description = "Node.js release the bundle ships, which must satisfy the engines CryptPad declares for cryptpad_version."
  type        = string
}

variable "memory_mib" {
  description = "Bounds in MiB on the instance's memory, each a power of two. The group launches the cheapest arm64 Graviton type with at least the current floor, and the fit watchdog moves the floor between min and max as measured memory use demands, replacing the instance each time. The default spans t4g.micro to t4g.large."
  type = object({
    min = number
    max = number
  })
  default = {
    min = 1024
    max = 8192
  }

  validation {
    condition     = alltrue([for bound in [var.memory_mib.min, var.memory_mib.max] : contains([for k in range(9, 21) : pow(2, k)], bound)])
    error_message = "memory_mib.min and memory_mib.max must each be a power of two of at least 512, because the fit watchdog doubles and halves the floor."
  }

  validation {
    condition     = var.memory_mib.min <= var.memory_mib.max
    error_message = "memory_mib.min must not exceed memory_mib.max."
  }
}

variable "admin_keys" {
  description = "Public signing keys of CryptPad administrators, rendered into adminKeys. A key is shown in the user's Settings after a first sign-in."
  type        = list(string)
  default     = []
}

variable "spot_enabled" {
  description = "Run the instance on Spot. False runs it On-Demand, at roughly three times the price and without reclaim outages."
  type        = bool
  default     = true
}

variable "ami_id" {
  description = "Pins the arm64 AMI by ID, which stops the AMI updater from moving it. Null follows the latest Amazon Linux 2023 image."
  type        = string
  default     = null
}

variable "ami_max_age_days" {
  description = "Age in days past which the running instance's AMI makes the AMI updater replace the instance, once a newer one is targeted. The replacement is an outage of several minutes. Ignored with ami_id."
  type        = number
  default     = 14

  validation {
    condition     = var.ami_max_age_days >= 0
    error_message = "ami_max_age_days must not be negative."
  }
}

variable "rightsize_schedule" {
  description = "systemd OnCalendar expression for the rightsize watchdog, which replaces the instance when the cheapest eligible Spot pool costs at most 75% of the current type's price. Spot only."
  type        = string
  default     = "*-*-* 09:00:00 UTC"

  validation {
    condition     = can(regex("^[A-Za-z0-9 :*,./_+-]+$", var.rightsize_schedule))
    error_message = "rightsize_schedule must be a systemd OnCalendar expression (see systemd.time(7)) of letters, digits, spaces and : * , . / _ + - only, because it is written into the boot script."
  }
}

variable "rightsize_min_uptime_hours" {
  description = "Minimum instance uptime before the rightsize watchdog may force a replacement, which bounds churn."
  type        = number
  default     = 3

  validation {
    condition     = var.rightsize_min_uptime_hours == floor(var.rightsize_min_uptime_hours) && var.rightsize_min_uptime_hours >= 1
    error_message = "rightsize_min_uptime_hours must be a whole number of hours, at least 1."
  }
}

variable "data_volume_size_gib" {
  description = "Size in GiB of the encrypted EBS volume holding every user's data. It cannot shrink, and growing it is an online operation."
  type        = number
  default     = 10

  validation {
    condition     = var.data_volume_size_gib >= 4 && var.data_volume_size_gib == floor(var.data_volume_size_gib)
    error_message = "data_volume_size_gib must be a whole number of at least 4, because CryptPad's code and data directories need that much headroom."
  }
}

variable "storage_limit_mib" {
  description = "Quota in MiB of each person's and each team's drive, rendered into defaultStorageLimit. A default limit set in the admin panel overrides it."
  type        = number
  default     = 1024

  validation {
    condition     = var.storage_limit_mib >= 1 && var.storage_limit_mib == floor(var.storage_limit_mib)
    error_message = "storage_limit_mib must be a whole number of at least 1."
  }
}

variable "data_volume_snapshot_id" {
  description = "Snapshot to create the data volume from when a deployment is first applied, for rebuilding from a backup. A live deployment restores as docs/restore.md describes. Null creates an empty volume."
  type        = string
  default     = null
}

variable "backup" {
  description = "Backup of the data volume through one AWS Backup plan: local, cross_region, cross_account or disabled. See the keel data-volume module for each mode."
  type = object({
    mode                  = optional(string, "local")
    schedule              = optional(string, "cron(0 3 * * ? *)")
    retention_days        = optional(number, 7)
    remote_retention_days = optional(number, 0)
    account_id            = optional(string)
    dest_vault_name       = optional(string)
  })
  default = {}

  validation {
    condition     = contains(["local", "cross_region", "cross_account", "disabled"], var.backup.mode)
    error_message = "backup.mode must be one of local, cross_region, cross_account or disabled."
  }

  validation {
    condition     = var.backup.mode != "cross_account" || can(regex("^[0-9]{12}$", var.backup.account_id))
    error_message = "backup.mode cross_account requires backup.account_id, a 12-digit AWS account ID, because Backup copies each recovery point into that account's vault."
  }
}

variable "backup_region" {
  description = "Destination region for off-site backup copies. The replica vault exists there only under cross_region."
  type        = string
  default     = "us-east-2"
}

variable "alarm_email" {
  description = "Address that receives the operational alarms: site down and recovered, backup failures, the AMI updater and the watchdogs. Confirm the SNS subscription from the email after the first apply."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9._%+-]+@([a-z0-9-]+\\.)+[a-z]{2,}$", var.alarm_email))
    error_message = "alarm_email must be a plain email address."
  }
}

variable "enforce_mfa" {
  description = "Ask every user for a TOTP code at login, through CryptPad's mandatory two-factor setting. Whether it applies to sign-ins through the identity provider is unverified, so leave it off unless a test shows it does."
  type        = bool
  default     = false
}

variable "error_pages" {
  description = "Title and optional stylesheet (theme_css) of the 502, 503 and 504 pages CloudFront serves while the instance is down. An omitted title follows title."
  type = object({
    title     = optional(string)
    theme_css = optional(string)
  })
  default = {}
}

variable "title" {
  description = "Name of this application, on the error and status pages and, with a suite, in place of CryptPad's."
  type        = string
  default     = "Docs"

  validation {
    condition     = can(regex("^[^<>&\"'`$\\\\{}\\n]{1,40}$", var.title))
    error_message = "title must be 1 to 40 characters without markup, quotes, backslashes, braces or $, because it is written into pages and scripts."
  }
}

variable "suite" {
  description = "Suite CryptPad belongs to (object): its name, its home url, and the apps listed after Home in the order given; every url is an https:// URL and the home url has no #. It adds the app switcher, names the instance, sends sign-out and the root to the home url and replaces CryptPad's names. null keeps CryptPad as it ships."
  type = object({
    name = string
    url  = string
    apps = optional(list(object({
      name = string
      url  = string
    })), [])
  })
  default = null

  validation {
    condition = var.suite == null || try(alltrue([
      can(regex("^https://[^/\\s#][^\\s#]*$", var.suite.url)),
      alltrue([for url in var.suite.apps[*].url : can(regex("^https://[^/\\s]\\S*$", url))]),
    ]), false)
    error_message = "Every suite url must be an https:// URL and the home url must have no #, because a path stays inside CryptPad and sign-out appends its own fragment."
  }

  validation {
    condition     = var.suite == null || try(split("/", var.suite.url)[2] != var.hosts.main, false)
    error_message = "The suite home url must be on another host than hosts.main, because that host's root redirects to it."
  }

  validation {
    condition     = var.suite == null || try(anytrue([for url in var.suite.apps[*].url : startswith(url, "https://${var.hosts.main}/login/") || startswith(url, "https://${var.hosts.main}/drive/")]), false)
    error_message = "One suite app must point at /login/ or /drive/ on hosts.main, because the toolbar's way back to the documents is that switcher entry."
  }

  validation {
    condition     = var.suite == null || try(alltrue([for name in concat([var.suite.name], var.suite.apps[*].name) : length(name) > 0]), false)
    error_message = "The suite and every app in it need a name, because the bar shows it."
  }
}

variable "suite_css" {
  description = "The suite kit stylesheet (string) that sizes the toolbar, menus, buttons and gate pages; its first line must be /* suite-kit 1 */ and it must declare --nav-current, as the kit of passkey-portal v0.12.0 or later does. Required with suite."
  type        = string
  default     = null

  validation {
    condition     = var.suite_css == null || startswith(var.suite_css, "/* suite-kit 1 */")
    error_message = "suite_css must start with the line /* suite-kit 1 */, because that line names the kit version the toolbar and pages are written for."
  }

  validation {
    condition     = var.suite_css == null || can(regex("--nav-current:", var.suite_css))
    error_message = "suite_css must declare --nav-current, because the sidebar rows take their colours from the kit."
  }

  validation {
    condition     = var.suite == null || var.suite_css != null
    error_message = "suite_css is required when suite is set, because the toolbar, menus and gate pages take their styles from the kit."
  }
}

variable "fonts" {
  description = "Web fonts CryptPad, the error pages and the status page serve and declare (list of objects); theme_css names the families it uses."
  type = list(object({
    family       = string
    weight       = number
    woff2_base64 = string
  }))
  default  = []
  nullable = false

  validation {
    condition     = alltrue([for font in var.fonts : can(regex("^[A-Za-z0-9 ._-]{1,40}$", font.family))])
    error_message = "Every fonts family must be 1 to 40 letters, digits, spaces, dots, underscores and hyphens, because it is written into a stylesheet and a file name."
  }

  validation {
    condition     = alltrue([for font in var.fonts : contains([100, 200, 300, 400, 500, 600, 700, 800, 900], font.weight)])
    error_message = "Every fonts weight must be a multiple of 100 from 100 to 900, because each file declares one static weight."
  }

  validation {
    condition     = alltrue([for font in var.fonts : can(regex("^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$", font.woff2_base64)) && length(font.woff2_base64) > 0])
    error_message = "Every fonts woff2_base64 must be non-empty valid base64, because it is uploaded as the file's bytes."
  }

  validation {
    condition     = length(distinct([for font in var.fonts : "${replace(lower(font.family), "/[^a-z0-9]+/", "-")}-${font.weight}"])) == length(var.fonts)
    error_message = "No two fonts entries may share a family and weight, because they would be served from the same file."
  }
}

variable "theme_css" {
  description = "Stylesheet whose :root colour tokens, and optional --font-body, --font-display, --focus and --radius, restyle CryptPad, the error pages and the status page. Null keeps the stock themes."
  type        = string
  default     = null

  validation {
    condition = var.theme_css == null || alltrue([
      for name in ["bg", "surface", "text", "muted", "border", "accent", "on-accent"] :
      can(regex(
        "^(#[0-9a-fA-F]{6}|light-dark\\(\\s*#[0-9a-fA-F]{6}\\s*,\\s*#[0-9a-fA-F]{6}\\s*\\))\\s*$",
        one(regexall("--${name}\\s*:\\s*([^;{}]*)", replace(var.theme_css, "/(?s)/\\*.*?\\*//", "")))[0]
      ))
    ])
    error_message = "theme_css must set --bg, --surface, --text, --muted, --border, --accent and --on-accent exactly once, to #rrggbb or light-dark(#rrggbb, #rrggbb): CryptPad's colour ramps are computed from them, and selectors are not read."
  }
}

variable "icon_svg" {
  description = "SVG markup for the CryptPad logos, the suite bar and the error and status page icons. Null keeps the stock ones."
  type        = string
  default     = null

  validation {
    condition     = var.icon_svg == null || !can(regex("(?i)<([\\w.-]+:)?(script|foreignObject)|javascript:|\\son\\w+\\s*=", var.icon_svg))
    error_message = "icon_svg must not contain scripts, foreignObject or event handlers, because it is served from the application's own origin."
  }
}

variable "favicon" {
  description = "Base64 of the PNG and ICO files that replace every CryptPad favicon. Null keeps the stock ones."
  type = object({
    png_base64 = string
    ico_base64 = string
  })
  default = null

  validation {
    condition = alltrue([
      for content in var.favicon == null ? [] : values(var.favicon) :
      can(regex("^[A-Za-z0-9+/]+={0,2}$", content)) && length(content) % 4 == 0
    ])
    error_message = "favicon.png_base64 and favicon.ico_base64 must be base64, as filebase64() returns it."
  }
}
