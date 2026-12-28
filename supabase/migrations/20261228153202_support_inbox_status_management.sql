create or replace function public.set_support_conversation_status(p_request_id uuid,p_status text)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();
begin
 if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
  raise exception 'Founder support access required' using errcode='42501';
 end if;
 if p_status not in ('open','in_progress','waiting_customer','resolved','closed') then
  raise exception 'Invalid support status' using errcode='22023';
 end if;
 update private.enterprise_service_requests set status=p_status,updated_at=now()
 where id=p_request_id;
 if not found then raise exception 'Support conversation not found' using errcode='P0002'; end if;
 return true;
end;
$$;
revoke all on function public.set_support_conversation_status(uuid,text) from public,anon;
grant execute on function public.set_support_conversation_status(uuid,text) to authenticated;