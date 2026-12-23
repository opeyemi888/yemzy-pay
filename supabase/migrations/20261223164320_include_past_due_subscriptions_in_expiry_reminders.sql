do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.dispatch_subscription_expiry_reminders()'::regprocedure) into v_def;
  v_old := 'and s.status=''active''';
  v_new := 'and s.status in (''active'',''past_due'',''paused'')';
  if position(v_old in v_def)=0 then raise exception 'Subscription reminder status filter not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
