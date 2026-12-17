alter table public.employees drop constraint if exists employees_configured_custom_interval_check;
alter table public.employees add constraint employees_configured_custom_interval_check
 check (
  not pay_schedule_configured
  or pay_frequency<>'custom'
  or custom_interval_unit=any(array['hours','days','weeks','months','years']::text[])
 );