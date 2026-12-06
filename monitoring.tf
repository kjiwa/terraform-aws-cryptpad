resource "aws_sns_topic" "alarms" {
  name = "${var.name}-alarms"

  tags = {
    Name = "${var.name}-alarms"
  }
}

resource "aws_sns_topic_subscription" "alarm_email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}
