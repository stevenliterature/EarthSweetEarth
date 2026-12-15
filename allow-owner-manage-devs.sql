-- ############################################################################
-- #  LET THE OWNER MANAGE THE DEVELOPER FLAG
-- #  Run in Supabase -> SQL Editor -> Run.
-- #
-- #  Your friend's original rule only let an EXISTING developer appoint/remove
-- #  developers. Since you're the owner (not a developer), the dashboard button
-- #  was refused. This replaces that one rule so the OWNER can do it too.
-- #  Everything else (including the rule that protects YOUR account) is unchanged.
-- ############################################################################

create or replace function public.guard_profile_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare changer_rank int; changer_is_dev boolean;
begin
  -- runs from the SQL editor / service role: allow
  if auth.uid() is null then return new; end if;

  -- PERMANENT OWNER PROTECTION: the account below can only be changed by itself.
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

  -- Badges: owner/developer only.
  if new.badges is distinct from old.badges and changer_rank < 5 then
    raise exception 'Only the owner or a developer can manage badges';
  end if;

  -- Usernames: owner/developer level only.
  if new.username is distinct from old.username and changer_rank < 5 then
    raise exception 'Usernames can''t be changed';
  end if;
  new.email := old.email;   -- email lives in auth.users

  -- Role changes.
  if new.role is distinct from old.role then
    if new.id = auth.uid() and not changer_is_dev then
      raise exception 'You can''t change your own role';
    end if;
    if new.id <> auth.uid() and changer_rank < 5 then
      raise exception 'Only the owner or a developer can change roles';
    end if;
  end if;

  -- Developer flag: now the OWNER (rank 5) OR a developer may change it (never on themselves).
  if new.is_developer is distinct from old.is_developer then
    if new.id = auth.uid() then
      raise exception 'You can''t change your own developer flag';
    end if;
    if not changer_is_dev and changer_rank < 5 then
      raise exception 'Only the owner or a developer can change the developer flag';
    end if;
  end if;

  -- Ban / unban: owner or developer; never yourself, never the protected account.
  if new.banned is distinct from old.banned then
    if new.id = auth.uid() then
      raise exception 'You can''t ban yourself';
    end if;
    if changer_rank < 5 then
      raise exception 'Only the owner or a developer can ban accounts';
    end if;
    if new.banned and new.username = 'Soliphilia' then
      raise exception 'This account can''t be banned';
    end if;
  end if;

  -- Name color must match the (new) role, or be a gifted color.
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

-- The trigger already points at this function, so nothing else is needed.
-- (Optional) To make/remove a developer right now without the UI, you can instead run:
--   update public.profiles set is_developer = true  where username = 'THEIR_USERNAME';
--   update public.profiles set is_developer = false where username = 'THEIR_USERNAME';
