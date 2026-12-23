# Development migration reconciliation and recovery inventory

**Environment:** Development only  
**Supabase project:** `ufvgojmafmmwgfuohxph`  
**Git branch:** `yemzy-development`  
**Captured:** 2026-12-17 (updated after payroll verification-flow work)  
**Status:** Current ledger/source reconciliation completed; six historical source bodies remain unavailable.

## Verified current migration ledger

- Supabase Development reports **114 applied migration rows**.
- The `yemzy-development` repository contains **108 SQL files** in `supabase/migrations/` after this reconciliation.
- All 105 tracked migration filenames use the exact applied ledger `version` prefix.
- Six historical applied rows have no matching tracked SQL source:

| Applied version | Applied migration name |
|---|---|
| 20261216151517 | business_enterprise_services |
| 20261216151637 | unified_mixed_frequency_payroll_batches |
| 20261216151724 | configurable_versioned_payroll_approvals |
| 20261216151821 | organisation_custom_roles_and_permission_engine |
| 20261216151911 | seed_business_role_templates_and_permissions |
| 20261216160331 | connect_real_business_payroll_employee_notifications |

These are **missing historical source files**, not unapplied migrations. Their original SQL bodies have not been reconstructed or fabricated.

## Development migrations applied on 2026-12-17

| Applied version | Migration name |
|---|---|
| 20261217125417 | add_development_business_plan_assignment |
| 20261217134918 | harden_development_plan_enforcement_and_employee_counts |
| 20261217135025 | fix_employee_pay_schedule_notification_trigger |
| 20261217140215 | add_employee_salary_history_and_plan_features |
| 20261217140315 | add_employee_bulk_import_export |
| 20261217140816 | add_custom_date_financial_reports |
| 20261217141037 | use_subscription_cutoff_for_financial_report_history |
| 20261217141154 | add_priority_support_requests |
| 20261217141328 | fix_employee_summary_salary_totals |
| 20261217141456 | scope_employee_salary_summary_visibility |
| 20261217142340 | allow_payroll_draft_preparation_before_business_verification |
| 20261217142751 | add_owner_direct_payroll_confirmation_for_free_and_starter |
| 20261217142926 | harden_owner_direct_payroll_confirmation_subscription_check |

The Supabase migration application tool records the actual application timestamp in `schema_migrations.version` and preserves the supplied migration name separately. The repository filenames have been reconciled to the actual ledger version prefixes so a future Supabase CLI run will not treat these applied migrations as new work.

## Current Development subscription state (supersedes earlier snapshot; 2026-12-23)

- Four active plans: Free, Starter, Professional, Business/Enterprise.
- Plan enforcement: **enabled for all four plans**.
- Employee capacity is every employee with `archived_at IS NULL`: Active and Inactive records both count; archived records are excluded. Archive status is represented by `archived_at`, not a separate `status='archived'` value.
- Employee limits: Free 10, Starter 30, Professional 500, Business/Enterprise 5,000.
- Additional team seats (owner excluded): Free 0, Starter 2, Professional 7, Business/Enterprise 25. Pending invitations reserve seats. Free remains owner-only.
- Payroll-run employee limits: Free 10, Starter 30, Professional 500, Business/Enterprise 5,000.
- Payroll history: Free 1 calendar month, Starter 6, Professional 24, Business/Enterprise full available history. The window includes the current calendar month; boundary timestamps use Africa/Lagos midnight while stored values remain timestamptz.
- Payroll draft modes: Free per-employee; all paid plans combined. Combined drafts start with all eligible active employees selected. Owners may deselect employees with one batch reason; each excluded employee receives an individual audit record. Downgrades revalidate existing drafts and reset approval where the current plan no longer permits the run.
- Payroll item detail and payroll schedule/candidate selection are server-paginated at up to 100 rows per request, with search and branch/department filters. The legacy payroll-detail RPC is capped to its first page.
- Salary totals and salary details require `salary.view`; `payroll.view` alone does not grant salary access.
- Monthly subscription grace: 5 days; yearly: 14 days. Payroll execution is blocked from expiry throughout grace. Expiry reminders are scheduled 7, 3 and 1 Lagos calendar days before expiry and use an idempotent business/subscription-period/reminder key.
- No YEMZY-imposed payroll monetary value ceiling on any plan.
- Webhook delivery worker and subscription-expiry reminder worker are active through `pg_cron`.

## Historical source gaps

The six original migration bodies listed above remain missing. Their SQL cannot be reconstructed safely from names or current database state. Do not create replacement files under those historical version prefixes.

## Safety decision

1. Keep the current Development database intact.
2. Do not reset, rebase, clone-and-replay, repair the migration ledger manually, or promote this branch while the six original bodies remain unavailable.
3. Do not fabricate the six historical SQL files.
4. Keep Production/main untouched.
5. Before any empty-database rebuild, obtain genuine source backups for the six missing migrations or create and independently review a complete forward baseline from a trusted schema dump, including extensions, types, tables, constraints, indexes, functions, triggers, RLS policies, grants, storage configuration and non-sensitive seed data.
6. Validate any future baseline against a clean isolated Development database before release preparation.

## Live schema inventory limitation

The prior 2026-12-16 inventory of schemas, routines, triggers, indexes and RLS policies is a historical read-only checkpoint, not a complete executable schema dump. It contains no customer/business rows, secrets, tokens, encrypted payloads or live credentials. Empty-database reproducibility is therefore **not certified**.

Production project `uvyqlzttkakqjxhilwfi`, branch `main`, Production subscription data and Production deployment remain untouched.

## 2026-12-23 Stage 1A forward-migration status

Twenty-nine Stage 1A migrations were applied to Development and all 29 matching SQL source files are tracked in the Development branch. Current inventory: **227 applied migration records and 212 tracked SQL migration files**. The 29 new Stage 1A migration versions match their tracked filenames exactly.

The earlier 17 timestamp-only filename mismatches were reconciled by renaming their source files to the exact applied ledger versions; their SQL contents were preserved. The remaining historical reconciliation gap is **22 applied ledger versions without a matching tracked source filename and 7 tracked SQL files without a matching applied ledger version**. Do not invent those historical migration bodies or reset/replay the database.

No old migration body was edited, no migration history was manually rewritten, and no persistent customer/business rows were deleted as part of this Stage 1A work. All new schema changes were applied forward-only to the existing Development project.

A verified backup restore was **not** performed. The available connected Supabase actions did not provide a backup-restore workflow, so this remains a required recovery gate before any reset, replay, or Production promotion. Do not reset or replay Development to try to repair the remaining historical ledger gap.

All 29 new migration files are listed in supabase/MIGRATION_HISTORY.md. No code or migration was committed to the Production/main branch.
