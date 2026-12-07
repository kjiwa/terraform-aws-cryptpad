variable "name" {
  description = "Prefix for resource names, and the CloudWatch namespace of the uptime probe."
  type        = string
}

variable "primary_domain" {
  description = "Hostname the page is served on. It names the shell bucket."
  type        = string
}

variable "distribution_arn" {
  description = "ARN of the CloudFront distribution the page's origins attach to, allowed to read the shell bucket and invoke the Lambda."
  type        = string
}

variable "asg_name" {
  description = "Auto Scaling group whose running instance the page reports on."
  type        = string
}

variable "episodes_log_group" {
  description = "Log group holding the outage episodes, from modules/monitoring."
  type        = string
}

variable "spot_interruptions_log_group" {
  description = "Log group holding raw Spot interruption warnings, from modules/monitoring."
  type        = string
}

variable "spot_enabled" {
  description = "Whether the instance runs on Spot, so the Spot panel shows before the first reclaim."
  type        = bool
}

variable "icon_svg" {
  description = "SVG markup served as the page's icon. Null serves an empty icon."
  type        = string
  default     = null
}

variable "title" {
  description = "Name of the application the page reports on."
  type        = string
  default     = "Docs"
}

variable "suite" {
  description = "Suite bar above the page: the suite's name, home url and apps. Null shows no bar."
  type = object({
    name = string
    url  = string
    apps = optional(list(object({
      name = string
      url  = string
    })), [])
  })
  default = null
}

variable "current_app" {
  description = "Name of the suite app the page belongs to, which the bar marks as current."
  type        = string
  default     = null
}

variable "theme" {
  description = "Status page token values by token name; empty keeps the page's own."
  type        = map(string)
  default     = {}
}

variable "fonts" {
  description = "Web fonts served under /_status/fonts/ and declared on the page."
  type = list(object({
    family       = string
    weight       = number
    woff2_base64 = string
  }))
  default = []
}
