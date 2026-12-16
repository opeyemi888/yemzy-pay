alter table public.employees
  drop constraint if exists employees_configured_custom_interval_check,
  add constraint employees_configured_custom_interval_check
  check (
    not pay_schedule_configured
    or pay_frequency <> 'custom'
    or custom_interval_unit in ('days','weeks','months','years')
  );
