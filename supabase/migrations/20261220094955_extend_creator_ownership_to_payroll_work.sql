-- Shared ownership gate: creators receive only the own-work permission;
-- separately assigned management permissions can cross creator boundaries.
drop function if exists private.user_can_edit_owned_business_work(uuid,uuid,text,uuid,uuid);

create or replace function private.user_can_manage_owned_business_work(
  p_business_id uuid,
  p_creator_user_id uuid,
  p_own_permission_key text,
  p_manage_permission_keys text[],
  p_branch_id uuid default null,
  p_department_id uuid default null
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null
     and p_business_id is not null
     and (
       public.is_business_owner(p_business_id)
       or (
         p_creator_user_id = auth.uid()
         and p_own_permission_key is not null
         and private.user_has_business_permission(
           p_business_id,auth.uid(),p_own_permission_key,p_branch_id,p_department_id
         )
       )
       or exists (
         select 1 from unnest(coalesce(p_manage_permission_keys,'{}'::text[])) as permission_key
         where private.user_has_business_permission(
           p_business_id,auth.uid(),permission_key,p_branch_id,p_department_id
         )
       )
     );
$function$;

revoke all on function private.user_can_manage_owned_business_work(uuid,uuid,text,text[],uuid,uuid) from public, anon, authenticated;

-- Payroll preparers can see their own payroll records; payroll.view remains business-wide.
do $migration$
declare v_definition text; v_old text; v_new text;
begin
  v_definition:=pg_get_functiondef('public.get_payroll_history(uuid,integer,integer)'::regprocedure);
  v_old:='if not private.user_has_business_permission(p_business_id,v_user,''payroll.view'',null,null) then raise exception ''Not authorised to view payroll history'' using errcode=''42501''; end if;';
  v_new:='if not private.user_has_business_permission(p_business_id,v_user,''payroll.view'',null,null)
       and not private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',null,null) then
    raise exception ''Not authorised to view payroll history'' using errcode=''42501'';
  end if;';
  if position(v_old in v_definition)=0 then raise exception 'Payroll history permission guard not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='where business_id=p_business_id and (v_cutoff is null or period_end>=v_cutoff::date) order by created_at desc limit p_limit offset p_offset';
  v_new:='where business_id=p_business_id and (v_cutoff is null or period_end>=v_cutoff::date)
       and private.user_can_manage_owned_business_work(p_business_id,created_by,''payroll.prepare'',array[''payroll.view''],null,null)
       order by created_at desc limit p_limit offset p_offset';
  if position(v_old in v_definition)=0 then raise exception 'Payroll history ownership filter insertion point not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('public.get_payroll_run_detail(uuid,uuid)'::regprocedure);
  v_old:='if not private.user_has_business_permission(p_business_id,v_user,''payroll.view'',null,null)
     or not private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null) then';
  v_new:='if not private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null)
     or not exists (
       select 1 from private.payroll_runs access_run
       where access_run.id=p_payroll_run_id and access_run.business_id=p_business_id
         and private.user_can_manage_owned_business_work(p_business_id,access_run.created_by,''payroll.prepare'',array[''payroll.view''],null,null)
     ) then';
  if position(v_old in v_definition)=0 then raise exception 'Payroll detail permission guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('public.update_payroll_draft_employees(uuid,uuid,uuid[])'::regprocedure);
  v_old:='if not found or v_run.status<>''draft'' then raise exception ''Only a saved draft payroll can have its employee list changed'' using errcode=''55000''; end if;';
  v_new:='if not found or v_run.status<>''draft'' then raise exception ''Only a saved draft payroll can have its employee list changed'' using errcode=''55000''; end if;
 if not private.user_can_manage_owned_business_work(p_business_id,v_run.created_by,''payroll.prepare'',''{}''::text[],null,null) then
  raise exception ''You can change only payroll drafts you prepared unless you are the business owner'' using errcode=''42501'';
 end if;';
  if position(v_old in v_definition)=0 then raise exception 'Payroll draft ownership guard insertion point not found.'; end if;
  execute replace(v_definition,v_old,v_new);
end
$migration$;

update public.access_permissions
set description='View employee salary and compensation information.'
where permission_key='salary.view';
