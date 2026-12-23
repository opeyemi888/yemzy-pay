alter table private.payroll_audit_log
  drop constraint if exists payroll_audit_log_action_check;

alter table private.payroll_audit_log
  add constraint payroll_audit_log_action_check
  check (action = any(array[
    'created','item_updated','submitted','approved','rejected',
    'released_for_payment','payment_recorded','payment_failed','cancelled',
    'employee_excluded_from_draft'
  ]::text[]));
