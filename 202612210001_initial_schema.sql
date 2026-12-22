-- NagarSetu initial schema. Run this whole file in Supabase SQL Editor.
create extension if not exists pgcrypto;

create table if not exists public.areas (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  city text not null,
  state text not null default 'Maharashtra',
  slug text not null unique,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint areas_name_not_blank check (length(trim(name)) > 0)
);

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text,
  phone text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Residents may belong to more than one neighbourhood. is_default marks their preferred dashboard area.
create table if not exists public.resident_areas (
  user_id uuid not null references public.profiles(id) on delete cascade,
  area_id uuid not null references public.areas(id) on delete restrict,
  is_default boolean not null default false,
  joined_at timestamptz not null default now(),
  primary key (user_id, area_id)
);
create unique index if not exists resident_areas_one_default_per_user
  on public.resident_areas(user_id) where is_default;

-- Exactly one administrator per area. A single account may administer multiple areas.
create table if not exists public.area_admins (
  id uuid primary key default gen_random_uuid(),
  area_id uuid not null unique references public.areas(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  assigned_at timestamptz not null default now()
);
create index if not exists area_admins_user_id_idx on public.area_admins(user_id);

create table if not exists public.complaints (
  id uuid primary key default gen_random_uuid(),
  ticket_code text not null unique default ('NS-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))),
  user_id uuid not null references public.profiles(id) on delete restrict,
  area_id uuid not null references public.areas(id) on delete restrict,
  title text not null,
  description text not null,
  category text not null check (category in ('roads','waste','water','streetlights','drainage','public_safety','parks','other')),
  status text not null default 'submitted' check (status in ('submitted','under_review','assigned','in_progress','resolved','closed')),
  priority text not null default 'normal' check (priority in ('low','normal','high','urgent')),
  location_text text,
  ai_summary text,
  ai_suggested_category text,
  ai_suggested_priority text check (ai_suggested_priority is null or ai_suggested_priority in ('low','normal','high','urgent')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint complaints_title_length check (length(trim(title)) between 5 and 140),
  constraint complaints_description_length check (length(trim(description)) between 15 and 5000)
);
create index if not exists complaints_user_created_idx on public.complaints(user_id, created_at desc);
create index if not exists complaints_area_created_idx on public.complaints(area_id, created_at desc);
create index if not exists complaints_area_status_idx on public.complaints(area_id, status);

create table if not exists public.complaint_attachments (
  id uuid primary key default gen_random_uuid(),
  complaint_id uuid not null references public.complaints(id) on delete cascade,
  uploaded_by uuid not null references public.profiles(id) on delete restrict,
  storage_path text not null unique,
  file_name text not null,
  content_type text not null,
  size_bytes bigint not null check (size_bytes > 0 and size_bytes <= 10485760),
  created_at timestamptz not null default now()
);

create table if not exists public.complaint_updates (
  id uuid primary key default gen_random_uuid(),
  complaint_id uuid not null references public.complaints(id) on delete cascade,
  actor_id uuid references public.profiles(id) on delete set null,
  status text not null check (status in ('submitted','under_review','assigned','in_progress','resolved','closed')),
  message text not null,
  created_at timestamptz not null default now()
);
create index if not exists complaint_updates_complaint_created_idx on public.complaint_updates(complaint_id, created_at);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  complaint_id uuid references public.complaints(id) on delete cascade,
  title text not null,
  body text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user_created_idx on public.notifications(user_id, created_at desc);

create or replace function public.set_updated_at()
returns trigger language plpgsql set search_path = public as $$
begin new.updated_at = now(); return new; end;
$$;

drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at before update on public.profiles
for each row execute function public.set_updated_at();
drop trigger if exists complaints_set_updated_at on public.complaints;
create trigger complaints_set_updated_at before update on public.complaints
for each row execute function public.set_updated_at();

-- Create a resident profile at first Google sign-in. Admin rights are never assigned here.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, full_name)
  values (
    new.id,
    coalesce(new.email, ''),
    coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name')
  )
  on conflict (id) do update set email = excluded.email;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

create or replace function public.is_area_admin(check_area_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.area_admins aa where aa.area_id = check_area_id and aa.user_id = auth.uid());
$$;

create or replace function public.is_resident_of_area(check_area_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.resident_areas ra where ra.area_id = check_area_id and ra.user_id = auth.uid());
$$;

-- Automatically add the initial timeline item when a resident creates a complaint.
create or replace function public.add_initial_complaint_update()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.complaint_updates (complaint_id, actor_id, status, message)
  values (new.id, new.user_id, 'submitted', 'Your report has been submitted to the area administrator.');
  return new;
end;
$$;
drop trigger if exists complaint_initial_update on public.complaints;
create trigger complaint_initial_update after insert on public.complaints
for each row execute function public.add_initial_complaint_update();

-- The only supported administrator status-change path. It checks the assigned area in the database.
create or replace function public.admin_update_complaint(
  p_complaint_id uuid,
  p_status text,
  p_message text,
  p_priority text default null
)
returns void language plpgsql security definer set search_path = public as $$
declare target_area uuid; target_user uuid;
begin
  if p_status not in ('under_review','assigned','in_progress','resolved','closed') then
    raise exception 'Invalid status';
  end if;
  if p_priority is not null and p_priority not in ('low','normal','high','urgent') then
    raise exception 'Invalid priority';
  end if;
  select area_id, user_id into target_area, target_user from public.complaints where id = p_complaint_id;
  if target_area is null then raise exception 'Complaint not found'; end if;
  if not public.is_area_admin(target_area) then raise exception 'You are not the administrator for this area'; end if;
  update public.complaints
    set status = p_status, priority = coalesce(p_priority, priority)
    where id = p_complaint_id;
  insert into public.complaint_updates (complaint_id, actor_id, status, message)
    values (p_complaint_id, auth.uid(), p_status, coalesce(nullif(trim(p_message), ''), 'Report status updated.'));
  insert into public.notifications (user_id, complaint_id, title, body)
    values (target_user, p_complaint_id, 'Your report was updated', coalesce(nullif(trim(p_message), ''), 'The area administrator updated your report status.'));
end;
$$;

create or replace function public.mark_notification_read(p_notification_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.notifications set read_at = now() where id = p_notification_id and user_id = auth.uid();
end;
$$;

alter table public.areas enable row level security;
alter table public.profiles enable row level security;
alter table public.resident_areas enable row level security;
alter table public.area_admins enable row level security;
alter table public.complaints enable row level security;
alter table public.complaint_attachments enable row level security;
alter table public.complaint_updates enable row level security;
alter table public.notifications enable row level security;

-- Areas are directory data; only active areas are visible to authenticated users.
drop policy if exists "Active areas are visible" on public.areas;
create policy "Active areas are visible" on public.areas for select to authenticated using (is_active);

-- Residents see/update their own profile; an area admin can see resident details for their area.
drop policy if exists "Read own profile or administered resident" on public.profiles;
create policy "Read own profile or administered resident" on public.profiles for select to authenticated
using (id = auth.uid() or exists (
  select 1 from public.resident_areas ra join public.area_admins aa on aa.area_id = ra.area_id
  where ra.user_id = profiles.id and aa.user_id = auth.uid()
));
drop policy if exists "Update own profile" on public.profiles;
create policy "Update own profile" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- A resident may join an active area, but this never grants administrator privileges.
drop policy if exists "Read own area memberships or administered area memberships" on public.resident_areas;
create policy "Read own area memberships or administered area memberships" on public.resident_areas for select to authenticated
using (user_id = auth.uid() or public.is_area_admin(area_id));
drop policy if exists "Join active areas" on public.resident_areas;
create policy "Join active areas" on public.resident_areas for insert to authenticated
with check (user_id = auth.uid() and exists (select 1 from public.areas a where a.id = area_id and a.is_active));
drop policy if exists "Leave own areas" on public.resident_areas;
create policy "Leave own areas" on public.resident_areas for delete to authenticated using (user_id = auth.uid());
-- Admin assignments are readable only by the assigned administrator. No client-side write policy exists.
drop policy if exists "Read own admin assignments" on public.area_admins;
create policy "Read own admin assignments" on public.area_admins for select to authenticated using (user_id = auth.uid());

-- Residents can see only their own complaints. Assigned area admins can see all complaints in their area.
drop policy if exists "Read own or administered complaints" on public.complaints;
create policy "Read own or administered complaints" on public.complaints for select to authenticated
using (user_id = auth.uid() or public.is_area_admin(area_id));
drop policy if exists "Residents submit to joined areas" on public.complaints;
create policy "Residents submit to joined areas" on public.complaints for insert to authenticated
with check (user_id = auth.uid() and public.is_resident_of_area(area_id) and exists (select 1 from public.areas a where a.id = area_id and a.is_active));

-- Status changes must use the checked RPC, not arbitrary table updates.
revoke update, delete on public.complaints from authenticated;

-- Attachment metadata follows the parent complaint's visibility.
drop policy if exists "Read complaint attachments" on public.complaint_attachments;
create policy "Read complaint attachments" on public.complaint_attachments for select to authenticated
using (exists (select 1 from public.complaints c where c.id = complaint_id));
drop policy if exists "Residents attach to own complaints" on public.complaint_attachments;
create policy "Residents attach to own complaints" on public.complaint_attachments for insert to authenticated
with check (uploaded_by = auth.uid() and exists (select 1 from public.complaints c where c.id = complaint_id and c.user_id = auth.uid()));
drop policy if exists "Owners or admins delete attachments" on public.complaint_attachments;
create policy "Owners or admins delete attachments" on public.complaint_attachments for delete to authenticated
using (exists (select 1 from public.complaints c where c.id = complaint_id and (c.user_id = auth.uid() or public.is_area_admin(c.area_id))));

-- Timeline reads follow complaint visibility. Inserts happen only through the complaint trigger or admin RPC.
drop policy if exists "Read visible complaint timeline" on public.complaint_updates;
create policy "Read visible complaint timeline" on public.complaint_updates for select to authenticated
using (exists (select 1 from public.complaints c where c.id = complaint_id));
revoke insert, update, delete on public.complaint_updates from authenticated;

drop policy if exists "Read own notifications" on public.notifications;
create policy "Read own notifications" on public.notifications for select to authenticated using (user_id = auth.uid());
revoke insert, update, delete on public.notifications from authenticated;

revoke all on function public.admin_update_complaint(uuid, text, text, text) from public, anon;
revoke all on function public.mark_notification_read(uuid) from public, anon;
revoke all on function public.is_area_admin(uuid) from public, anon;
revoke all on function public.is_resident_of_area(uuid) from public, anon;
grant execute on function public.admin_update_complaint(uuid, text, text, text) to authenticated;
grant execute on function public.mark_notification_read(uuid) to authenticated;
grant execute on function public.is_area_admin(uuid) to authenticated;
grant execute on function public.is_resident_of_area(uuid) to authenticated;

-- Private image bucket. Object paths are: <resident-auth-uuid>/<complaint-uuid>/<filename>.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('complaint-images', 'complaint-images', false, 10485760, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 10485760, allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists "Residents upload to own complaint folder" on storage.objects;
create policy "Residents upload to own complaint folder" on storage.objects for insert to authenticated
with check (
  bucket_id = 'complaint-images'
  and (storage.foldername(name))[1] = auth.uid()::text
  and exists (select 1 from public.complaints c where c.id::text = (storage.foldername(name))[2] and c.user_id = auth.uid())
);
drop policy if exists "Owners and area admins read complaint images" on storage.objects;
create policy "Owners and area admins read complaint images" on storage.objects for select to authenticated
using (
  bucket_id = 'complaint-images'
  and (
    owner_id = auth.uid()::text
    or exists (select 1 from public.complaints c where c.id::text = (storage.foldername(name))[2] and public.is_area_admin(c.area_id))
  )
);
drop policy if exists "Owners and area admins delete complaint images" on storage.objects;
create policy "Owners and area admins delete complaint images" on storage.objects for delete to authenticated
using (
  bucket_id = 'complaint-images'
  and (
    owner_id = auth.uid()::text
    or exists (select 1 from public.complaints c where c.id::text = (storage.foldername(name))[2] and public.is_area_admin(c.area_id))
  )
);

-- Allow reads and writes through the Supabase Data API subject to the RLS policies above.
grant select on public.areas, public.profiles, public.resident_areas, public.area_admins,
  public.complaints, public.complaint_attachments, public.complaint_updates, public.notifications to authenticated;
grant insert on public.profiles, public.resident_areas, public.complaint_attachments to authenticated;
revoke insert on public.complaints from authenticated;
-- Do not grant status, ticket code or timestamp columns: resident submissions use the DB defaults.
grant insert (user_id, area_id, title, description, category, priority, location_text,
  ai_summary, ai_suggested_category, ai_suggested_priority) on public.complaints to authenticated;
revoke update on public.profiles from authenticated;
grant update (full_name, phone) on public.profiles to authenticated;
revoke insert, update, delete on public.area_admins from authenticated;
grant delete on public.resident_areas, public.complaint_attachments to authenticated;
