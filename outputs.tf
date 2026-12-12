output "function_url" {
  description = "Where the site's form posts. Add its origin to the site's CSP connect-src if it has one."
  value       = aws_lambda_function_url.this.function_url
}

output "function_name" {
  value = aws_lambda_function.this.function_name
}

output "email_identity_arn" {
  value = aws_sesv2_email_identity.this.arn
}

output "dkim_records" {
  description = "Three CNAME records to publish in the sending domain's DNS: name -> value."
  value = [
    for token in aws_sesv2_email_identity.this.dkim_signing_attributes[0].tokens : {
      name  = "${token}._domainkey.${var.sending_domain}"
      value = "${token}.dkim.amazonses.com"
    }
  ]
}

output "rate_table_name" {
  value = aws_dynamodb_table.rate.name
}

output "alarm_topic_arn" {
  description = "SNS topic the alarms publish to, or null without alarm_email."
  value       = local.alarms ? aws_sns_topic.alarms[0].arn : null
}
