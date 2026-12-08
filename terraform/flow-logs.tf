locals {
  flow_logs_cw_enabled = var.enable_vpc_flow_logs && var.flow_logs_destination == "cloudwatch"
  flow_logs_s3_enabled = var.enable_vpc_flow_logs && var.flow_logs_destination == "s3"
}

resource "aws_cloudwatch_log_group" "flow_logs" {
  count = local.flow_logs_cw_enabled ? 1 : 0

  name              = var.flow_log_cloudwatch_log_group_name
  retention_in_days = 30

  tags = {
    Name = "${var.project_name}-flow-logs"
  }
}

resource "aws_iam_role" "vpc_flow_logs_role" {
  count = local.flow_logs_cw_enabled ? 1 : 0

  name = "${var.project_name}-vpc-flow-logs-role"

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = {
          Service = "vpc-flow-logs.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-flow-logs-role"
  }
}

resource "aws_iam_policy" "vpc_flow_logs_policy" {
  count = local.flow_logs_cw_enabled ? 1 : 0

  name = "${var.project_name}-vpc-flow-logs-policy"

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogGroups",
          "logs:DescribeLogStreams"
        ]
        Resource = "${aws_cloudwatch_log_group.flow_logs[0].arn}:*"
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-flow-logs-policy"
  }
}

resource "aws_iam_role_policy_attachment" "vpc_flow_logs_attachment" {
  count = local.flow_logs_cw_enabled ? 1 : 0

  role       = aws_iam_role.vpc_flow_logs_role[0].name
  policy_arn = aws_iam_policy.vpc_flow_logs_policy[0].arn
}

resource "aws_flow_log" "vpc_flow_log_cw" {
  count = local.flow_logs_cw_enabled ? 1 : 0

  log_destination_type = "cloud-watch-logs"
  log_destination      = aws_cloudwatch_log_group.flow_logs[0].arn
  traffic_type         = "ALL"
  vpc_id               = module.vpc.vpc_id
  iam_role_arn         = aws_iam_role.vpc_flow_logs_role[0].arn

  depends_on = [aws_iam_role_policy_attachment.vpc_flow_logs_attachment]

  tags = {
    Name = "${var.project_name}-flow-log-cw"
  }
}

resource "aws_s3_bucket" "flow_logs" {
  count = local.flow_logs_s3_enabled ? 1 : 0

  bucket = var.flow_logs_s3_bucket_name != "" ? var.flow_logs_s3_bucket_name : "${var.project_name}-${var.environment}-flow-logs-${data.aws_caller_identity.current.account_id}"

  tags = {
    Name = "${var.project_name}-flow-logs-s3"
  }
}

resource "aws_s3_bucket_versioning" "flow_logs" {
  count = local.flow_logs_s3_enabled ? 1 : 0

  bucket = aws_s3_bucket.flow_logs[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "flow_logs" {
  count = local.flow_logs_s3_enabled ? 1 : 0

  bucket = aws_s3_bucket.flow_logs[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "flow_logs" {
  count = local.flow_logs_s3_enabled ? 1 : 0

  bucket = aws_s3_bucket.flow_logs[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_flow_log" "vpc_flow_log_s3" {
  count = local.flow_logs_s3_enabled ? 1 : 0

  log_destination_type = "s3"
  log_destination      = aws_s3_bucket.flow_logs[0].arn
  traffic_type         = "ALL"
  vpc_id               = module.vpc.vpc_id

  depends_on = [aws_s3_bucket_public_access_block.flow_logs]

  tags = {
    Name = "${var.project_name}-flow-log-s3"
  }
}

data "aws_caller_identity" "current" {}
