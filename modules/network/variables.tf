variable "name" {
  description = "Prefix for resource names and Name tags."
  type        = string
}

variable "az" {
  description = "Availability zone for the subnet. Null derives the first available AZ in the region."
  type        = string
  default     = null
}

variable "app_port" {
  description = "TCP port the CloudFront VPC origin reaches on the instance."
  type        = number
  default     = 3000
}
