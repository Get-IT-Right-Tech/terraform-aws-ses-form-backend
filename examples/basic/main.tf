# Minimal use: a contact form on example.com that emails hello@example.com.
# function/index.mjs is your handler (see the README for what it must do).

provider "aws" {
  region = "us-east-1"
}

module "form" {
  source = "../.."

  name           = "example-contact"
  source_dir     = "${path.module}/function"
  sending_domain = "example.com"
  from_address   = "forms@example.com"

  allowed_origins = ["https://example.com", "https://staging.example.com"]
  staging_origins = ["https://staging.example.com"]
  staging_to      = "tests@example.com"

  alarm_email = "alerts@example.com"
}

output "function_url" {
  value = module.form.function_url
}

# Publish these in example.com's DNS (any provider) to verify the domain.
output "dkim_records" {
  value = module.form.dkim_records
}
