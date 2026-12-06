# Build-and-deliver pipeline for CryptPad. Writing desired/desired.zip, which
# this module does from var.desired_state, starts a CodeBuild project through
# EventBridge. The build fetches CryptPad and its SSO plugin, bundles them with
# a Node runtime and publishes a tarball plus a pointer to S3. There is no
# deploy stage: the instance's converge timer polls the pointer and pulls the
# bundle itself, so the IPv6-only instance needs no inbound path or agent.
data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # S3 key layout, one bucket for everything:
  #   desired/desired.zip  Terraform-written build source.
  #   config/<key>         Terraform-rendered instance config and unit files.
  #   artifacts/           Build output: cryptpad-<sha256>.tar.gz bundles and
  #                        current.json, which the instance polls. Never
  #                        expired, because the pointer may reference an old
  #                        bundle.
  desired_prefix  = "desired"
  config_prefix   = "config"
  artifact_prefix = "artifacts"
}
