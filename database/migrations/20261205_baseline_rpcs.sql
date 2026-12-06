-- Baseline for the RPCs the app calls that were created by hand in the
-- Supabase dashboard and never saved in this repo:
--
--   get_shared_expenses, delete_expenses_for_user,
--   find_user_by_username_or_email, join_group_by_invite_code
--
-- These are RECONSTRUCTED from how the app calls them (parameter names,
-- result columns), not copied from production. Each one is created only if
-- it does not already exist, so running this on the live database changes
-- nothing; on a fresh database it gives the app working versions.
--
-- Before relying on it, diff against the live definitions:
--   supabase db dump --schema public | grep -A40 'FUNCTION public.get_shared_expenses'
-- and replace the bodies below with the real ones if they differ.
--
-- This runs before the other migrations on purpose: 20261208 checks how
-- delete_expenses_for_user is defined.
--
-- NOT covered: the base tables (profiles, friendships, groups, group_members,
-- expenses, expense_participants, payments, custom_friends, notifications).
-- Their CREATE TABLE statements and RLS policies are still only in the live
-- database; `supabase db dump --schema public` into a first migration would
-- close that gap.

DO $baseline$
BEGIN

  -- get_shared_expenses ---------------------------------------------------
  -- Expenses where both the caller and the friend take part (excluding
  -- expenses the friend is not in), with each side's share and payment.
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'get_shared_expenses') THEN
    EXECUTE $fn$
      CREATE FUNCTION public.get_shared_expenses(
        p_current_user_id uuid,
        p_friend_id uuid
      )
      RETURNS TABLE (
        id bigint,
        description text,
        total_amount numeric,
        currency text,
        date timestamptz,
        creator_name text,
        group_id bigint,
        group_name text,
        your_share numeric,
        friend_share numeric,
        you_paid numeric,
        friend_paid numeric
      )
      LANGUAGE sql
      STABLE
      SECURITY DEFINER
      SET search_path = public
      AS $body$
        SELECT e.id,
               e.description,
               e.total_amount,
               e.currency,
               e.date,
               coalesce(nullif(cp.full_name, ''), cp.username) AS creator_name,
               e.group_id,
               g.name AS group_name,
               coalesce(me.share_amount, 0),
               coalesce(fr.share_amount, 0),
               coalesce(me.paid_amount, 0),
               coalesce(fr.paid_amount, 0)
          FROM public.expenses e
          JOIN public.expense_participants me
            ON me.expense_id = e.id AND me.user_id = p_current_user_id
          JOIN public.expense_participants fr
            ON fr.expense_id = e.id AND fr.user_id = p_friend_id
          LEFT JOIN public.profiles cp ON cp.id = e.created_by
          LEFT JOIN public.groups g ON g.id = e.group_id
         -- Callers can only ask about themselves.
         WHERE p_current_user_id = auth.uid()
         ORDER BY e.date DESC NULLS LAST, e.id DESC
      $body$
    $fn$;
    EXECUTE 'REVOKE ALL ON FUNCTION public.get_shared_expenses(uuid, uuid) FROM PUBLIC';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_shared_expenses(uuid, uuid) TO authenticated';
  END IF;

  -- delete_expenses_for_user ---------------------------------------------
  -- Deletes the given expenses the caller is allowed to delete (creator, or
  -- a participant) and returns the ids actually deleted. SECURITY DEFINER so
  -- a participant can delete rows RLS would hide; the checks are inside.
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'delete_expenses_for_user') THEN
    EXECUTE $fn$
      CREATE FUNCTION public.delete_expenses_for_user(p_expense_ids bigint[])
      RETURNS TABLE (deleted_id bigint)
      LANGUAGE plpgsql
      SECURITY DEFINER
      SET search_path = public
      AS $body$
      DECLARE
        v_uid uuid := auth.uid();
        v_ids bigint[];
      BEGIN
        IF v_uid IS NULL THEN
          RAISE EXCEPTION 'Not authenticated';
        END IF;

        SELECT coalesce(array_agg(e.id), ARRAY[]::bigint[]) INTO v_ids
          FROM public.expenses e
         WHERE e.id = ANY(p_expense_ids)
           AND (e.created_by = v_uid
                OR EXISTS (SELECT 1 FROM public.expense_participants ep
                            WHERE ep.expense_id = e.id AND ep.user_id = v_uid));

        DELETE FROM public.expense_participants ep WHERE ep.expense_id = ANY(v_ids);

        RETURN QUERY
          DELETE FROM public.expenses e
           WHERE e.id = ANY(v_ids)
          RETURNING e.id;
      END
      $body$
    $fn$;
    EXECUTE 'REVOKE ALL ON FUNCTION public.delete_expenses_for_user(bigint[]) FROM PUBLIC';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.delete_expenses_for_user(bigint[]) TO authenticated';
  END IF;

  -- find_user_by_username_or_email ---------------------------------------
  -- Exact (case-insensitive) match only, so it can't be used to list users.
  -- Email is matched against auth.users, which the client can't read.
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'find_user_by_username_or_email') THEN
    EXECUTE $fn$
      CREATE FUNCTION public.find_user_by_username_or_email(p_query text)
      RETURNS TABLE (id uuid, username text, full_name text)
      LANGUAGE sql
      STABLE
      SECURITY DEFINER
      SET search_path = public
      AS $body$
        SELECT p.id, p.username, p.full_name
          FROM public.profiles p
          LEFT JOIN auth.users u ON u.id = p.id
         WHERE auth.uid() IS NOT NULL
           AND btrim(p_query) <> ''
           AND (lower(p.username) = lower(btrim(p_query))
                OR lower(u.email) = lower(btrim(p_query)))
         LIMIT 1
      $body$
    $fn$;
    EXECUTE 'REVOKE ALL ON FUNCTION public.find_user_by_username_or_email(text) FROM PUBLIC';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.find_user_by_username_or_email(text) TO authenticated';
  END IF;

  -- join_group_by_invite_code --------------------------------------------
  -- Adds the caller to the group with that invite code. SECURITY DEFINER
  -- because non-members can't read the groups table. Returns the group id.
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'join_group_by_invite_code') THEN
    EXECUTE $fn$
      CREATE FUNCTION public.join_group_by_invite_code(p_invite_code text)
      RETURNS bigint
      LANGUAGE plpgsql
      SECURITY DEFINER
      SET search_path = public
      AS $body$
      DECLARE
        v_uid uuid := auth.uid();
        v_group_id bigint;
      BEGIN
        IF v_uid IS NULL THEN
          RAISE EXCEPTION 'Not authenticated';
        END IF;

        SELECT g.id INTO v_group_id
          FROM public.groups g
         WHERE lower(g.invite_code) = lower(btrim(p_invite_code))
         LIMIT 1;

        IF v_group_id IS NULL THEN
          RAISE EXCEPTION 'Invalid invite code. Please check and try again.';
        END IF;

        IF EXISTS (SELECT 1 FROM public.group_members gm
                    WHERE gm.group_id = v_group_id AND gm.user_id = v_uid) THEN
          RAISE EXCEPTION 'You are already a member of this group.';
        END IF;

        INSERT INTO public.group_members (group_id, user_id, role)
        VALUES (v_group_id, v_uid, 'member');

        RETURN v_group_id;
      END
      $body$
    $fn$;
    EXECUTE 'REVOKE ALL ON FUNCTION public.join_group_by_invite_code(text) FROM PUBLIC';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.join_group_by_invite_code(text) TO authenticated';
  END IF;

END
$baseline$;
