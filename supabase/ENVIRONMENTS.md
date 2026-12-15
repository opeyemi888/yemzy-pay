# YEMZY PAY Supabase environments

## Environment mapping

- `main` and the root GitHub Pages site use the production Supabase project.
- `yemzy-development` and the `/dev/` preview use the isolated development Supabase project.
- `js/auth.js` is intentionally branch-specific. Keep the production URL/key on `main` and the development URL/publishable key on `yemzy-development`. Do not blindly copy this file between branches.
- All other app pages load the shared client from `js/auth.js`; do not introduce duplicate project URLs or keys in page scripts.

## Development database baseline

- `20261215225810_initial_yemzy_pay_schema.sql` reconstructs the current application schema for the empty development project.
- It creates the application tables, constraints, indexes, functions, triggers, RLS policies, and grants. It copies no production rows.
- The development Vault key named `bank_payload_key_v1` is generated independently in the development database. Never copy the production key or store either key in Git.
- `20261215225949_harden_rls_auto_enable_permissions.sql` removes API-role execution permissions from the internal `public.rls_auto_enable()` event-trigger helper. The database event trigger can still call it internally.

## Production migration-history reconciliation

Production already has its own earlier migration history. Before using Supabase CLI to push future migrations to production, reconcile the baseline as already applied there (do not execute the initial baseline against populated production):

```sh
supabase migration repair --status applied 20261215225810
```

Then apply the separate RLS-helper hardening migration through the normal migration workflow. Verify the migration list and security advisors afterward. Do not use a database reset or copy production data into development.


## Release candidate and production promotion

- The release candidate branch restores the production Supabase URL and publishable key in `js/auth.js`. The development branch intentionally keeps its own development project credentials.
- The combined Pages workflow continues to publish `main` at the root and `yemzy-development` under `/dev/`; it does not use the release-candidate branch for either live URL.
- The production-only migration `20261215230041_harden_internal_audit_and_rls_helper.sql` is already applied to production and is included here so the repository records that change.
- Before future CLI pushes to production, mark the development baseline and the equivalent development-only helper-hardening migration as already applied in production, because production already had that schema and the later production hardening migration:
  
  ```sh
  supabase migration repair --status applied 20261215225810
  supabase migration repair --status applied 20261215225949
  supabase migration list
  ```

- Never run the initial baseline migration against the populated production database. Never reset production. Do not merge the release candidate until the review is complete and the migration list has been reconciled.

## Security notes
- The development project has no copied users, businesses, employees, or finance records.
- The internal RLS event-trigger helper is not an API RPC endpoint and must not be executable by `anon`, `authenticated`, or `service_role`.
- Several business RPCs intentionally use SECURITY DEFINER so they can enforce owner/member access while writing through protected tables. Review their internal authorization checks whenever they change.
- Private audit and ledger tables have RLS enabled and are not exposed to normal client roles.
- Supabase Auth leaked-password protection is currently reported disabled on production. This is a project-level Auth setting, not part of the SQL schema migration; enable it in the Supabase Auth password/security settings and verify afterward.
