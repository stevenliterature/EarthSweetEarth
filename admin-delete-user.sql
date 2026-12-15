-- ############################################################################
-- #  OWNER "DELETE ACCOUNT" THAT WORKS WITHOUT THE EDGE FUNCTION
-- #  Run in Supabase -> SQL Editor -> Run.
-- #
-- #  Deleting an account normally goes through the "delete-user" Edge Function
-- #  (it also emails the person). If that function is misbehaving after the
-- #  wipe, this gives the site a direct, reliable way to delete an account from
-- #  Owner Settings. It runs with elevated rights, checks the caller is an
-- #  owner/admin, protects your account, and removes the person's data + login.
-- #  (It does NOT send the goodbye email — that's the only thing it skips.)
-- ############################################################################

create or replace function public.admin_close_account(p_uid uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
declare
  me uuid := auth.uid();
  my_r int;
  target_role text;
  target_name text;
begin
  if me is null then raise exception 'Not signed in'; end if;

  my_r := coalesce(public.my_rank(), 0);
  if my_r < 4 then
    raise exception 'Only the owner or an admin can delete accounts';
  end if;

  if p_uid = me then
    raise exception 'Use "Close account" to delete your own account';
  end if;

  select case when is_developer then 'developer' else role end, username
    into target_role, target_name
    from public.profiles where id = p_uid;

  -- protect the permanent owner
  if target_name = 'Soliphilia' then
    raise exception 'That account is protected and can''t be deleted';
  end if;

  -- can't delete someone at or above your own rank
  if public.role_rank(coalesce(target_role, 'member')) >= my_r then
    raise exception 'You can only delete accounts below your own rank';
  end if;

  -- remove the person's data, profile, and login (matches close_account)
  delete from public.post_reactions      where user_id = p_uid;
  delete from public.post_comments       where user_id = p_uid;
  delete from public.event_participants  where user_id = p_uid;
  delete from public.leader_messages     where user_id = p_uid;
  delete from public.hub_messages        where user_id = p_uid;
  delete from public.hub_reactions       where user_id = p_uid;
  delete from public.hub_typing          where user_id = p_uid;
  delete from public.hub_polls           where user_id = p_uid;
  delete from public.hub_poll_votes      where user_id = p_uid;
  delete from public.hub_mutes           where user_id = p_uid;
  delete from public.blogs               where user_id = p_uid;
  delete from public.profiles            where id      = p_uid;
  delete from auth.users                 where id      = p_uid;
end $$;

revoke execute on function public.admin_close_account(uuid) from public, anon;
grant  execute on function public.admin_close_account(uuid) to authenticated;
