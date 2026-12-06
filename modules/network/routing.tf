# IPv6-only equivalent of a NAT gateway: the instance initiates outbound IPv6
# (Cognito, S3 over its gateway endpoint) and accepts no inbound, with no
# hourly or per-GB charge. There is no IPv4 route out of this VPC.
resource "aws_egress_only_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = var.name
  }
}

# CloudFront rejects a VPC origin unless an internet gateway is attached to the
# VPC. It carries no route and no instance has a public address, so nothing is
# reachable through it; it only tells CloudFront the VPC may receive its
# traffic. Free to attach.
resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = var.name
  }
}

resource "aws_route_table" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = var.name
  }
}

resource "aws_route_table_association" "this" {
  subnet_id      = aws_subnet.this.id
  route_table_id = aws_route_table.this.id
}

resource "aws_route" "ipv6_egress" {
  route_table_id              = aws_route_table.this.id
  destination_ipv6_cidr_block = "::/0"
  egress_only_gateway_id      = aws_egress_only_internet_gateway.this.id
}

# Free, and with no IPv4 path this is the only way the instance reaches S3 for
# the app bundle and the S3-hosted dnf mirrors.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.this.id]

  tags = {
    Name = "${var.name}-s3"
  }
}
