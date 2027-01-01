# Run: terraform init && terraform test   (mocked, needs no AWS account)
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

variables {
  name            = "example-form"
  source_files    = { "index.mjs" = "export const handler = async () => ({ statusCode: 200 });" }
  sending_domain  = "example.com"
  from_address    = "forms@example.com"
  allowed_origins = ["https://example.com"]
}

run "public_by_default" {
  command = plan

  assert {
    condition     = aws_lambda_function_url.this.authorization_type == "NONE" && length(aws_lambda_permission.url) == 1 && length(aws_lambda_permission.url_invoke) == 1
    error_message = "Existing forms must keep their public URL."
  }
  assert {
    condition     = length(aws_lambda_permission.cloudfront) == 0
    error_message = "No distribution may call it unless named."
  }
}

run "closed_to_all_but_cloudfront" {
  command = plan
  variables {
    public_url                   = false
    cloudfront_distribution_arns = { live = "arn:aws:cloudfront::123456789012:distribution/E123" }
  }

  assert {
    condition     = aws_lambda_function_url.this.authorization_type == "AWS_IAM" && length(aws_lambda_permission.url) == 0 && length(aws_lambda_permission.url_invoke) == 0
    error_message = "The URL must refuse unsigned calls."
  }
  assert {
    condition     = aws_lambda_permission.cloudfront["live"].source_arn == "arn:aws:cloudfront::123456789012:distribution/E123" && aws_lambda_permission.cloudfront_invoke["live"].principal == "cloudfront.amazonaws.com"
    error_message = "Only the named distribution may call it."
  }
}

run "first_step_of_closing" {
  command = plan
  variables {
    public_url              = false
    keep_public_permissions = true
  }

  assert {
    condition     = aws_lambda_function_url.this.authorization_type == "AWS_IAM" && length(aws_lambda_permission.url) == 1
    error_message = "The permissions stay until the second apply."
  }
}
