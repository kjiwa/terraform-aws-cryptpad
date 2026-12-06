data "aws_partition" "current" {}

data "aws_caller_identity" "current" {}

locals {
  repoint_lock_parameter    = "/${var.name}/edge/repoint-lock"
  repoint_pending_parameter = "/${var.name}/edge/repoint-pending"
}

data "archive_file" "repoint" {
  type        = "zip"
  source_file = "${path.module}/lambda/repoint.py"
  output_path = "${path.module}/lambda/repoint.zip"
}

resource "aws_lambda_function" "repoint" {
  function_name    = "${var.name}-repoint"
  role             = aws_iam_role.repoint.arn
  runtime          = "python3.13"
  handler          = "repoint.handler"
  filename         = data.archive_file.repoint.output_path
  source_code_hash = data.archive_file.repoint.output_base64sha256
  architectures    = ["arm64"]
  memory_size      = 128
  # Dominated by CloudFront's own deploy times (create-VPC-origin then
  # update-distribution) -- see the budget constants in lambda/repoint.py,
  # sized to fit inside this with room to spare.
  timeout = 900

  # No reserved_concurrent_executions: the account's concurrency quota is
  # already at AWS's 10-unreserved floor, so reserving any here isn't
  # possible without a quota increase. Runs serialize on an SSM parameter
  # lock instead (lambda/repoint.py).

  # The schedule can invoke within seconds of creation; without this the
  # runtime auto-creates the log group first and Terraform's create conflicts.
  depends_on = [aws_cloudwatch_log_group.repoint]

  environment {
    variables = {
      NAME                 = var.name
      REGION               = var.region
      ACCOUNT_ID           = data.aws_caller_identity.current.account_id
      DISTRIBUTION_ID      = aws_cloudfront_distribution.this.id
      ORIGIN_ID            = var.name
      VPC_ORIGIN_PARAMETER = aws_ssm_parameter.vpc_origin.name
      LOCK_PARAMETER       = local.repoint_lock_parameter
      PENDING_PARAMETER    = local.repoint_pending_parameter
    }
  }

  tags = {
    Name = "${var.name}-repoint"
  }
}

resource "aws_cloudwatch_log_group" "repoint" {
  name              = "/aws/lambda/${var.name}-repoint"
  retention_in_days = 30

  tags = {
    Name = "${var.name}-repoint"
  }
}

# --- trigger ---------------------------------------------------------------

# Two triggers: the instance entering running repoints within seconds, and a
# 1-minute schedule reconciles whatever that run missed (see lambda/repoint.py).
# EC2 state-change events carry no tags, so every instance in the account
# fires it; the Lambda finds the stack's instance by tag and a run with
# nothing to change is a handful of reads. Only running, not pending: the
# Lambda considers running instances only, so a pending invocation would
# exit having done nothing.
resource "aws_cloudwatch_event_rule" "repoint" {
  name                = "${var.name}-repoint"
  description         = "Reconcile the CloudFront VPC origin against the running instance."
  schedule_expression = "rate(1 minute)"

  tags = {
    Name = "${var.name}-repoint"
  }
}

resource "aws_cloudwatch_event_target" "repoint" {
  rule      = aws_cloudwatch_event_rule.repoint.name
  target_id = "repoint-lambda"
  arn       = aws_lambda_function.repoint.arn
}

resource "aws_cloudwatch_event_rule" "repoint_instance_running" {
  name        = "${var.name}-repoint-instance-running"
  description = "Repoint the CloudFront VPC origin as soon as an instance is running."

  event_pattern = jsonencode({
    source        = ["aws.ec2"]
    "detail-type" = ["EC2 Instance State-change Notification"]
    detail        = { state = ["running"] }
  })

  tags = {
    Name = "${var.name}-repoint-instance-running"
  }
}

resource "aws_cloudwatch_event_target" "repoint_instance_running" {
  rule      = aws_cloudwatch_event_rule.repoint_instance_running.name
  target_id = "repoint-lambda"
  arn       = aws_lambda_function.repoint.arn
}

resource "aws_lambda_permission" "repoint" {
  statement_id  = "AllowRepointRule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.repoint.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.repoint.arn
}

resource "aws_lambda_permission" "repoint_instance_running" {
  statement_id  = "AllowRepointInstanceRunningRule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.repoint.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.repoint_instance_running.arn
}

# --- IAM ---------------------------------------------------------------------

data "aws_iam_policy_document" "repoint_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "repoint" {
  name               = "${var.name}-repoint"
  assume_role_policy = data.aws_iam_policy_document.repoint_assume.json

  tags = {
    Name = "${var.name}-repoint"
  }
}

data "aws_iam_policy_document" "repoint" {
  # Per the AWS service authorization reference, Get/DeleteVpcOrigin take a
  # vpcorigin/<id> resource while Create/ListVpcOrigins take none.
  statement {
    sid       = "ManageVpcOrigins"
    effect    = "Allow"
    actions   = ["cloudfront:GetVpcOrigin", "cloudfront:DeleteVpcOrigin"]
    resources = ["arn:${data.aws_partition.current.partition}:cloudfront::${data.aws_caller_identity.current.account_id}:vpcorigin/*"]
  }

  statement {
    sid       = "CreateAndListVpcOrigins"
    effect    = "Allow"
    actions   = ["cloudfront:CreateVpcOrigin", "cloudfront:ListVpcOrigins"]
    resources = ["*"]
  }

  statement {
    sid       = "RepointDistribution"
    effect    = "Allow"
    actions   = ["cloudfront:GetDistribution", "cloudfront:GetDistributionConfig", "cloudfront:UpdateDistribution"]
    resources = [aws_cloudfront_distribution.this.arn]
  }

  # CreateVpcOrigin authorizes the caller against the origin's target as well
  # as the cloudfront:* actions above -- these are required even for an
  # EC2-instance target, not just an ALB/NLB one. Omitting them is what
  # produces a bare AccessDenied on CreateVpcOrigin with no other symptom.
  statement {
    sid    = "DescribeVpcOriginTarget"
    effect = "Allow"
    actions = [
      "ec2:DescribeInstances",
      "ec2:DescribeInternetGateways",
      "elasticloadbalancing:DescribeLoadBalancers",
      "elasticloadbalancing:DescribeListeners",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "PublishVpcOriginIds"
    effect    = "Allow"
    actions   = ["ssm:GetParameter", "ssm:PutParameter"]
    resources = [aws_ssm_parameter.vpc_origin.arn]
  }

  statement {
    sid     = "RepointLock"
    effect  = "Allow"
    actions = ["ssm:GetParameter", "ssm:PutParameter", "ssm:DeleteParameter"]
    resources = [
      "arn:${data.aws_partition.current.partition}:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter${local.repoint_lock_parameter}",
      "arn:${data.aws_partition.current.partition}:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter${local.repoint_pending_parameter}",
    ]
  }

  statement {
    sid       = "OwnLogs"
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.repoint.arn}:*"]
  }
}

resource "aws_iam_role_policy" "repoint" {
  name   = "${var.name}-repoint"
  role   = aws_iam_role.repoint.id
  policy = data.aws_iam_policy_document.repoint.json
}
