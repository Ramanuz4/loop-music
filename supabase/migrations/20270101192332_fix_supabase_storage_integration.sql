-- Apply this only to a project where
-- public.artist_music_submissions and the original migration already exist.
-- This migration does not create or duplicate the submission table.

create or replace function public.is_artist_music_admin()
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(
    auth.jwt() -> 'app_metadata' ->> 'role',
    ''
  ) = 'admin';
$$;

drop policy if exists "Admins update submissions"
  on public.artist_music_submissions;

alter table public.artist_music_submissions
  add column if not exists processing_started_at timestamptz;

update public.artist_music_submissions
set processing_started_at = coalesce(processing_started_at, reviewed_at)
where status in ('approved', 'rejected')
  and processing_started_at is null;

alter table public.artist_music_submissions
  drop constraint if exists artist_music_submissions_status_check;
alter table public.artist_music_submissions
  add constraint artist_music_submissions_status_check
    check (status in ('pending', 'processing', 'approved', 'rejected'));

alter table public.artist_music_submissions
  drop constraint if exists artist_music_submissions_review_state_check;
alter table public.artist_music_submissions
  add constraint artist_music_submissions_review_state_check
    check (
      (
        status = 'pending'
        and reviewed_by is null
        and admin_review_notes is null
        and rejection_reason is null
        and processing_started_at is null
        and reviewed_at is null
        and approved_at is null
        and rejected_at is null
      )
      or
      (
        status = 'processing'
        and processing_started_at is not null
        and reviewed_by is null
        and admin_review_notes is null
        and rejection_reason is null
        and reviewed_at is null
        and approved_at is null
        and rejected_at is null
      )
      or
      (
        status = 'approved'
        and reviewed_by is not null
        and processing_started_at is not null
        and reviewed_at is not null
        and approved_at is not null
        and rejected_at is null
        and rejection_reason is null
      )
      or
      (
        status = 'rejected'
        and reviewed_by is not null
        and processing_started_at is not null
        and reviewed_at is not null
        and rejected_at is not null
        and approved_at is null
        and rejection_reason is not null
        and char_length(btrim(rejection_reason)) > 0
      )
    );

create table if not exists public.artist_music_submission_reviews (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null
    references public.artist_music_submissions(id)
    on delete cascade,
  reviewer_id uuid not null
    references auth.users(id)
    on delete restrict,
  from_status text not null,
  to_status text not null,
  rejection_reason text,
  admin_notes text,
  created_at timestamptz not null default now(),
  constraint artist_music_submission_reviews_status_check
    check (
      from_status in ('pending', 'processing', 'approved', 'rejected')
      and to_status in ('pending', 'processing', 'approved', 'rejected')
    )
);

create index if not exists artist_music_submission_reviews_submission_id_idx
  on public.artist_music_submission_reviews(submission_id, created_at desc);

create table if not exists public.artist_music_submission_cleanup_requests (
  submission_id uuid primary key
    references public.artist_music_submissions(id)
    on delete cascade,
  requested_by uuid not null
    references auth.users(id)
    on delete restrict,
  requested_at timestamptz not null default now(),
  attempts integer not null default 0,
  last_error text
);

alter table public.artist_music_submission_cleanup_requests enable row level security;
revoke all
  on table public.artist_music_submission_cleanup_requests
  from public, anon, authenticated;

alter table public.artist_music_submission_reviews enable row level security;

drop policy if exists "Artists view own submission review history"
  on public.artist_music_submission_reviews;
drop policy if exists "Admins view all submission review history"
  on public.artist_music_submission_reviews;

create policy "Artists view own submission review history"
on public.artist_music_submission_reviews
for select
to authenticated
using (
  exists (
    select 1
    from public.artist_music_submissions s
    where s.id = submission_id
      and s.artist_id = (select auth.uid())
  )
);

create policy "Admins view all submission review history"
on public.artist_music_submission_reviews
for select
to authenticated
using (
  public.is_artist_music_admin()
);

revoke all
  on table public.artist_music_submission_reviews
  from public, anon, authenticated;
grant select
  on table public.artist_music_submission_reviews
  to authenticated;

create or replace function public.enforce_artist_music_submission_rules()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  is_admin boolean := public.is_artist_music_admin();
begin
  if tg_op = 'insert' then
    new.status := 'pending';
    new.submission_date := now();
    new.updated_at := now();
    new.processing_started_at := null;
    new.reviewed_by := null;
    new.admin_review_notes := null;
    new.rejection_reason := null;
    new.reviewed_at := null;
    new.approved_at := null;
    new.rejected_at := null;

    if auth.uid() is null then
      raise exception 'Authentication required';
    end if;

    new.artist_id := auth.uid();

    perform pg_advisory_xact_lock(
      hashtextextended(
        new.artist_id::text || ':' || lower(btrim(new.song_title)),
        0
      )
    );

    if exists (
      select 1
      from public.artist_music_submissions
      where artist_id = new.artist_id
        and lower(btrim(song_title)) = lower(btrim(new.song_title))
        and status in ('pending', 'processing')
    ) then
      raise exception 'An active submission with this title already exists';
    end if;

    return new;
  end if;

  if tg_op = 'delete' then
    if exists (
      select 1
      from public.artist_music_submission_cleanup_requests
      where submission_id = old.id
    ) then
      raise exception 'Submission cleanup is in progress';
    end if;

    if old.status <> 'pending' then
      raise exception 'Only pending submissions can be deleted';
    end if;

    return old;
  end if;

  new.updated_at := now();

  if not is_admin then
    if
      old.id is distinct from new.id
      or old.artist_id is distinct from new.artist_id
      or old.audio_path is distinct from new.audio_path
      or old.cover_art_path is distinct from new.cover_art_path
      or old.submission_date is distinct from new.submission_date
      or old.status is distinct from new.status
      or old.processing_started_at is distinct from new.processing_started_at
      or old.reviewed_by is distinct from new.reviewed_by
      or old.admin_review_notes is distinct from new.admin_review_notes
      or old.rejection_reason is distinct from new.rejection_reason
      or old.reviewed_at is distinct from new.reviewed_at
      or old.approved_at is distinct from new.approved_at
      or old.rejected_at is distinct from new.rejected_at
    then
      raise exception
        'Artists cannot modify submission ownership, paths, status, timestamps, or admin review fields';
    end if;

    return new;
  end if;

  if exists (
    select 1
    from public.artist_music_submission_cleanup_requests
    where submission_id = old.id
  ) then
    raise exception 'Submission cleanup is in progress';
  end if;

  if old.status = 'pending' and new.status = 'processing' then
    new.processing_started_at := now();
    new.reviewed_by := null;
    new.reviewed_at := null;
    new.approved_at := null;
    new.rejected_at := null;
    new.rejection_reason := null;
    return new;
  end if;

  if old.status = 'processing' and new.status = 'approved' then
    new.reviewed_by := auth.uid();
    new.reviewed_at := now();
    new.approved_at := now();
    new.rejected_at := null;
    new.rejection_reason := null;
    return new;
  end if;

  if old.status = 'processing' and new.status = 'rejected' then
    if new.rejection_reason is null
      or char_length(btrim(new.rejection_reason)) = 0 then
      raise exception 'A rejection reason is required';
    end if;

    new.reviewed_by := auth.uid();
    new.reviewed_at := now();
    new.rejected_at := now();
    new.approved_at := null;
    return new;
  end if;

  raise exception 'Invalid submission status transition';
end;
$$;

drop trigger if exists
  enforce_artist_music_submission_rules_trigger
  on public.artist_music_submissions;

create trigger enforce_artist_music_submission_rules_trigger
before insert or update or delete
on public.artist_music_submissions
for each row
execute function public.enforce_artist_music_submission_rules();

create or replace function public.review_artist_music_submission(
  p_submission_id uuid,
  p_status text,
  p_rejection_reason text default null,
  p_admin_notes text default null
)
returns public.artist_music_submissions
language plpgsql
security definer
set search_path = ''
as $$
declare
  reviewed_submission public.artist_music_submissions;
begin
  if not public.is_artist_music_admin() then
    raise exception 'Admin authorization required'
      using errcode = '42501';
  end if;

  if p_status not in ('processing', 'approved', 'rejected') then
    raise exception 'Status must be processing, approved, or rejected';
  end if;

  if exists (
    select 1
    from public.artist_music_submission_cleanup_requests
    where submission_id = p_submission_id
  ) then
    raise exception 'Submission cleanup is in progress'
      using errcode = 'P0001';
  end if;

  if p_status = 'rejected'
    and (
      p_rejection_reason is null
      or char_length(btrim(p_rejection_reason)) = 0
    ) then
    raise exception 'A rejection reason is required';
  end if;

  update public.artist_music_submissions
  set
    status = p_status,
    processing_started_at = case
      when p_status = 'processing' then now()
      else processing_started_at
    end,
    rejection_reason = case
      when p_status = 'rejected' then btrim(p_rejection_reason)
      else null
    end,
    admin_review_notes = case
      when p_status in ('approved', 'rejected')
        then nullif(btrim(coalesce(p_admin_notes, '')), '')
      else null
    end
  where
    id = p_submission_id
    and (
      (status = 'pending' and p_status = 'processing')
      or (status = 'processing' and p_status in ('approved', 'rejected'))
    )
  returning *
  into reviewed_submission;

  if not found then
    raise exception 'Submission does not exist or status transition is invalid';
  end if;

  insert into public.artist_music_submission_reviews (
    submission_id,
    reviewer_id,
    from_status,
    to_status,
    rejection_reason,
    admin_notes
  )
  values (
    reviewed_submission.id,
    auth.uid(),
    case
      when p_status = 'processing' then 'pending'
      else 'processing'
    end,
    p_status,
    reviewed_submission.rejection_reason,
    case
      when p_status = 'processing' then nullif(btrim(coalesce(p_admin_notes, '')), '')
      else reviewed_submission.admin_review_notes
    end
  );

  return reviewed_submission;
end;
$$;

revoke all
  on function public.review_artist_music_submission(uuid, text, text, text)
  from public;
grant execute
  on function public.review_artist_music_submission(uuid, text, text, text)
  to authenticated;

create or replace function public.request_failed_artist_music_submission_cleanup(
  p_submission_id uuid
)
returns table (
  audio_path text,
  cover_art_path text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  deleted_submission public.artist_music_submissions;
begin
  if auth.uid() is null then
    raise exception 'Authentication required'
      using errcode = '42501';
  end if;

  select s.audio_path, s.cover_art_path
  into deleted_submission.audio_path, deleted_submission.cover_art_path
  from public.artist_music_submissions s
  where s.id = p_submission_id
    and s.artist_id = auth.uid()
    and s.status = 'pending'
  for update;

  if deleted_submission.audio_path is null then
    raise exception 'Pending submission was not found'
      using errcode = 'P0002';
  end if;

  insert into public.artist_music_submission_cleanup_requests (
    submission_id,
    requested_by
  )
  select
    s.id,
    auth.uid()
  from public.artist_music_submissions s
  where id = p_submission_id
    and artist_id = auth.uid()
    and status = 'pending'
  on conflict (submission_id) do nothing;

  return query
  select
    deleted_submission.audio_path,
    deleted_submission.cover_art_path;
end;
$$;

create or replace function public.finalize_failed_artist_music_submission_cleanup(
  p_submission_id uuid,
  p_cleanup_succeeded boolean,
  p_error text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  cleanup_request public.artist_music_submission_cleanup_requests;
begin
  if auth.uid() is null then
    raise exception 'Authentication required'
      using errcode = '42501';
  end if;

  select *
  into cleanup_request
  from public.artist_music_submission_cleanup_requests
  where submission_id = p_submission_id
    and requested_by = auth.uid()
  for update;

  if not found then
    raise exception 'Cleanup request was not found'
      using errcode = 'P0002';
  end if;

  update public.artist_music_submission_cleanup_requests
  set
    attempts = attempts + 1,
    last_error = nullif(btrim(coalesce(p_error, '')), '')
  where submission_id = p_submission_id;

  if not p_cleanup_succeeded then
    return false;
  end if;

  delete from public.artist_music_submission_cleanup_requests
  where submission_id = p_submission_id
    and requested_by = auth.uid();

  delete from public.artist_music_submissions
  where id = p_submission_id
    and artist_id = auth.uid()
    and status = 'pending';

  if not found then
    raise exception 'Pending submission could not be finalized'
      using errcode = 'P0001';
  end if;

  return true;
end;
$$;

revoke all
  on function public.request_failed_artist_music_submission_cleanup(uuid)
  from public;
revoke all
  on function public.finalize_failed_artist_music_submission_cleanup(uuid, boolean, text)
  from public;
grant execute
  on function public.request_failed_artist_music_submission_cleanup(uuid)
  to authenticated;
grant execute
  on function public.finalize_failed_artist_music_submission_cleanup(uuid, boolean, text)
  to authenticated;

alter table storage.objects enable row level security;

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
    (storage.foldername(name))[1] = 'submissions'
    or (storage.foldername(name))[1] = 'covers'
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

drop view if exists public.approved_artist_music_catalog;

create view public.approved_artist_music_catalog
with (
  security_invoker = false,
  security_barrier = true
)
as
select
  id,
  song_title,
  artist_name,
  genre,
  featured_artists,
  release_date,
  description,
  approved_at
from public.artist_music_submissions
where status = 'approved';

revoke all
  on public.approved_artist_music_catalog
  from public;
grant select
  on public.approved_artist_music_catalog
  to anon, authenticated;
