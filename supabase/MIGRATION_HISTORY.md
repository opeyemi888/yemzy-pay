# YEMZY PAY migration history reconciliation

## Current Development snapshot — verified 2026-12-17 (authoritative)

- Development project: `ufvgojmafmmwgfuohxph`.
- Live Supabase migration ledger: **114 applied rows**, latest version `20261217142926`.
- After the source-file reconciliation in this commit, Development now has **108 tracked migration SQL files**. Six historical applied migration bodies remain unavailable and are listed in `supabase/recovery/DEVELOPMENT_MIGRATION_RECONCILIATION.md`.
- The thirteen 2026-12-17 migrations have been renamed so each source filename uses the exact applied ledger `version` prefix. The migration ledger's `name` field preserves the migration name supplied at apply time; it is not the filename version.
- Active plan catalogue: **35 features**; active plan entitlement rows: **140** (35 × 4 plans).
- Plan enforcement is **ON for Free, Starter, Professional and Business/Enterprise** in Development. The four changes were recorded in `private.business_platform_audit_log` on 2026-12-17 with the founder-approved reason “Founder approved Development plan enforcement after entitlement readiness checks”.
- Current plan limits: Free 10 employees / 0 additional seats / 10 per payroll; Starter 30 / 2 / 30; Professional 200 / 7 / 200; Business/Enterprise no configured employee, seat or payroll-run cap. Archived and inactive employee records count toward the employee cap.
- Payroll history windows: Free 1 month; Starter 6 months; Professional and Business/Enterprise 24 months.
- Payroll draft modes: Free per-employee; all paid plans combined.
- Payroll value ceilings: none imposed by YEMZY PAY on any plan.
- The webhook delivery worker is scheduled and active in Development through `pg_cron` every minute.
- Production project, `main`, Production subscription data and Production deployment remain untouched.

Draft preparation is allowed while business verification is pending. Approval, review, release and payment recording remain verification-gated. Free and Starter use direct owner confirmation after verification; Professional and Business/Enterprise use the approval workflow feature.\n\nThe 2026-12-16 tables and counts below are historical snapshots and are superseded by this verified 2026-12-17 state.

### Applied Development migrations on 2026-12-17

| Ledger version | Migration |
|---|---|
| `20261217125417` | add_development_business_plan_assignment |
| `20261217134918` | harden_development_plan_enforcement_and_employee_counts |
| `20261217135025` | fix_employee_pay_schedule_notification_trigger |
| `20261217140215` | add_employee_salary_history_and_plan_features |
| `20261217140315` | add_employee_bulk_import_export |
| `20261217140816` | add_custom_date_financial_reports |
| `20261217141037` | use_subscription_cutoff_for_financial_report_history |
| `20261217141154` | add_priority_support_requests |
| `20261217141328` | fix_employee_summary_salary_totals |
| `20261217141456` | scope_employee_salary_summary_visibility |
| `20261217142340` | allow_payroll_draft_preparation_before_business_verification |
| `20261217142751` | add_owner_direct_payroll_confirmation_for_free_and_starter |
| `20261217142926` | harden_owner_direct_payroll_confirmation_subscription_check |

---


**Status: This began as a read-only historical reconciliation. Since then, the Payroll schema and security extensions have been applied only to the isolated Development project and their SQL has been tracked on `yemzy-development`. No Production database, Production branch, or Production deployment was changed by this work.**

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

Production currently reports 11 applied migration rows. No Production migration was applied as part of the Payroll work.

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
| `20261216112733` | `dev_only_payroll_preview_access` |
| `20261216121209` | `create_secure_payroll_core` |
| `20261216121236` | `harden_payroll_role_null_checks` |
| `20261216121303` | `restrict_payroll_salary_access_to_business_owner` |
| `20261216121310` | `enforce_owner_only_payroll_permissions` |
| `20261216121325` | `add_payroll_frequency_and_filter_employee_cycles` |
| `20261216121506` | `add_full_payroll_draft_item_amount_edit` |
| `20261216121722` | `harden_payroll_idempotency_and_duplicate_periods` |
| `20261216121754` | `tighten_payroll_input_null_validation` |
| `20261216121843` | `include_pay_frequency_in_payroll_lists` |
| `20261216122032` | `add_payroll_failed_payment_attempts` |
| `20261216122040` | `include_failed_attempts_in_payroll_detail` |
| `20261216122711` | `require_verified_business_for_payroll_release_and_payments` |
| `20261216122902` | `exclude_unapproved_drafts_from_payroll_totals` |
| `20261216122927` | `validate_null_payroll_history_pagination` |
| `20261216123332` | `require_verified_business_for_payroll_review` |
| `20261216123448` | `align_payroll_review_message_with_owner_only_policy` |

Historical snapshot on 2026-12-16: Development reported 45 applied migration rows after Business/Enterprise backend work and subsequent authorization hardening. Superseded by the current snapshot above.
## Files currently tracked in Git

### `main`

The repository tree currently contains only:

- `supabase/migrations/20261215230041_harden_internal_audit_and_rls_helper.sql`

The ten earlier production migration rows have no corresponding SQL files in the current `main` tree.

### `yemzy-development`

Historical snapshot on 2026-12-16: the repository tree contained 41 Development migration SQL files. This count is superseded by the 2026-12-17 reconciliation above. The Development-only payroll preview migration is intentionally absent from Production and must never be copied into `main`.

The Production-only historical helper migration is kept out of the Development migration directory. Development already has the equivalent RLS-helper and private-audit protections through its own baseline and hardening migrations.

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
- Production has 11 migration rows; Development has 24.
- The current `main` and `yemzy-development` migration-file inventories are listed above.
- Before the Payroll extension, both environments had matching inspected application schemas. Development now intentionally diverges from Production: it contains private Payroll tables and Payroll RPCs that have not been added to Production. Do not describe the current schemas as identical.
- The application code inspected for dashboard, workforce overview, settings, setup, and business-finance pages uses the expected scoped RPCs for employee/workforce and financial data; no direct `.from("employees")` call was found in those inspected files.
- `js/auth.js` points to the production project on `main` and the development project on `yemzy-development`.
- The Development-only `is_dev_payroll_preview(uuid)` function is restricted to the email-confirmed developer who owns the requested business. It is not a business-verification override and cannot approve or release sandbox payroll. The function does not exist in Production.
- Development Payroll tables (`payroll_runs`, `payroll_items`, `payroll_payments`, `payroll_payment_failures`, `payroll_audit_log`) have RLS enabled and no direct table privileges for `authenticated`; salary and payment access goes through owner-checked RPCs.
- Server-side checks now require verified business status before payroll submission, approval/rejection review, release, confirmed payment recording, and failed-payment recording.
- Transactional tests covered draft creation/editing, duplicate-period protection, sandbox approval blocking, non-member denial, unverified-business denial, partial payment, failed attempts, final payment, idempotent retries, audit history, and detail retrieval. Test transactions were rolled back; no test payroll/payment rows remain.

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
\n\n## Employee-specific pay schedules and schedule-driven payroll (Development only)\n\nFive additional Development migrations were applied and committed to `yemzy-development`:\n\n- `20261216131724_add_employee_payday_schedules` adds per-employee payday weekday/date, month-end rule, working days, expected payment time, Africa/Lagos timezone, schedule anchor date, and configured state. It adds owner-only create/update/read RPCs. Existing employee rows are preserved and remain unconfigured until an owner sets their schedule.\n- `20261216132209_add_employee_payroll_schedule_workspace` adds the owner-only schedule query and schedule-validated draft creation RPC. It snapshots each employee's payday date/time/timezone into the payroll item.\n- `20261216132735_include_employee_payday_snapshots_in_payroll_detail` exposes those per-employee snapshots in payroll detail.\n- `20261216132847_limit_configured_custom_pay_schedules_to_calendar_units` limits configured custom intervals to days, weeks, months, or years. Hour-based cycles are not exposed because the current payroll periods are date-based.\n- `20261216132947_correct_custom_payroll_period_boundaries` corrects month-end custom cycle boundaries.\n\nThe Development database now has 45 applied migrations. The Development branch tracks 41 migration SQL files with matching applied version numbers. Five applied Business/Enterprise migrations still require their SQL bodies to be reconstructed and committed before the branch is migration-reproducible. The employee directory total includes archived records; active/inactive figures remain separate. Existing schedule records were not guessed or backfilled. Owners must set a schedule for existing active employees before they appear in automatic payroll preparation. Daily schedules use selected working days; this is not an attendance system, so the owner must still confirm actual days worked and adjust the draft if needed. Expected payment time is a WAT reminder, not an automatic transfer. Payroll groups are created by pay frequency and pay period, while each employee keeps their own payday/time snapshot.\n\nSchedule tests covered daily working days, weekly weekday, monthly date, quarterly anchor month, custom month-end boundaries, weekly scheduled draft creation, and payroll-item payday snapshot persistence. All test fixtures and test payroll rows were rolled back.\n

## Development data snapshot after employee/payroll testing

At the latest verification, Development contains 3 employee records: 2 non-archived active employees and 1 archived employee. No employee has an individual payday schedule configured yet; the two active employees must be configured from their employee profiles before they appear in the schedule-driven payroll workspace. One existing sandbox monthly draft with two employee items was present and has been preserved; it has no confirmed payment rows. The implementation's synthetic schedule and payroll test fixtures were executed inside rolled-back transactions and did not add persistent records.


## Owner-controlled draft employee selection (Development only)

Migration `20261216142629_allow_owner_to_edit_draft_payroll_employees` adds the owner-checked `update_payroll_draft_employees` RPC. It allows a business owner to add or remove employees from an existing draft only when those employees are active, configured, and scheduled in the exact same payroll period/frequency. Existing salary edits are preserved for employees who remain selected; newly added employees receive current salary and payday snapshots. The RPC refuses non-draft payrolls and payrolls with payment records, recalculates the obligation total, and writes an audit event. Direct private-table access remains revoked.

The Development Create Payroll page now shows each employee's next scheduled occurrence, preselects the eligible employees for owner review, and creates a saved draft only after the owner confirms the selection. Saved drafts can be revised later by changing the employee list and individual salary amounts. No payroll draft is created simply by opening the page. Developer Mode is recognised by the exact founder email in the Development frontend; backend payroll creation still uses the developer-owner sandbox check, and sandbox approval/release/payment recording remain disabled.


Draft employee-selection verification: a rolled-back Development transaction exercised developer-owner sandbox eligibility, scheduled draft creation, adding a second scheduled employee to the draft, and removing that employee again. The final employee selection and item counts passed, and the transaction rollback preserved all existing employee schedules and payroll records.


## Business and Enterprise backend foundation (Development only)

Two additional Development migrations were applied and tracked on `yemzy-development`:

- `20261216151250_business_enterprise_foundation` adds optional parent organisations and organisation memberships; separates legal businesses from branches; adds branches, departments, effective-dated employee-to-branch assignments, payroll branch/department snapshots, a permission catalogue, custom business roles and scoped role assignments, independent subscription plan records, feature catalogue, per-plan entitlement rows, entitlement history, per-business subscriptions, temporary business overrides, configurable payroll workflow/stage structures, secure document metadata, real user notification records, and a private platform audit log.
- `20261216151311_fix_plan_entitlement_audit_trigger` hardens the plan-entitlement audit trigger so INSERT, UPDATE and DELETE operations return the correct trigger row and are recorded against the affected plan revision.

Every new application table has RLS enabled. Direct `anon` and `authenticated` table access is revoked; privileged operations are exposed only through authenticated RPCs that perform explicit identity and business-role checks. The initial subscription plan catalogue was seeded with Free, Starter, Professional, Business and Enterprise as separate records. A later Development-only migration retired the separate Enterprise record and consolidated its capabilities into Business, leaving four active plans. The feature catalogue is seeded independently from plans, and plan-feature matrices are intentionally not commercially populated yet. This means the entitlement structure is ready for per-plan changes, but subscription restrictions are not yet enforced across existing payroll/workforce RPCs.

Every new legal business is assigned a Free subscription record by a database trigger; existing Development businesses were backfilled to Free only if they had no current subscription. No existing business, employee, payroll run, payroll item or payment record was deleted or rewritten by these migrations.

Verification performed in a rolled-back Development transaction:
- Created an organisation and a separate legal business linked to it.
- Confirmed the new legal business received a Free subscription.
- Created branches under two different legal businesses and a department under the correct business.
- Assigned an existing employee to a branch belonging to their own business.
- Confirmed cross-business branch assignment is rejected.
- Created a custom business role using a known permission.
- Confirmed authenticated users have no direct SELECT on branches and no direct UPDATE on subscription plan entitlements.
- Temporarily changed a Starter entitlement and confirmed only Starter's revision changed, while Free and Professional remained unchanged; the audit history row was created. The test transaction was rolled back, so the plan catalogue was not modified by the test.

The Supabase security/performance/health checks completed with no critical findings at this checkpoint. Warning-level findings remain, including the existing leaked-password-protection setting and the general advisory for authenticated SECURITY DEFINER RPCs; those functions require continued review and are not being treated as automatically safe merely because the linter labels them warnings.

Not yet implemented or verified at this checkpoint:
- Commercial feature/limit matrix for each plan and end-to-end enforcement in all existing employee/payroll RPCs.
- Configurable approval workflow execution integrated into payroll submission and review.
- Secure Storage bucket policies and document upload/download RPCs; document metadata tables are present only.
- Notification delivery and read-management RPCs.
- Full organisation-level access and consolidated reporting.
- Unified all-active-employee payroll draft across mixed pay frequencies; existing schedule-grouped payroll remains until its dedicated migration and tests are completed.
- Live multi-user negative tests for custom roles, branch scoping and cross-business isolation.
- Frontend integration and browser testing.


## Additional Business/Enterprise work applied in Development

The following five migrations have also been applied successfully to the Development Supabase project:

- `20261216151517_business_enterprise_services`: entitlement administration, per-business entitlement overrides, entitlement checks for new branch/department/custom-role operations, private document bucket and Storage policies, document metadata RPCs, employee department assignment, and notification inbox/read RPCs.
- `20261216151637_unified_mixed_frequency_payroll_batches`: mixed-frequency payroll run support, all-active employee candidate retrieval, one unified payroll draft, editable employee selection, per-employee pay-period snapshots and period editing.
- `20261216151724_configurable_versioned_payroll_approvals`: versioned approval workflows, approval stages, multi-approver decisions, self-approval controls, workflow snapshots on payroll runs and approval progress retrieval.
- `20261216151821_organisation_custom_roles_and_permission_engine`: organisation-scoped custom roles, composite tenant/scope constraints, permission evaluation helper, organisation workspace summary and immutable plan-entitlement history.
- `20261216151911_seed_business_role_templates_and_permissions`: per-business built-in role templates for Business Admin, HR Manager, Payroll Manager, Finance Approver, Operations Manager, Branch Manager and Supervisor, plus permission listing and legacy membership-role mapping.

**Migration tracking warning:** these five SQL bodies were applied successfully to Development through the Supabase migration tool, but their matching SQL files have not yet been committed to `supabase/migrations/`. Do not reset, rebase, clone-and-replay, or promote this Development database until those five migration files have been reconstructed and committed with the exact versions above. The live database migration history is authoritative for what has been applied; the GitHub migration folder is not yet a complete replayable record.

The latest Business/Enterprise rollback tests passed for:
- Unified payroll candidate retrieval including all active employees regardless of their individual pay frequency.
- One mixed-frequency sandbox draft, employee removal/re-addition, individual employee period edits, and preservation of no-payment status.
- A two-stage payroll approval workflow, sequential approval to final `approved`, and rejection stopping the payroll.
- Self-approval rejection when the configured workflow disallows it.
- Organisation creation, separate child business creation, organisation custom-role creation and organisation workspace listing.
- Cross-business branch assignment rejection and authenticated direct-table privilege restrictions.

At the latest Development snapshot, the existing business, employee and payroll records remained present; no real payment rows were created by these tests. The test transactions were rolled back.

The Supabase advisor run before the latest three authorization migrations reported no critical findings. Warning categories included leaked-password protection being disabled and signed-in-callable `SECURITY DEFINER` functions. Re-run the advisor after the latest changes before treating this as a current security assessment. The new RPCs pin `search_path` and perform explicit identity, membership, scope and role checks, but the warnings still require a broader security review before launch.

Still not complete:
- Populate the commercial feature/limit matrix for the four active plans and test each plan's exact limits.
- Complete entitlement enforcement across all legacy employee and payroll RPCs, team invitations/seats, organisation business creation, and every document/storage path. Current guards cover branch/department/custom-role creation, employee creation/activation, unified payroll creation/editing and selected document operations.
- Finish custom permission integration for employee read/list scoping, archive/restore, all legacy payroll entry points, organisation membership lifecycle and reports. Current permissions cover branch/department/role management, employee create/status/pay settings, unified payroll preparation, payroll views, approval, release, manual payment and draft editing.
- Add organisation-level consolidated financial reporting with explicit sensitive-data permissions.
- Add complete team invitation, acceptance, removal and organisation membership lifecycle.
- Add document upload UI, malware/content validation, signed-download flow and retention/expiry automation.
- Connect notification creation to all relevant business events and add scheduled reminders.
- Update the frontend to the unified payroll workspace and Business/Enterprise management screens.
- Run multi-user end-to-end tests and browser tests.


## Authorization and plan-gate hardening after the five untracked migrations

Three additional Development migrations have been applied and their matching SQL files committed to `yemzy-development`:

- `20261216152738_harden_enterprise_role_scope_and_tenant_checks`: corrected department-scoped permission evaluation; replaced legacy owner/admin-only checks in branch, department and custom-role management with permission checks; prevented admins from delegating permissions they do not hold; added separate document view/manage permissions and document-scope/storage entitlement checks; tightened organisation workspace access; fixed NULL-sensitive membership checks.
- `20261216152903_connect_employee_and_unified_payroll_entitlements`: connected employee creation and pay-setting operations to employee/salary permissions and the active-employee plan limit; connected employee activation to the plan limit; connected the all-active unified payroll candidate/draft flow to payroll permissions and its plan feature; enabled payroll submission and approval-status access through explicit permissions.
- `20261216153001_permission_based_payroll_workflow_access`: integrated custom permissions into payroll workspace/history, salary detail, schedule access, draft cancellation/employee selection/amount edits, payroll release and manual payment recording.

Verification in rolled-back Development transactions:
- Eight unauthorised management attempts by a non-member were rejected.
- An HR custom role could create an employee when granted employee and salary management permissions, but could not create a branch without branch-management permission.
- A payroll-view-only role could read payroll workspace and history but was denied salary detail without `salary.view`.
- Explicitly disabling the unified payroll feature for Free blocked candidate retrieval server-side.
- Changing one plan's entitlement changed only that plan's revision and left all other plans unchanged.
- Owner branch, department and custom-role operations passed; test records were rolled back.

The three new migrations are tracked with their exact applied versions. The five applied migrations still missing exact SQL files are:
- `20261216151517_business_enterprise_services`
- `20261216151637_unified_mixed_frequency_payroll_batches`
- `20261216151724_configurable_versioned_payroll_approvals`
- `20261216151821_organisation_custom_roles_and_permission_engine`
- `20261216151911_seed_business_role_templates_and_permissions`

Do not reset, rebase, clone-and-replay, or promote Development until those five SQL bodies have been recovered and committed. No Production branch or Production Supabase project has been changed.


## Independent plan enforcement foundation (Development only)

Migration `20261216153225_add_plan_local_entitlement_enforcement_switch` adds a plan-local `entitlements_enforced` switch and a platform-admin RPC to enable or disable enforcement for one plan at a time. A plan can be configured and enforced without changing any other plan. When enforcement is off, pre-launch businesses continue to use existing functionality. When enforcement is on, missing feature rows fail closed; explicitly configured plan entitlements and time-bounded business overrides determine access. `get_business_entitlements` now reports whether the current plan is enforced and whether each feature has an explicit configuration.

A rolled-back test enabled a Starter feature and enforcement, moved a test business subscription to Starter, confirmed the enabled feature was available and an unconfigured feature was blocked, then moved the test subscription back to Free and confirmed Free remained unenforced. No plan, subscription or entitlement changes persisted. The existing per-plan revision and audit mechanism remains in place.

This meets the technical requirement that a future Starter-only feature change can be made independently without changing Free, Professional or Business. The commercial feature/limit matrix is still intentionally unpopulated; plan caps and feature packaging must be set before subscription enforcement is activated for customers.


## Employee scope and document storage hardening

Additional Development migrations:
- `20261216153321_scope_employee_reads_and_lifecycle_permissions`: employee list/detail salary visibility now respects employee-view and salary-view permissions; branch/department scope is applied row-by-row; archive, restore, status and pay-schedule operations check the employee's scope.
- `20261216153328_allow_scoped_employee_permission_list_entry`: allows branch/department-scoped roles to enter employee list RPCs while retaining per-row scope filtering.
- `20261216153347_remove_implicit_manager_permission_escalation`: a legacy `manager` membership no longer silently receives the broad, business-wide Operations Manager role. Custom roles must be explicitly assigned. Legacy `admin` membership still receives the protected Business Admin template.
- `20261216153453_harden_private_business_document_storage`: document bucket remains private, per-file upload limit is 10 MiB, allowed MIME types are PDF/JPEG/PNG/DOCX/XLSX, and Storage reads now use the separate document-view permission rather than requiring document-management permission.

Rolled-back multi-user tests confirmed:
- A branch-scoped HR role saw only the employee assigned to its branch.
- The role could view that employee's salary only because it held `salary.view`.
- It could not archive an employee outside its assigned branch.
- It could archive and restore an employee inside its assigned branch.
- The legacy manager membership did not silently add business-wide Operations Manager permissions.
- With plan enforcement enabled in a rollback test, the active employee cap and branch cap blocked creation beyond their configured limits.

Storage limitations still outstanding: malware/content scanning is not connected; file upload/download UI and signed-download experience are not built; document retention and expiry automation are not built. The 10 MiB cap is a per-file platform guard, separate from the future per-plan total storage quota.


## Latest plan enforcement hardening (Development only — 2026-12-16)

Two additional migrations are now applied to Development and their exact SQL files are committed on `yemzy-development`:

- `20261216154106_enforce_advanced_reports_entitlement`: the owner-only business financial overview now checks the `reports.advanced` entitlement on the server. This check remains inactive for pre-launch subscriptions while their plan enforcement switch is off.
- `20261216154149_require_complete_entitlement_matrix_before_enforcement`: a plan cannot have entitlement enforcement enabled until every active feature-catalog entry has an explicit row for that plan. This prevents a partially configured plan from accidentally blocking customers from unrelated features. The guard applies independently to each plan.

Verification used rolled-back transactions:
- With the Free plan temporarily enforced and `reports.advanced` disabled, the financial overview RPC was denied; when enabled in the same transaction, the overview returned its expected summary.
- An attempt to enable enforcement for a plan with missing entitlement rows was rejected and left its enforcement switch unchanged.
- A Starter-only entitlement edit created a history record and did not create or modify the corresponding Free plan row.
- The transactions were rolled back; no plan, entitlement, subscription, business, employee or payroll data was changed by these tests.

At the 2026-12-16 15:55 UTC checkpoint, live Development migration history reports 57 applied migrations. The five original Business/Enterprise migration SQL bodies from versions `20261216151517` through `20261216151911` remain the only known missing tracked migration files. Do not reset, rebase, clone-and-replay, or promote this Development database until those exact SQL bodies have been recovered and committed.

The feature catalogue currently contains 13 active features, but all four active plan entitlement matrices remain intentionally unpopulated and all four active plan enforcement switches remain off. The legacy Enterprise record is inactive and retained only for historical reference. This is deliberate: the commercial Free/Starter/Professional/Business limits and inclusions have not been finalised, so no invented limits have been applied to customer access. The backend now prevents enforcement from being activated before each plan's full feature matrix is configured.

The latest verified Development code commit at this checkpoint is `cbb5b0c4721e669905f2ee0aec3189a228bfa793`; GitHub Pages workflow run `49838919427` (run 433) completed successfully. The later migration-history documentation-only commit is `200ca923daf014fc4bdc800e6012868cbf50a981`. This confirms the Development site deployment job succeeded; it does not mean unfinished Business/Enterprise frontend screens are complete. The Development branch is currently 192 commits ahead of and 17 commits behind `main`; no merge or rebase was performed, and Production remains untouched.


## Four-plan subscription catalogue correction (Development only)

Migration `20261216155218_consolidate_business_and_enterprise_into_four_plans` retires the separate Enterprise plan record and consolidates Enterprise-level capabilities into the independently configurable Business plan. The four active plans are Free, Starter, Professional and Business. The legacy Enterprise row is retained inactive for historical referential integrity; it is not selectable for new subscriptions. A database constraint prevents any additional active plan code outside the four agreed plans. No subscription was moved because Development had zero Enterprise subscriptions; the existing Free subscription was preserved. All four active plan entitlement matrices remain unpopulated and enforcement remains off pending the commercial feature/limit decisions.

Verification after the migration: Development reports exactly four active plans, one inactive legacy Enterprise record, zero Enterprise subscriptions, and all four active plans still have enforcement disabled. Production was not changed.

The exact applied migration filenames for the two preceding entitlement guards have also been corrected to match the live database versions `20261216154106` and `20261216154149`. The earlier incorrectly timestamped duplicate files were removed from `yemzy-development`.


## Follow-up security and four-plan verification (Development only — 2026-12-16 15:55 UTC)

- Four active subscription plans are now Free, Starter, Professional and Business. The legacy Enterprise plan row remains inactive for historical reference; a database constraint prevents any fifth active plan code. No Enterprise subscriptions existed to migrate, and the existing Free subscription remains unchanged. All four active plan entitlement matrices remain empty and enforcement remains disabled until commercial limits and inclusions are agreed.
- Migration `20261216155218_consolidate_business_and_enterprise_into_four_plans` records the four-plan change.
- Migration `20261216155401_scope_business_structure_to_branch_and_department_permissions` changes `get_business_structure` so branch and department lists are filtered by the caller's corresponding scoped view permissions. A rolled-back test confirmed an owner can retrieve the business structure and a non-member is denied.
- Migration `20261216155441_pin_business_registration_rpc_search_path` pins the business-registration update RPC to an empty search path. A catalog check confirmed the setting.
- A read-only grants check found zero public tables without RLS policies that still grant SELECT to anon or authenticated. This is why the advisor's RLS-enabled/no-policy informational findings are not automatically direct-access vulnerabilities; private and sensitive application tables remain accessed through scoped RPCs.
- Catalog inspection found the public SECURITY DEFINER functions use an empty search path, except the internal RLS auto-enable trigger function which pins `pg_catalog`; anon execution is revoked from the inspected functions. The advisor still reports 77 signed-in-callable SECURITY DEFINER RPCs because authenticated RPC access is intentional for these API functions, but each remains subject to manual function-level authorization review.
- The latest advisor still reports leaked-password protection disabled. This is a Supabase Auth project setting and remains a pre-launch action in the Supabase dashboard; it was not changed by SQL.
- Five applied migration bodies remain missing from the GitHub migration directory: versions `20261216151517` through `20261216151911`. Do not reset, rebase, clone-and-replay or promote Development until these exact source bodies are recovered and tracked.


Migration reconciliation after the latest two security migrations: Development has 57 applied migration rows and 52 tracked SQL migration files. The only five missing tracked SQL bodies are the exact versions `20261216151517` through `20261216151911` listed above. The latest successful Pages run 433 deployed the Development code commit; the later documentation-only update does not change application code.


## Organisation member lifecycle foundation (Development only)

Migration `20261216155758_add_organisation_invitation_and_membership_lifecycle` adds a private organisation invitation table with SHA-256 token hashes, seven-day expiry, one pending invitation per email, verified-email acceptance, inviter permission revalidation, optional organisation custom-role assignment, revocation, member listing and member removal. Organisation member-management permissions are checked server-side; custom-role creation and assignment cannot delegate permissions the actor does not hold. Organisation owners cannot be removed or replaced through these RPCs. Direct table privileges are revoked and RLS is enabled.

Rolled-back tests passed for organisation creation, custom role creation, invitation creation/listing, duplicate pending invitation rejection, revocation, revoked-token replay rejection, email-mismatch rejection, non-member read denial and non-member invite denial. All fixtures and invitation rows were rolled back. A successful acceptance by a second verified user still requires a dedicated second test account; email delivery and organisation-management frontend screens are not yet connected. No organisation seat quota was invented because the agreed entitlement catalogue currently defines team seats at the business scope only.


## Retired-plan assignment and invitation revalidation hardening (Development only)

- Migration `20261216155954_prevent_assigning_retired_subscription_plans` adds a database trigger that rejects new or changed business subscriptions targeting inactive plans. A rolled-back test attempted to move the existing Free subscription to the retired Enterprise record; the database rejected it and the Free subscription remained unchanged.
- Migration `20261216160023_revalidate_org_role_permissions_on_invite_acceptance` rechecks the inviter's current organisation member-management permission and every permission contained in the invited custom role at acceptance time. This prevents an invitation from granting permissions the inviter has since lost.
- Current Development migration history: 57 applied rows; 52 tracked SQL files; exactly five applied Business/Enterprise SQL bodies remain missing (versions `20261216151517`–`20261216151911`). Do not reset/rebase/replay/promote while these exact source bodies remain unrecovered.
- Current plan check: four active plans, one inactive legacy Enterprise record, zero active plans with entitlement enforcement switched on. The organisation invitation table has RLS enabled and no direct anon/authenticated SELECT privileges; anon cannot execute the invitation acceptance RPC or the private organisation permission helper.
- Latest Supabase security advisor: 33 informational RLS-enabled/no-policy notices, 83 signed-in-callable SECURITY DEFINER RPC warnings, and one leaked-password-protection warning. The no-policy tables have direct table grants revoked; the SECURITY DEFINER functions are authenticated API RPCs and are under ongoing function-level authorization review. Leaked-password protection remains a dashboard setting not changed by SQL.


## Unified payroll and document metadata follow-up (Development only — 2026-12-16)

- The Create Payroll frontend now uses the unified mixed-frequency candidate RPC. It presents all active, non-archived employees together in one batch regardless of frequency, preselects employees who are not already in another open payroll, and lets the owner remove employees before saving one draft. The owner chooses the review window; each configured employee retains the suggested period and payday snapshot. Employees already present in an open payroll are clearly marked and cannot be duplicated in a new batch.
- The payroll detail RPC now returns each item's saved pay-period start/end. The detail page exposes per-employee period editing for unified drafts through `update_unified_payroll_item_period`. The legacy same-frequency employee picker is hidden for mixed-frequency runs.
- Development migration `20261216162920_expose_unified_payroll_item_periods_in_detail` adds those period fields to the scoped payroll detail response.
- Development migration `20261216162947_align_business_document_metadata_bucket_default` aligns the business-document metadata default with the actual private Storage bucket ID `yemzy-business-documents`. The bucket is confirmed private and has the 10 MiB file-size cap and allowed MIME types.
- Development now reports 60 applied migration rows. The six known applied migrations without matching SQL source files in the Development migration directory are the five original Business/Enterprise migrations `20261216151517`–`20261216151911`, plus `20261216160331_connect_real_business_payroll_employee_notifications`. Do not reset, rebase, clone-and-replay, or promote Development until all six exact source bodies are recovered and tracked.
- Four active subscription plans remain Free, Starter, Professional and Business; the legacy Enterprise record is inactive. Commercial entitlement matrices remain unpopulated and enforcement remains disabled pending approved feature/limit packaging.
- The current branch comparison is 195 commits ahead of and 17 behind `main`. No merge or rebase was performed; Production remains untouched.

## Business/Enterprise implementation checkpoint — 2026-12-16 (Development only)

Three further Development migrations have been applied and their SQL sources are tracked using the exact applied version prefixes:

- 20261216190127_20261216190000_enterprise_feature_catalog_and_employee_leave_foundation: expands the independently editable feature catalogue from 13 to 31 active features, adding categories and sort order; registers feature keys for advanced salary structures, employee lifecycle, leave, advanced/institutional workforce, executive intelligence, accounting/banking/HR/attendance integrations, secure APIs, webhooks, dedicated enterprise services, Payroll Guardian, Organisation Command Center, Payroll Intelligence Assistant, audit trails, and backup/disaster recovery. It adds scoped employee lifecycle event storage and leave-request storage, RLS, revoked direct table privileges, lifecycle recording, leave request creation, leave review, and leave listing RPCs. Leave requests reject invalid dates, overlapping pending/approved periods, unsupported leave types, and self-approval; all writes create private audit records.
- 20261216190242_20261216191500_secure_invitation_preview_and_member_role_reassignment: adds a signed-in invitation preview RPC and an atomic scoped member-role replacement RPC. Role replacement protects owners, validates business/branch/department scope, prevents delegation of permissions the actor does not hold, preserves unrelated branch/department assignments where appropriate, and records before/after audit data.
- 20261216190412_20261216192500_require_authentication_for_invitation_preview: hardens invitation preview to require authentication. Anonymous access was deliberately removed after the security advisor flagged the initial anonymous SECURITY DEFINER design.

The Development frontend was also updated:
- js/auth.js preserves a team invitation URL when it redirects a signed-out user to login.
- login.html accepts only a same-origin, app-local team-invitation.html return target with a valid 64-character token, preventing open redirects.
- team-invitation.html and js/team-invitation.js show the business, inviter, invited email, role and expiry after sign-in; wrong-account sessions are blocked and can switch accounts.
- js/team-management.js now exposes scoped role replacement controls for non-owner team members.

Verification performed:
- Development migration history now reports 66 applied rows.
- The feature catalogue contains 31 active entries, including the 18 new enterprise feature areas. No commercial plan entitlements were invented or seeded.
- All four plan enforcement switches remain off and the plan entitlement table remains empty. This is intentional until the complete approved feature/limit matrix is configured.
- The new leave/lifecycle tables and RPCs exist. A rollback-only transaction exercised lifecycle event recording, leave-request creation and listing against existing Development test data; the transaction was rolled back.
- Invitation preview and role replacement functions exist. Browser-level invitation testing and real multi-user role-replacement testing are still required.
- The security advisor initially identified the invitation preview as anonymously executable; this was corrected in the subsequent migration. Authenticated SECURITY DEFINER RPC findings remain generic lint warnings and require ongoing per-function authorization review. Leaked-password protection remains a Supabase Auth dashboard setting.

Important remaining constraints:
- The six previously applied Business/Enterprise migration SQL bodies from versions 20261216151517–20261216151911 and 20261216160331 are still missing; these three new tracked migrations do not recover those original sources.
- The new lifecycle event RPC records HR events; it does not yet implement every underlying onboarding/offboarding/transfer/promotion workflow. Leave balance accrual, entitlement policies, holiday calendars and payroll integration are not yet implemented.
- No Edge Functions currently exist in Development. Secure external API/webhook delivery, provider integrations, anomaly detection, assistant workflows, Command Center and backup/restore automation remain future implementation work.
- The Development login/registration experience remains restricted to the existing test developer accounts during maintenance. This work does not enable public self-registration in Development.
- No Production database, main branch, Production Pages deployment or Production settings were changed.

## API credential and webhook foundations (Development only — 2026-12-16)

Three additional migrations are applied and tracked:
- 20261216190704_enterprise_api_keys_and_webhook_delivery_foundation: creates private business API-key records (SHA-256 hash only; the raw key is returned once at creation), permission-scoped key creation/list/revocation RPCs, private webhook endpoint and delivery tables, Vault-backed per-endpoint signing secrets, endpoint management RPCs, service-role-only API-key authentication, event enqueue, delivery claim/completion and signing-secret retrieval RPCs. Direct anon/authenticated table access is revoked and RLS is enabled.
- 20261216190724_enterprise_api_key_and_webhook_security_corrections: corrects the API-key token length validation and rejects IPv6 literal webhook URLs in addition to local/private host patterns.
- 20261216190806_harden_webhook_delivery_retries_and_revocation: adds processing leases, reclaims stale processing jobs, fails deliveries after the retry ceiling, and marks pending/processing deliveries failed when an endpoint is revoked.

Verification from Development catalog metadata:
- The three new private tables have RLS enabled and no direct anon/authenticated SELECT privileges.
- API key and webhook management RPCs are executable by authenticated users only and perform owner/permission checks; service-only authentication, enqueue, claim, completion and Vault-secret retrieval RPCs are not executable by anon or authenticated users and are granted to service_role only. All inspected new RPCs pin an empty search_path.
- Vault currently contains only the pre-existing bank encryption secret; no webhook secret or test API key was created during this verification.
- No critical Supabase security findings were returned. The security warning report contains the existing leaked-password protection setting and generic authenticated SECURITY DEFINER RPC warnings (96 findings); these RPCs require continued per-function review. Performance and health checks returned no warning-level findings at this checkpoint.

Not yet complete:
- No Edge Functions are deployed in Development. API key verification is a server-only primitive; there is not yet a public API gateway or documented business-resource API surface.
- Webhook endpoint registration, secret storage and retry queue are present, but delivery is not yet dispatched. There is no worker/scheduler, and existing employee/payroll/business events have not yet been wired into the enqueue RPC. SSRF-safe DNS/IP validation and redirect handling must be implemented in the delivery worker before external delivery is enabled.
- Accounting, banking, HR and attendance provider integrations are not connected. API key and webhook management frontend screens are not yet built.
- The rollback-only API/webhook workflow test was blocked by the tool safety layer and was not executed; only schema, ACL, RLS and function-definition checks were completed. No test credentials or Vault secrets were created.
- No Production database, main branch or Production deployment was changed.


## Superseding Development reconciliation — 2026-12-16 evening

This section supersedes earlier Development migration counts and Business/Enterprise missing-file counts above. The older entries remain as a historical record of earlier checkpoints.

- The live Development Supabase project now reports **94 applied migration rows**.
- The new Business/Enterprise work added 31 migrations from `20261216190127` through `20261216193413`. All 31 corresponding SQL source files have been checked into `yemzy-development` under `supabase/migrations/` using the exact applied version and migration name.
- The following six previously applied migrations still do not have their original SQL source files in the repository. Their source was not reconstructed by guessing:
  - `20261216151517_business_enterprise_services`
  - `20261216151637_unified_mixed_frequency_payroll_batches`
  - `20261216151724_configurable_versioned_payroll_approvals`
  - `20261216151821_organisation_custom_roles_and_permission_engine`
  - `20261216151911_seed_business_role_templates_and_permissions`
  - `20261216160331_connect_real_business_payroll_employee_notifications`
- Do not reset Development, run a blind replay, or use migration repair to conceal these six gaps. A reviewed forward baseline/recovery snapshot is still required before claiming the Development migration chain is fully reproducible from an empty database.
- Development now has the following new Edge Function source files:
  - `supabase/functions/business-api/index.ts`
  - `supabase/functions/webhook-delivery-worker/index.ts`
- `supabase/config.toml` records the Development project reference and function JWT settings. The API function authenticates its own YEMZY API key; the webhook worker requires the service-role bearer token.
- The new feature catalogue contains 30 active feature entries. There are still zero plan-entitlement rows and enforcement remains disabled for all four plans. This is intentional: the approved plan-book matrix has not yet been provided, so no plan grants or limits have been invented.
- The six missing original SQL sources remain the only known historical Business/Enterprise source gap; all 31 migrations from the latest evening work are tracked.

### New Development scope and test caveats

The latest Development work adds compensation components and payroll snapshots, Payroll Guardian rule checks, employee lifecycle and leave workflows, institutional staffing, shift scheduling, organisation Command Center and executive analytics RPCs, scoped read-only API endpoints, webhook event queue/worker, real notification RPCs/triggers, payroll-intelligence context, and Enterprise customer-success service records.

These additions are schema/function deployments, not proof that every feature is production-ready. Full authenticated multi-user tests remain outstanding for the new API, webhook, institutional, shift, Enterprise support, and notification flows. The webhook worker has no automatic scheduler configured and no live endpoint delivery test has been performed. Backup/PITR configuration and restore drills remain unverified.

No Production migration, Production branch change, merge, or Production deployment was performed. Keep all further work on Development until an explicit Production release approval is given.

## Development reconciliation update — 2026-12-16, latest backend work

This section supersedes earlier Development migration counts above; those counts remain as historical checkpoints from when they were written.

- The Development Supabase project currently reports **96 applied migration rows**.
- The yemzy-development branch currently contains **90 migration SQL files**.
- All 90 tracked filenames now match an applied migration version. There are no un-applied/misnamed migration files in the Development migration directory.
- **Six applied migrations still have no matching SQL source file** and remain a migration-reproducibility blocker:
  - 20261216151517_business_enterprise_services
  - 20261216151637_unified_mixed_frequency_payroll_batches
  - 20261216151724_configurable_versioned_payroll_approvals
  - 20261216151821_organisation_custom_roles_and_permission_engine
  - 20261216151911_seed_business_role_templates_and_permissions
  - 20261216160331_connect_real_business_payroll_employee_notifications
- Do not invent these six original SQL bodies, reset Development, or use migration repair to conceal the gap. Recover the originals from a trustworthy source or create a separately reviewed forward-recovery baseline before any reset/rebase/promotion.
- The two latest backend migrations are tracked under their exact applied versions: 20261216194010_add_missing_foreign_key_covering_indexes and 20261216194251_schedule_secure_webhook_delivery_worker.
- The developer-test-account migration is now named 20261216173912_add_second_development_test_developer.sql, matching the live migration version.

### Latest Development backend checks

- All 141 public-schema SECURITY DEFINER functions inspected have a pinned search_path; no anonymous-role execution grants were found for these functions.
- The security advisor currently reports zero critical issues. Remaining warnings include Supabase Auth leaked-password protection being disabled and 124 authenticated-callable SECURITY DEFINER RPCs. Those RPC warnings are expected for the application's RPC architecture only where each function performs its own authentication, tenant, permission, and entitlement checks; continue auditing them as code changes.
- RLS-no-policy informational findings include private tables and public tables with no direct anon/authenticated table grants. Do not add blanket policies or direct table grants merely to silence this informational warning.
- All 105 previously reported unindexed foreign keys now have covering indexes. The advisor reports additional unused indexes in this fresh Development workload; do not drop them blindly because foreign-key indexes also protect delete/update performance.
- The Business API Edge Function is deployed at version 3. A numeric pagination validation bug was corrected.
- The webhook delivery worker is deployed at version 3 and authenticates scheduled invocations using a Vault-backed HMAC signature with timestamp and one-time nonce protection. A one-minute pg_cron job is active, and a real dispatch test returned HTTP 200 with zero pending deliveries.
- The Development project only was changed. No Production database migration, Production Edge Function, main branch content, or Production deployment was intentionally modified by this backend work.

### Remaining work that is not honestly classed as complete

- Provider-specific accounting, banking, HR, and attendance integrations still need actual provider adapters, credentials, and sync contracts. Feature catalog entries alone are not a completed integration.
- Payroll Intelligence currently has a secure, permission-scoped data-context provider; a conversational AI response layer still needs a configured model/provider secret and evaluation.
- Backup and disaster-recovery readiness is not proven by application tables or audit logs. Supabase backup/PITR configuration and a restore drill must be verified at the project/plan level.
- Dedicated account-management/onboarding/training/migration workflows now have Development backend records and service-role operations, but real human account-manager staffing and operational service delivery are external business operations.
- Invitation sign-in/create-account return-to-invitation convenience is a frontend/auth-routing task and remains for the later frontend phase.
- The Business/Enterprise entitlement system supports independently editable, versioned feature rows for each active plan, but the commercial matrix is intentionally not populated or enforced yet. Lower-tier plan details and final limits/pricing have not been supplied; Business/Enterprise enforcement must remain off until all 31 active feature rows are deliberately configured and unfinished integration/DR scope is resolved.


## Final Development migration reconciliation record — 2026-12-16

A separate recovery inventory has been committed at `supabase/recovery/DEVELOPMENT_MIGRATION_RECONCILIATION.md` on `yemzy-development`. It records the verified live migration ledger, the exact six missing historical source files, and the live catalog inventory. It deliberately does not fabricate original SQL or masquerade as an executable baseline.

- Live Development migration ledger: **96 applied rows**.
- Tracked Development migration directory: **90 SQL files**; all 90 filenames match applied versions.
- Remaining discrepancy: exactly the six historical applied migrations listed in the recovery inventory.
- No migration history rows were repaired, deleted, or rewritten. No database schema or data was changed by this reconciliation.
- No reset, rebase, replay, merge, or Production operation was performed.
- Development remains usable in place, but a clean empty-database rebuild is **not certified** until the original SQL is recovered or a complete, independently reviewed forward schema baseline is produced and tested in isolation.


## Development Pages deployment repair (2026-12-16)

The Development branch Pages workflow now assigns a unique artifact name using the GitHub run ID and attempt number, and passes the same name to the deployment action. This prevents duplicate `github-pages` artifacts from colliding when a failed deployment is retried. The change is Development-only; the Production workflow on `main` was not modified.


## Bulk employee spreadsheet workspace — Development-only backend completion (2026-12-17)

The Development Supabase project received the following applied migrations for the spreadsheet workspace and its Business/Enterprise-only extensions:

- `20261217210830_build_enterprise_bulk_spreadsheet_workspace`
- `20261217210851_add_bulk_import_approval_and_audit_readers`
- `20261217210901_add_named_bulk_employee_spreadsheets`
- `20261217210914_ignore_blank_rows_during_bulk_approval`
- `20261217211223_complete_enterprise_employee_audit_and_permissions`
- `20261217211336_add_enterprise_workforce_analytics_and_error_reports`
- `20261217211358_gate_advanced_employee_permissions_on_role_replacement`
- `20261217211459_enforce_bulk_approval_role_entitlement_for_all_assignments`
- `20261217211536_enforce_business_approval_entitlement_on_decision`
- `20261217211659_require_business_wide_bulk_import_approver_roles`
- `20261217211723_include_employee_change_details_in_business_audit_feed`
- `20261217211908_lock_bulk_spreadsheets_while_pending_approval`
- `20261217212119_include_payroll_change_details_in_business_audit_feed`
- `20261217212244_align_custom_hour_interval_constraint`
- `20261217212348_include_actor_names_in_business_audit_feed`
- `20261217212423_require_salary_view_for_spreadsheet_operations`
- `20261217212436_require_salary_view_for_bulk_registration_rpc`

### Behaviour and security now applied

- Professional capacity is 200 rows per saved spreadsheet; Business/Enterprise capacity is 1,000 rows per saved spreadsheet.
- Saving and reopening incomplete or blank drafts does not consume employee quota. Employee quota is enforced only during final registration.
- Completely blank rows are ignored during registration. Partially completed employee rows must pass validation before registration.
- Draft payloads, including optional bank details, continue to use the existing server-side encryption helper.
- Business/Enterprise bulk imports use a separate approval entitlement and an approval queue. Approval can be delegated only through a Business-wide custom role carrying `employees.bulk_import.approve`; this permission is rejected on lower plans and narrower branch/department roles.
- Business/Enterprise error reports, employee/business audit history, workforce analytics, advanced team permissions and dedicated account-support entry points are separately entitlement-gated.
- Employee audit events now include profile edits, create/archive/restore events, salary history, lifecycle changes, bank-detail audit metadata and bulk-import events. Bank account audit output exposes only the last four digits, not the full account number.
- Public RPC entry points revoke anonymous execution; authenticated calls validate user identity, business permissions and plan entitlements.
- The new frontend is committed to `yemzy-development` only. Pages deployment run #745 succeeded for commit `0f1f43d84befbec6b6e17d94c400e30f13510674`. Production/main was not modified.

### Historical migration source reconciliation warning

The counts in the earlier migration checkpoint above are historical and have been superseded by the 2026-12-23 reconciliation update at the end of this file. The remaining historical gap is 22 applied ledger versions without a matching tracked source filename and 7 tracked SQL files without a matching applied ledger version. A clean empty-database rebuild remains uncertified; do not reset or replay the project until the missing source is recovered or a reviewed forward baseline is produced and tested.


### Follow-up integrity and spreadsheet supply-chain hardening

- Spreadsheets awaiting Business/Enterprise approval are now locked against editing in both the UI and database. The history shows pending/rejected/completed states; rejected drafts can be revised and resubmitted.
- The latest audit feed includes before/after payroll details, employee profile changes and salary history, while bank-account audit data remains masked to the last four digits.
- SQL source files for the employee audit-detail, pending-approval lock and payroll audit-detail follow-up migrations are now tracked in `supabase/migrations`. Other missing historical source files remain a documented rebuild limitation.
- The spreadsheet library was upgraded to the official SheetJS Community Edition 0.20.3 standalone release after identifying that the previously used 0.18.5 package fell within the vendor's affected version ranges for published security advisories.

- The employee custom-pay interval check now accepts hours, matching the existing numeric limits and frontend validation for custom schedules.

- The Business audit feed now resolves the responsible user's profile name/email so the audit timeline identifies who performed each recorded action.

- Spreadsheet save, resume, submission, approval and final registration RPCs require salary-view permission in addition to their relevant employee/salary-management permissions. This prevents a manager with limited salary visibility from bypassing the UI and reading or registering protected salary/bank data.

## 2026-12-23 — Stage 1A implementation follow-up

The following Development migrations were applied and their matching SQL source files are tracked in supabase/migrations:

- 20261223163347_centralize_employee_capacity_and_restore_active
- 20261223163433_align_entitlements_and_calendar_history
- 20261223163510_enable_audited_employee_selection_for_all_combined_payroll
- 20261223163631_enforce_salary_view_on_payroll_history_and_workspace_totals
- 20261223163934_enforce_subscription_grace_and_schedule_expiry_reminders
- 20261223164132_centralize_subscription_grace_boundary
- 20261223164155_expose_subscription_grace_state_to_workspace
- 20261223164257_require_complete_audited_payroll_selection
- 20261223164350_include_past_due_subscriptions_in_expiry_reminders
- 20261223164547_reject_existing_and_duplicate_bulk_employee_emails
- 20261223164741_allow_audited_payroll_employee_exclusions
- 20261223164931_revalidate_payroll_drafts_at_submit_approval_and_release
- 20261223165018_reset_approved_payroll_when_current_plan_no_longer_allows_it
- 20261223165413_add_optimistic_payroll_edit_versioning
- 20261223165512_constrain_employee_status_and_document_archive_marker
- 20261223165610_add_explicit_auth_checks_to_versioned_payroll_edit_rpcs
- 20261223165639_optimize_business_employee_rls_auth_uid_initplans
- 20261223170144_support_reapproval_rounds_after_plan_revalidation
- 20261223170251_align_payroll_history_cutoff_to_lagos_calendar_midnight
- 20261223170336_use_lagos_calendar_date_for_payroll_history_gates
- 20261223170526_bump_payroll_version_when_approval_is_reset
- 20261223170544_include_approval_round_in_payroll_approval_status
- 20261223170632_revalidate_payroll_before_grace_and_workflow_execution_gates
- 20261223171457_require_reason_and_audit_each_payroll_employee_exclusion
- 20261223171825_add_server_paginated_payroll_detail_and_schedule_queries
- 20261223171929_filter_paginated_payroll_schedule_to_current_run_frequency
- 20261223172335_cap_legacy_payroll_detail_rpc_to_first_page
- 20261223172424_add_server_paginated_combined_payroll_candidate_selection
- 20261223172544_optimize_server_paginated_payroll_candidate_query

These changes are Development-only and forward-only. All 29 new Stage 1A migration versions have matching tracked SQL source files. The remaining historical migration-source gap is 22 applied ledger versions without matching tracked source files and 7 tracked SQL files without matching applied ledger versions; do not reset or replay the project. A verified backup-restore test has not been completed.

### Current Development migration inventory — 2026-12-23

- Applied Supabase migration ledger rows: **227**
- Tracked SQL migration files: **212**
- Remaining applied versions without matching tracked filenames: **22**
- Remaining tracked SQL files without matching applied versions: **7**
- All 29 Stage 1A migrations applied today have exact matching source filenames.
- The 17 older timestamp-only filename mismatches were reconciled by renaming files to the applied ledger version; their SQL contents were preserved.
- A verified backup restore remains outstanding. Never reset/replay Development or promote to Production while the historical source/recovery gap remains unresolved.
