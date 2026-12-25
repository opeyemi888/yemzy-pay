-- Company logo storage for YEMZY PAY. Development only.
-- Starter may store a basic logo; Professional and Business/Enterprise can
-- display it in the dashboard. The logo is public brand artwork, not a document.
create table if not exists public.business_branding (
  business_id uuid primary key references public.businesses(id) on delete cascade,
  logo_path text,
  updated_at timestamptz not null default now()
);

alter table public.business_branding enable row level security;
grant select, insert, update, delete on public.business_branding to authenticated;

drop policy if exists business_branding_select_member on public.business_branding;
create policy business_branding_select_member
on public.business_branding for select to authenticated
using (public.is_business_member(business_id));

drop policy if exists business_branding_insert_owner_paid on public.business_branding;
create policy business_branding_insert_owner_paid
on public.business_branding for insert to authenticated
with check (
  public.is_business_owner(business_id)
  and (public.get_business_entitlements(business_id)->>'plan_code') in ('starter','professional','business')
);

drop policy if exists business_branding_update_owner_paid on public.business_branding;
create policy business_branding_update_owner_paid
on public.business_branding for update to authenticated
using (
  public.is_business_owner(business_id)
  and (public.get_business_entitlements(business_id)->>'plan_code') in ('starter','professional','business')
)
with check (
  public.is_business_owner(business_id)
  and (public.get_business_entitlements(business_id)->>'plan_code') in ('starter','professional','business')
);

drop policy if exists business_branding_delete_owner_paid on public.business_branding;
create policy business_branding_delete_owner_paid
on public.business_branding for delete to authenticated
using (
  public.is_business_owner(business_id)
  and (public.get_business_entitlements(business_id)->>'plan_code') in ('starter','professional','business')
);

insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('yemzy-business-logos','yemzy-business-logos',true,2097152,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
set public=true,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists yemzy_business_logos_select_owner on storage.objects;
create policy yemzy_business_logos_select_owner
on storage.objects for select to authenticated
using (
  bucket_id='yemzy-business-logos'
  and case
    when split_part(name,'/',1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then public.is_business_owner(split_part(name,'/',1)::uuid)
    else false
  end
);

drop policy if exists yemzy_business_logos_insert_owner_paid on storage.objects;
create policy yemzy_business_logos_insert_owner_paid
on storage.objects for insert to authenticated
with check (
  bucket_id='yemzy-business-logos'
  and case
    when split_part(name,'/',1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then public.is_business_owner(split_part(name,'/',1)::uuid)
      and (public.get_business_entitlements(split_part(name,'/',1)::uuid)->>'plan_code') in ('starter','professional','business')
    else false
  end
);

drop policy if exists yemzy_business_logos_delete_owner_paid on storage.objects;
create policy yemzy_business_logos_delete_owner_paid
on storage.objects for delete to authenticated
using (
  bucket_id='yemzy-business-logos'
  and case
    when split_part(name,'/',1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then public.is_business_owner(split_part(name,'/',1)::uuid)
      and (public.get_business_entitlements(split_part(name,'/',1)::uuid)->>'plan_code') in ('starter','professional','business')
    else false
  end
);
