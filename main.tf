# A website form backend: a Lambda function behind a function URL that
# emails submissions through Amazon SES, a DynamoDB table for rate-limit
# counters, and optional CloudWatch alarms. The function code comes from the
# caller (source_dir or source_files); this module is the infrastructure
# around it.

data "aws_caller_identity" "current" {}

locals {
  alarms     = var.alarm_email != ""
  from_files = length(var.source_files) > 0

  public_permissions = var.public_url || var.keep_public_permissions
}

# ---------------------------------------------------------------- SES

# The whole domain, with Easy DKIM. SES uses its own MAIL FROM domain, so the
# domain's existing MX and SPF records are left alone.
resource "aws_sesv2_email_identity" "this" {
  email_identity = var.sending_domain

  dkim_signing_attributes {
    next_signing_key_length = "RSA_2048_BIT"
  }
}

# ---------------------------------------------------------------- Rate limits

# Key for hashing IP addresses, phone numbers or emails in the counters, so
# the table never holds them in the clear.
resource "random_password" "salt" {
  length  = 32
  special = false
}

resource "aws_dynamodb_table" "rate" {
  name         = "${var.name}-rate"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"

  attribute {
    name = "pk"
    type = "S"
  }

  ttl {
    attribute_name = "expires"
    enabled        = true
  }
}

# ---------------------------------------------------------------- Function

resource "aws_cloudwatch_log_group" "this" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = var.log_retention_days
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = var.name
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "this" {
  # The caller's extra statements, merged in. Not a count on a second policy:
  # extra_policy_json often names resources created in the same apply, so
  # whether it is null isn't known at plan time.
  source_policy_documents = compact([var.extra_policy_json])

  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.this.arn}:*"]
  }

  statement {
    sid       = "RateCounters"
    actions   = ["dynamodb:UpdateItem"]
    resources = [aws_dynamodb_table.rate.arn]
  }

  # Send only from this domain, and only as from_address.
  statement {
    sid       = "SendEmail"
    actions   = ["ses:SendEmail"]
    resources = [aws_sesv2_email_identity.this.arn]
    condition {
      test     = "StringEquals"
      variable = "ses:FromAddress"
      values   = [var.from_address]
    }
  }
}

resource "aws_iam_role_policy" "this" {
  name   = var.name
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.this.json
}

data "archive_file" "code" {
  type        = "zip"
  source_dir  = local.from_files ? null : var.source_dir
  output_path = "${path.root}/.build/${var.name}.zip"
  excludes    = local.from_files ? null : ["package.json"]

  dynamic "source" {
    for_each = var.source_files
    content {
      filename = source.key
      content  = source.value
    }
  }
}

resource "aws_lambda_function" "this" {
  function_name    = var.name
  description      = var.description
  role             = aws_iam_role.this.arn
  runtime          = var.runtime
  architectures    = ["arm64"]
  handler          = var.handler
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  memory_size      = var.memory_size
  timeout          = var.timeout

  environment {
    variables = merge(var.environment, {
      ALLOWED_ORIGINS = join(",", var.allowed_origins)
      STAGING_ORIGINS = join(",", var.staging_origins)
      STAGING_TO      = var.staging_to
      RATE_TABLE      = aws_dynamodb_table.rate.name
      RATE_SALT       = random_password.salt.result
    })
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.this.name
  }

  depends_on = [aws_iam_role_policy.this]
}

resource "aws_lambda_function_url" "this" {
  function_name      = aws_lambda_function.this.function_name
  authorization_type = var.public_url ? "NONE" : "AWS_IAM"

  cors {
    allow_origins = var.allowed_origins
    allow_methods = var.cors_allow_methods
    allow_headers = ["content-type"]
    max_age       = 3600
  }
}

# Anyone may call the URL (the browser posts to it). Function URLs created
# since October 2025 need both of these: the URL call, and the invoke behind it.
resource "aws_lambda_permission" "url" {
  count = local.public_permissions ? 1 : 0

  statement_id           = "PublicFunctionUrl"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.this.function_name
  principal              = "*"
  function_url_auth_type = "NONE"
}

resource "aws_lambda_permission" "url_invoke" {
  count = local.public_permissions ? 1 : 0

  statement_id             = "PublicFunctionUrlInvoke"
  action                   = "lambda:InvokeFunction"
  function_name            = aws_lambda_function.this.function_name
  principal                = "*"
  invoked_via_function_url = true
}

# These CloudFront distributions may call the URL, in any account. They sign
# each request (Origin Access Control), so it works with public_url off.
resource "aws_lambda_permission" "cloudfront" {
  for_each = var.cloudfront_distribution_arns

  statement_id           = "CloudFrontUrl-${each.key}"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.this.function_name
  principal              = "cloudfront.amazonaws.com"
  source_arn             = each.value
  function_url_auth_type = "AWS_IAM"
}

resource "aws_lambda_permission" "cloudfront_invoke" {
  for_each = var.cloudfront_distribution_arns

  statement_id             = "CloudFrontInvoke-${each.key}"
  action                   = "lambda:InvokeFunction"
  function_name            = aws_lambda_function.this.function_name
  principal                = "cloudfront.amazonaws.com"
  source_arn               = each.value
  invoked_via_function_url = true
}

# ---------------------------------------------------------------- Alarms

# Not encrypted: CloudWatch alarms can't publish to a topic that uses the
# AWS-managed SNS key, and the messages hold only alarm names and states.
resource "aws_sns_topic" "alarms" {
  count = local.alarms ? 1 : 0
  name  = "${var.name}-alarms"
}

resource "aws_sns_topic_subscription" "email" {
  count     = local.alarms ? 1 : 0
  topic_arn = aws_sns_topic.alarms[0].arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# Counts the handler's own "send_failed" log lines: SES refused or failed
# to deliver to the business.
resource "aws_cloudwatch_log_metric_filter" "send_failed" {
  count          = local.alarms ? 1 : 0
  name           = "${var.name}-send-failed"
  log_group_name = aws_cloudwatch_log_group.this.name
  pattern        = var.failure_log_pattern

  metric_transformation {
    name      = "${var.name}-send-failed"
    namespace = "FormBackend"
    value     = "1"
  }
}

resource "aws_cloudwatch_metric_alarm" "send_failed" {
  count               = local.alarms ? 1 : 0
  alarm_name          = "${var.name}-send-failed"
  alarm_description   = "A form submission could not be emailed. Check the ${var.name} logs for send_failed."
  namespace           = "FormBackend"
  metric_name         = aws_cloudwatch_log_metric_filter.send_failed[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms[0].arn]
  ok_actions          = [aws_sns_topic.alarms[0].arn]
}

# Crashes the handler didn't catch (for example DynamoDB unreachable). The
# visitor still gets the email-draft fallback, but nothing was sent.
resource "aws_cloudwatch_metric_alarm" "errors" {
  count               = local.alarms ? 1 : 0
  alarm_name          = "${var.name}-errors"
  alarm_description   = "The ${var.name} function failed. Visitors were shown the email-draft fallback."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = aws_lambda_function.this.function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms[0].arn]
  ok_actions          = [aws_sns_topic.alarms[0].arn]
}
