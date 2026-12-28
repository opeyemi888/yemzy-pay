create or replace function public.create_plan_support_request(p_business_id uuid,p_category text,p_subject text,p_description text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid(); v_entitlement record; v_plan_code text;
 v_support_level text; v_priority text; v_id uuid; v_reference text;
 v_submitter_email text; v_submitter_name text; v_business_name text;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
 select * into v_entitlement from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
 if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
 v_plan_code:=case when v_entitlement.plan_code in ('business','enterprise') then 'business' else v_entitlement.plan_code end;
 v_support_level:=coalesce(v_entitlement.config->>'support_level','standard');
 v_priority:=case when v_plan_code='business' then 'urgent' when v_plan_code='professional' then 'high' else 'normal' end;
 if p_category not in ('account_management','onboarding','training','data_migration','technical_support','billing','other') then raise exception 'Unsupported support request category' using errcode='22023'; end if;
 if p_subject is null or char_length(btrim(p_subject)) not between 4 and 150 then raise exception 'Subject must contain 4 to 150 characters' using errcode='22023'; end if;
 if p_description is null or char_length(btrim(p_description)) not between 10 and 5000 then raise exception 'Description must contain 10 to 5000 characters' using errcode='22023'; end if;
 select coalesce(nullif(u.email,''),nullif(p.email,'')),
   coalesce(nullif(p.full_name,''),nullif(u.raw_user_meta_data->>'full_name',''),'YEMZY PAY customer'),
   b.name
 into v_submitter_email,v_submitter_name,v_business_name
 from auth.users u left join public.profiles p on p.id=u.id
 join public.businesses b on b.id=p_business_id where u.id=v_actor;
 if v_submitter_email is null then raise exception 'A verified account email is required to submit support requests' using errcode='22023'; end if;
 v_reference:='YP-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
 insert into private.enterprise_service_requests(
  business_id,created_by,category,subject,description,priority,support_reference,
  plan_code,submitter_email,submitter_name,business_name
 ) values(p_business_id,v_actor,p_category,btrim(p_subject),btrim(p_description),v_priority,
  v_reference,v_plan_code,v_submitter_email,v_submitter_name,v_business_name)
 returning id into v_id;
 insert into private.support_conversation_messages(request_id,sender_user_id,sender_role,message,is_initial)
 values(v_id,v_actor,'customer',btrim(p_description),true);
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'plan.support_request_created','support_request',v_id,
  jsonb_build_object('ticket_reference',v_reference,'category',p_category,'subject',btrim(p_subject),
   'priority',v_priority,'plan_code',v_plan_code,'support_level',v_support_level));
 return v_id;
end;
$function$;

create or replace function public.get_my_plan_support_requests(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_entitlement record; v_support_level text;
 v_plan_code text; v_requests jsonb; v_enterprise jsonb:=null;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
 select * into v_entitlement from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
 if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
 v_plan_code:=case when v_entitlement.plan_code in ('business','enterprise') then 'business' else v_entitlement.plan_code end;
 v_support_level:=coalesce(v_entitlement.config->>'support_level','standard');
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',s.id,'support_reference',s.support_reference,'plan_code',s.plan_code,
  'category',s.category,'subject',s.subject,'description',s.description,
  'priority',s.priority,'status',s.status,'resolution_summary',s.resolution_summary,
  'created_at',s.created_at,'updated_at',s.updated_at,
  'support_notification_status',s.support_notification_status,'customer_ack_status',s.customer_ack_status,
  'unread_count',(select count(*) from private.support_conversation_messages m
    where m.request_id=s.id and m.sender_role='support' and m.customer_read_at is null)
 ) order by s.created_at desc),'[]'::jsonb)
 into v_requests from private.enterprise_service_requests s
 where s.business_id=p_business_id and s.created_by=v_actor;
 if v_plan_code='business' then v_enterprise:=public.get_enterprise_service_workspace(p_business_id); end if;
 return jsonb_build_object('support_level',v_support_level,'plan_code',v_plan_code,
  'requests',v_requests,'enterprise_workspace',v_enterprise);
end;
$function$;