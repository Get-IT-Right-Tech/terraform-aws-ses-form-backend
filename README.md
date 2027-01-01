# terraform-aws-ses-form-backend

Terraform module for a website form that emails its submissions through Amazon SES. It builds a Lambda function behind a function URL, verifies the sending domain in SES, adds a DynamoDB table for rate-limit counters, and can add CloudWatch alarms that email you when a send fails.

Maintained by [Get IT Right Tech](https://getitright.tech).

## Usage

```hcl
module "form" {
  source = "git::https://github.com/Get-IT-Right-Tech/terraform-aws-ses-form-backend.git?ref=v1.3.0"

  name           = "example-contact"
  source_dir     = "${path.module}/../../backend/contact"
  sending_domain = "example.com"
  from_address   = "forms@example.com"

  allowed_origins = ["https://example.com", "https://staging.example.com"]
  staging_origins = ["https://staging.example.com"]
  staging_to      = "tests@example.com"

  alarm_email = "alerts@example.com"
}
```

Then:

1. Publish the three `dkim_records` (CNAMEs) in the domain's DNS. SES verifies the domain within minutes.
2. Point the site's form at `function_url`. If the site sends a Content-Security-Policy, add the URL's origin to `connect-src`.
3. Click the confirmation link AWS emails to `alarm_email`. Alarms are only delivered after that.

The account needs SES production access to email anyone other than verified addresses.

### Code from more than one place

Instead of `source_dir`, pass `source_files`: a map of file name inside the zip to its text. Use it when the handler is assembled from more than one folder, for example shared code plus a site's own rules:

```hcl
  source_files = merge(
    { for f in fileset("${path.module}/shared", "*.mjs") : f => file("${path.module}/shared/${f}") },
    { "form.mjs" = file("${path.module}/form.mjs") },
  )
```

Give one or the other, not both. Text files only.

### More permissions or methods

If the handler needs more than the module grants, such as a table of its own, pass `extra_policy_json` (an IAM policy document): its statements are merged into the function's policy. Give each statement a `Sid` other than `Logs`, `RateCounters` and `SendEmail`. It may name resources created in the same apply. If browsers need methods other than POST, such as a GET that reads data for the page, set `cors_allow_methods`:

```hcl
  extra_policy_json  = data.aws_iam_policy_document.extra.json
  cors_allow_methods = ["GET", "POST"]
```

### Behind the site's own CloudFront distribution

To put the function behind a site's web ACL, serve it from the site's distribution (`api_path` in [terraform-aws-static-site](https://github.com/Get-IT-Right-Tech/terraform-aws-static-site)) and refuse everyone else:

```hcl
  cloudfront_distribution_arns = { live = "arn:aws:cloudfront::123456789012:distribution/E123" }
  public_url                   = false
```

The distribution can be in another account. On a form that is already in use, name the distribution and move the site first, then close the public URL in two applies: `public_url = false` with `keep_public_permissions = true`, wait 5 minutes, then remove `keep_public_permissions`. In one apply, signed requests fail for about a minute.

## What it creates

| Resource | Notes |
|---|---|
| SES domain identity | Easy DKIM, 2048-bit. SES uses its own MAIL FROM, so existing MX and SPF records are untouched. |
| Lambda function | Code zipped from `source_dir`, or built from `source_files`. arm64, Node.js 22 by default, logs kept `log_retention_days`. |
| Function URL | Public (`NONE` auth) unless `public_url = false`, CORS for `allowed_origins`, POST only unless `cors_allow_methods` says otherwise. Both resource-policy statements that function URLs now need. |
| IAM role | Can write its logs, update the rate table, and send only as `from_address`, plus `extra_policy_json` if given. Takes an optional permissions boundary. |
| DynamoDB table | `<name>-rate`, on demand, with TTL on `expires` so counters delete themselves. |
| Alarms (with `alarm_email`) | SNS topic and email subscription; one alarm on `send_failed` log lines, one on Lambda errors. |

## What the handler must do

The module is the infrastructure; the code is yours. The function's environment has:

| Variable | Use |
|---|---|
| `ALLOWED_ORIGINS` | Reject posts whose `Origin` header isn't in this comma-separated list. CORS alone doesn't stop non-browser clients. |
| `STAGING_ORIGINS`, `STAGING_TO` | Submissions from these origins are tests: mark them and send them to `STAGING_TO`. |
| `RATE_TABLE`, `RATE_SALT` | Count submissions per IP, contact detail and day with conditional `UpdateItem`s; hash identifiers with HMAC-SHA256 and `RATE_SALT`; set `expires`. |

Log a line containing `send_failed` when SES fails, so the alarm fires. Don't return CORS headers yourself: the function URL adds them, and duplicates break browsers.

## Costs

Next to nothing at small-business volumes. Lambda and DynamoDB stay within the free allowances, SES charges per thousand emails, and each CloudWatch alarm is about $0.10 a month.
