-- RPC to fetch all expenses and participants belonging to a group (including
-- direct group_id IS NULL expenses shared between 2+ members of the group),
-- even when the calling group member is not a participant in that expense.
--
-- Verifies that auth.uid() is a member of p_group_id before returning rows.

CREATE OR REPLACE FUNCTION public.get_group_expenses_for_member(p_group_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_is_member boolean;
  v_member_ids uuid[];
  v_expenses jsonb;
  v_participants jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.group_members gm
    WHERE gm.group_id = p_group_id
      AND gm.user_id = v_uid
  ) INTO v_is_member;

  IF NOT v_is_member THEN
    RAISE EXCEPTION 'Access denied: not a member of group %', p_group_id;
  END IF;

  SELECT COALESCE(array_agg(gm.user_id), ARRAY[]::uuid[])
  INTO v_member_ids
  FROM public.group_members gm
  WHERE gm.group_id = p_group_id
    AND gm.user_id IS NOT NULL;

  WITH group_exps AS (
    -- 1) Expenses explicitly tagged with this group_id
    SELECT e.*
    FROM public.expenses e
    WHERE e.group_id = p_group_id

    UNION

    -- 2) Direct (group_id IS NULL) expenses shared between 2+ members of this group
    SELECT e.*
    FROM public.expenses e
    WHERE e.group_id IS NULL
      AND (
        SELECT COUNT(DISTINCT ep.user_id)
        FROM public.expense_participants ep
        WHERE ep.expense_id = e.id
          AND ep.user_id = ANY(v_member_ids)
      ) >= 2
  ),
  ordered_exps AS (
    SELECT
      ge.*,
      jsonb_build_object(
        'username', p.username,
        'full_name', p.full_name
      ) AS creator
    FROM group_exps ge
    LEFT JOIN public.profiles p ON p.id = ge.created_by
    ORDER BY COALESCE(ge.date, ge.created_at) DESC
    LIMIT 150
  )
  SELECT COALESCE(jsonb_agg(to_jsonb(oe)), '[]'::jsonb)
  INTO v_expenses
  FROM ordered_exps oe;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'expense_id', ep.expense_id,
        'user_id', ep.user_id,
        'custom_friend_id', ep.custom_friend_id,
        'share_amount', ep.share_amount,
        'paid_amount', ep.paid_amount,
        'settled', ep.settled
      )
    ),
    '[]'::jsonb
  )
  INTO v_participants
  FROM public.expense_participants ep
  WHERE ep.expense_id IN (
    SELECT (elem->>'id')::bigint
    FROM jsonb_array_elements(v_expenses) elem
  );

  RETURN jsonb_build_object(
    'expenses', v_expenses,
    'participants', v_participants
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_group_expenses_for_member(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_group_expenses_for_member(bigint) TO authenticated;
