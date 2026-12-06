# Break-glass SSH, the only out-of-band way to reach the instance: SSM's
# ec2messages has no IPv6 endpoint. Free to provision; billed only for open
# tunnel minutes.
resource "aws_ec2_instance_connect_endpoint" "this" {
  subnet_id          = aws_subnet.this.id
  security_group_ids = [aws_security_group.eice.id]
  preserve_client_ip = false

  tags = {
    Name = "${var.name}-eice"
  }
}
