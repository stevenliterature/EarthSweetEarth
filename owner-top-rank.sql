-- ############################################################################
-- #  MAKE OWNER THE SINGLE HIGHEST ROLE (Developer drops just below it)
-- #  Run in Supabase -> SQL Editor -> Run. Safe to re-run.
-- #
-- #  Your friend's schema secretly ranked Developer (6) ABOVE Owner (5).
-- #  This flips it: Owner = 6 (the top), Developer = 5 (below the owner).
-- #  Combined with the owner-protection rule already in place, no role can
-- #  sit above or override the owner anymore.
-- ############################################################################

create or replace function public.role_rank(r text) returns int
language sql immutable as
$$ select case r
  when 'member'         then 1
  when 'chapter_leader' then 2
  when 'moderator'      then 3
  when 'admin'          then 4
  when 'developer'      then 5
  when 'owner'          then 6
  else 0 end $$;

-- "is_owner()" now means the OWNER only (a developer is no longer counted as owner-level).
create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as
$$ select public.my_rank() >= 6 $$;

-- show the new order (owner should be 6, at the bottom of this list)
select r as role, public.role_rank(r) as rank
  from unnest(array['member','chapter_leader','moderator','admin','developer','owner']) r
 order by public.role_rank(r);
