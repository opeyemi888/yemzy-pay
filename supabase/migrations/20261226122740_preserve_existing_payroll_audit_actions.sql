ALTER TABLE private.payroll_audit_log DROP CONSTRAINT IF EXISTS payroll_audit_log_action_check;
ALTER TABLE private.payroll_audit_log ADD CONSTRAINT payroll_audit_log_action_check
CHECK (action = ANY (ARRAY[
 'created','item_updated','submitted','approved','rejected','released_for_payment',
 'payment_recorded','payment_failed','payment_reversed','cancelled',
 'employee_excluded_from_draft','entitlement_revalidation_reset',
 'salary_change_reason','payroll.guardian_scan_completed'
]));
