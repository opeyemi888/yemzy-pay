do $block$
declare v_def text;v_old text;v_new text;
begin
 select pg_get_functiondef('public.get_business_audit_trail(uuid,integer,integer)'::regprocedure) into v_def;
 v_old:=' select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.event_id desc),''[]''::jsonb)'||chr(10)||
 ' into v_result from (select * from events order by created_at desc,event_id desc limit p_limit offset p_offset) x;';
 v_new:=' select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.event_id desc),''[]''::jsonb)'||chr(10)||
 ' into v_result from (select e.*,coalesce(p.full_name,p.email) actor_name from events e left join public.profiles p on p.id=e.actor_user_id order by e.created_at desc,e.event_id desc limit p_limit offset p_offset) x;';
 if position(v_old in v_def)=0 then raise exception 'Could not locate audit feed final projection'; end if;
 execute replace(v_def,v_old,v_new);
end;
$block$;