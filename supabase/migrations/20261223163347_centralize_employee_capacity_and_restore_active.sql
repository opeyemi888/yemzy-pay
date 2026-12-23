create or replace function private.assert_employee_capacity(
  p_business_id uuid,
  p_additional bigint default 1
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_current bigint;
begin
  if p_business_id is null or p_additional is null or p_additional < 1 then
    raise exception 'A valid business and positive employee quantity are required'
      using errcode='22023';
  end if;

  perform 1 from public.businesses where id=p_business_id for update;
  if not found then
    raise exception 'Business not found' using errcode='P0002';
  end if;

  select count(*) into v_current
  from public.employees
  where business_id=p_business_id and archived_at is null;

  perform private.assert_business_entitlement(
    p_business_id,
    'workforce.employee_limit',
    v_current + p_additional
  );
end;
$function$;

revoke all on function private.assert_employee_capacity(uuid,bigint) from public, anon, authenticated;

do $patch$
declare
  v_def text;
  v_old text;
  v_new text;
begin
  v_old := 'PERFORM private.assert_business_entitlement(p_business_id,''workforce.employee_limit'',(SELECT count(*)+1 FROM public.employees WHERE business_id=p_business_id));';
  v_new := 'PERFORM private.assert_employee_capacity(p_business_id,1);';
  select pg_get_functiondef('public.create_employee(uuid,text,text,text,text,text,text,bigint,text,integer,text,date)'::regprocedure) into v_def;
  if position(v_old in v_def)=0 then
    raise exception 'Expected employee capacity check was not found in create_employee overload';
  end if;
  execute replace(v_def,v_old,v_new);

  v_old := 'select count(*) into v_total from public.employees where business_id=p_business_id;';
  v_new := 'select count(*) into v_total from public.employees where business_id=p_business_id and archived_at is null;';
  select pg_get_functiondef('private.bulk_register_employees_unchecked(uuid,uuid,jsonb)'::regprocedure) into v_def;
  if position(v_old in v_def)=0 then
    raise exception 'Expected bulk employee capacity count was not found';
  end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.restore_employee(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'if auth.uid() is null then raise exception ''Authentication required'' using errcode=''28000''; end if;' || E'\n select archived_at';
  v_new := 'if auth.uid() is null then raise exception ''Authentication required'' using errcode=''28000''; end if;' || E'\n perform 1 from public.businesses where id=p_business_id for update; if not found then raise exception ''Business not found'' using errcode=''P0002''; end if;' || E'\n select archived_at';
  if position(v_old in v_def)=0 then
    raise exception 'Expected restore lock point was not found';
  end if;
  v_def := replace(v_def,v_old,v_new);

  v_old := 'if v_archived_at is null then raise exception ''This employee is not archived'' using errcode=''22023''; end if;';
  v_new := v_old || E'\n perform private.assert_employee_capacity(p_business_id,1);';
  if position(v_old in v_def)=0 then
    raise exception 'Expected restore archive check was not found';
  end if;
  v_def := replace(v_def,v_old,v_new);

  v_old := 'update public.employees set status=''inactive'',archived_at=null,archived_reason=null,updated_at=now()';
  v_new := 'update public.employees set status=''active'',archived_at=null,archived_reason=null,updated_at=now()';
  if position(v_old in v_def)=0 then
    raise exception 'Expected restore status update was not found';
  end if;
  execute v_def;
end;
$patch$;
