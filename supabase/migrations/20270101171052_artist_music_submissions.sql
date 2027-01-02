-- Run this migration in the target Supabase project only after confirming
-- public.artist_music_submissions does not already exist.

do $$
begin
  if to_regclass('public.artist_music_submissions') is not null then
    raise exception
      'public.artist_music_submissions already exists. Reconcile the existing table instead of creating a duplicate.';
  end if;
end;
$$;

insert into storage.buckets (
  id,
  name,
  public,
  file_size_limit,
  allowed_mime_types
)
values (
  'artist-upload',
  'artist-upload',
  false,
  100 * 1024 * 1024,
  array[
    'audio/mpeg',
    'audio/mp3',
    'audio/wav',
    'audio/wave',
    'audio/x-wav',
    'audio/vnd.wave',
    'audio/flac',
    'audio/x-flac',
    'image/jpeg',
    'image/jpg',
    'image/png'
  ]
)
on conflict (id) do update
set
  name = excluded.name,
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create table public.artist_music_submissions (
  id uuid primary key default gen_random_uuid(),
  artist_id uuid not null references auth.users(id) on delete cascade,
  song_title text not null,
  artist_name text not null,
  genre text not null,
  featured_artists text,
  release_date date,
  description text not null default '',
  audio_path text not null,
  cover_art_path text not null,
  submission_date timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  status text not null default 'pending',
  reviewed_by uuid references auth.users(id) on delete restrict,
  admin_review_notes text,
  rejection_reason text,
  reviewed_at timestamptz,
  approved_at timestamptz,
  rejected_at timestamptz,
  processing_started_at timestamptz,

  constraint artist_music_submissions_status_check
    check (status in ('pending', 'processing', 'approved', 'rejected')),
  constraint artist_music_submissions_metadata_check
    check (
      char_length(btrim(song_title)) > 0
      and char_length(btrim(artist_name)) > 0
      and char_length(btrim(genre)) > 0
    ),
  constraint artist_music_submissions_audio_path_check
    check (
      audio_path ~ ('^submissions/' || artist_id::text || '/[^/]+$')
    ),
  constraint artist_music_submissions_cover_art_path_check
    check (
      cover_art_path ~ ('^covers/' || artist_id::text || '/[^/]+$')
    ),
  constraint artist_music_submissions_path_safety_check
    check (
      position('..' in audio_path) = 0
      and position('//' in audio_path) = 0
      and position('..' in cover_art_path) = 0
      and position('//' in cover_art_path) = 0
    ),
  constraint artist_music_submissions_review_state_check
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
    ),
  constraint artist_music_submissions_unique_audio_path unique (audio_path),
  constraint artist_music_submissions_unique_cover_art_path unique (cover_art_path)
);

create index artist_music_submissions_artist_id_idx
  on public.artist_music_submissions(artist_id);
create index artist_music_submissions_status_idx
  on public.artist_music_submissions(status);
create index artist_music_submissions_submission_date_idx
  on public.artist_music_submissions(submission_date desc);
create index artist_music_submissions_reviewed_by_idx
  on public.artist_music_submissions(reviewed_by);

create table public.artist_music_submission_reviews (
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

create index artist_music_submission_reviews_submission_id_idx
  on public.artist_music_submission_reviews(submission_id, created_at desc);

create table public.artist_music_submission_cleanup_requests (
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
    new.reviewed_by := null;
    new.admin_review_notes := null;
    new.rejection_reason := null;
    new.processing_started_at := null;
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
      or old.reviewed_by is distinct from new.reviewed_by
      or old.admin_review_notes is distinct from new.admin_review_notes
      or old.rejection_reason is distinct from new.rejection_reason
      or old.processing_started_at is distinct from new.processing_started_at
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

alter table public.artist_music_submissions enable row level security;
alter table public.artist_music_submissions force row level security;

drop policy if exists "Artists insert pending submissions"
  on public.artist_music_submissions;
drop policy if exists "Artists view own submissions"
  on public.artist_music_submissions;
drop policy if exists "Artists update pending metadata"
  on public.artist_music_submissions;
drop policy if exists "Artists delete failed pending submissions"
  on public.artist_music_submissions;
drop policy if exists "Admins view all submissions"
  on public.artist_music_submissions;
drop policy if exists "Admins update submissions"
  on public.artist_music_submissions;

create policy "Artists insert pending submissions"
on public.artist_music_submissions
for insert
to authenticated
with check (
  artist_id = (select auth.uid())
  and status = 'pending'
);

create policy "Artists view own submissions"
on public.artist_music_submissions
for select
to authenticated
using (
  artist_id = (select auth.uid())
);

create policy "Artists update pending metadata"
on public.artist_music_submissions
for update
to authenticated
using (
  artist_id = (select auth.uid())
  and status = 'pending'
)
with check (
  artist_id = (select auth.uid())
  and status = 'pending'
);

create policy "Artists delete failed pending submissions"
on public.artist_music_submissions
for delete
to authenticated
using (
  artist_id = (select auth.uid())
  and status = 'pending'
);

create policy "Admins view all submissions"
on public.artist_music_submissions
for select
to authenticated
using (
  public.is_artist_music_admin()
);

revoke all
  on table public.artist_music_submissions
  from public, anon, authenticated;
grant select, insert, update, delete
  on table public.artist_music_submissions
  to authenticated;

create or replace view public.approved_artist_music_catalog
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
