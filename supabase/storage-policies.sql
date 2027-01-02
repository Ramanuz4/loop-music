-- Execute this separately as a Supabase database owner because storage.objects
-- is managed by Supabase Storage and is not owned by a normal SQL Editor role.

drop policy if exists "Artists upload own submission audio"
  on storage.objects;
drop policy if exists "Artists upload own cover art"
  on storage.objects;
drop policy if exists "Artists view own submission files"
  on storage.objects;
drop policy if exists "Artists update own submission files"
  on storage.objects;
drop policy if exists "Artists delete own submission files"
  on storage.objects;
drop policy if exists "Admins view submitted files"
  on storage.objects;

create policy "Artists upload own submission audio"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'artist-upload'
  and array_length(storage.foldername(name), 1) = 2
  and (storage.foldername(name))[1] = 'submissions'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1
    from public.artist_music_submissions s
    where s.artist_id = (select auth.uid())
      and s.status = 'pending'
      and s.audio_path = name
  )
);

create policy "Artists upload own cover art"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'artist-upload'
  and array_length(storage.foldername(name), 1) = 2
  and (storage.foldername(name))[1] = 'covers'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1
    from public.artist_music_submissions s
    where s.artist_id = (select auth.uid())
      and s.status = 'pending'
      and s.cover_art_path = name
  )
);

create policy "Artists view own submission files"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'artist-upload'
  and array_length(storage.foldername(name), 1) = 2
  and (
    (
      (storage.foldername(name))[1] = 'submissions'
      or (storage.foldername(name))[1] = 'covers'
    )
  )
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1
    from public.artist_music_submissions s
    where s.artist_id = (select auth.uid())
      and (
        s.audio_path = name
        or s.cover_art_path = name
      )
  )
);

create policy "Artists update own submission files"
on storage.objects
for update
to authenticated
using (
  bucket_id = 'artist-upload'
  and array_length(storage.foldername(name), 1) = 2
  and (
    (storage.foldername(name))[1] = 'submissions'
    or (storage.foldername(name))[1] = 'covers'
  )
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1
    from public.artist_music_submissions s
    where s.artist_id = (select auth.uid())
      and s.status = 'pending'
      and (
        s.audio_path = name
        or s.cover_art_path = name
      )
  )
)
with check (
  bucket_id = 'artist-upload'
  and array_length(storage.foldername(name), 1) = 2
  and (
    (storage.foldername(name))[1] = 'submissions'
    or (storage.foldername(name))[1] = 'covers'
  )
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1
    from public.artist_music_submissions s
    where s.artist_id = (select auth.uid())
      and s.status = 'pending'
      and (
        s.audio_path = name
        or s.cover_art_path = name
      )
  )
);

create policy "Artists delete own submission files"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'artist-upload'
  and array_length(storage.foldername(name), 1) = 2
  and (
    (storage.foldername(name))[1] = 'submissions'
    or (storage.foldername(name))[1] = 'covers'
  )
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (
    select 1
    from public.artist_music_submissions s
    where s.artist_id = (select auth.uid())
      and s.status = 'pending'
      and (
        s.audio_path = name
        or s.cover_art_path = name
      )
  )
);

create policy "Admins view submitted files"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'artist-upload'
  and public.is_artist_music_admin()
);
