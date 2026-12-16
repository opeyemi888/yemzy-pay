# YEMZY PAY Supabase environments

## Environment mapping

- `main` and the root GitHub Pages site use production project `uvyqlzttkakqjxhilwfi`.
- `yemzy-development` and the `/dev/` preview use isolated development project `ufvgojmafmmwgfuohxph`.
- `js/auth.js` is intentionally branch-specific. Keep the production URL/publishable key on `main` and the development URL/publishable key on `yemzy-development`. Do not blindly copy this file between branches.
- All app pages load the shared client from `js/auth.js`; do not introduce duplicate project URLs or keys in page scripts.
- The two previews share the same browser origin and therefore share origin-scoped browser storage. Auth token storage is project-specific in Supabase JS, but app-specific localStorage keys (such as selected-business preferences) still require user/environment scoping and must never be treated as authorization.

## Development database baseline

- `20261215225810_initial_yemzy_pay_schema.sql` is a reconstructed development-only baseline for the isolated development project.
- It is currently 1,807 lines (including its explicit development-only safety header) and was reconstructed from production schema metadata. The exact reproducible generation command was not recorded.
- It creates application tables, constraints, indexes, functions, triggers, RLS policies, grants, and an idempotent development Vault-key bootstrap. It copies no production rows.
- **Never apply this baseline to production.** Its timestamp predates a production hardening migration even though the reconstructed snapshot reflects later production state; it is not a valid chronological production migration.
- The development Vault key named `bank_payload_key_v1` is generated independently in the development database. Never copy the production key or store either key in Git.
- `20261215225949_harden_rls_auto_enable_permissions.sql` removes API-role execution permissions from the internal `public.rls_auto_enable()` event-trigger helper. The database event trigger can still call it internally.
- `20261215230926_align_dev_table_grants_with_production.sql` aligns the five public-table grant sets with the inspected production grant set and removes PUBLIC/API-role execution from the trigger-only verification function. The employee UI uses scoped RPCs rather than direct table reads.

## Development-only Payroll extension

The Development project now includes the secure Payroll data model and RPC layer. Its applied migration chain is recorded in `MIGRATION_HISTORY.md`.

- Private Payroll tables: `payroll_runs`, `payroll_items`, `payroll_payments`, `payroll_payment_failures`, and `payroll_audit_log`.
- All five tables have RLS enabled and no direct `authenticated` table privileges. The browser uses scoped RPCs; the client cannot directly read or write payroll salary/payment tables.
- Payroll salary details and payment actions are owner-only at launch. Team salary and approval permissions are not enabled yet.
- Business verification is checked server-side before payroll submission, approval/rejection review, release for payment, confirmed payment recording, and failed-payment recording.
- `is_dev_payroll_preview(uuid)` is a Development-only UI/testing exemption for the email-confirmed developer who owns the business. It does not change verification status or enable approval/payment for sandbox drafts. **Never copy this function or its migration into Production.**
- The Payroll tables currently contain no payroll runs, items, confirmed payments, failed attempts, or payroll audit rows. Transactional tests used temporary fixtures and rolled back all changes.
- The Development project does contain test account/business/employee data. The test business remains `unverified`; no verification status was changed permanently.

## Migration history and reconciliation

See [MIGRATION_HISTORY.md](./MIGRATION_HISTORY.md) for the exact production/development migration rows and tracked-file gaps.

**Do not run `supabase migration repair`, `supabase db push`, `supabase db reset --linked`, or apply the development baseline to production as part of this reconciliation.** Production has historical migration rows whose original SQL files are not present in the current `main` branch. The reconstructed baseline is not a substitute for recovering those original migrations or approving a deliberate production baseline strategy.

Before any future production schema deployment:
1. Recover the original production migration SQL where possible, or document a formally reviewed baseline strategy.
2. Compare the full live production schema, grants, functions, policies, triggers, extensions, and relevant project settings against the tracked source.
3. Generate and inspect a migration-history repair plan without executing it.
4. Take/verify a production backup and obtain explicit approval for the exact production operation.
5. Apply only reviewed production migrations, then verify migration history and security checks.

Do not use a database reset or copy production data into development.

## Security notes

- Development is no longer empty: it contains a test account, business, and employee record. The business remains unverified. Recheck current data before any future test or fixture creation.
- All eight application tables had RLS enabled in both environments at the last schema check.
- The internal RLS event-trigger helper is not an API RPC endpoint and must not be executable by `anon`, `authenticated`, or `service_role`.
- Several business RPCs intentionally use SECURITY DEFINER so they can enforce owner/member access while writing through protected tables. Do not revoke them merely to silence an advisor warning; review each function's authorization logic and execute grants.
- Private audit and ledger tables have RLS enabled and no direct grants to normal client roles. The five private Payroll tables have the same protection; the `authenticated` role has no direct SELECT, INSERT, UPDATE, or DELETE privileges on them.
- The bank-detail read RPC checks authentication and business ownership before decrypting; a live cross-user negative test has not yet been run.
- Payroll authorization tests confirmed non-members are denied, unverified businesses cannot release payroll or record payment attempts, sandbox drafts cannot be submitted, and payment/failed-attempt lifecycle tests pass inside rolled-back transactions.
- Supabase Auth leaked-password protection is reported disabled on production. This is a dashboard-level Auth setting and remains an open security action; it has not been changed in this reconciliation.
\n\n## Development-only employee pay schedules\n\nDevelopment now has 29 tracked/applied migrations. The five latest migrations add individual employee payday rules, working days, payment time and timezone, schedule-aware payroll candidate discovery, schedule-validated draft creation, per-employee payday snapshots, and custom calendar interval boundary fixes. The frontend now includes a per-employee pay-schedule editor and a schedule-based payroll preparation page.\n\nThe new schedule RPCs are SECURITY DEFINER with pinned empty search paths, explicit authentication and business-owner checks, and EXECUTE revoked from PUBLIC/anon. The private payroll tables remain RLS-enabled with no direct client table grants; the application uses scoped RPCs. Existing employees are not assigned invented payday rules: their schedule remains unconfigured until the owner edits it. Daily workday selection is a schedule only, not proof of attendance. The expected payment time is informational/reminder-only; no funds move.\n\nThe Development business remains unverified. Development preview still only permits sandbox drafts and does not bypass verification for approval or payment. Production branch and database were not changed.\n

## Development data snapshot after employee/payroll testing

At the latest verification, Development contains 3 employee records: 2 non-archived active employees and 1 archived employee. No employee has an individual payday schedule configured yet; the two active employees must be configured from their employee profiles before they appear in the schedule-driven payroll workspace. One existing sandbox monthly draft with two employee items was present and has been preserved; it has no confirmed payment rows. The implementation's synthetic schedule and payroll test fixtures were executed inside rolled-back transactions and did not add persistent records.
