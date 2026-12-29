create or replace function public.list_yemzy_ai_knowledge_documents(
  p_status text default null,
  p_limit integer default 100
) returns table(
  id uuid,slug text,title text,category text,content text,status text,version integer,
  published_at timestamptz,updated_at timestamptz
) language plpgsql stable security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder AI knowledge access required' using errcode='42501';
  end if;
  if p_status is not null and p_status not in ('draft','published','retired') then
    raise exception 'Invalid knowledge status' using errcode='22023';
  end if;
  return query
    select d.id,d.slug,d.title,d.category,d.content,d.status,d.version,d.published_at,d.updated_at
    from private.yemzy_ai_knowledge_documents d
    where p_status is null or d.status=p_status
    order by d.updated_at desc
    limit greatest(1,least(coalesce(p_limit,100),200));
end;
$$;
revoke all on function public.list_yemzy_ai_knowledge_documents(text,integer) from public,anon;
grant execute on function public.list_yemzy_ai_knowledge_documents(text,integer) to authenticated;

create or replace function public.get_yemzy_ai_usage_summary()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_minute_count integer; v_day_count integer;
        v_minute_tokens bigint; v_day_tokens bigint; v_errors integer;
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder AI usage access required' using errcode='42501';
  end if;
  select count(*) filter (where created_at>=now()-interval '1 minute' and status<>'rate_limited'),
         count(*) filter (where created_at>=now()-interval '24 hours' and status<>'rate_limited'),
         coalesce(sum(prompt_tokens+completion_tokens) filter (where created_at>=now()-interval '1 minute' and status='success'),0),
         coalesce(sum(prompt_tokens+completion_tokens) filter (where created_at>=now()-interval '24 hours' and status='success'),0),
         count(*) filter (where created_at>=now()-interval '24 hours' and status='error')
    into v_minute_count,v_day_count,v_minute_tokens,v_day_tokens,v_errors
    from public.yemzy_ai_usage_events;
  return jsonb_build_object(
    'requests_last_minute',v_minute_count,
    'requests_last_24_hours',v_day_count,
    'tokens_last_minute',v_minute_tokens,
    'tokens_last_24_hours',v_day_tokens,
    'errors_last_24_hours',v_errors,
    'free_tier_safety_limits',jsonb_build_object(
      'requests_per_minute',8,'requests_per_24_hours',90,
      'tokens_per_minute',7000,'tokens_per_24_hours',180000
    )
  );
end;
$$;
revoke all on function public.get_yemzy_ai_usage_summary() from public,anon;
grant execute on function public.get_yemzy_ai_usage_summary() to authenticated;