-- Keep all employee actions in one section and clearly label the legacy broad permission.
update public.access_permissions
set category='Employees',
    description='Full employee management: create, edit, archive and restore employees.'
where permission_key='employees.manage';

update public.access_permissions
set category='Employees'
where permission_key in (
  'employees.view','employees.leave.manage','employees.lifecycle.manage',
  'employees.bulk_import.approve','employees.create','employees.edit',
  'employees.archive','employees.restore','employees.move'
);
