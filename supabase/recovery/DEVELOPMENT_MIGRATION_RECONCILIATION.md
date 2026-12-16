# Development migration reconciliation and recovery inventory

**Environment:** Development only  
**Supabase project:** `ufvgojmafmmwgfuohxph`  
**Git branch:** `yemzy-development`  
**Captured:** 2026-12-16  
**Status:** Historical migration gap inventoried; no original SQL bodies fabricated.

## Verified migration ledger

- Supabase Development reports **96 applied migration rows**.
- The `yemzy-development` repository contains **90 SQL files** in `supabase/migrations/`.
- All 90 tracked migration filenames match an applied migration version.
- Six applied rows have no matching tracked SQL source:

| Applied version | Applied migration name |
|---|---|
| 20261216151517 | business_enterprise_services |
| 20261216151637 | unified_mixed_frequency_payroll_batches |
| 20261216151724 | configurable_versioned_payroll_approvals |
| 20261216151821 | organisation_custom_roles_and_permission_engine |
| 20261216151911 | seed_business_role_templates_and_permissions |
| 20261216160331 | connect_real_business_payroll_employee_notifications |

These are **missing historical source files**, not six unapplied migrations. The six entries are already recorded in the Development database migration ledger. Their original SQL cannot be reconstructed safely from migration names or later state, so no replacement files have been created under `supabase/migrations/`.

## Live Development schema inventory

Read-only catalog inspection of the live Development database recorded:

- Schemas inventoried: `public`, `private`.
- 56 application tables/views were listed across those schemas (see the live database catalog for exact current definitions).
- 175 routines across those schemas, of which 172 are SECURITY DEFINER.
- 26 non-internal triggers.
- 265 indexes.
- 11 RLS policies.

This is an inventory/checkpoint, **not a complete executable schema dump**. It intentionally contains no customer/business rows, secrets, tokens, encrypted payloads, or live credentials. The inventory is useful for review and recovery planning but must not be treated as a replayable baseline.

## Safety decision

1. Keep the current Development database intact.
2. Do not reset, rebase, clone-and-replay, repair migration history, or promote this branch while the six original bodies remain unavailable.
3. Do not create fake migration files with the six historical version prefixes.
4. Keep Production/main untouched.
5. Before any future empty-database rebuild, obtain a genuine source backup for the six historical migrations or create and independently review a complete forward baseline generated from a trusted schema dump, including required extensions, types, tables, constraints, indexes, functions, triggers, RLS policies, grants, storage configuration, and non-sensitive seed data.
6. Validate any future baseline against a clean isolated Development test database before using it for branch reset/rebuild or release preparation.

## What this reconciliation establishes

The live Development migration ledger and repository are now explicitly compared and the six-file discrepancy is precisely documented. The repository's 90 tracked migrations are not misnamed or pending according to the verified ledger. The Development environment remains usable in place.

**Important limitation:** The six historical migration bodies are still not recovered, and this document is not a substitute for them or a full schema baseline. Therefore, empty-database reproducibility is not yet certified. This is a safe reconciliation record, not a claim that the historical migration chain is fully self-contained.
