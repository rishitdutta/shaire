-- Fix group leaving / deleting / member removal failing with SQLSTATE 55000
-- ("cannot delete from table \"group_event_members\" because it does not have
-- a replica identity and publishes deletes"), and allow group admins/creators
-- to remove other members from group_members.
--
-- Safe to run more than once.

-- 1. group_event_members has no PRIMARY KEY (only nullable unique constraints)
--    and is published to supabase_realtime, so any DELETE on it (including from
--    guard_group_member_removal_events() on BEFORE DELETE OF group_members)
--    fails unless a replica identity is configured.
ALTER TABLE public.group_event_members REPLICA IDENTITY FULL;

-- 2. Recursion-safe admin check + DELETE RLS policy on group_members so group
--    admins/creators can remove other members (and clear group_members during
--    group deletion) in addition to members deleting their own rows.
CREATE OR REPLACE FUNCTION public.is_group_admin(
  p_group_id bigint,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.groups g
     WHERE g.id = p_group_id
       AND g.created_by = p_user_id
  )
  OR EXISTS (
    SELECT 1
      FROM public.group_members gm
     WHERE gm.group_id = p_group_id
       AND gm.user_id = p_user_id
       AND gm.role = 'admin'
  );
$$;

REVOKE ALL ON FUNCTION public.is_group_admin(bigint, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_group_admin(bigint, uuid) TO authenticated;

DROP POLICY IF EXISTS "group_members_delete_admin" ON public.group_members;
CREATE POLICY "group_members_delete_admin"
  ON public.group_members
  FOR DELETE
  TO authenticated
  USING (public.is_group_admin(group_members.group_id, auth.uid()));

NOTIFY pgrst, 'reload schema';
