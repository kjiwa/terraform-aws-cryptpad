variable "name" {
  description = "Prefix for resource names, and the CloudWatch namespace the uptime probe publishes to."
  type        = string
}

variable "primary_domain" {
  description = "Hostname the uptime probe requests over HTTPS."
  type        = string
}

variable "asg_name" {
  description = "Auto Scaling group whose replacement instance the availability recorder looks up after an outage."
  type        = string
}

variable "alert_email" {
  description = "Address subscribed to the alarm topic. Confirm the SNS subscription from the email after the first apply."
  type        = string
}

variable "backup_enabled" {
  description = "Whether AWS Backup is running. Gates the backup-failure alert rule."
  type        = bool
}

variable "alarm_publishers" {
  description = "Names of CloudWatch alarms, beyond this module's own, allowed to publish to the alarm topic."
  type        = list(string)
  default     = []
}
