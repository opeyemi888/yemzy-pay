create or replace function public.get_my_notifications(p_business_id uuid default null,p_limit integer default 25,p_before timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_items jsonb; v_unread integer; v_next timestamptz;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Notification page size must be between 1 and 100' using errcode='22023'; end if;
 if p_business_id is not null and not public.is_business_owner(p_business_id) and not exists(select 1 from public.business_member_role_assignments a where a.business_id=p_business_id and a.user_id=v_actor) then
  raise exception 'Business membership required to view its notifications' using errcode='42501'; end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb),min(x.created_at) into v_items,v_next
 from (select n.id,n.business_id,n.notification_type,n.title,n.body,n.payload,n.read_at,n.created_at from public.user_notifications n
  where n.user_id=v_actor and (p_business_id is null or n.business_id=p_business_id) and (p_before is null or n.created_at<p_before)
  order by n.created_at desc limit p_limit) x;
 select count(*) into v_unread from public.user_notifications n where n.user_id=v_actor and n.read_at is null and (p_business_id is null or n.business_id=p_business_id);
 return jsonb_build_object('items',v_items,'unread_count',v_unread,'next_cursor',v_next);
end;
$function$;
