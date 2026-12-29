create table if not exists private.yemzy_ai_knowledge_documents (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  title text not null check (char_length(btrim(title)) between 3 and 180),
  category text not null default 'general' check (char_length(btrim(category)) between 2 and 80),
  content text not null check (char_length(btrim(content)) between 20 and 30000),
  status text not null default 'draft' check (status in ('draft','published','retired')),
  version integer not null default 1 check (version > 0),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists yemzy_ai_knowledge_published_search
  on private.yemzy_ai_knowledge_documents using gin (
    to_tsvector('english', coalesce(title,'') || ' ' || coalesce(category,'') || ' ' || coalesce(content,''))
  ) where status='published';
alter table private.yemzy_ai_knowledge_documents enable row level security;
revoke all on private.yemzy_ai_knowledge_documents from public, anon, authenticated;

create table if not exists private.yemzy_ai_settings (
  id boolean primary key default true check (id),
  ai_enabled boolean not null default true,
  provider text not null default 'groq' check (provider='groq'),
  model text not null default 'openai/gpt-oss-120b',
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into private.yemzy_ai_settings(id) values(true) on conflict(id) do nothing;
alter table private.yemzy_ai_settings enable row level security;
revoke all on private.yemzy_ai_settings from public, anon, authenticated;

create table if not exists public.yemzy_ai_usage_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  conversation_id uuid references private.enterprise_service_requests(id) on delete set null,
  provider text not null default 'groq',
  model text not null,
  prompt_tokens integer not null default 0 check (prompt_tokens >= 0),
  completion_tokens integer not null default 0 check (completion_tokens >= 0),
  status text not null check (status in ('success','error','rate_limited')),
  error_code text,
  created_at timestamptz not null default now()
);
create index if not exists yemzy_ai_usage_created_at_idx on public.yemzy_ai_usage_events(created_at desc);
alter table public.yemzy_ai_usage_events enable row level security;
revoke all on public.yemzy_ai_usage_events from public, anon, authenticated;
grant all on public.yemzy_ai_usage_events to service_role;

create or replace function public.get_yemzy_ai_runtime_settings()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select jsonb_build_object('ai_enabled',s.ai_enabled,'provider',s.provider,'model',s.model)
 into v_result from private.yemzy_ai_settings s where s.id=true;
 return coalesce(v_result,jsonb_build_object('ai_enabled',false,'provider','groq','model','openai/gpt-oss-120b'));
end;
$$;

create or replace function public.search_yemzy_ai_knowledge(p_query text,p_limit integer default 5)
returns table(id uuid,slug text,title text,category text,content text,version integer)
language plpgsql stable security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_query text:=left(btrim(coalesce(p_query,'')),500); v_tsquery tsquery;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if char_length(v_query)<2 then return; end if;
 v_tsquery:=websearch_to_tsquery('english',v_query);
 return query
 select d.id,d.slug,d.title,d.category,d.content,d.version
 from private.yemzy_ai_knowledge_documents d
 where d.status='published'
   and (to_tsvector('english',coalesce(d.title,'')||' '||coalesce(d.category,'')||' '||coalesce(d.content,'')) @@ v_tsquery
        or d.title ilike '%'||left(v_query,100)||'%'
        or d.content ilike '%'||left(v_query,100)||'%')
 order by ts_rank(to_tsvector('english',coalesce(d.title,'')||' '||coalesce(d.category,'')||' '||coalesce(d.content,'')),v_tsquery) desc,
          d.updated_at desc
 limit greatest(1,least(coalesce(p_limit,5),8));
end;
$$;

create or replace function public.upsert_yemzy_ai_knowledge_document(
 p_slug text,p_title text,p_category text,p_content text,p_status text default 'draft'
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_doc private.yemzy_ai_knowledge_documents%rowtype;
begin
 if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
   raise exception 'Founder AI knowledge access required' using errcode='42501';
 end if;
 if p_status not in ('draft','published','retired') then
   raise exception 'Invalid knowledge status' using errcode='22023';
 end if;
 insert into private.yemzy_ai_knowledge_documents(slug,title,category,content,status,created_by,updated_by,published_at)
 values(lower(btrim(p_slug)),btrim(p_title),btrim(p_category),btrim(p_content),p_status,v_actor,v_actor,
        case when p_status='published' then now() else null end)
 on conflict(slug) do update set
   title=excluded.title,category=excluded.category,content=excluded.content,
   status=excluded.status,version=private.yemzy_ai_knowledge_documents.version+1,
   updated_by=v_actor,updated_at=now(),
   published_at=case when excluded.status='published' then coalesce(private.yemzy_ai_knowledge_documents.published_at,now()) else null end
 returning * into v_doc;
 return jsonb_build_object('id',v_doc.id,'slug',v_doc.slug,'title',v_doc.title,'category',v_doc.category,
   'status',v_doc.status,'version',v_doc.version,'published_at',v_doc.published_at,'updated_at',v_doc.updated_at);
end;
$$;

create or replace function public.set_yemzy_ai_enabled(p_enabled boolean)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
   raise exception 'Founder AI settings access required' using errcode='42501';
 end if;
 update private.yemzy_ai_settings set ai_enabled=p_enabled,updated_by=v_actor,updated_at=now() where id=true;
 select jsonb_build_object('ai_enabled',ai_enabled,'provider',provider,'model',model,'updated_at',updated_at)
 into v_result from private.yemzy_ai_settings where id=true;
 return v_result;
end;
$$;

revoke all on function public.get_yemzy_ai_runtime_settings() from public,anon;
revoke all on function public.search_yemzy_ai_knowledge(text,integer) from public,anon;
revoke all on function public.upsert_yemzy_ai_knowledge_document(text,text,text,text,text) from public,anon;
revoke all on function public.set_yemzy_ai_enabled(boolean) from public,anon;
grant execute on function public.get_yemzy_ai_runtime_settings() to authenticated,service_role;
grant execute on function public.search_yemzy_ai_knowledge(text,integer) to authenticated,service_role;
grant execute on function public.upsert_yemzy_ai_knowledge_document(text,text,text,text,text) to authenticated;
grant execute on function public.set_yemzy_ai_enabled(boolean) to authenticated;

insert into private.yemzy_ai_knowledge_documents(slug,title,category,content,status)
values('support-safety-basics','YEMZY PAY AI Support Safety','support-policy',
'YEMZY PAY AI Support is an automated assistant and must identify itself as AI when relevant. It may explain general concepts, but it must never invent YEMZY PAY product features, prices, plan limits, security procedures, account-specific facts, or operational outcomes. Product-specific answers must be grounded in published YEMZY PAY knowledge. If published knowledge does not answer the question, if the issue is sensitive, or if the customer reports an account-specific error, explain that a human support team member needs to review it and direct the customer to the official support channel. Never request or repeat passwords, PINs, OTPs, API keys, recovery codes, or other secrets. Never claim to have changed an account, approved payroll, processed a payment, or fixed an issue. Do not reveal another customer’s information.',
'published') on conflict(slug) do nothing;