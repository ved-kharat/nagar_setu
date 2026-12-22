-- Optional starter neighbourhoods for a Mumbai-area pilot. Adjust this list before launch.
insert into public.areas (name, city, state, slug) values
  ('Chheda Nagar', 'Mumbai', 'Maharashtra', 'chheda-nagar'),
  ('Chembur East', 'Mumbai', 'Maharashtra', 'chembur-east'),
  ('Tilak Nagar', 'Mumbai', 'Maharashtra', 'tilak-nagar'),
  ('Ghatkopar East', 'Mumbai', 'Maharashtra', 'ghatkopar-east'),
  ('Vikhroli East', 'Mumbai', 'Maharashtra', 'vikhroli-east')
on conflict (slug) do update set name = excluded.name, city = excluded.city, state = excluded.state, is_active = true;
