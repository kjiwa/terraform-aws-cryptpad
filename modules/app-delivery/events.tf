# EventBridge, not polling: S3 notifications are on for the whole bucket
# (s3.tf), and this rule narrows them to the one object that carries the
# desired release.
resource "aws_cloudwatch_event_rule" "build" {
  name        = "${var.name}-build"
  description = "Starts a build when desired/desired.zip is written."

  event_pattern = jsonencode({
    source        = ["aws.s3"]
    "detail-type" = ["Object Created"]
    detail = {
      bucket = { name = [aws_s3_bucket.this.bucket] }
      object = { key = ["${local.desired_prefix}/desired.zip"] }
    }
  })

  tags = {
    Name = "${var.name}-build"
  }
}

resource "aws_cloudwatch_event_target" "build" {
  rule      = aws_cloudwatch_event_rule.build.name
  target_id = "codebuild"
  arn       = aws_codebuild_project.build.arn
  role_arn  = aws_iam_role.events.arn
}
