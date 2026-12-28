create or replace function private.is_yemzy_support_admin(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path=''
as $$
  select exists (
    select 1
    from auth.users u
    where u.id = p_user_id
      and lower(coalesce(u.email,'')) = 'opeyemirufai884@gmail.com'
  );
$$;

revoke all on function private.is_yemzy_support_admin(uuid) from public, anon, authenticated;
