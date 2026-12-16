# YEMZY PAY Enterprise Backup and Disaster Recovery Runbook

## Current status

This document is an operational runbook, not proof that backups or point-in-time recovery are enabled. The Development and Production Supabase projects have not had a restore drill performed as part of this work. Do not advertise a verified RPO/RTO until the project plan, retention and restore process have been checked.

## Recommended operating targets (proposal)

- Target recovery point objective (RPO): 1 hour or better for Enterprise customers, if the selected Supabase plan supports the required PITR capability.
- Target recovery time objective (RTO): 4 hours or better, subject to an actual restore rehearsal.
- Retention: choose a period appropriate to contractual, tax and employment-record obligations.
- Keep encrypted off-project exports for critical records and separately protect storage objects and secrets.

These are proposed targets, not current guarantees.

## Required setup before production readiness

1. Confirm the Production Supabase plan and which automatic backup/PITR options it includes.
2. Enable the selected backup retention/PITR setting in the Supabase project dashboard.
3. Confirm database backups include the required schemas and extensions.
4. Define a separate backup process for Storage objects; database backups alone do not guarantee file recovery.
5. Document how Auth configuration, Edge Function source, environment secrets, Vault secrets and external provider credentials are restored.
6. Store encrypted exports in a separate access-controlled account/project. Never put service-role keys, bank-encryption keys, webhook signing secrets or personal data in Git.
7. Restrict restore permissions to designated operators and require an approval record.

## Restore rehearsal

1. Restore the selected backup into a new isolated recovery project. Never overwrite Production during a rehearsal.
2. Verify migration history, schema objects, RLS, grants, triggers, RPC definitions and extensions.
3. Verify Auth users/configuration and test sign-in with synthetic accounts.
4. Verify private Storage objects and signed URL access.
5. Verify Vault secret availability and key versions without printing secret values.
6. Deploy Edge Functions from the tracked source and restore their required secrets.
7. Run cross-business and cross-role negative authorization tests.
8. Reconcile employee, payroll, payment, audit and notification records.
9. Record actual recovery time, recovered timestamp, data loss window, failures and corrective actions.

## Incident procedure

- Declare the incident and freeze risky writes if integrity is uncertain.
- Preserve logs and audit evidence.
- Select a known-good restore point and restore into an isolated project first.
- Validate data integrity and security controls before cutover.
- Obtain explicit release approval before switching any Production traffic.
- Record the incident, root cause, recovered point, downtime and follow-up controls.

## Readiness checklist

- [ ] Production backup/PITR plan confirmed.
- [ ] Retention configured and verified.
- [ ] Storage object backup strategy verified.
- [ ] Vault and secret recovery procedure documented.
- [ ] Isolated restore rehearsal completed.
- [ ] RLS and cross-tenant negative tests passed after restore.
- [ ] Actual RPO/RTO measured and approved.
- [ ] Business continuity owner and escalation contacts assigned.