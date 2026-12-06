resource "aws_cloudwatch_log_group" "build" {
  name              = "/aws/codebuild/${var.name}-build"
  retention_in_days = 30

  tags = {
    Name = "${var.name}-build"
  }
}

# CryptPad's dependencies can compile native modules, so the bundle is built on
# the architecture it runs on: a binary built for another one segfaults on the
# instance. The ASG allows arm64 types only.
resource "aws_codebuild_project" "build" {
  name         = "${var.name}-build"
  description  = "Builds the arm64 CryptPad bundle (Node runtime, app, SSO plugin) and publishes it to S3."
  service_role = aws_iam_role.build.arn

  source {
    type      = "S3"
    location  = "${aws_s3_bucket.this.bucket}/${local.desired_prefix}/desired.zip"
    buildspec = file("${path.module}/../../build/app/buildspec.yml")
  }

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    type            = "ARM_CONTAINER"
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = "aws/codebuild/amazonlinux-aarch64-standard:3.0"
    privileged_mode = false

    environment_variable {
      name  = "BUCKET"
      value = aws_s3_bucket.this.bucket
    }
    environment_variable {
      name  = "ARTIFACT_PREFIX"
      value = local.artifact_prefix
    }
  }

  logs_config {
    cloudwatch_logs {
      status     = "ENABLED"
      group_name = aws_cloudwatch_log_group.build.name
    }
  }

  tags = {
    Name = "${var.name}-build"
  }
}
