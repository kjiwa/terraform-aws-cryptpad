data "aws_iam_policy_document" "build_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "build" {
  name               = "${var.name}-build"
  assume_role_policy = data.aws_iam_policy_document.build_assume.json

  tags = {
    Name = "${var.name}-build"
  }
}

data "aws_iam_policy_document" "build" {
  statement {
    sid       = "GetDesiredState"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${aws_s3_bucket.this.arn}/${local.desired_prefix}/*"]
  }

  statement {
    sid       = "ReadWriteArtifacts"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.this.arn}/${local.artifact_prefix}/*"]
  }

  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.this.arn]
  }

  statement {
    sid       = "Logs"
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [aws_cloudwatch_log_group.build.arn, "${aws_cloudwatch_log_group.build.arn}:*"]
  }
}

# The instance installs config/ as root, so a build must neither write the
# prefixes the instance trusts nor read the config. The allow statements above
# already omit them; the denies keep a later edit from granting them by
# accident.
data "aws_iam_policy_document" "build_denies" {
  statement {
    sid     = "DenyWriteTrustedPrefixes"
    effect  = "Deny"
    actions = ["s3:PutObject"]
    resources = [
      "${aws_s3_bucket.this.arn}/${local.config_prefix}/*",
      "${aws_s3_bucket.this.arn}/${local.desired_prefix}/*",
    ]
  }

  statement {
    sid       = "DenyReadConfig"
    effect    = "Deny"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.this.arn}/${local.config_prefix}/*"]
  }
}

resource "aws_iam_role_policy" "build" {
  name   = "${var.name}-build"
  role   = aws_iam_role.build.id
  policy = data.aws_iam_policy_document.build.json
}

resource "aws_iam_role_policy" "build_denies" {
  name   = "${var.name}-build-denies"
  role   = aws_iam_role.build.id
  policy = data.aws_iam_policy_document.build_denies.json
}

data "aws_iam_policy_document" "events_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "events" {
  name               = "${var.name}-events"
  assume_role_policy = data.aws_iam_policy_document.events_assume.json

  tags = {
    Name = "${var.name}-events"
  }
}

data "aws_iam_policy_document" "events" {
  statement {
    sid       = "StartBuild"
    effect    = "Allow"
    actions   = ["codebuild:StartBuild"]
    resources = [aws_codebuild_project.build.arn]
  }
}

resource "aws_iam_role_policy" "events" {
  name   = "${var.name}-events"
  role   = aws_iam_role.events.id
  policy = data.aws_iam_policy_document.events.json
}
