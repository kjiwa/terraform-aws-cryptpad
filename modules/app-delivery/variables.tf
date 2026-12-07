variable "name" {
  description = "Prefix for resource names. The bucket name appends the account ID."
  type        = string
}

variable "desired_state" {
  description = "Release to build, written as desired/desired.zip, the CodeBuild source. Changing a field and applying is the deploy: the object write starts the build. The versions are a CryptPad git tag, a cryptpad/sso git tag and a Node.js release."
  type = object({
    cryptpad_version   = string
    sso_plugin_version = string
    node_version       = string
  })
}

variable "config_objects" {
  description = "Instance-side config and unit files, written to config/<key>. The map key becomes the S3 key suffix and the value is the object's content in base64."
  type        = map(string)
}
