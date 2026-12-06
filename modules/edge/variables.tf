variable "name" {
  description = "Prefix for resource names, and the Project tag value that finds the instance."
  type        = string
}

variable "region" {
  description = "AWS region the instance and VPC origin live in, used to build the instance ARN."
  type        = string
}

variable "asg_name" {
  description = "Auto Scaling group whose running instance is the VPC origin's first target. Passing the group's id makes the lookup wait for the group on the first apply."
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
