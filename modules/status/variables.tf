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
