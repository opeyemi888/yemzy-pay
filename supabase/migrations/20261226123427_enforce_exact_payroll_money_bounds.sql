ALTER TABLE private.payroll_items
 ADD CONSTRAINT payroll_items_js_safe_money_limit CHECK (
  base_salary_kobo<=9007199254740991 AND allowances_kobo<=9007199254740991
  AND deductions_kobo<=9007199254740991 AND net_pay_kobo<=9007199254740991
  AND amount_paid_kobo<=9007199254740991 AND fixed_salary_snapshot_kobo<=9007199254740991
 );
ALTER TABLE private.payroll_runs
 ADD CONSTRAINT payroll_runs_js_safe_total_limit CHECK (total_obligation_kobo<=9007199254740991);
ALTER TABLE private.payroll_payments
 ADD CONSTRAINT payroll_payments_js_safe_amount_limit CHECK (amount_kobo<=9007199254740991);
ALTER TABLE private.payroll_payment_failures
 ADD CONSTRAINT payroll_payment_failures_js_safe_amount_limit CHECK (attempted_amount_kobo<=9007199254740991);
ALTER TABLE private.payroll_payment_reversals
 ADD CONSTRAINT payroll_payment_reversals_js_safe_amount_limit CHECK (amount_kobo<=9007199254740991);
ALTER TABLE public.payroll_run_approval_steps
 ADD CONSTRAINT payroll_approval_steps_js_safe_total_limit CHECK (submitted_total_kobo<=9007199254740991);
