-- ############################################################################
-- #  MAKE Soliphilia THE OWNER  --  run this SECOND (after rebuild-schema.sql)
-- #  in Supabase -> SQL Editor -> Run.
-- #
-- #  Your Soliphilia account signed up BEFORE the tables existed, so it has no
-- #  profile row yet. Step 1 creates it and makes it the owner. If step 1 finds
-- #  nothing, fill in your login email on the marked line and run it again.
-- ############################################################################

-- ---------------------------------------------------------------------------
-- STEP 1 — create YOUR profile as owner (matched by the username you signed up
--          with; the email line is a backup in case the username didn't stick).
-- ---------------------------------------------------------------------------
insert into public.profiles (id, username, email, role, name_color, last_seen)
select u.id, 'Soliphilia', u.email, 'owner', 'green', now()
  from auth.users u
 where lower(coalesce(u.raw_user_meta_data->>'username','')) = lower('Soliphilia')
    -- OR: uncomment the next line and put YOUR login email between the quotes:
    -- or lower(u.email) = lower('you@example.com')
 order by u.created_at desc
 limit 1
on conflict (id) do update
   set username = 'Soliphilia', role = 'owner', is_developer = false, name_color = 'green';

-- ---------------------------------------------------------------------------
-- STEP 2 (OPTIONAL) — only if accounts that were NOT deleted are now "broken"
--   (they log in but the site errors). This gives every remaining auth account
--   a basic member profile so the site works for them. Deleted users just
--   sign up again and get a clean profile automatically. Usernames here are
--   temporary placeholders you can rename later from Owner Settings.
-- ---------------------------------------------------------------------------
-- insert into public.profiles (id, username, email, role, name_color, last_seen)
-- select u.id, 'u' || substr(replace(u.id::text,'-',''),1,12), u.email, 'member', 'black', now()
--   from auth.users u
--   left join public.profiles p on p.id = u.id
--  where p.id is null
-- on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- STEP 3 — confirm it worked (read these two results).
-- ---------------------------------------------------------------------------
select username, role, is_developer, email
  from public.profiles where lower(username) = lower('Soliphilia');
select count(*) as total_profiles from public.profiles;
