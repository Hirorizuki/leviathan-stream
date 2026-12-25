-- Leviathan Watch Data Schema (Supabase Postgres + Firebase Third-Party Auth)
--
-- Purpose:
--   Offloads high-frequency read/write user watch collections (`saved_anime`,
--   `watch_progress`, `watch_history`) from Cloud Firestore to Supabase Postgres.
--   Firebase Auth & Firebase FCM remain unchanged.
--
-- Strict No-Image Policy:
--   No Supabase Storage buckets, no binary blobs, and no base64/data:image URLs.
--   `poster_url` and `banner_url` only allow short HTTPS URLs (<= 512 chars).
--
-- Prerequisites (1-time in Supabase Dashboard):
--   1. Authentication -> Sign In / Providers -> Third-Party Auth -> Add Firebase
--      and enter your Firebase Project ID (e.g. `Leviathan-7a477`).
--   2. Run this script once in SQL Editor (idempotent).

-- 1. Bookmarked anime (`users/{uid}/saved` equivalent)
create table if not exists public.saved_anime (
  user_id text not null check (char_length(user_id) between 1 and 128),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  title text not null check (char_length(title) between 1 and 300),
  poster_url text check (
    poster_url is null
    or (
      char_length(poster_url) <= 512
      and poster_url like 'https://%'
      and poster_url !~ '\s'
    )
  ),
  type text not null default 'TV' check (char_length(type) between 1 and 50),
  status text not null default 'Ongoing' check (char_length(status) between 1 and 50),
  rating text check (rating is null or char_length(rating) <= 20),
  genres text[] not null default '{}' check (cardinality(genres) <= 20),
  views integer not null default 0 check (views >= 0 and views <= 2000000000),
  current_episode integer check (
    current_episode is null
    or (current_episode >= 0 and current_episode <= 100000)
  ),
  saved_at timestamptz not null default now(),
  primary key (user_id, anime_id)
);

create index if not exists idx_saved_anime_user_saved_at
  on public.saved_anime (user_id, saved_at desc);

-- 2. Active continue-watching progress (`users/{uid}/watch_progress` equivalent)
create table if not exists public.watch_progress (
  user_id text not null check (char_length(user_id) between 1 and 128),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  title text not null check (char_length(title) between 1 and 300),
  poster_url text check (
    poster_url is null
    or (
      char_length(poster_url) <= 512
      and poster_url like 'https://%'
      and poster_url !~ '\s'
    )
  ),
  banner_url text check (
    banner_url is null
    or (
      char_length(banner_url) <= 512
      and banner_url like 'https://%'
      and banner_url !~ '\s'
    )
  ),
  episode_number integer not null default 1 check (episode_number >= 0 and episode_number <= 100000),
  episode_label text not null default 'EP 1' check (char_length(episode_label) between 1 and 100),
  position_seconds integer not null default 0 check (position_seconds >= 0),
  duration_seconds integer not null default 1440 check (duration_seconds between 1 and 86400),
  updated_at timestamptz not null default now(),
  primary key (user_id, anime_id),
  check (position_seconds <= duration_seconds)
);

create index if not exists idx_watch_progress_user_updated_at
  on public.watch_progress (user_id, updated_at desc);

-- 3. Completed episode watch history (`users/{uid}/watch_history` equivalent)
create table if not exists public.watch_history (
  user_id text not null check (char_length(user_id) between 1 and 128),
  entry_id text not null check (char_length(entry_id) between 1 and 200),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  title text not null check (char_length(title) between 1 and 300),
  poster_url text check (
    poster_url is null
    or (
      char_length(poster_url) <= 512
      and poster_url like 'https://%'
      and poster_url !~ '\s'
    )
  ),
  episode_number integer not null default 1 check (episode_number >= 0 and episode_number <= 100000),
  episode_label text not null default 'Ep 1' check (char_length(episode_label) between 1 and 100),
  watched_minutes integer not null default 24 check (watched_minutes between 0 and 1440),
  watched_at timestamptz not null default now(),
  primary key (user_id, entry_id)
);

create index if not exists idx_watch_history_user_watched_at
  on public.watch_history (user_id, watched_at desc);

-- 4. Privileges: allow PostgREST roles; RLS enforces verified Firebase JWT strictly
revoke all on table public.saved_anime from public;
revoke all on table public.watch_progress from public;
revoke all on table public.watch_history from public;

grant select, insert, update, delete on table public.saved_anime to anon, authenticated;
grant select, insert, update, delete on table public.watch_progress to anon, authenticated;
grant select, insert, update, delete on table public.watch_history to anon, authenticated;

-- 5. Enforce Row Level Security (RLS) strictly per verified Firebase UID (`auth.jwt() ->> 'sub'`)
--    Works on Firebase Spark ($0, no Cloud Functions custom `role` claim required) while
--    blocking unauthenticated callers (whose JWT has no verified Firebase `iss`/`sub`).
alter table public.saved_anime enable row level security;
alter table public.saved_anime force row level security;

alter table public.watch_progress enable row level security;
alter table public.watch_progress force row level security;

alter table public.watch_history enable row level security;
alter table public.watch_history force row level security;

drop policy if exists "saved_anime_owner_all" on public.saved_anime;
create policy "saved_anime_owner_all"
  on public.saved_anime
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_progress_owner_all" on public.watch_progress;
create policy "watch_progress_owner_all"
  on public.watch_progress
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_history_owner_all" on public.watch_history;
create policy "watch_history_owner_all"
  on public.watch_history
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );
