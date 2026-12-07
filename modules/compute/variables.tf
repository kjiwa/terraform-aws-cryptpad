variable "name" {
  description = "Stack name: the ASG, role and profile name, and the value of the Name and Project tags the watchdogs' self-terminate condition keys on."
  type        = string
}

variable "region" {
  description = "AWS region. Templated into instance.env and used to construct the instance role's ARNs."
  type        = string
}

variable "spot_enabled" {
  description = "If true the group uses Spot exclusively; otherwise On-Demand."
  type        = bool
  default     = false
}

variable "memory_mib" {
  description = "Bounds in MiB on the instance's memory. The group's override takes min as its initial floor and max as its ceiling; the fit watchdog moves the live floor between them. Written to instance.env."
  type = object({
    min = number
    max = number
  })
}

variable "ami_id" {
  description = "AMI ID for the launch template, or null for the latest stock AL2023 arm64 release read from SSM."
  type        = string
  default     = null
}

variable "subnet_id" {
  description = "Subnet ID for the ASG."
  type        = string
}

variable "app_sg_id" {
  description = "Security group ID for the instance."
  type        = string
}

variable "app_port" {
  description = "Port the application listens on. Written to instance.env."
  type        = number
}

variable "ebs_volume_id" {
  description = "Data volume ID. user_data attaches it by ID and finds the block device by NVMe controller serial."
  type        = string
}

variable "ebs_volume_arn" {
  description = "Data volume ARN, the resource of the instance role's AttachVolume and DetachVolume grant."
  type        = string
}

variable "ebs_kms_key_arn" {
  description = "ARN of the CMK encrypting the data volume, or null when it uses the AWS-managed key."
  type        = string
  default     = null
}

variable "config_bucket_name" {
  description = "Delivery bucket name. user_data fetches config/instance/ and config/*.js from it."
  type        = string
}

variable "config_bucket_arn" {
  description = "Delivery bucket ARN, scoping the instance role's S3 read grants."
  type        = string
}

variable "user_pool_id" {
  description = "Cognito user pool ID. The instance may call DescribeUserPoolClient on this one pool."
  type        = string
}

variable "rightsize_schedule" {
  description = "systemd OnCalendar expression for the rightsize watchdog timer, applied as a drop-in at boot."
  type        = string
}

variable "rightsize_min_uptime_hours" {
  description = "Minimum instance uptime in hours before the rightsize watchdog may replace it. Written to instance.env."
  type        = number
}

variable "config_hash" {
  description = "Hash of every file delivered through the config bucket. It is baked into user data, so a change replaces the instance, which fetches those files only at boot."
  type        = string
}

variable "alarm_topic_arn" {
  description = "ARN of the SNS topic the fit watchdog publishes to. The instance may publish to this one topic."
  type        = string
}

variable "memory_floor_function_name" {
  description = "Name of the Lambda function the fit watchdog invokes to move the memory floor. The instance may invoke this one function."
  type        = string
}
