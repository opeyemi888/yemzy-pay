# YEMZY PAY Business API and Webhooks (Development)

## API authentication

Use the `X-Yemzy-Api-Key` header or `Authorization: Bearer yp_live_...`. The raw API key is returned once when created; only its SHA-256 hash is stored. Never commit a key to source control.

Keys are scoped to one business, require the creator to hold each requested permission, can expire, and are rate-limited to 60 requests/minute by default.

## Read-only endpoints

- `GET /functions/v1/business-api/v1/business` — `business.view`
- `GET /functions/v1/business-api/v1/employees?limit=100&offset=0` — `employees.view`
- `GET /functions/v1/business-api/v1/payroll/summary?from=2026-01-01&to=2026-12-31` — `payroll.view` and `salary.view`

Employee results are paginated, and do not include salary or bank details. The payroll summary is business-scoped and limited to a 12-month query range.

## Webhook events

Available event types:
- `employee.created`, `employee.updated`, `employee.archived`
- `employee.leave_requested`, `employee.leave_approved`, `employee.leave_rejected`
- `payroll.draft_created`, `payroll.submitted`, `payroll.approved`, `payroll.released`, `payroll.payment_recorded`
- `business.branch_created`, `business.department_created`

Sensitive event subscriptions require the corresponding employee/payroll/salary permissions. Payroll payloads omit amounts and salary totals.

## Signature verification

The worker signs `timestamp + "." + raw_request_body` using HMAC-SHA256. It sends:
- `X-Yemzy-Event`
- `X-Yemzy-Delivery`
- `X-Yemzy-Timestamp`
- `X-Yemzy-Signature: t=<timestamp>,v1=<hex>`

Receivers should verify the HMAC against the raw body, reject stale timestamps (recommended tolerance: 5 minutes), and deduplicate by delivery ID.

## Worker operations and current limitations

The Development `webhook-delivery-worker` Edge Function is service-role-only. It claims up to 25 queued deliveries per invocation, uses HTTPS-only destinations, screens DNS answers for private/local ranges, and never follows redirects.

No scheduler is configured in this project yet. The worker is not automatically invoked. DNS screening is not socket-level IP pinning, and live delivery/retry tests remain outstanding. Do not use this as a production integration contract until those blockers are resolved.