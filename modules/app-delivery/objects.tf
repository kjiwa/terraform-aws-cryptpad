# Zipped, not raw JSON: CodeBuild's S3 source expects an archive and extracts a
# single-file zip to $CODEBUILD_SRC_DIR/desired.json.
data "archive_file" "desired" {
  type                    = "zip"
  source_content          = jsonencode(var.desired_state)
  source_content_filename = "desired.json"
  output_path             = "${path.module}/desired.zip"
}

# Written only after the trigger exists, so the first apply starts the first
# build without a manual step.
resource "aws_s3_object" "desired" {
  bucket       = aws_s3_bucket.this.id
  key          = "${local.desired_prefix}/desired.zip"
  source       = data.archive_file.desired.output_path
  etag         = data.archive_file.desired.output_md5
  content_type = "application/zip"

  depends_on = [aws_cloudwatch_event_target.build, aws_s3_bucket_notification.this]
}

# Instance-side config and unit files, one object per map entry. The etag lets a
# plan repair an object edited in the bucket; it needs the decoded bytes, which
# Terraform cannot read for a binary file, so source_hash covers those.
resource "aws_s3_object" "config" {
  for_each = var.config_objects

  bucket = aws_s3_bucket.this.id
  key    = "${local.config_prefix}/${each.key}"

  content_base64 = each.value
  etag           = try(md5(base64decode(each.value)), null)
  source_hash    = md5(each.value)
}
