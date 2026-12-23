alter table public.employees
  add constraint employees_status_values_check
  check (status in ('active','inactive')) not valid;

alter table public.employees
  validate constraint employees_status_values_check;

comment on column public.employees.status is
  'Operational status is active or inactive. Archiving is represented by archived_at; archived employees must have inactive status and are excluded from employee capacity.';
