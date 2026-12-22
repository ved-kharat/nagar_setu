-- Run after the intended area administrator has signed in once with Google.
-- Replace the two values below. This assigns exactly one administrator to one area.
do $$
declare
  admin_email text := lower('REPLACE_WITH_ADMIN_GMAIL');
  target_area_slug text := 'REPLACE_WITH_AREA_SLUG';
  target_user_id uuid;
  target_area_id uuid;
begin
  select id into target_user_id from auth.users where lower(email) = admin_email;
  if target_user_id is null then
    raise exception 'No signed-in Google account found for email %; ask the administrator to sign in once first.', admin_email;
  end if;
  select id into target_area_id from public.areas where slug = target_area_slug and is_active;
  if target_area_id is null then
    raise exception 'Area slug % does not exist or is inactive.', target_area_slug;
  end if;
  if exists (select 1 from public.area_admins where area_id = target_area_id) then
    raise exception 'This area already has an administrator. Remove/transfer the existing assignment deliberately first.';
  end if;
  insert into public.area_admins (area_id, user_id) values (target_area_id, target_user_id);
end $$;
