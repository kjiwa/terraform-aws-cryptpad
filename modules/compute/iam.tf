data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  name               = var.name
  assume_role_policy = data.aws_iam_policy_document.assume_role.json

  tags = {
    Name = var.name
  }
}

data "aws_iam_policy_document" "instance" {
  statement {
    sid       = "EBSDescribe"
    effect    = "Allow"
    actions   = ["ec2:DescribeVolumes"]
    resources = ["*"]
  }

  # The volume is named by ARN, so it needs no tag condition. Its Project tag
  # is whatever the caller's default tags say, which need not be this name.
  statement {
    sid       = "EBSAttachDetachVolume"
    effect    = "Allow"
    actions   = ["ec2:AttachVolume", "ec2:DetachVolume"]
    resources = [var.ebs_volume_arn]
  }

  # The instance side is constrained by tag.
  statement {
    sid       = "EBSAttachDetachInstance"
    effect    = "Allow"
    actions   = ["ec2:AttachVolume", "ec2:DetachVolume"]
    resources = ["arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:instance/*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = [var.name]
    }
  }

  # Read-only: the delivery pipeline is the only writer to this bucket.
  statement {
    sid     = "S3ConfigAndArtifacts"
    effect  = "Allow"
    actions = ["s3:GetObject"]
    resources = [
      "${var.config_bucket_arn}/config/*",
      "${var.config_bucket_arn}/artifacts/*",
    ]
  }

  statement {
    sid       = "S3ConfigBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [var.config_bucket_arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["config/*", "artifacts/*"]
    }
  }

  # Only exists when the volume has a CMK. A re-keyed volume with no matching
  # grant fails to boot with CustomerKeyHasBeenRevoked.
  dynamic "statement" {
    for_each = var.ebs_kms_key_arn != null ? [1] : []
    content {
      sid    = "KMSDataVolume"
      effect = "Allow"
      actions = [
        "kms:Decrypt",
        "kms:DescribeKey",
        "kms:GenerateDataKeyWithoutPlaintext",
        "kms:ReEncryptFrom",
        "kms:ReEncryptTo",
      ]
      resources = [var.ebs_kms_key_arn]
      condition {
        test     = "StringEquals"
        variable = "kms:ViaService"
        values   = ["ec2.${var.region}.amazonaws.com"]
      }
    }
  }

  # EC2 creates a grant on the key with this role's credentials to decrypt
  # the volume's data key for the attachment's life. Separate statement:
  # kms:ViaService and GrantIsForAWSResource cannot share one condition block.
  dynamic "statement" {
    for_each = var.ebs_kms_key_arn != null ? [1] : []
    content {
      sid       = "KMSDataVolumeCreateGrant"
      effect    = "Allow"
      actions   = ["kms:CreateGrant"]
      resources = [var.ebs_kms_key_arn]
      condition {
        test     = "Bool"
        variable = "kms:GrantIsForAWSResource"
        values   = ["true"]
      }
    }
  }

  # Converge reads the app client's settings to build the SSO config.
  statement {
    sid       = "CognitoDescribeClient"
    effect    = "Allow"
    actions   = ["cognito-idp:DescribeUserPoolClient"]
    resources = ["arn:aws:cognito-idp:${var.region}:${data.aws_caller_identity.current.account_id}:userpool/${var.user_pool_id}"]
  }

  # Rightsize check: the ASG's instance requirements, the eligible types,
  # their Spot prices and the capacity gate's placement score. No
  # resource-level permissions exist for these.
  statement {
    sid    = "RightsizePriceReads"
    effect = "Allow"
    actions = [
      "autoscaling:DescribeAutoScalingGroups",
      "ec2:DescribeSpotPriceHistory",
      "ec2:GetInstanceTypesFromInstanceRequirements",
      "ec2:GetSpotPlacementScores",
    ]
    resources = ["*"]
  }

  # The fit watchdog rewrites the group's memory floor. DescribeAutoScalingGroups
  # above has no resource-level form; this one names the group.
  statement {
    sid       = "FitUpdateGroup"
    effect    = "Allow"
    actions   = ["autoscaling:UpdateAutoScalingGroup"]
    resources = ["arn:aws:autoscaling:${var.region}:${data.aws_caller_identity.current.account_id}:autoScalingGroup:*:autoScalingGroupName/${var.name}"]
  }

  statement {
    sid       = "FitNotify"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [var.alarm_topic_arn]
  }

  # The watchdogs terminate the instance directly. Resource "*" since the
  # instance ID is only known at runtime; the Project tag (from the ASG's tag
  # block) scopes this to the stack's own instances.
  statement {
    sid       = "SelfTerminate"
    effect    = "Allow"
    actions   = ["ec2:TerminateInstances"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = [var.name]
    }
  }

}

resource "aws_iam_role_policy" "instance" {
  name   = var.name
  role   = aws_iam_role.instance.id
  policy = data.aws_iam_policy_document.instance.json
}

resource "aws_iam_instance_profile" "instance" {
  name = var.name
  role = aws_iam_role.instance.name
}
