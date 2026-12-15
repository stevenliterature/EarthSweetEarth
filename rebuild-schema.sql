-- ############################################################################
-- #  EARTH SWEET EARTH -- FULL DATABASE REBUILD  (recovered schema, v8)
-- #  Run this FIRST, in Supabase -> SQL Editor -> Run. Safe to re-run.
-- #  Recovered after the database was wiped. The old owner's 'BobBear99'
-- #  protections were re-pointed to your account 'Soliphilia', and a hard
-- #  owner-protection rule + the realtime fix were added. After this runs,
-- #  run make-owner.sql.
-- ############################################################################

-- Earth Sweet Earth 4.0 — Supabase backend setup (v8)
-- Paste the WHOLE script into Supabase → SQL Editor → Run.
-- Safe to re-run: everything is "create if not exists / replace".
--
-- New in 4.0: blog categories + Supabase Storage media bucket, owner-scoped uploads/deletes, and cached media URLs.
-- New in 3.9: blogs gain pinning, reader downloads, and drafts
-- ("published" flag — drafts are private to their author); plus
-- everything from 3.8 (kicker/subtitle, edit policy, color guards).
--
-- New in 3.7: the Hub (public chat: 50-message cap, reactions,
-- typing indicators, mutes, polls), Blogs (likes/views/comments),
-- name-color gifting + 40 colors, and the 5-day traffic fix.
--
-- Order matters: tables first, then functions, triggers,
-- policies, RPCs, grants. (The previous version failed because
-- helper functions were created before the profiles table.)
-- ============================================================

-- ------------------------------------------------------------
-- 1) TABLES
-- ------------------------------------------------------------
create table if not exists public.profiles (
  id               uuid primary key references auth.users(id) on delete cascade,
  username         text not null unique,
  email            text,
  role             text not null default 'member',
  is_developer     boolean not null default false,
  name_color       text,
  country          text,
  chapter          uuid,
  avatar           text,
  discord_username text,
  last_seen        timestamptz,
  created_at       timestamptz not null default now()
);
-- safety: if an older profiles table exists, make sure the 2.8 columns are there
alter table public.profiles add column if not exists is_developer      boolean not null default false;
alter table public.profiles add column if not exists name_color        text;
alter table public.profiles add column if not exists email             text;
alter table public.profiles add column if not exists discord_username text;
alter table public.profiles add column if not exists last_seen         timestamptz;
alter table public.profiles add column if not exists banned           boolean not null default false;   -- 2.8.1: banned accounts can't sign in
alter table public.profiles drop constraint if exists profiles_role_chk;
alter table public.profiles add constraint profiles_role_chk
  check (role in ('member','chapter_leader','moderator','admin','owner','developer')
         or role like 'role\_%');   -- custom roles created in the admin panel start with "role_"
-- one-time fix: members may only wear black; repaint any that slipped into a color
-- (the sync_name_colors trigger below repaints their old comments + chat messages too)
update public.profiles set name_color = 'black'
 where role = 'member'
   and coalesce(is_developer, false) = false   -- developers keep their own color
   and coalesce(name_color, 'black') <> 'black';
alter table public.profiles drop constraint if exists profiles_name_color_chk;
alter table public.profiles add constraint profiles_name_color_chk
  check (name_color is null or name_color in
    ('black','blue','red','purple','turquoise','darkred','green','darkorange',
     'pink','magenta','rose','orange','gold','lime','cyan','skyblue','navy','indigo','brown','gray',
     'seafoam','crimson','coral','amber','yellow','olive','forest','mint','emerald','jade',
     'teal','steelblue','cornflower','royalblue','slateblue','violet','lavender','hotpink','maroon','chocolate'));
-- 3.7: gifted name colors — moderators and up can gift a color to any member;
-- the recipient may then wear it even if their role wouldn't normally allow it
alter table public.profiles add column if not exists gifted_colors text[] not null default '{}';
-- 4.0 frontend compatibility: public badge display and mention statistics.
alter table public.profiles add column if not exists badges jsonb not null default '[]'::jsonb;
alter table public.profiles add column if not exists mention_count bigint not null default 0;
alter table public.profiles drop constraint if exists profiles_badges_array_chk;
alter table public.profiles add constraint profiles_badges_array_chk check (jsonb_typeof(badges) = 'array');
alter table public.profiles drop constraint if exists profiles_mention_count_nonnegative_chk;
alter table public.profiles add constraint profiles_mention_count_nonnegative_chk check (mention_count >= 0);
create index if not exists profiles_username_lc on public.profiles (lower(username));
create index if not exists profiles_last_seen on public.profiles (last_seen);

create table if not exists public.leader_messages (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null,
  username   text not null,
  name_color text,
  body       text not null,
  created_at timestamptz not null default now()
);
create index if not exists leader_messages_created on public.leader_messages (created_at);
-- 2.8: reply support in the leader chat
alter table public.leader_messages add column if not exists reply_to uuid;
alter table public.leader_messages add column if not exists reply_to_name text;

-- 2.8: reactions on leader chat messages (one emoji per user per message)
create table if not exists public.leader_msg_reactions (
  message_id uuid not null references public.leader_messages(id) on delete cascade,
  user_id    uuid not null,
  emoji      text,
  primary key (message_id, user_id)
);

-- 2.8.1: bug/feedback reports sent from the flag button (next to search)
-- (up to 2 small images stored as data URLs in a jsonb array)
create table if not exists public.bug_reports (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid,
  username   text,
  body       text not null,
  images     jsonb,
  created_at timestamptz not null default now()
);
-- 2.8.1: report statuses — New → Looking into it → Fixed (owner + developers flip them)
alter table public.bug_reports add column if not exists status text not null default 'new';
alter table public.bug_reports drop constraint if exists bug_reports_status_chk;
alter table public.bug_reports add constraint bug_reports_status_chk
  check (status in ('new','looking','fixed'));

create table if not exists public.site_announcements (
  id         uuid primary key default gen_random_uuid(),
  body       text not null,
  active     boolean not null default true,
  created_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.site_content (
  id   int primary key,
  data jsonb not null default '{}'::jsonb
);

create table if not exists public.chapters (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  country    text,
  continent  text,
  leader_id  uuid,
  gcal_id    text,
  created_at timestamptz not null default now()
);

create table if not exists public.chapter_events (
  id         uuid primary key default gen_random_uuid(),
  chapter_id uuid references public.chapters(id) on delete cascade,
  name       text,
  date       date,
  time       text,
  link       text,
  color      text default 'Green',
  details    text,
  created_at timestamptz not null default now()
);

create table if not exists public.event_participants (
  event_id   text not null,
  user_id    uuid not null,
  username   text,
  email      text,
  created_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
-- same normalization as reactions: right columns, no duplicates, right key
alter table public.event_participants add column if not exists event_id   text;
alter table public.event_participants add column if not exists user_id    uuid;
alter table public.event_participants add column if not exists username   text;
alter table public.event_participants add column if not exists email      text;
alter table public.event_participants add column if not exists created_at timestamptz;
delete from public.event_participants where event_id is null or user_id is null;
delete from public.event_participants a using public.event_participants b
  where a.event_id = b.event_id and a.user_id = b.user_id and a.ctid < b.ctid;
do $$
begin
  alter table public.event_participants drop constraint if exists event_participants_pkey;
  alter table public.event_participants add primary key (event_id, user_id);
exception when others then null;
end $$;

create table if not exists public.chapter_applications (
  id         uuid primary key default gen_random_uuid(),
  data       jsonb,
  reviewed   boolean not null default false,
  created_at timestamptz not null default now()
);
create table if not exists public.youth_applications (
  id         uuid primary key default gen_random_uuid(),
  data       jsonb,
  reviewed   boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.chapter_applications add column if not exists reviewed boolean not null default false;
alter table public.youth_applications  add column if not exists reviewed boolean not null default false;

create table if not exists public.post_comments (
  id         text primary key,
  post_id    text not null,
  user_id    uuid not null,
  username   text not null,
  avatar     text,
  name_color text,
  body       text not null,
  parent_id  text,
  created_at timestamptz not null default now(),
  edited_at  timestamptz
);
-- the app creates comment ids like 'c_1731...' (text, never uuids).
-- if an earlier run of this script made id/parent_id uuid columns, convert them:
alter table public.post_comments add column if not exists name_color text;
alter table public.post_comments add column if not exists parent_id  text;
alter table public.post_comments add column if not exists edited_at  timestamptz;
do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'post_comments'
               and column_name = 'id' and data_type <> 'text') then
    alter table public.post_comments alter column id type text using id::text;
  end if;
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'post_comments'
               and column_name = 'parent_id' and data_type <> 'text') then
    alter table public.post_comments alter column parent_id type text using parent_id::text;
  end if;
end $$;
create index if not exists post_comments_post on public.post_comments (post_id);
create index if not exists post_comments_user on public.post_comments (user_id);

create table if not exists public.post_reactions (
  target_id  text not null,
  user_id    uuid not null,
  emoji      text,
  created_at timestamptz not null default now(),
  primary key (target_id, user_id)
);
-- the app upserts reactions on (target_id, user_id): make sure older
-- tables have the right columns, no duplicates, and exactly that key
alter table public.post_reactions add column if not exists target_id  text;
alter table public.post_reactions add column if not exists user_id    uuid;
alter table public.post_reactions add column if not exists emoji      text;
alter table public.post_reactions add column if not exists created_at timestamptz;
delete from public.post_reactions where target_id is null or user_id is null;
delete from public.post_reactions a using public.post_reactions b
  where a.target_id = b.target_id and a.user_id = b.user_id and a.ctid < b.ctid;
do $$
begin
  alter table public.post_reactions drop constraint if exists post_reactions_pkey;
  alter table public.post_reactions add primary key (target_id, user_id);
exception when others then null;   -- if a column is missing/nullable the PK can't be forced; the add-column lines above usually fix the next run
end $$;

create table if not exists public.page_views (
  id         bigint generated by default as identity primary key,
  path       text,
  created_at timestamptz not null default now()
);
create index if not exists page_views_created on public.page_views (created_at);

create table if not exists public.lang_views (
  id         bigint generated by default as identity primary key,
  lang       text,
  created_at timestamptz not null default now()
);
create index if not exists lang_views_lang on public.lang_views (lang);

create table if not exists public.translations (
  source_text text,
  translated  text,
  target      text,
  primary key (source_text, target)
);

-- ------------------------------------------------------------
-- 1b) HUB (public chat room) + BLOGS + NAME-COLOR GIFTS  (new in 3.7)
-- ------------------------------------------------------------
-- the public Hub chat: text, one optional attached image, replies.
-- A trigger keeps only the newest 50 messages (storage cap).
create table if not exists public.hub_messages (
  id            text primary key,
  user_id       uuid not null,
  username      text not null,
  name_color    text,
  body          text not null,
  image         text,
  reply_to      text,
  reply_to_name text,
  created_at    timestamptz not null default now()
);
create index if not exists hub_messages_created on public.hub_messages (created_at);
create index if not exists hub_messages_user    on public.hub_messages (user_id);
-- Hub mention metadata and pin state are persisted by the current website.
alter table public.hub_messages add column if not exists mentions jsonb not null default '[]'::jsonb;
alter table public.hub_messages add column if not exists pinned boolean not null default false;
alter table public.hub_messages add column if not exists edited_at timestamptz;
alter table public.hub_messages drop constraint if exists hub_messages_mentions_array_chk;
alter table public.hub_messages add constraint hub_messages_mentions_array_chk
  check (jsonb_typeof(mentions) = 'array');
create index if not exists hub_messages_pinned_created
  on public.hub_messages (created_at desc) where pinned = true;

-- emoji reactions on hub messages (one reaction per user per message)
create table if not exists public.hub_reactions (
  message_id text not null,
  user_id    uuid not null,
  emoji      text,
  created_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

-- hub mutes: moderators+ silence an account until a set time
create table if not exists public.hub_mutes (
  user_id     uuid primary key,
  username    text,
  reason      text,
  muted_until timestamptz not null,
  created_by  uuid,
  created_at  timestamptz not null default now()
);

-- typing indicators: each client upserts its own row; stale rows are ignored by the frontend
create table if not exists public.hub_typing (
  user_id    uuid primary key,
  username   text not null,
  updated_at timestamptz not null default now()
);

-- polls (created by moderators+ in the Hub); votes are one per user per poll
create table if not exists public.hub_polls (
  id         text primary key,
  user_id    uuid not null,
  username   text not null,
  question   text not null,
  options    jsonb not null default '[]',   -- ["Option A","Option B",...]
  created_at timestamptz not null default now()
);
create table if not exists public.hub_poll_votes (
  poll_id    text not null,
  user_id    uuid not null,
  choice     int  not null,
  created_at timestamptz not null default now(),
  primary key (poll_id, user_id)
);

-- 4.0: in-site notifications for @mentions, moderation notices, and warnings.
create table if not exists public.notifications (
  id         text primary key,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  from_id    uuid references public.profiles(id) on delete set null,
  from_name  text not null,
  from_color text,
  kind       text not null,
  context    text,
  target_id  text,
  body       text,
  created_at timestamptz not null default now(),
  read_at    timestamptz
);
create index if not exists notifications_user_unread_created
  on public.notifications (user_id, created_at desc) where read_at is null;
create index if not exists notifications_user_created
  on public.notifications (user_id, created_at desc);

-- blogs: anyone signed in can write one; likes reuse post_reactions ('blog:<id>' + emoji '❤️'),
-- comments reuse post_comments (post_id 'blog:<id>'); views are counted with bump_blog_views()
create table if not exists public.blogs (
  id         text primary key,
  user_id    uuid not null,
  username   text not null,
  name_color text,
  title      text not null,
  body       text not null,
  category   text not null default 'environment',
  excerpt    text,
  word_count integer not null default 0,
  read_minutes integer not null default 1,
  image      text,
  views      integer not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists blogs_created on public.blogs (created_at desc);

-- ------------------------------------------------------------
-- 2) PURE HELPERS (no table dependencies)
-- ------------------------------------------------------------
create or replace function public.role_rank(r text) returns int
language sql immutable as
$$ select case r
  when 'member'         then 1
  when 'chapter_leader' then 2
  when 'moderator'      then 3
  when 'admin'          then 4
  when 'owner'          then 5
  when 'developer'      then 6
  else 0 end $$;

-- default (highest) name color per role
create or replace function public.default_color(r text) returns text
language sql immutable as
$$ select case r
  when 'member'         then 'black'
  when 'chapter_leader' then 'blue'
  when 'moderator'      then 'red'
  when 'admin'          then 'purple'
  when 'owner'          then 'green'
  when 'developer'      then 'darkorange'
  else 'black' end $$;

-- which name colors a role may choose (3.7: 40 colors for owners + developers)
create or replace function public.color_allowed(r text, c text) returns boolean
language sql immutable as
$$ select c is not null and c = any (case r
  when 'member'         then array['black']
  when 'chapter_leader' then array['black','blue']
  when 'moderator'      then array['black','blue','red']
  when 'admin'          then array['black','blue','red','darkred','purple','turquoise']
  when 'owner'          then array['black','blue','red','purple','turquoise','darkred','green','darkorange',
                               'pink','magenta','rose','orange','gold','lime','cyan','skyblue','navy','indigo','brown','gray',
                               'seafoam','crimson','coral','amber','yellow','olive','forest','mint','emerald','jade',
                               'teal','steelblue','cornflower','royalblue','slateblue','violet','lavender','hotpink','maroon','chocolate']
  when 'developer'      then array['black','blue','red','purple','turquoise','darkred','green','darkorange',
                               'pink','magenta','rose','orange','gold','lime','cyan','skyblue','navy','indigo','brown','gray',
                               'seafoam','crimson','coral','amber','yellow','olive','forest','mint','emerald','jade',
                               'teal','steelblue','cornflower','royalblue','slateblue','violet','lavender','hotpink','maroon','chocolate']
  else array['black'] end) $$;

-- ------------------------------------------------------------
-- 3) ROLE HELPERS (need public.profiles, created above)
-- ------------------------------------------------------------
-- effective role: 'developer' wins over the stored base role
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as
$$ select case
  when coalesce((select banned from public.profiles where id = auth.uid()), false) then 'banned'   -- banned accounts lose every rank (and every gated permission with it)
  when coalesce((select is_developer from public.profiles where id = auth.uid()), false) then 'developer'
  else coalesce((select role from public.profiles where id = auth.uid()), 'member')
end $$;

-- is the signed-in account banned? (used by the report + comment policies)
create or replace function public.is_banned() returns boolean
language sql stable security definer set search_path = public as
$$ select coalesce((select banned from public.profiles where id = auth.uid()), false) $$;

create or replace function public.my_rank() returns int
language sql stable security definer set search_path = public as
$$ select public.role_rank(public.my_role()) $$;

create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as
$$ select public.my_rank() >= 5 $$;

-- leaders = moderator and up (used by the Leader chat)
create or replace function public.is_leader() returns boolean
language sql stable security definer set search_path = public as
$$ select public.my_rank() >= 3 $$;

-- ------------------------------------------------------------
-- 4) PROFILE TRIGGERS
-- ------------------------------------------------------------
-- auto-create a profile whenever someone signs up
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare base text; nm text; i int := 0;
begin
  nm := coalesce(new.raw_user_meta_data->>'username', split_part(new.email, '@', 1));
  nm := regexp_replace(nm, '[^A-Za-z0-9_]', '', 'g');
  if nm = '' or nm is null then nm := 'member'; end if;
  base := left(nm, 15);   -- usernames can be up to 15 letters now
  while exists (select 1 from public.profiles where lower(username) = lower(base)) loop
    i := i + 1;
    base := left(base, 12) || i::text;   -- keeps the name + suffix within 15
    exit when i > 50;
  end loop;
  insert into public.profiles (id, username, email, role, name_color, last_seen)
  values (new.id, base, new.email, 'member', 'black', now())
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- protect role / developer flag / username / name color on every update
create or replace function public.guard_profile_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare changer_rank int; changer_is_dev boolean;
begin
  -- runs from the SQL editor / service role: allow
  if auth.uid() is null then return new; end if;

  -- PERMANENT OWNER PROTECTION (added during recovery): the account named below can
  -- only ever be changed by itself. No other account -- not another owner, not a
  -- developer -- can demote, ban, rename, un-badge or recolor it. This is what stops
  -- a repeat of the takeover. (The SQL editor can still fix it: see the null-check above.)
  if old.username = 'Soliphilia' and auth.uid() <> old.id then
    if new.role        is distinct from old.role
       or new.is_developer is distinct from old.is_developer
       or new.banned       is distinct from old.banned
       or new.username     is distinct from old.username
       or new.badges       is distinct from old.badges
       or new.name_color   is distinct from old.name_color then
      raise exception 'This account is protected and can only be changed by its owner';
    end if;
  end if;

  select coalesce(is_developer, false),
         public.role_rank(case when is_developer then 'developer' else role end)
    into changer_is_dev, changer_rank
    from public.profiles where id = auth.uid();
  if changer_rank is null then raise exception 'No profile for this account'; end if;

  -- Badges are assigned only by owner/developer accounts; never trust UI checks.
  if new.badges is distinct from old.badges and changer_rank < 5 then
    raise exception 'Only the owner or a developer can manage badges';
  end if;

  -- usernames never change (only owner/developer level can fix one)
  if new.username is distinct from old.username and changer_rank < 5 then
    raise exception 'Usernames can''t be changed';
  end if;
  -- email lives in auth.users; keep the copy as-is here
  new.email := old.email;

  -- only DEVELOPERS may change their own role; anyone else's role
  -- is changed by the owner or a developer
  if new.role is distinct from old.role then
    if new.id = auth.uid() and not changer_is_dev then
      raise exception 'You can''t change your own role';
    end if;
    if new.id <> auth.uid() and changer_rank < 5 then
      raise exception 'Only the owner or a developer can change roles';
    end if;
  end if;

  -- only developers appoint or remove developers (never on themselves)
  if new.is_developer is distinct from old.is_developer then
    if new.id = auth.uid() then
      raise exception 'You can''t change your own developer flag';
    end if;
    if not changer_is_dev then
      raise exception 'Only developers can appoint developers';
    end if;
  end if;

  -- 2.8.1: only the owner or a developer may ban or unban (never themselves, never the main developer)
  if new.banned is distinct from old.banned then
    if new.id = auth.uid() then
      raise exception 'You can''t ban yourself';
    end if;
    if changer_rank < 5 then
      raise exception 'Only the owner or a developer can ban accounts';
    end if;
    if new.banned and new.username = 'Soliphilia' then
      raise exception 'The main developer can''t be banned';
    end if;
  end if;

  -- name color must be one the (new) role is allowed to wear — or one that was gifted to them (3.7)
  if new.role is distinct from old.role
     or new.is_developer is distinct from old.is_developer
     or new.name_color is distinct from old.name_color then
    if not public.color_allowed(
         case when new.is_developer then 'developer' else new.role end,
         new.name_color)
       and new.name_color is not null
       and not (new.name_color = any (coalesce(new.gifted_colors, '{}'))) then
      new.name_color := public.default_color(
        case when new.is_developer then 'developer' else new.role end);
    end if;
  end if;

  return new;
end $$;
drop trigger if exists profiles_guard on public.profiles;
create trigger profiles_guard
  before update on public.profiles
  for each row execute function public.guard_profile_update();

-- when someone changes their name color, repaint ALL their old
-- comments and leader-chat messages, not just the new ones
create or replace function public.sync_name_colors() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.name_color is distinct from old.name_color then
    update public.post_comments  set name_color = new.name_color where user_id = new.id;
    update public.leader_messages set name_color = new.name_color where user_id = new.id;
    update public.hub_messages    set name_color = new.name_color where user_id = new.id;   -- 3.7: the Hub repaints too
  end if;
  return null;
end $$;
drop trigger if exists sync_name_colors on public.profiles;
create trigger sync_name_colors
  after update on public.profiles
  for each row execute function public.sync_name_colors();

-- leader chat: keep only the newest 30 messages
create or replace function public.cap_leader_chat() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.leader_messages
  where id in (select id from public.leader_messages
               order by created_at desc, id desc offset 30);
  return null;
end $$;
drop trigger if exists cap_leader on public.leader_messages;
create trigger cap_leader
  after insert on public.leader_messages
  for each statement execute function public.cap_leader_chat();

-- 3.7: hub chat — keep only the newest 50 messages
create or replace function public.cap_hub_chat() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.hub_messages
  where id in (select id from public.hub_messages
               order by created_at desc, id desc offset 50);
  return null;
end $$;
drop trigger if exists cap_hub on public.hub_messages;
create trigger cap_hub
  after insert on public.hub_messages
  for each statement execute function public.cap_hub_chat();

-- Owners may edit their own Hub messages; moderators+ may pin other users'
-- messages, but cannot silently rewrite their content.
create or replace function public.guard_hub_message_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if new.pinned is distinct from old.pinned and public.my_rank() < 3 then
    raise exception 'Only moderators and up can pin Hub messages';
  end if;
  if old.user_id <> auth.uid() then
    if public.my_rank() < 3 then
      raise exception 'You can only edit your own Hub messages';
    end if;
    if new.user_id is distinct from old.user_id
       or new.username is distinct from old.username
       or new.name_color is distinct from old.name_color
       or new.body is distinct from old.body
       or new.image is distinct from old.image
       or new.reply_to is distinct from old.reply_to
       or new.reply_to_name is distinct from old.reply_to_name
       or new.mentions is distinct from old.mentions
       or new.edited_at is distinct from old.edited_at
       or new.created_at is distinct from old.created_at then
      raise exception 'Moderators may only pin or unpin another member''s message';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists hub_message_update_guard on public.hub_messages;
create trigger hub_message_update_guard
  before update on public.hub_messages
  for each row execute function public.guard_hub_message_update();

-- 2.8: only the main developer (@Soliphilia) can REMOVE developer powers
create or replace function public.guard_dev_powers() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.is_developer and not coalesce(new.is_developer, false)
     and coalesce((select p.username from public.profiles p where p.id = auth.uid()), '') <> 'Soliphilia' then
    raise exception 'Only @Soliphilia, the main developer, can remove developer powers';
  end if;
  return new;
end $$;
drop trigger if exists guard_dev_powers on public.profiles;
create trigger guard_dev_powers
  before update on public.profiles
  for each row when (old.is_developer is distinct from new.is_developer)
  execute function public.guard_dev_powers();

-- ------------------------------------------------------------
-- 5) ROW LEVEL SECURITY
-- ------------------------------------------------------------
alter table public.profiles enable row level security;
drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles
  for select using (true);
drop policy if exists "profiles update" on public.profiles;
create policy "profiles update" on public.profiles
  for update using ((id = auth.uid() and not coalesce(banned, false)) or public.my_rank() >= 5)
  with check ((id = auth.uid() and not coalesce(banned, false)) or public.my_rank() >= 5);   -- banned users can't edit (or unban) themselves
-- insert happens through the handle_new_user trigger; delete through close_account()

alter table public.leader_messages enable row level security;
drop policy if exists "leaders read chat" on public.leader_messages;
create policy "leaders read chat" on public.leader_messages
  for select using (public.is_leader());
drop policy if exists "leaders write chat" on public.leader_messages;
create policy "leaders write chat" on public.leader_messages
  for insert with check (public.is_leader() and user_id = auth.uid());
-- 2.8: leaders can delete their OWN messages; developers can delete any
drop policy if exists "leaders delete own chat" on public.leader_messages;
create policy "leaders delete own chat" on public.leader_messages
  for delete using (user_id = auth.uid() or public.my_rank() >= 6);
-- 2.8: allow editing your own chat messages (e.g. fixing a typo)
drop policy if exists "leaders update own chat" on public.leader_messages;
create policy "leaders update own chat" on public.leader_messages
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

alter table public.leader_msg_reactions enable row level security;
drop policy if exists "leaders read reactions" on public.leader_msg_reactions;
create policy "leaders read reactions" on public.leader_msg_reactions
  for select using (public.is_leader());
drop policy if exists "leaders write reactions" on public.leader_msg_reactions;
create policy "leaders write reactions" on public.leader_msg_reactions
  for insert with check (public.is_leader() and user_id = auth.uid());
drop policy if exists "leaders delete own reactions" on public.leader_msg_reactions;
create policy "leaders delete own reactions" on public.leader_msg_reactions
  for delete using (user_id = auth.uid());
drop policy if exists "leaders update own reactions" on public.leader_msg_reactions;
create policy "leaders update own reactions" on public.leader_msg_reactions
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 2.8.1: bug reports — anyone (even signed-out visitors) can file one; owner/developer read + delete;
-- the SENDER can also read their own reports so they can see the status (New / Looking into it / Fixed)
alter table public.bug_reports enable row level security;
drop policy if exists "reports insert" on public.bug_reports;
create policy "reports insert" on public.bug_reports
  for insert with check (not public.is_banned() and (user_id is null or user_id = auth.uid()));
drop policy if exists "reports read" on public.bug_reports;
create policy "reports read" on public.bug_reports
  for select using (public.my_rank() >= 5 or user_id = auth.uid());
drop policy if exists "reports update" on public.bug_reports;
create policy "reports update" on public.bug_reports
  for update using (public.my_rank() >= 5) with check (public.my_rank() >= 5);
drop policy if exists "reports delete" on public.bug_reports;
create policy "reports delete" on public.bug_reports
  for delete using (public.my_rank() >= 5);

alter table public.site_announcements enable row level security;
drop policy if exists "ann read" on public.site_announcements;
create policy "ann read" on public.site_announcements
  for select using (true);
drop policy if exists "ann insert" on public.site_announcements;
create policy "ann insert" on public.site_announcements
  for insert with check (public.my_rank() >= 5);
drop policy if exists "ann update" on public.site_announcements;
create policy "ann update" on public.site_announcements
  for update using (public.my_rank() >= 5) with check (public.my_rank() >= 5);

alter table public.site_content enable row level security;
drop policy if exists "content read" on public.site_content;
create policy "content read" on public.site_content
  for select using (true);
drop policy if exists "content insert" on public.site_content;
create policy "content insert" on public.site_content
  for insert with check (public.my_rank() >= 4);
drop policy if exists "content update" on public.site_content;
create policy "content update" on public.site_content
  for update using (public.my_rank() >= 4) with check (public.my_rank() >= 4);

alter table public.chapters enable row level security;
drop policy if exists "chapters read" on public.chapters;
create policy "chapters read" on public.chapters
  for select using (true);
drop policy if exists "chapters insert" on public.chapters;
create policy "chapters insert" on public.chapters
  for insert with check (auth.uid() is not null);
drop policy if exists "chapters update" on public.chapters;
create policy "chapters update" on public.chapters
  for update using (leader_id = auth.uid() or public.my_rank() >= 5)
  with check (leader_id = auth.uid() or public.my_rank() >= 5);
drop policy if exists "chapters delete" on public.chapters;
create policy "chapters delete" on public.chapters
  for delete using (public.my_rank() >= 5);

alter table public.chapter_events enable row level security;
drop policy if exists "events read" on public.chapter_events;
create policy "events read" on public.chapter_events
  for select using (true);
drop policy if exists "events insert" on public.chapter_events;
create policy "events insert" on public.chapter_events
  for insert with check (
    exists (select 1 from public.chapters c where c.id = chapter_id and c.leader_id = auth.uid())
    or public.my_rank() >= 5);
drop policy if exists "events update" on public.chapter_events;
create policy "events update" on public.chapter_events
  for update using (
    exists (select 1 from public.chapters c where c.id = chapter_id and c.leader_id = auth.uid())
    or public.my_rank() >= 5)
  with check (
    exists (select 1 from public.chapters c where c.id = chapter_id and c.leader_id = auth.uid())
    or public.my_rank() >= 5);
drop policy if exists "events delete" on public.chapter_events;
create policy "events delete" on public.chapter_events
  for delete using (
    exists (select 1 from public.chapters c where c.id = chapter_id and c.leader_id = auth.uid())
    or public.my_rank() >= 5);

alter table public.event_participants enable row level security;
drop policy if exists "participants read" on public.event_participants;
create policy "participants read" on public.event_participants
  for select to authenticated using (true);
drop policy if exists "participants join" on public.event_participants;
create policy "participants join" on public.event_participants
  for insert with check (user_id = auth.uid());
drop policy if exists "participants leave" on public.event_participants;
create policy "participants leave" on public.event_participants
  for delete using (user_id = auth.uid() or public.my_rank() >= 5);

alter table public.chapter_applications enable row level security;
alter table public.youth_applications enable row level security;
drop policy if exists "chapps insert" on public.chapter_applications;
create policy "chapps insert" on public.chapter_applications
  for insert with check (true);
drop policy if exists "chapps read" on public.chapter_applications;
create policy "chapps read" on public.chapter_applications
  for select using (public.my_rank() >= 5);
drop policy if exists "chapps update" on public.chapter_applications;
create policy "chapps update" on public.chapter_applications
  for update using (public.my_rank() >= 5) with check (public.my_rank() >= 5);
drop policy if exists "chapps delete" on public.chapter_applications;
create policy "chapps delete" on public.chapter_applications
  for delete using (public.my_rank() >= 5);
drop policy if exists "ylapps insert" on public.youth_applications;
create policy "ylapps insert" on public.youth_applications
  for insert with check (true);
drop policy if exists "ylapps read" on public.youth_applications;
create policy "ylapps read" on public.youth_applications
  for select using (public.my_rank() >= 5);
drop policy if exists "ylapps update" on public.youth_applications;
create policy "ylapps update" on public.youth_applications
  for update using (public.my_rank() >= 5) with check (public.my_rank() >= 5);
drop policy if exists "ylapps delete" on public.youth_applications;
create policy "ylapps delete" on public.youth_applications
  for delete using (public.my_rank() >= 5);

alter table public.post_comments enable row level security;
drop policy if exists "comments read" on public.post_comments;
create policy "comments read" on public.post_comments
  for select using (true);
drop policy if exists "comments insert" on public.post_comments;
create policy "comments insert" on public.post_comments
  for insert to authenticated with check (user_id = auth.uid() and not public.is_banned());   -- banned accounts can't comment
drop policy if exists "comments update" on public.post_comments;
create policy "comments update" on public.post_comments
  for update using (user_id = auth.uid() or public.my_rank() >= 3)
  with check (user_id = auth.uid() or public.my_rank() >= 3);
drop policy if exists "comments delete" on public.post_comments;
create policy "comments delete" on public.post_comments
  for delete using (user_id = auth.uid() or public.my_rank() >= 3);

alter table public.post_reactions enable row level security;
drop policy if exists "reactions read" on public.post_reactions;
create policy "reactions read" on public.post_reactions
  for select using (true);
drop policy if exists "reactions write" on public.post_reactions;
create policy "reactions write" on public.post_reactions
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "reactions update" on public.post_reactions;
create policy "reactions update" on public.post_reactions
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "reactions delete" on public.post_reactions;
create policy "reactions delete" on public.post_reactions
  for delete to authenticated using (user_id = auth.uid());

alter table public.page_views enable row level security;
drop policy if exists "page views insert" on public.page_views;
create policy "page views insert" on public.page_views
  for insert with check (true);

alter table public.lang_views enable row level security;
drop policy if exists "lang views insert" on public.lang_views;
create policy "lang views insert" on public.lang_views
  for insert with check (true);

alter table public.translations enable row level security;
drop policy if exists "translations read" on public.translations;
create policy "translations read" on public.translations
  for select using (true);
drop policy if exists "translations write" on public.translations;
create policy "translations write" on public.translations
  for insert to authenticated with check (public.my_rank() >= 5);
drop policy if exists "translations update" on public.translations;
create policy "translations update" on public.translations
  for update to authenticated using (public.my_rank() >= 5) with check (public.my_rank() >= 5);

-- ---- 3.7: THE HUB — everyone reads; signed-in members post; mods+ moderate ----
alter table public.hub_messages enable row level security;
drop policy if exists "hub read" on public.hub_messages;
create policy "hub read" on public.hub_messages
  for select using (true);
drop policy if exists "hub insert" on public.hub_messages;
create policy "hub insert" on public.hub_messages
  for insert to authenticated with check (
    user_id = auth.uid() and not public.is_banned()
    and not exists (select 1 from public.hub_mutes m
                    where m.user_id = auth.uid() and m.muted_until > now()));
drop policy if exists "hub update" on public.hub_messages;
create policy "hub update" on public.hub_messages
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "hub delete" on public.hub_messages;
create policy "hub delete" on public.hub_messages
  for delete to authenticated using (user_id = auth.uid() or public.my_rank() >= 3);   -- mods+ can moderate

alter table public.hub_reactions enable row level security;
drop policy if exists "hub rx read" on public.hub_reactions;
create policy "hub rx read" on public.hub_reactions
  for select using (true);
drop policy if exists "hub rx write" on public.hub_reactions;
create policy "hub rx write" on public.hub_reactions
  for insert to authenticated with check (user_id = auth.uid() and not public.is_banned());
drop policy if exists "hub rx delete" on public.hub_reactions;
create policy "hub rx delete" on public.hub_reactions
  for delete to authenticated using (user_id = auth.uid());
-- changing your emoji is an UPSERT, which becomes an UPDATE when you already
-- reacted on that message — without this policy that update failed with a
-- random RLS error after your first reaction
drop policy if exists "hub rx update" on public.hub_reactions;
create policy "hub rx update" on public.hub_reactions
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

alter table public.hub_mutes enable row level security;
drop policy if exists "hub mutes read" on public.hub_mutes;
create policy "hub mutes read" on public.hub_mutes
  for select using (true);                                   -- everyone can see who's muted (the input says why)
drop policy if exists "hub mutes insert" on public.hub_mutes;
create policy "hub mutes insert" on public.hub_mutes
  for insert to authenticated with check (public.my_rank() >= 3 and user_id <> auth.uid());   -- mods+, never themselves
drop policy if exists "hub mutes delete" on public.hub_mutes;
create policy "hub mutes delete" on public.hub_mutes
  for delete to authenticated using (public.my_rank() >= 3);

alter table public.hub_typing enable row level security;
drop policy if exists "hub typing read" on public.hub_typing;
create policy "hub typing read" on public.hub_typing
  for select using (true);
drop policy if exists "hub typing write" on public.hub_typing;
create policy "hub typing write" on public.hub_typing
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "hub typing update" on public.hub_typing;
create policy "hub typing update" on public.hub_typing
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "hub typing delete" on public.hub_typing;
create policy "hub typing delete" on public.hub_typing
  for delete to authenticated using (user_id = auth.uid());

alter table public.hub_polls enable row level security;
drop policy if exists "hub polls read" on public.hub_polls;
create policy "hub polls read" on public.hub_polls
  for select using (true);
drop policy if exists "hub polls insert" on public.hub_polls;
create policy "hub polls insert" on public.hub_polls
  for insert to authenticated with check (user_id = auth.uid() and public.my_rank() >= 3 and not public.is_banned());
drop policy if exists "hub polls delete" on public.hub_polls;
create policy "hub polls delete" on public.hub_polls
  for delete to authenticated using (user_id = auth.uid() or public.my_rank() >= 3);

-- 3.9: deleting a poll takes its votes with it (votes carry no foreign key, so a trigger cleans up)
create or replace function public.hub_poll_cleanup() returns trigger
  language plpgsql security definer set search_path = public as $$
begin
  delete from public.hub_poll_votes where poll_id = old.id;
  return old;
end $$;
drop trigger if exists hub_poll_cleanup on public.hub_polls;
create trigger hub_poll_cleanup before delete on public.hub_polls
  for each row execute function public.hub_poll_cleanup();

alter table public.hub_poll_votes enable row level security;
drop policy if exists "hub votes read" on public.hub_poll_votes;
create policy "hub votes read" on public.hub_poll_votes
  for select using (true);
drop policy if exists "hub votes write" on public.hub_poll_votes;
create policy "hub votes write" on public.hub_poll_votes
  for insert to authenticated with check (user_id = auth.uid() and not public.is_banned());
drop policy if exists "hub votes update" on public.hub_poll_votes;
create policy "hub votes update" on public.hub_poll_votes
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "hub votes delete" on public.hub_poll_votes;
create policy "hub votes delete" on public.hub_poll_votes
  for delete to authenticated using (user_id = auth.uid());

-- ---- BLOGS: everyone reads; any signed-in member writes; Admin+ (rank 4) deletes ----
-- Notifications: senders create notices as themselves; recipients read/acknowledge their own.
alter table public.notifications enable row level security;
drop policy if exists "notifications recipient read" on public.notifications;
create policy "notifications recipient read" on public.notifications
  for select to authenticated using (user_id = auth.uid());
drop policy if exists "notifications sender insert" on public.notifications;
create policy "notifications sender insert" on public.notifications
  for insert to authenticated with check (
    from_id = auth.uid()
    and user_id <> auth.uid()
    and not public.is_banned()
    and length(coalesce(body, '')) <= 2000
  );
drop policy if exists "notifications recipient update" on public.notifications;
create policy "notifications recipient update" on public.notifications
  for update to authenticated using (user_id = auth.uid())
  with check (user_id = auth.uid());

alter table public.blogs enable row level security;
-- 3.8: the full-page blog editor adds a pre-title ("kicker") + an info line ("subtitle"),
-- and posts can now be EDITED by their author (or Admin+): same id, so likes,
-- views and comments are all kept.
alter table public.blogs add column if not exists kicker   text;
alter table public.blogs add column if not exists subtitle text;
alter table public.blogs add column if not exists credits jsonb not null default '[]'::jsonb;
alter table public.blogs drop constraint if exists blogs_credits_array_chk;
alter table public.blogs add constraint blogs_credits_array_chk
  check (jsonb_typeof(credits) = 'array');
-- 3.9: pinning, reader downloads, and drafts
alter table public.blogs add column if not exists pinned          boolean not null default false;
alter table public.blogs add column if not exists allow_download  boolean not null default false;
alter table public.blogs add column if not exists published       boolean not null default true;
alter table public.blogs add column if not exists category        text not null default 'environment';
alter table public.blogs add column if not exists excerpt          text;
alter table public.blogs add column if not exists word_count       integer not null default 0;
alter table public.blogs add column if not exists read_minutes     integer not null default 1;
-- Backfill lightweight list metadata for older posts without changing their article body.
update public.blogs
   set excerpt = left(trim(regexp_replace(regexp_replace(coalesce(body,''), '<[^>]*>', ' ', 'g'), '\s+', ' ', 'g')), 180)
 where excerpt is null;
update public.blogs
   set word_count = case
     when btrim(regexp_replace(regexp_replace(coalesce(body,''), '<[^>]*>', ' ', 'g'), '\s+', ' ', 'g')) = '' then 0
     else array_length(regexp_split_to_array(btrim(regexp_replace(regexp_replace(coalesce(body,''), '<[^>]*>', ' ', 'g'), '\s+', ' ', 'g')), '\s+'), 1)
   end
 where word_count = 0;
update public.blogs set read_minutes = greatest(1, ceil(word_count / 200.0)::integer);
alter table public.blogs drop constraint if exists blogs_category_chk;
alter table public.blogs add constraint blogs_category_chk check (category in ('environment','about-us','do','observe','community','events','education','other'));
create index if not exists blogs_category_created on public.blogs (category, created_at desc);
create index if not exists blogs_pinned on public.blogs (pinned desc, created_at desc);
drop policy if exists "blogs read" on public.blogs;
create policy "blogs read" on public.blogs
  for select using (published or user_id = auth.uid() or public.my_rank() >= 4);   -- drafts stay private to their author (Admin+ can review)
drop policy if exists "blogs insert" on public.blogs;
create policy "blogs insert" on public.blogs
  for insert to authenticated with check (user_id = auth.uid() and not public.is_banned());
drop policy if exists "blogs update" on public.blogs;
create policy "blogs update" on public.blogs
  for update to authenticated
  using (user_id = auth.uid() or public.my_rank() >= 4)
  with check (user_id = auth.uid() or public.my_rank() >= 4);   -- authors edit their own; Admin+ can fix any
drop policy if exists "blogs delete" on public.blogs;
create policy "blogs delete" on public.blogs
  for delete to authenticated using (user_id = auth.uid() or public.my_rank() >= 4);   -- authors can remove their own; Admin+ can remove any

-- ------------------------------------------------------------
-- 6) SIGN-UP CHECKS, PRESENCE, PROFILES, ACCOUNT CLOSURE
-- ------------------------------------------------------------
create or replace function public.email_taken(p_email text) returns boolean
language sql stable security definer set search_path = public, auth as
$$ select exists (select 1 from auth.users where lower(email) = lower(p_email)) $$;

create or replace function public.username_available(name text) returns boolean
language sql stable security definer set search_path = public as
$$ select not exists (select 1 from public.profiles where lower(username) = lower(name)) $$;

create or replace function public.touch_profile() returns void
language sql security definer set search_path = public as
$$ update public.profiles set last_seen = now() where id = auth.uid() $$;

create or replace function public.get_member_profile(p_uid uuid) returns json
language sql stable security definer set search_path = public as $$
  select coalesce((
    select json_build_object(
      'username',     p.username,
      'role',         p.role,
      'is_developer', p.is_developer,
      'name_color',   coalesce(p.name_color,
                       public.default_color(case when p.is_developer then 'developer' else p.role end)),
      'country',      p.country,
      'avatar',       p.avatar,
      'chapter',      p.chapter,
      'joined',       p.created_at,
      'online',       (p.last_seen is not null and p.last_seen > now() - interval '2 minutes'),
      'comments',     (select count(*) from public.post_comments c where c.user_id = p.id)
    ) from public.profiles p where p.id = p_uid), '{}'::json)
$$;

create or replace function public.close_account() returns void
language plpgsql security definer set search_path = public, auth as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Not signed in'; end if;
  delete from public.post_reactions      where user_id = uid;
  delete from public.post_comments      where user_id = uid;
  delete from public.event_participants where user_id = uid;
  delete from public.leader_messages    where user_id = uid;
  delete from public.hub_messages       where user_id = uid;   -- 3.7
  delete from public.hub_reactions      where user_id = uid;   -- 3.7
  delete from public.hub_typing         where user_id = uid;   -- 3.7
  delete from public.hub_polls          where user_id = uid;   -- 3.7
  delete from public.hub_poll_votes     where user_id = uid;   -- 3.7
  delete from public.hub_mutes          where user_id = uid;   -- 3.7
  delete from public.blogs              where user_id = uid;   -- 3.7
  delete from public.profiles           where id      = uid;
  delete from auth.users                where id      = uid;
end $$;

-- ------------------------------------------------------------
-- 7) ANALYTICS RPCs (shapes match the frontend exactly)
-- ------------------------------------------------------------
create or replace function public.ese_stats() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'people',    (select count(*) from public.profiles),
    'countries', (select count(*) from (
      select distinct country from public.profiles
      where country is not null and btrim(country) <> '') c))
$$;

-- text[] of country names (frontend sorts them itself)
create or replace function public.ese_country_list() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array(
    select distinct c from (
      select country as c from public.profiles
        where country is not null and btrim(country) <> ''
      union
      select country as c from public.chapters
        where country is not null and btrim(country) <> ''
    ) s order by c), '{}'::text[])
$$;

-- { total, week, last5: [{ d: 'Nov 12', n: count }] }  (last7 kept as the same data for older frontends)
create or replace function public.ese_traffic() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'total', (select count(*) from public.page_views),
    'week',  (select count(*) from public.page_views
               where created_at > now() - interval '7 days'),
    'last5', coalesce((select json_agg(x) from (
      select to_char(day, 'Mon DD') as d, n from
        (select date_trunc('day', created_at) as day, count(*) as n
         from public.page_views
         where created_at > now() - interval '5 days'
         group by 1) t
      order by day asc) x), '[]'::json),
    'last7', coalesce((select json_agg(x) from (
      select to_char(day, 'Mon DD') as d, n from
        (select date_trunc('day', created_at) as day, count(*) as n
         from public.page_views
         where created_at > now() - interval '7 days'
         group by 1) t
      order by day asc) x), '[]'::json))
$$;

-- { lang: { all_time, week } }
create or replace function public.ese_lang_stats() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(lang,
    json_build_object('all_time', all_time, 'week', week)), '{}'::jsonb)::json
  from (select lang, count(*) as all_time,
        count(*) filter (where created_at > now() - interval '7 days') as week
        from public.lang_views group by lang) t
$$;

-- { event_id: participant_count }
create or replace function public.ese_event_counts() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(event_id, cnt), '{}'::jsonb)::json
  from (select event_id, count(*) as cnt
        from public.event_participants group by event_id) t
$$;

create or replace function public.ese_clear_lang_views() returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.my_rank() < 5 then raise exception 'Owner or developer only'; end if;
  delete from public.lang_views;
end $$;

create or replace function public.ese_clear_lang_view(p_lang text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.my_rank() < 5 then raise exception 'Owner or developer only'; end if;
  delete from public.lang_views where lang = p_lang;
end $$;

-- ------------------------------------------------------------
-- 7b) HUB + BLOGS + NAME-COLOR GIFTING RPCs (new in 3.7)
-- ------------------------------------------------------------
-- Moderators and up gift a name color to any member. The recipient can then
-- wear it from their Settings (the guard trigger accepts gifted colors).
create or replace function public.gift_name_color(p_username text, p_color text)
returns void
language plpgsql security definer set search_path = public as $$
declare target public.profiles; changer int;
begin
  changer := public.my_rank();
  if changer < 3 then raise exception 'Only moderators and up can gift name colors'; end if;
  if p_color is null then raise exception 'Pick a color to gift'; end if;
  select * into target from public.profiles where lower(username) = lower(btrim(p_username));
  if target.id is null then raise exception 'No member named "%"', p_username; end if;
  -- every rank must pick one of the 40 known colors (previously owners + developers skipped this check)
  if not (
       p_color = any (array['black','blue','red','purple','turquoise','darkred','green','darkorange',
                            'pink','magenta','rose','orange','gold','lime','cyan','skyblue','navy','indigo','brown','gray',
                            'seafoam','crimson','coral','amber','yellow','olive','forest','mint','emerald','jade',
                            'teal','steelblue','cornflower','royalblue','slateblue','violet','lavender','hotpink','maroon','chocolate']) ) then
    raise exception 'Unknown color';
  end if;
  update public.profiles
    set gifted_colors = (
      select coalesce(array_agg(distinct c), '{}'::text[])
      from unnest(target.gifted_colors || array[p_color]) as c)
    where id = target.id;
end $$;

-- the colors gifted to the signed-in account (so Settings can show them)
create or replace function public.my_color_gifts() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce((select gifted_colors from public.profiles where id = auth.uid()), '{}'::text[])
$$;

-- count a blog view (called once when a post is opened)
create or replace function public.bump_blog_views(p_id text) returns void
language sql security definer set search_path = public as
$$ update public.blogs set views = views + 1 where id = p_id
   and (published or user_id = auth.uid() or public.my_rank() >= 4) $$;

-- Increment the public mention counter for Hub mention recipients.
create or replace function public.bump_mentions(p_uids uuid[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_uids is null or cardinality(p_uids) = 0 then
    return;
  end if;
  if cardinality(p_uids) > 300 then
    raise exception 'Too many mention recipients';
  end if;
  update public.profiles p
     set mention_count = p.mention_count + 1
   where p.id in (
     select distinct recipient_id
       from unnest(p_uids) as u(recipient_id)
      where recipient_id is not null
   );
end $$;

-- the signed-in account's active hub mute (so the input can say "you're muted for X more minutes")
create or replace function public.hub_mute_until() returns timestamptz
language sql stable security definer set search_path = public as $$
  select max(muted_until) from public.hub_mutes
   where user_id = auth.uid() and muted_until > now()
$$;

-- ------------------------------------------------------------
-- 8) DEVELOPER DASHBOARD
-- ------------------------------------------------------------
create or replace function public.dev_dashboard() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if public.my_rank() < 6 then raise exception 'Developers only'; end if;
  return json_build_object(
    'today',   (select count(*) from public.page_views
                where created_at >= date_trunc('day', now())),
    'week',    (select count(*) from public.page_views
                where created_at > now() - interval '7 days'),
    'total',   (select count(*) from public.page_views),
    'traffic', coalesce((select json_agg(x) from (
      select to_char(day, 'Mon DD') as day, n from
        (select date_trunc('day', created_at) as day, count(*) as n
         from public.page_views
         where created_at > now() - interval '5 days'
         group by 1) t
      order by day asc) x), '[]'::json),
    'people',     (select count(*) from public.profiles),
    'online',     (select count(*) from public.profiles
                   where last_seen > now() - interval '2 minutes'),
    'comments',   (select count(*) from public.post_comments),
    'leaderMsgs', (select count(*) from public.leader_messages),
    'anns',       (select count(*) from public.site_announcements where active),
    'apps',       (select (select count(*) from public.chapter_applications)
                        + (select count(*) from public.youth_applications)),
    'recent',     coalesce((select json_agg(x) from (
      select username, role, to_char(created_at, 'Mon YYYY') as joined
      from public.profiles order by created_at desc limit 5) x), '[]'::json)
  );
end $$;

-- ------------------------------------------------------------
-- 9) GRANTS
-- ------------------------------------------------------------
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on
  public.profiles, public.leader_messages, public.leader_msg_reactions,
  public.bug_reports,
  public.site_announcements, public.site_content, public.chapters, public.chapter_events,
  public.event_participants, public.chapter_applications,
  public.youth_applications, public.post_comments, public.post_reactions,
  public.page_views, public.lang_views, public.translations,
  public.hub_messages, public.hub_reactions, public.hub_mutes, public.hub_typing,
  public.hub_polls, public.hub_poll_votes, public.blogs
to anon, authenticated;

-- Notifications are private and authenticated-only.
revoke all on public.notifications from public, anon, authenticated;
grant select, insert on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;

revoke execute on function public.dev_dashboard() from public, anon;
revoke execute on function public.close_account() from public, anon;
grant execute on function public.dev_dashboard() to authenticated;
grant execute on function public.close_account() to authenticated;

grant execute on function
  public.email_taken(text), public.username_available(text),
  public.touch_profile(), public.get_member_profile(uuid), public.ese_stats(),
  public.ese_country_list(), public.ese_traffic(), public.ese_lang_stats(),
  public.ese_event_counts(), public.ese_clear_lang_views(),
  public.ese_clear_lang_view(text), public.my_role(), public.my_rank(),
  public.is_owner(), public.is_leader(), public.is_banned(), public.role_rank(text),
  public.default_color(text), public.color_allowed(text, text),
  public.gift_name_color(text, text), public.my_color_gifts(),
  public.bump_blog_views(text), public.hub_mute_until()
to anon, authenticated;

-- Mention counters are callable only by signed-in users.
revoke all on function public.bump_mentions(uuid[]) from public, anon;
grant execute on function public.bump_mentions(uuid[]) to authenticated;

-- ------------------------------------------------------------
-- 9b) MEDIA STORAGE (4.0): move image bytes out of JSONB/table rows.
-- The bucket is public-read for website images; writes/deletes are limited
-- to a signed-in user's own UUID-prefixed folder. Frontend paths:
-- <auth.uid()>/site-content, blog-covers, blog-inline, avatars, hub.
-- One-year cache headers are set by the frontend for immutable unique names.
-- ------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ese-media', 'ese-media', true, 8388608, array['image/jpeg','image/png','image/webp','image/gif'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "ese media public read" on storage.objects;
create policy "ese media public read" on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'ese-media');

drop policy if exists "ese media owner upload" on storage.objects;
create policy "ese media owner upload" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'ese-media'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "ese media owner update" on storage.objects;
create policy "ese media owner update" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'ese-media'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'ese-media'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "ese media owner delete" on storage.objects;
create policy "ese media owner delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'ese-media'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- ------------------------------------------------------------
-- 10) ONE-TIME SETUP
-- After @Soliphilia signs up, run this line to make him a Developer:
--   update public.profiles set is_developer = true where username = 'Soliphilia';
-- (Run it from the SQL Editor; the guard trigger blocks API self-changes.)

-- ===== Earth Sweet Earth follow-up hardening patch (UI fixes + privacy) =====
-- Run this after the main v3.7 setup. It is additive/idempotent and does not delete user data.

-- Profiles are public for display, but profile.email must never be exposed to every site visitor.
-- Preserve the public profile fields used by the frontend while making email admin-RPC-only.
revoke select on public.profiles from public, anon, authenticated;
grant select (
  id, username, role, is_developer, name_color, country, chapter, avatar,
  discord_username, last_seen, created_at
) on public.profiles to anon, authenticated;
grant select (banned) on public.profiles to authenticated;
grant select (badges, mention_count) on public.profiles to anon, authenticated;

-- Keep the mention counter server-managed. These are the profile-edit columns
-- used by the website; protected fields remain guarded by triggers/RLS.
revoke update on public.profiles from public, anon, authenticated;
grant update (username, role, is_developer, name_color, country, chapter, avatar,
              discord_username, last_seen, banned, badges)
  on public.profiles to authenticated;

create or replace function public.admin_search_profiles(p_query text)
returns table (
  id uuid, username text, email text, role text,
  is_developer boolean, country text, banned boolean
)
language plpgsql stable security definer set search_path = public as $$
declare q text;
begin
  if auth.uid() is null or public.my_rank() < 5 then
    raise exception 'Owner or developer access required';
  end if;
  q := left(btrim(coalesce(p_query, '')), 100);
  if q = '' then return; end if;
  return query
    select p.id, p.username, p.email, p.role, p.is_developer, p.country, p.banned
    from public.profiles p
    where strpos(lower(coalesce(p.username, '')), lower(q)) > 0
       or strpos(lower(coalesce(p.email, '')), lower(q)) > 0
    order by p.created_at desc
    limit 30;
end $$;
revoke execute on function public.admin_search_profiles(text) from public, anon;
grant execute on function public.admin_search_profiles(text) to authenticated;

-- Participant rows contain contact email. Members may read their own row; owner/developer
-- analytics can still read all event participants.
drop policy if exists "participants read" on public.event_participants;
create policy "participants read" on public.event_participants
  for select to authenticated using (user_id = auth.uid() or public.my_rank() >= 5);

-- Hub mute rows are not public profile data. A member can see their own mute; moderators+ can
-- inspect the moderation list. Moderators may only mute a lower-ranked account.
drop policy if exists "hub mutes read" on public.hub_mutes;
create policy "hub mutes read" on public.hub_mutes
  for select to authenticated using (user_id = auth.uid() or public.my_rank() >= 3);

drop policy if exists "hub mutes insert" on public.hub_mutes;
create policy "hub mutes insert" on public.hub_mutes
  for insert to authenticated with check (
    public.my_rank() >= 3
    and user_id <> auth.uid()
    and created_by = auth.uid()
    and muted_until > now()
    and muted_until <= now() + interval '30 days'
    and exists (
      select 1 from public.profiles p
      where p.id = hub_mutes.user_id
        and public.role_rank(case when p.is_developer then 'developer' else p.role end) < public.my_rank()
    )
  );

drop policy if exists "hub mutes update" on public.hub_mutes;
create policy "hub mutes update" on public.hub_mutes
  for update to authenticated
  using (
    public.my_rank() >= 3 and user_id <> auth.uid()
    and exists (
      select 1 from public.profiles p
      where p.id = hub_mutes.user_id
        and public.role_rank(case when p.is_developer then 'developer' else p.role end) < public.my_rank()
    )
  )
  with check (
    public.my_rank() >= 3 and user_id <> auth.uid()
    and created_by = auth.uid()
    and muted_until > now()
    and muted_until <= now() + interval '30 days'
    and exists (
      select 1 from public.profiles p
      where p.id = hub_mutes.user_id
        and public.role_rank(case when p.is_developer then 'developer' else p.role end) < public.my_rank()
    )
  );

-- Poll votes must reference an option that actually exists. This prevents negative or out-of-range
-- choice values from being written directly through the API.
drop policy if exists "hub votes write" on public.hub_poll_votes;
create policy "hub votes write" on public.hub_poll_votes
  for insert to authenticated with check (
    user_id = auth.uid() and not public.is_banned()
    and choice >= 0
    and exists (
      select 1 from public.hub_polls p
      where p.id = hub_poll_votes.poll_id
        and jsonb_typeof(p.options) = 'array'
        and choice < jsonb_array_length(p.options)
    )
  );

drop policy if exists "hub votes update" on public.hub_poll_votes;
create policy "hub votes update" on public.hub_poll_votes
  for update to authenticated
  using (user_id = auth.uid())
  with check (
    user_id = auth.uid() and not public.is_banned()
    and choice >= 0
    and exists (
      select 1 from public.hub_polls p
      where p.id = hub_poll_votes.poll_id
        and jsonb_typeof(p.options) = 'array'
        and choice < jsonb_array_length(p.options)
    )
  );

-- Gifted colors are only granted by moderators and up (the gift_name_color RPC already
-- enforces this; this trigger also prevents direct table updates from bypassing the RPC).
create or replace function public.guard_gifted_colors() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null
     and new.gifted_colors is distinct from old.gifted_colors
     and public.my_rank() < 3 then
    raise exception 'Only moderators and up can grant name colors';
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard_gifted_colors on public.profiles;
create trigger profiles_guard_gifted_colors
  before update of gifted_colors on public.profiles
  for each row execute function public.guard_gifted_colors();

-- A muted moderator cannot bypass the mute by posting a poll, and polls are bounded
-- to a sensible question length and 2–4 options even when sent outside the UI.
drop policy if exists "hub polls insert" on public.hub_polls;
create policy "hub polls insert" on public.hub_polls
  for insert to authenticated with check (
    user_id = auth.uid() and public.my_rank() >= 3 and not public.is_banned()
    and length(btrim(question)) between 1 and 140
    and jsonb_typeof(options) = 'array'
    and jsonb_array_length(options) between 2 and 4
    and not exists (
      select 1 from public.hub_mutes m
      where m.user_id = auth.uid() and m.muted_until > now()
    )
  );

-- Keep the 300-word Hub limit on the server too, so direct API calls cannot bypass the UI.
drop policy if exists "hub insert" on public.hub_messages;
create policy "hub insert" on public.hub_messages
  for insert to authenticated with check (
    user_id = auth.uid() and not public.is_banned()
    and (length(btrim(body)) > 0 or image is not null)
    and length(body) <= 12000
    and cardinality(regexp_split_to_array(btrim(body), E'\s+')) <= 300
    and (image is null or length(image) <= 9000000)
    and not exists (
      select 1 from public.hub_mutes m
      where m.user_id = auth.uid() and m.muted_until > now()
    )
  );

-- Apply the same word/image-size rules to message edits. Even though editing is not exposed in
-- the current Hub UI, direct API updates should not provide a way around message constraints.
drop policy if exists "hub update" on public.hub_messages;
create policy "hub update" on public.hub_messages
  for update to authenticated
  using (user_id = auth.uid() or public.my_rank() >= 3)
  with check (
    (user_id = auth.uid() or public.my_rank() >= 3)
    and not public.is_banned()
    and (length(btrim(body)) > 0 or image is not null)
    and length(body) <= 12000
    and cardinality(regexp_split_to_array(btrim(body), E'\s+')) <= 300
    and (image is null or length(image) <= 9000000)
    and not exists (
      select 1 from public.hub_mutes m
      where m.user_id = auth.uid() and m.muted_until > now()
    )
  );



-- =====================================================================
-- Earth Sweet Earth 3.8 — Hub online sidebar and presence query
-- Appended to the complete v3.7 schema + follow-up hardening patch above.
-- Safe to re-run. No existing messages, profiles, or user data are deleted.
--
-- The Hub uses public.hub_messages for chat, and public.profiles for
-- avatars + last_seen presence. There is deliberately NO avatar column on
-- hub_messages: the browser joins profile avatars by user_id.
-- =====================================================================

-- A compact partial index supports the two-minute presence window without
-- scanning every historic profile heartbeat.
create index if not exists profiles_online_last_seen_idx
  on public.profiles (last_seen desc)
  where last_seen is not null;

-- Keep the online typing indicator query quick as the room gets busier.
create index if not exists hub_typing_updated_at_idx
  on public.hub_typing (updated_at desc);

-- Return up to 50 member profiles for the Hub's "Who's around" list.
-- IMPORTANT: include every profile, even older accounts whose last_seen is NULL.
-- Current online members (last_seen within two minutes) sort first; then sort by
-- last_seen, falling back to created_at for profiles without a recorded heartbeat.
-- SECURITY INVOKER respects the narrow column grants on public.profiles.
create or replace function public.hub_online_members(p_limit integer default 50)
returns table (
  id uuid,
  username text,
  role text,
  name_color text,
  avatar text,
  last_seen timestamptz
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    p.id,
    p.username,
    case when coalesce(p.is_developer, false) then 'developer' else p.role end as role,
    p.name_color,
    p.avatar,
    p.last_seen
  from public.profiles p
  order by
    case when p.last_seen > now() - interval '2 minutes' then 0 else 1 end asc,
    coalesce(p.last_seen, p.created_at) desc nulls last,
    lower(p.username) asc
  limit least(greatest(coalesce(p_limit, 50), 1), 50);
$$;

-- The Hub is a public community surface, so anonymous visitors may view the
-- online count/list; the RPC does not expose email, auth metadata, or secrets.
revoke all on function public.hub_online_members(integer) from public;
grant execute on function public.hub_online_members(integer) to anon, authenticated;

comment on function public.hub_online_members(integer) is
  'Returns up to 50 public profile display records, including profiles with NULL last_seen; currently online members sort first, followed by most recently active or newest accounts.';

-- Explicitly retain the expected grants for the two Hub read paths.
-- RLS policies already defined above continue to control writes/moderation.
grant select on public.hub_messages, public.hub_reactions, public.hub_polls,
  public.hub_poll_votes, public.hub_typing to anon, authenticated;
grant insert, update, delete on public.hub_messages, public.hub_reactions,
  public.hub_polls, public.hub_poll_votes, public.hub_typing to authenticated;


-- ============================================================================
-- STANDING FIX (added during recovery): live sync. Add the tables that open
-- browser tabs listen to, to the realtime publication. Idempotent + safe.
-- ============================================================================
do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['site_content','site_announcements','hub_messages','hub_reactions',
                             'hub_polls','hub_poll_votes','notifications','post_comments',
                             'post_reactions','leader_messages'] loop
      if to_regclass('public.'||t) is not null
         and not exists (select 1 from pg_publication_tables
                          where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

-- End of rebuild. Next: run make-owner.sql to give the Soliphilia account owner rights.
