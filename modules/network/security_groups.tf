resource "aws_security_group" "app" {
  name        = "${var.name}-app"
  description = "CryptPad instance."
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${var.name}-app"
  }
}

# VPC origin traffic arrives from CloudFront's public origin-facing fleet, not
# from a VPC-local address, so a same-CIDR rule silently drops it and the site
# returns 504. The managed prefix list counts against the security group's
# rule quota once per entry, so keep this to one rule.
data "aws_ec2_managed_prefix_list" "cloudfront_origin_facing" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_vpc_security_group_ingress_rule" "app_from_cloudfront" {
  security_group_id = aws_security_group.app.id
  description       = "CryptPad from the CloudFront origin-facing fleet (VPC origin traffic)."
  ip_protocol       = "tcp"
  from_port         = var.app_port
  to_port           = var.app_port
  prefix_list_id    = data.aws_ec2_managed_prefix_list.cloudfront_origin_facing.id
}

resource "aws_vpc_security_group_ingress_rule" "app_ssh_from_eice" {
  security_group_id            = aws_security_group.app.id
  description                  = "SSH from the EC2 Instance Connect Endpoint."
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.eice.id
}

resource "aws_vpc_security_group_egress_rule" "app_s3" {
  security_group_id = aws_security_group.app.id
  description       = "Egress to S3 over the gateway endpoint, the only IPv4 path."
  ip_protocol       = "-1"
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
}

resource "aws_vpc_security_group_egress_rule" "app_all_ipv6" {
  security_group_id = aws_security_group.app.id
  description       = "All egress IPv6: the identity provider and the dual-stack AWS API endpoints."
  ip_protocol       = "-1"
  cidr_ipv6         = "::/0"
}

resource "aws_security_group" "eice" {
  name        = "${var.name}-eice"
  description = "EC2 Instance Connect Endpoint."
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${var.name}-eice"
  }
}

resource "aws_vpc_security_group_egress_rule" "eice_ssh_to_app" {
  security_group_id            = aws_security_group.eice.id
  description                  = "SSH to the app instance."
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.app.id
}
