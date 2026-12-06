output "dns_records" {
  description = "Records to publish at the DNS host: the certificate validation records and a CNAME from each host to the distribution."
  value = concat(
    [
      for option in aws_acm_certificate.this.domain_validation_options : {
        name    = trimsuffix(option.resource_record_name, ".")
        type    = option.resource_record_type
        content = trimsuffix(option.resource_record_value, ".")
      }
    ],
    [
      for host in [var.hosts.main, var.hosts.sandbox] : {
        name    = host
        type    = "CNAME"
        content = aws_cloudfront_distribution.this.domain_name
      }
    ],
  )
}

output "distribution_id" {
  description = "CloudFront distribution ID."
  value       = aws_cloudfront_distribution.this.id
}

output "distribution_arn" {
  description = "CloudFront distribution ARN."
  value       = aws_cloudfront_distribution.this.arn
}

output "vpc_origin_parameter_arn" {
  description = "ARN of the SSM parameter holding the live VPC origin id."
  value       = aws_ssm_parameter.vpc_origin.arn
}
