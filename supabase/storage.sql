-- Gambar (foto profil dan chat). Jalankan sekali di SQL Editor.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('media', 'media', true, 1048576, array['image/jpeg'])
on conflict (id) do update set public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "media_insert_own" on storage.objects;
create policy "media_insert_own" on storage.objects
  for insert to anon, authenticated
  with check (
    bucket_id = 'media'
    and auth.jwt()->>'iss' = 'https://securetoken.google.com/leviathan-stream'
    and auth.jwt()->>'aud' = 'leviathan-stream'
    and (storage.foldername(name))[1] = auth.jwt()->>'sub'
  );

drop policy if exists "media_select_own" on storage.objects;
create policy "media_select_own" on storage.objects
  for select to anon, authenticated
  using (
    bucket_id = 'media'
    and auth.jwt()->>'iss' = 'https://securetoken.google.com/leviathan-stream'
    and auth.jwt()->>'aud' = 'leviathan-stream'
    and (storage.foldername(name))[1] = auth.jwt()->>'sub'
  );
