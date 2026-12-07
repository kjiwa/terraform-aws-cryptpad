output "bucket_name" {
  description = "Delivery bucket name."
  value       = aws_s3_bucket.this.bucket
}

output "bucket_arn" {
  description = "Delivery bucket ARN."
  value       = aws_s3_bucket.this.arn
}

output "config_prefix" {
  description = "S3 key prefix holding var.config_objects, one object per map entry."
  value       = local.config_prefix
}

output "artifact_prefix" {
  description = "S3 key prefix holding build output: cryptpad-<sha256>.tar.gz bundles and the current.json pointer the instance polls."
  value       = local.artifact_prefix
}

output "build_project_name" {
  description = "CodeBuild project name."
  value       = aws_codebuild_project.build.name
}

output "config_hash" {
  description = "Hash of every config object, known once all of them are written."
  value       = sha256(jsonencode({ for key, object in aws_s3_object.config : key => object.source_hash }))
}
