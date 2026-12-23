# YEMZY PAY — Plan enforcement readiness

**Date:** 2026-12-17  
**Environment:** Development only  
**Status:** Enforcement ON for all four plans; end-to-end boundary testing and advanced feature delivery remain.

## Confirmed plan configuration

| Plan | Employees (including archived/inactive) | Additional seats | Employees per payroll | History | Draft mode | Business overview |
|---|---:|---:|---:|---:|---|---|
| Free | 10 | 0 | 10 | 1 month | Separate per employee | None |
| Starter | 30 | 2 | 30 | 6 months | One combined editable draft | Basic |
| Professional | 200 | 7 | 200 | 24 months | One combined editable draft | Full |
| Business/Enterprise | No configured cap | Unlimited | No configured cap | 24 months | One combined editable draft for eligible active employees | Advanced |

**Payroll monetary value:** no YEMZY-imposed ceiling on any plan. Payment-provider, bank and regulatory limits still apply.

## Implemented and connected

- Plan assignment and subscription display tested by the founder across all four plans.
- Plan limits and entitlement rows configured; enforcement enabled for all four Development plans.
- Archived and inactive employee records count toward employee caps.
- Free individual payroll draft mode and paid combined draft mode are enforced in backend payroll paths.
- Draft preparation, editing and revision are allowed before verification. Submission, review/approval, release and payment recording require successful business verification.
- Free/Starter use a direct owner-confirmation route after verification; Professional/Business use the approval workflow feature. The direct route is unavailable to plans that include approval workflows.
- Payroll history windows are applied to payroll read paths.
- Salary history capture/read UI for Professional and Business/Enterprise.
- Employee CSV export, new employee import and existing employee salary bulk update for Professional and Business/Enterprise.
- PDF/Excel payroll and financial report export for Professional and Business/Enterprise.
- Custom-date financial reports and employee salary roster for Professional and Business/Enterprise.
- Starter basic business financial overview/reporting.
- Real notification inbox and dashboard unread count.
- Professional high-priority and Business/Enterprise dedicated-account support request flow.
- Business API key and webhook backend, with the webhook delivery worker scheduled every minute.
- Payroll Guardian deterministic anomaly checks, Command Center and executive analytics backend foundations.

## Partial or not yet delivered

| Feature promise | Current status / recommendation |
|---|---|
| Bulk employee editing | Existing salary fields can be bulk-updated; other profile fields remain individual edits. Expand after CSV safety tests. |
| Professional integrations | No accounting, banking, HR or attendance provider connected. Keep disabled until provider contracts, credentials and end-to-end tests exist. |
| Business/Enterprise integrations | Same; not yet live. |
| Payroll Guardian | Rules-based backend exists; finish customer UI and test anomaly review/false positives. |
| Organisation Command Center | Backend exists; customer frontend remains. |
| Payroll Intelligence Assistant | Context provider exists; connect a real assistant runtime only after API key, privacy, cost and safety controls are approved. |
| Dedicated account management | Support request/workspace UI exists; staff assignment, SLA and operational delivery process remain. |
| Backups/disaster recovery | Not enabled in entitlements; configure automated backups/PITR and complete restore drills before promising this capability. |
| Premium styling | Standard vs premium visual design is a separate frontend design phase. |
| Statutory payroll calculations | Tax, pension and jurisdiction-specific rules require separate implementation and validation. |

## Required validation before release

1. Test Free employee cap at 10 and verify the 11th record is rejected even when archived/inactive records are included.
2. Test Starter cap at 30, Professional at 200, and Business with no configured cap.
3. Test team seats at 0, 2 and 7 additional users; Business unlimited.
4. Test Free per-employee drafts and paid combined drafts, including scheduled-pay employees.
5. Test payroll-run employee caps at 10, 30 and 200.
6. Test downgrade safety: existing records remain visible; adding employees beyond the new cap is blocked.
7. Test verification blocks payroll release/execution until business verification is successful.
8. Test payroll and financial history cutoffs at 1, 6 and 24 months.
9. Test that unverified businesses can create/edit drafts but cannot submit, approve, release or record payment; verify Free/Starter direct owner confirmation after verification and Pro/Business approval workflow paths.
10. Test permissions: members without salary.view cannot receive salary totals/history.
11. Test all PDF/Excel, CSV import/export, notification and support flows in the Development browser.


**Important:** Enforcement is already ON in Development. These are validation tasks, not a request to turn it on again. Production remains untouched.

## Superseding Development entitlement status — 2026-12-23

The earlier matrix and validation checklist in this 2026-12-17 readiness snapshot are historical. The current founder-approved Development values are:

| Plan | Employee capacity | Additional team seats | Payroll-run employee limit | Detailed payroll history |
|---|---:|---:|---:|---|
| Free | 10 | 0 | 10 | Current calendar month |
| Starter | 30 | 2 | 30 | Current month + 5 previous months |
| Professional | 500 | 7 | 500 | Current month + 23 previous months |
| Business/Enterprise | 5,000 | 25 | 5,000 | Full available history |

- Capacity counts all employees with `archived_at IS NULL`; Active and Inactive count, archived employees do not.
- Free is owner-only. Paid team-seat counts exclude the owner; pending invitations reserve seats.
- Combined payroll drafts default to all eligible employees selected. An owner may deselect employees with one batch reason; the backend audits each excluded employee separately.
- History windows include the current calendar month. Cutoffs are calculated at Africa/Lagos calendar-month boundaries.
- Monthly grace is 5 days; yearly grace is 14 days. Payroll execution is blocked from expiry throughout grace. Reminder notifications run 7, 3 and 1 Lagos calendar days before expiry with idempotent event keys.
- Salary totals and salary detail require `salary.view`; `payroll.view` alone is insufficient.
- Payroll detail, payroll schedule and combined payroll candidate selection are server-paginated (maximum 100 rows per request), with search and branch/department filtering.
- YEMZY PAY imposes no payroll monetary value ceiling.

These are Development-only changes. Production/main was not modified. A verified backup-restore rehearsal and the remaining historical migration-source reconciliation are still outstanding; do not reset/replay Development or promote Production until those recovery gates are resolved.
