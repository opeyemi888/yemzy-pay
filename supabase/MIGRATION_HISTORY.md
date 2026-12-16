# YEMZY PAY migration history reconciliation

**Status: documentation and evidence only. No migration repair, database reset, schema migration, or production deployment was run while preparing this record.**

## Live Supabase migration rows

Read from each project's Supabase migration history on 2026-12-16.

### Production — `yemzy-pay` (`uvyqlzttkakqjxhilwfi`)

| Version | Migration name |
|---|---|
| `20261215075721` | `protect_employee_salary_in_list_employees` |
| `20261215081338` | `add_owner_employee_status_and_archive_controls` |
| `20261215082843` | `add_owner_manual_business_finance_ledger` |
| `20261215083038` | `format_finance_trend_dates_for_charts` |
| `20261215100324` | `secure_employee_salary_and_financial_corrections` |
| `20261215100342` | `include_archived_in_safe_employee_read` |
| `20261215100436` | `allow_metadata_update_audit_events` |
| `20261215100530` | `mask_legacy_employee_pay_frequency_for_nonowners` |
| `20261215100746` | `add_metadata_only_transaction_update_rpc` |
| `20261215200034` | `add_secure_business_registration_update` |
| `20261215230041` | `harden_internal_audit_and_rls_helper` |

Production currently reports 11 applied migration rows.

### Development — `yemzy-pay-development` (`ufvgojmafmmwgfuohxph`)

| Version | Migration name |
|---|---|
| `20261215225810` | `initial_yemzy_pay_schema` |
| `20261215225949` | `harden_rls_auto_enable_permissions` |
| `20261215230926` | `align_dev_table_grants_with_production` |
| `20261215235835` | `harden_future_public_object_defaults_and_verification_trigger_acl` |
| `20261216002538` | `enable_developer_only_maintenance_api_guard` |
| `20261216070953` | `make_maintenance_guard_security_invoker` |
| `20261216071212` | `optimize_profile_rls_auth_uid_initplans` |

Development currently reports 7 applied migration rows.

## Files currently tracked in Git

### `main`

The repository tree currently contains only:

- `supabase/migrations/20261215230041_harden_internal_audit_and_rls_helper.sql`

The ten earlier production migration rows have no corresponding SQL files in the current `main` tree.

### `yemzy-development`

The repository tree currently contains:

- `supabase/migrations/20261215225810_initial_yemzy_pay_schema.sql`
- `supabase/migrations/20261215225949_harden_rls_auto_enable_permissions.sql`
- `supabase/migrations/20261215230926_align_dev_table_grants_with_production.sql`
- `supabase/migrations/20261215235835_harden_future_public_object_defaults_and_verification_trigger_acl.sql`
- `supabase/migrations/20261216002538_enable_developer_only_maintenance_api_guard.sql`
- `supabase/migrations/20261216070953_make_maintenance_guard_security_invoker.sql`
- `supabase/migrations/20261216071212_optimize_profile_rls_auth_uid_initplans.sql`

The seven development files correspond to the seven development migration rows. They are not a replacement for the missing historical production migration files.

### `yemzy-release-candidate`

The release-candidate tree currently contains:

- `supabase/ENVIRONMENTS.md`
- `supabase/migrations/20261215225810_initial_yemzy_pay_schema.sql`
- `supabase/migrations/20261215225949_harden_rls_auto_enable_permissions.sql`
- `supabase/migrations/20261215230041_harden_internal_audit_and_rls_helper.sql`

The release-candidate branch does not have its own Supabase database; its configuration is production-oriented. Do not apply its migrations to production simply because they are present in that branch. The reconstructed baseline and helper hardening are already represented in the isolated development database by the development migration chain.

## Important baseline warning

The 1,807-line development baseline was reconstructed from production schema metadata. Its original reproducible generation command was not recorded. The file includes a development Vault secret bootstrap near its end.

Its version `20261215225810` sorts before the production hardening migration `20261215230041`, while the reconstructed schema snapshot includes later hardening state. Therefore the baseline timestamp is not a valid chronological production migration marker.

**Do not apply the development baseline to production and do not mark it applied in production with `supabase migration repair` on the basis of this document.** Doing so would hide the missing historical SQL rather than recover it.

## Evidence and remaining verification

Verified from live project metadata:

- Both Supabase projects were `ACTIVE_HEALTHY`.
- Development maintenance guard is configured as `pgrst.db_pre_request=public.yemzy_maintenance_guard`; the developer JWT passed the guard and an ordinary authenticated JWT was rejected with the maintenance 503 response.
- Development maintenance guard runs as `SECURITY INVOKER` after the 2026-12-16 hardening migration.
- The two `public.profiles` RLS policies now wrap `auth.uid()` in a scalar subquery to avoid repeated per-row evaluation.
- Production had 11 migration rows; development had 3.
- The current `main` and `yemzy-development` migration-file inventories are listed above.
- Both environments had the same inspected application table columns, constraints, indexes, triggers, policies, RLS flags, and function definitions at the prior schema comparison; table ACL hashes matched. The trigger-only `protect_business_verification()` function had a tighter PUBLIC execute ACL in development than production.
- The application code inspected for dashboard, workforce overview, settings, setup, and business-finance pages uses the expected scoped RPCs for employee/workforce and financial data; no direct `.from("employees")` call was found in those inspected files.
- `js/auth.js` points to the production project on `main` and the development project on `yemzy-development`.

Not yet verified:

- A full authoritative `supabase migration list` comparison from a local CLI checkout.
- A reproducible `supabase db diff` report for both environments.
- Full original SQL recovery for the ten missing historical production migrations. A search of the current `main`, `yemzy-development`, and `yemzy-release-candidate` trees and Git history did not recover those ten original SQL files.
- Live negative tests with two authenticated users for cross-business employee and bank-detail isolation.
- Live anonymous-role attempts against bank RPCs and direct Vault access.
- Browser-level storage/session isolation across the root and `/dev/` Pages paths.
- Production backup/PITR restore readiness.
- The production leaked-password protection dashboard setting.

## Safe next sequence

1. Recover the original production migration SQL from source commits/backups or formally adopt a reviewed schema-baseline strategy.
2. Complete the missing negative authorization and browser isolation tests with dedicated synthetic development accounts.
3. Verify Vault table/function permissions with role-level tests.
4. Reconcile grants intentionally; do not grant direct employee-table access merely to make the UI work.
5. Resolve the production Auth leaked-password warning in the dashboard.
6. Only after the evidence is complete, prepare a production migration plan and obtain explicit approval for the exact production change.
