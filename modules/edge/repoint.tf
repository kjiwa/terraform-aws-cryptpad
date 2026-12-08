# Keeps the distribution's VPC origin pointed at the running instance.
module "repoint" {
  source = "git::https://github.com/kjiwa/terraform-aws-keel.git//modules/vpc-origin-repoint?ref=b7d8e4f0efdb6e5808dbe3cab99af880b4345d72" # v0.12.0

  name                  = var.name
  region                = var.region
  asg_name              = var.asg_name
  distribution_id       = aws_cloudfront_distribution.this.id
  distribution_arn      = aws_cloudfront_distribution.this.arn
  vpc_origin_generation = var.vpc_origin_generation

  roles = {
    app = {
      origin_id = local.origin_id
      http_port = var.http_port
      primary   = true
    }
  }
}

moved {
  from = aws_cloudfront_vpc_origin.this
  to   = module.repoint.aws_cloudfront_vpc_origin.this["app"]
}

moved {
  from = aws_ssm_parameter.vpc_origin
  to   = module.repoint.aws_ssm_parameter.this["app"]
}

moved {
  from = aws_lambda_function.repoint
  to   = module.repoint.aws_lambda_function.this
}

moved {
  from = aws_cloudwatch_log_group.repoint
  to   = module.repoint.aws_cloudwatch_log_group.this
}

moved {
  from = aws_iam_role.repoint
  to   = module.repoint.aws_iam_role.this
}

moved {
  from = aws_iam_role_policy.repoint
  to   = module.repoint.aws_iam_role_policy.this
}

moved {
  from = aws_cloudwatch_event_rule.repoint
  to   = module.repoint.aws_cloudwatch_event_rule.this
}

moved {
  from = aws_cloudwatch_event_target.repoint
  to   = module.repoint.aws_cloudwatch_event_target.this
}

moved {
  from = aws_cloudwatch_event_rule.repoint_instance_running
  to   = module.repoint.aws_cloudwatch_event_rule.instance_running
}

moved {
  from = aws_cloudwatch_event_target.repoint_instance_running
  to   = module.repoint.aws_cloudwatch_event_target.instance_running
}

moved {
  from = aws_lambda_permission.repoint
  to   = module.repoint.aws_lambda_permission.this
}

moved {
  from = aws_lambda_permission.repoint_instance_running
  to   = module.repoint.aws_lambda_permission.instance_running
}
