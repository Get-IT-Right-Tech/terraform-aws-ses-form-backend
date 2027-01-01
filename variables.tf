variable "name" {
  description = "Name for the function and everything around it: the IAM role, log group /aws/lambda/<name>, rate table <name>-rate and alarm topic <name>-alarms."
  type        = string
}

variable "description" {
  description = "Lambda function description."
  type        = string
  default     = "Website form - emails submissions through SES"
}

variable "source_dir" {
  description = "Folder with the function code (zipped as is). The handler reads ALLOWED_ORIGINS, STAGING_ORIGINS, STAGING_TO, RATE_TABLE and RATE_SALT from its environment. Give this or source_files, not both."
  type        = string
  default     = null
}

variable "source_files" {
  description = "The function code as a map of file name (path inside the zip) to text content, e.g. to combine files from more than one folder. Give this or source_dir, not both."
  type        = map(string)
  default     = {}

  validation {
    condition     = (var.source_dir == null) != (length(var.source_files) == 0)
    error_message = "Give exactly one of source_dir or source_files."
  }
}

variable "handler" {
  description = "Lambda handler."
  type        = string
  default     = "index.handler"
}

variable "runtime" {
  description = "Lambda runtime. The Node.js runtimes include the AWS SDK v3 clients for SES and DynamoDB."
  type        = string
  default     = "nodejs22.x"
}

variable "memory_size" {
  description = "Lambda memory in MB."
  type        = number
  default     = 256
}

variable "timeout" {
  description = "Lambda timeout in seconds."
  type        = number
  default     = 10
}

variable "sending_domain" {
  description = "Domain to verify in SES with Easy DKIM. Publish the dkim_records output in its DNS."
  type        = string
}

variable "from_address" {
  description = "The only From address the function may send as (an address at sending_domain)."
  type        = string
}

variable "allowed_origins" {
  description = "Site origins allowed to post to the function URL (CORS), e.g. [\"https://example.com\"]. Include the staging origins."
  type        = list(string)
}

variable "staging_origins" {
  description = "Origins (also in allowed_origins) whose submissions are tests: the handler marks them and sends them to staging_to."
  type        = list(string)
  default     = []
}

variable "staging_to" {
  description = "Inbox for test submissions from staging_origins, instead of the business's own."
  type        = string
  default     = ""
}

variable "environment" {
  description = "Extra environment variables for the function."
  type        = map(string)
  default     = {}
}

variable "extra_policy_json" {
  description = "Optional IAM policy document (JSON) for further permissions the function needs, such as a table of its own. Its statements are merged into the function's policy; give each a Sid other than Logs, RateCounters and SendEmail."
  type        = string
  default     = null
}

variable "cors_allow_methods" {
  description = "HTTP methods browsers may use on the function URL from allowed_origins."
  type        = list(string)
  default     = ["POST"]

  validation {
    condition     = length(var.cors_allow_methods) > 0 && alltrue([for m in var.cors_allow_methods : contains(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"], m)])
    error_message = "cors_allow_methods: one or more of GET, POST, PUT, PATCH, DELETE, HEAD."
  }
}

variable "cloudfront_distribution_arns" {
  description = "CloudFront distributions, in any account, that serve the function under their own address with Origin Access Control: a short name for each -> its ARN, e.g. { live = \"arn:aws:cloudfront::123456789012:distribution/E123\" }."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k in keys(var.cloudfront_distribution_arns) : can(regex("^[a-z0-9-]{1,32}$", k))])
    error_message = "Name each distribution with lowercase letters, numbers and hyphens."
  }
}

variable "public_url" {
  description = "Let anyone call the function URL. Turn off once every site reaches the function through cloudfront_distribution_arns. On a site in use, close it in two applies (see keep_public_permissions)."
  type        = bool
  default     = true
}

variable "keep_public_permissions" {
  description = "Only for closing a URL that is in use. Apply public_url = false with this on, wait 5 minutes, then turn this off and apply again. In one apply, signed requests fail for about a minute."
  type        = bool
  default     = false
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary for the function's IAM role, if the account requires one."
  type        = string
  default     = null
}

variable "log_retention_days" {
  description = "Days to keep the function's logs."
  type        = number
  default     = 30
}

variable "alarm_email" {
  description = "Email for alarms when a send fails or the function errors. Empty creates no alarms. AWS emails a confirmation link first; alarms reach the address only after it is clicked."
  type        = string
  default     = ""
}

variable "failure_log_pattern" {
  description = "CloudWatch Logs filter pattern for a failed send. The default matches log lines containing send_failed."
  type        = string
  default     = "\"send_failed\""
}
