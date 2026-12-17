# YEMZY PAY Business/Enterprise backend audit

Date: 2026-12-16  
Environment: Development Supabase only (`ufvgojmafmmwgfuohxph`) and `yemzy-development`.

## Implemented backend foundations

- Multi-business organisation, branches, departments, branch-scoped roles and permissions.
- Unified payroll draft preparation for active employees across mixed pay frequencies; editable employee selection and draft amounts.
- Versioned multi-stage payroll approvals and payroll audit history.
- Effective-dated recurring employee compensation components (fixed or percentage earnings/deductions), proration and payroll-item component snapshots.
- Explainable Payroll Guardian checks and scoped finding review.
- Employee lifecycle event history, promotion operation, branch assignment/transfer history, offboarding archive/restore foundations and leave request workflows.
- Institutional staffing periods, staff classifications, contract dates and workload allocation.
- Shift templates, branch/department scoped shift assignments, overnight shifts, timezone conversion and overlapping-shift prevention.
- Organisation Command Center and executive financial analytics RPCs with organisation/business permission checks.
- Structured payroll-intelligence context RPC for a future assistant.
- Business API key management, hashed API-key storage, expiry, permission scopes, per-key minute rate limits and read-only v1 API.
- Webhook endpoint management, signed event envelopes, event outbox triggers, retry state and a service-role-only delivery worker.
- Authenticated notification inbox RPCs and real notification triggers for accepted invitations, payroll status changes and leave decisions.
- Enterprise customer-success data model for account manager assignment, onboarding checklists, training sessions, migration projects and service requests.
- Private-table RLS, restricted direct table grants, SECURITY DEFINER RPCs with pinned search paths, and business/payroll audit records.

## Feature-by-feature readiness

| Business/Enterprise feature | Backend status |
|---|---|
| Multi-branch | Foundation implemented; full multi-account and branch-scope tests remain. |
| Central organisation control | Foundation implemented; frontend and full permission test matrix remain. |
| Advanced payroll engine | Substantial core implemented; statutory tax, pension and complex pay-grade rules remain. |
| Multi-level approval | Versioned workflow backend implemented; test every custom approver combination. |
| One editable payroll draft for active employees | Implemented in Development. |
| Employee onboarding/offboarding/transfers/promotions/leave | Foundation implemented; full lifecycle edge-case tests remain. |
| Advanced workforce management | Shift scheduling and employee lifecycle foundations implemented; attendance is separate. |
| Organisation-wide permissions/security | Foundation implemented; remaining RPCs need systematic scope tests. |
| Executive BI/financial analytics | Backend RPCs implemented; UI and real-world scale tests remain. |
| School/institutional workforce | Staffing periods, staff categories, contracts and workload backend implemented; institution-specific workflows remain. |
| Accounting/banking/HR/attendance integrations | Not connected to external providers. Employee bank-detail storage is not a bank integration. |
| Secure APIs/webhooks | Read-only API deployed; webhook queue and worker deployed, but worker scheduling and end-to-end delivery tests remain. |
| Dedicated account management/onboarding/training/migration | Service workflow data model and RPCs implemented; no support staff assigned and no operational delivery UI yet. |
| Payroll Guardian | Rules-based anomaly detection implemented; it is not an AI model. |
| Organisation Command Center | Backend RPC implemented; frontend not built. |
| Payroll Intelligence Assistant | Structured context provider implemented; no LLM/assistant runtime connected. |
| Enterprise security/audit/backups/DR | RLS, permission checks and audit trails substantially implemented. Actual backup/PITR configuration and restore drills remain outstanding. |

## Subscription plans

- Active plans: Free, Starter, Professional, Business/Enterprise.
- Active feature catalogue: 30 entries.
- Plan entitlement rows: 0 at the latest audit.
- Entitlement enforcement remains disabled for all plans.
- Plan entitlements can be edited independently through the platform-admin RPC, with audit reasons and revision history.
- The actual plan matrix is intentionally not populated until the founder's approved plan book is supplied. No plan limits or feature grants have been invented.

## API

The Development Edge Function `business-api` is deployed with JWT verification disabled because it authenticates a separate hashed YEMZY API key. It currently supports read-only endpoints:

- `GET /v1/business` — requires `business.view`.
- `GET /v1/employees?limit=100&offset=0` — requires `employees.view`; limit 1–500.
- `GET /v1/payroll/summary?from=YYYY-MM-DD&to=YYYY-MM-DD` — requires both `payroll.view` and `salary.view`.

API keys default to 60 requests/minute and may be configured with permission scopes and expiry. No write API is exposed.

## Webhooks

- Supported events include employee, leave, payroll, branch and department events.
- Payroll event payloads intentionally omit salary totals and payment amounts.
- HMAC-SHA256 signatures are sent with timestamp and delivery identifiers.
- Redirects are not followed; HTTPS and public-address DNS checks are performed.
- The `webhook-delivery-worker` Edge Function is deployed and requires the service-role bearer token.
- **Not complete:** no automatic scheduler is configured, no live endpoint delivery/retry test has been performed, and DNS is screened but not pinned at the socket layer. Do not market webhook delivery as production-ready yet.

## Known exclusions and blockers

1. No external accounting, banking, HR or attendance provider is connected.
2. No actual attendance clock-in/out or attendance reconciliation exists.
3. Payroll Guardian is deterministic rules, not AI.
4. Payroll Intelligence Assistant is a structured data context provider, not a conversational AI runtime.
5. Backup/PITR settings and restore drills are not configured or verified.
6. Webhook worker scheduling and live delivery tests remain.
7. Enterprise support tables/RPCs exist, but no account manager is assigned and no human training/migration has been delivered.
8. No frontend pages were added for the newly built backend areas in this work.
9. The six previously applied Business/Enterprise SQL migration source files listed in `supabase/MIGRATION_HISTORY.md` are still missing from the repository. Their original SQL was not fabricated.
10. Newly added backend functions have not all undergone full authenticated multi-user end-to-end tests. Schema existence is not proof of runtime correctness.

## Safety boundary

No Production database, `main` branch, Production Pages root, or Production deployment was changed. All work described here is Development-only.

---

## Development update — 2026-12-17

This section supersedes the subscription-plan readiness figures in the original 2026-12-16 audit.

### Subscription enforcement and plan book

- Active plans: Free, Starter, Professional, Business/Enterprise.
- Active feature catalogue: 35 entries; active entitlement rows: 140.
- Entitlement enforcement is now **enabled for all four plans in Development**. Each change has a founder-approved audit record dated 2026-12-17. This is not a Production release.
- Employee caps: Free 10, Starter 30, Professional 200, Business/Enterprise no configured cap. Archived and inactive employee records count toward the cap.
- Additional seats: Free 0, Starter 2, Professional 7, Business/Enterprise unlimited.
- Payroll-run employee caps: 10, 30, 200, unlimited.
- Payroll history: 1, 6, 24, 24 months.
- Draft mode: Free per-employee; paid plans combined.
- No YEMZY-imposed payroll monetary value ceiling.

### Additional backend and functional frontend work completed

- Employee salary history: private history table, initial snapshots for existing employees, salary/pay-frequency change trigger, permission-checked read RPC and owner-facing employee-profile panel.
- Employee totals: total records include archived employees; active/inactive counts exclude archived; archived count is separate in the summary. Monthly payroll equivalent is calculated from active, non-archived employees across monthly, weekly, daily, quarterly and custom frequencies, and is only returned to users with salary-view permission.
- Bulk employee CSV tools: Professional and Business/Enterprise owners can export employee records, import new employees and bulk-update existing employee salaries. Bulk editing of other existing profile fields is not yet implemented.
- Payroll and financial reporting: PDF/Excel exports, custom-date financial report RPC for Professional and Business/Enterprise, financial trends, transaction detail and current employee salary roster. Starter receives basic financial reporting.
- Priority support: Professional high-priority and Business/Enterprise dedicated-account support request flow, audit logging and request history. Enterprise workspace details are displayed where available; operational staff assignment/response workflow remains incomplete.
- Notifications: real notification inbox and dashboard unread badge are connected to backend notification data.
- Payroll draft fix: scheduled Free individual drafts now call the single-employee scheduled-draft RPC with the correct argument.
- Development plan assignment tool: protected platform-admin assignment page and Settings subscription display have been browser-tested by the founder for all four plans.
- Webhook delivery worker is scheduled and active every minute in Development.

### Current implementation gaps — do not advertise as live yet

| Promised capability | Current status |
|---|---|
| Premium vs standard dashboard styling | Functional plan tiers exist; visual design work remains. |
| Bulk edit of every employee profile field | Partial: new employee import and existing salary bulk update are implemented; other profile fields remain individual edits. |
| Professional integrations | External accounting, banking, HR and attendance providers are not connected. |
| Business/Enterprise integrations | Provider connections remain disabled in entitlements pending implementation and credentials. |
| Secure APIs and webhooks | Backend key management, read API and scheduled delivery worker exist; external end-to-end partner certification and operational monitoring remain. |
| Payroll Guardian | Explainable rules-based backend exists; polished customer-facing workflow and full operational validation remain. |
| Organisation Command Center | Backend RPC exists; full customer-facing frontend remains. |
| Payroll Intelligence Assistant | Context provider exists; no live AI assistant runtime is connected. |
| Dedicated account management | Request/workspace foundation and customer page exist; actual staff assignment and delivery process remain. |
| Backups and disaster recovery | Not enabled in plan entitlements; automated backup/PITR configuration and restore drills are not in place. |
| Statutory payroll rules | Tax, pension and other statutory calculations need jurisdiction-specific implementation and validation before launch. |

### Release position

Plan enforcement is active in Development, but full end-to-end negative testing of every feature gate and every plan boundary is still required. Do not interpret the founder's successful plan assignment/display tests as proof that every advanced feature is production-ready.

No Production database, `main` branch, merge, or Production deployment was changed.


### Payroll verification and execution flow — 2026-12-17 follow-up

- Draft preparation, editing, employee selection and revision are now allowed while business verification is pending.
- Business verification remains mandatory before submission for approval, approval/review, release for payment and payment recording.
- Free and Starter do not receive the paid approval-workflow feature. After verification, the business owner uses the direct confirmation path before release.
- Professional and Business/Enterprise use the approval workflow feature; Business supports multi-level workflow configuration.
- The direct owner-confirmation RPC is restricted to plans without approval workflows, requires an existing active subscription, a live non-sandbox draft, a business owner and verified business status. It records an approval audit event.
- Development sandbox drafts remain isolated and cannot be approved, released or used to record payments.
