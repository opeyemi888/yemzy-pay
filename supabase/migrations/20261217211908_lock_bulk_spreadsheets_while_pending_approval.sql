do $block$
declare v_def text;v_old text;v_new text;
begin
 select pg_get_functiondef('public.save_bulk_employee_import_draft(uuid,uuid,jsonb)'::regprocedure) into v_def;
 v_old:='   and private.bulk_employee_import_batches.status=''draft'';';
 v_new:='   and private.bulk_employee_import_batches.status=''draft'''||chr(10)||
 '   and not exists(select 1 from private.bulk_employee_import_approvals a where a.batch_id=excluded.id and a.business_id=excluded.business_id and a.status=''pending'');';
 if position(v_old in v_def)=0 then raise exception 'Could not locate draft update guard'; end if;
 execute replace(v_def,v_old,v_new);

 select pg_get_functiondef('public.get_bulk_employee_import_draft(uuid,uuid)'::regprocedure) into v_def;
 v_old:=' select * into v_row from private.bulk_employee_import_batches';
 v_new:=' if exists(select 1 from private.bulk_employee_import_approvals a where a.business_id=p_business_id and a.batch_id=p_batch_id and a.status=''pending'') then raise exception ''This spreadsheet is locked while awaiting approval'' using errcode=''42501''; end if;'||chr(10)||v_old;
 if position(v_old in v_def)=0 then raise exception 'Could not locate draft read query'; end if;
 execute replace(v_def,v_old,v_new);

 select pg_get_functiondef('public.list_bulk_employee_import_workbooks(uuid)'::regprocedure) into v_def;
 v_old:=' return query select b.id,b.status,b.row_count,b.created_count,coalesce(b.title,''Employee spreadsheet''),b.created_at,b.completed_at'||
 chr(10)||' from private.bulk_employee_import_batches b'||
 chr(10)||' where b.business_id=p_business_id and b.created_by=v_actor';
 v_new:=' return query select b.id,case when a.status=''pending'' then ''pending_approval'' when a.status=''rejected'' then ''rejected'' else b.status end,b.row_count,b.created_count,coalesce(b.title,''Employee spreadsheet''),b.created_at,b.completed_at'||
 chr(10)||' from private.bulk_employee_import_batches b'||
 chr(10)||' left join private.bulk_employee_import_approvals a on a.batch_id=b.id and a.business_id=b.business_id'||
 chr(10)||' where b.business_id=p_business_id and b.created_by=v_actor';
 if position(v_old in v_def)=0 then raise exception 'Could not locate workbook list query'; end if;
 execute replace(v_def,v_old,v_new);
end;
$block$;