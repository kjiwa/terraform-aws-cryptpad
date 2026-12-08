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
  description = "Title, stylesheet, suite bar and its kit stylesheet, icon and fonts of the 502, 503 and 504 pages CloudFront serves while the instance is down, as keel's error-pages module takes them."
  type = object({
    title     = string
    theme_css = optional(string)
    suite = optional(object({
      name = string
      url  = string
    }))
    suite_css = optional(string)
    icon_svg  = optional(string)
    fonts = optional(list(object({
      family       = string
      weight       = number
      woff2_base64 = string
    })), [])
  })
}

variable "home_url" {
  description = "URL browsers are sent to from the main host's root and information pages; null serves CryptPad's own."
  type        = string
  default     = null
}

variable "status_url" {
  description = "Path of the status page the error pages link to (modules/status path output)."
  type        = string
}

variable "status_origins" {
  description = "Origins of the status page (modules/status origins output). An origin with custom_origin gets an HTTPS-only custom origin config, since Function URLs are HTTPS-only."
  type = list(object({
    origin_id                = string
    domain_name              = string
    origin_access_control_id = string
    custom_origin            = bool
  }))
}

variable "status_behaviors" {
  description = "Ordered cache behaviors of the status page (modules/status behaviors output). Each serves GET, HEAD and OPTIONS over HTTPS, compressed; function_arn attaches a viewer-request function when rewrite is true. Exact path patterns, never a wildcard: first match wins."
  type = list(object({
    path_pattern             = string
    origin_id                = string
    cache_policy_id          = string
    origin_request_policy_id = string
    function_arn             = string
    rewrite                  = bool
  }))
}
