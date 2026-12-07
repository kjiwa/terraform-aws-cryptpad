variable "name" {
  description = "Prefix for resource names, and the Project tag value that finds the instance."
  type        = string
}

variable "region" {
  description = "AWS region the instance, the VPC origin and the repoint Lambda live in."
  type        = string
}

variable "asg_name" {
  description = "Auto Scaling group whose running instance the VPC origin targets. Pass the group's id so the first apply waits for the group to launch an instance."
  type        = string
}

variable "hosts" {
  description = "Fully qualified hostnames the distribution answers for: the main origin and the sandbox origin CryptPad isolates untrusted content on."
  type = object({
    main    = string
    sandbox = string
  })
}

variable "http_port" {
  description = "TCP port CryptPad listens on."
  type        = number
  default     = 3000
}

variable "vpc_origin_generation" {
  description = "Suffixes the VPC origin's name, which CloudFront requires to be unique per account. Bump to force a clean replacement."
  type        = number
  default     = 1
}

variable "error_pages" {
  description = "Title and optional stylesheet of the 502, 503 and 504 pages CloudFront serves while the instance is down."
  type = object({
    title     = optional(string, "Documents")
    theme_css = optional(string)
  })
}
