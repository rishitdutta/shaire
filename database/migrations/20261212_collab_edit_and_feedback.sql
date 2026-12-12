-- 20261212: Collaborative expense edits, cross-member name visibility,
-- shared name-only friend adoption, SECURITY DEFINER counterparty balances,
-- and in-app feedback with optional diagnostics logs.
--
-- Run after 20261211_group_events.sql. Safe to run more than once.

-- ---------------------------------------------------------------------------
-- 1. Collaborative edit tracking on expenses + involvement check
-- ---------------------------------------------------------------------------

ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.custom_friends
  ADD COLUMN IF NOT EXISTS shared_source_id uuid;

CREATE INDEX IF NOT EXISTS custom_friends_shared_source_idx
  ON public.custom_friends (shared_source_id)
  WHERE shared_source_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.can_user_edit_expense(
  p_expense_id bigint,
  p_uid uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p_uid IS NOT NULL AND EXISTS (
    SELECT 1
      FROM public.expenses e
     WHERE e.id = p_expense_id
       AND (
         e.created_by = p_uid
         OR EXISTS (
           SELECT 1
             FROM public.expense_participants ep
            WHERE ep.expense_id = e.id
              AND ep.user_id = p_uid
         )
         OR (
           e.group_id IS NOT NULL
           AND EXISTS (
             SELECT 1
               FROM public.group_members gm
              WHERE gm.group_id = e.group_id
                AND gm.user_id = p_uid
           )
         )
       )
  );
$$;

REVOKE ALL ON FUNCTION public.can_user_edit_expense(bigint, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_user_edit_expense(bigint, uuid) TO authenticated;

-- Allow any involved user (creator, participant, or group member) to update
-- the expense record when RLS allows permissive combination.
DROP POLICY IF EXISTS expenses_update_involved ON public.expenses;
CREATE POLICY expenses_update_involved
  ON public.expenses
  FOR UPDATE
  TO authenticated
  USING (public.can_user_edit_expense(id, auth.uid()))
  WITH CHECK (public.can_user_edit_expense(id, auth.uid()));

-- Extend expense_participants write guard (from 20261208) so collaborative
-- editors also pass the restrictive policy if invoked directly.
DO $$
DECLARE
  v_delete_fn_bypasses_rls boolean;
  v_forced boolean;
  v_rule text :=
    'coalesce(current_setting(''shaire.validated_expense_write'', true), '''') = ''on'''
    || ' OR public.can_user_edit_expense(expense_participants.expense_id, auth.uid())';
BEGIN
  SELECT bool_and(p.prosecdef AND pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
    INTO v_delete_fn_bypasses_rls
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
    CROSS JOIN pg_class c
   WHERE p.proname = 'delete_expenses_for_user'
     AND c.oid = 'public.expense_participants'::regclass;

  SELECT c.relforcerowsecurity INTO v_forced
    FROM pg_class c
   WHERE c.oid = 'public.expense_participants'::regclass;

  IF coalesce(v_delete_fn_bypasses_rls, false) AND NOT coalesce(v_forced, false) THEN
    EXECUTE 'DROP POLICY IF EXISTS participants_insert_validated ON public.expense_participants';
    EXECUTE 'DROP POLICY IF EXISTS participants_update_validated ON public.expense_participants';
    EXECUTE 'DROP POLICY IF EXISTS participants_delete_validated ON public.expense_participants';
    EXECUTE 'CREATE POLICY participants_insert_validated ON public.expense_participants'
         || ' AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (' || v_rule || ')';
    EXECUTE 'CREATE POLICY participants_update_validated ON public.expense_participants'
         || ' AS RESTRICTIVE FOR UPDATE TO authenticated USING (' || v_rule || ')';
    EXECUTE 'CREATE POLICY participants_delete_validated ON public.expense_participants'
         || ' AS RESTRICTIVE FOR DELETE TO authenticated USING (' || v_rule || ')';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. save_expense_with_participants + move_expense_to_event allow
--    collaborative edits by any involved user & record updated_by
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.move_expense_to_event(
  p_expense_id bigint,
  p_event_id bigint DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_expense_group bigint;
  v_event_group bigint;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT e.group_id
    INTO v_expense_group
    FROM public.expenses e
   WHERE e.id = p_expense_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Expense % not found', p_expense_id;
  END IF;

  IF NOT public.can_user_edit_expense(p_expense_id, v_uid) THEN
    RAISE EXCEPTION 'You can''t edit this expense';
  END IF;

  IF p_event_id IS NOT NULL THEN
    SELECT ge.group_id INTO v_event_group
      FROM public.group_events ge
     WHERE ge.id = p_event_id;

    IF v_event_group IS NULL THEN
      RAISE EXCEPTION 'Event % not found', p_event_id;
    END IF;

    IF v_expense_group IS DISTINCT FROM v_event_group THEN
      RAISE EXCEPTION 'The expense and the event are in different groups';
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.expense_participants ep
       WHERE ep.expense_id = p_expense_id
         AND NOT EXISTS (
           SELECT 1
             FROM public.group_event_members gem
            WHERE gem.event_id = p_event_id
              AND (
                (ep.user_id IS NOT NULL AND gem.user_id = ep.user_id)
                OR (ep.custom_friend_id IS NOT NULL
                    AND gem.custom_friend_id::text = ep.custom_friend_id::text)
                OR (ep.user_id IS NOT NULL
                    AND gem.custom_friend_id::text = ep.user_id::text)
              )
         )
    ) THEN
      RAISE EXCEPTION 'Participant is not a member of this event';
    END IF;
  END IF;

  UPDATE public.expenses e
     SET event_id = p_event_id,
         updated_by = v_uid,
         updated_at = now()
   WHERE e.id = p_expense_id;
END;
$$;

REVOKE ALL ON FUNCTION public.move_expense_to_event(bigint, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.move_expense_to_event(bigint, bigint) TO authenticated;

CREATE OR REPLACE FUNCTION public.save_expense_with_participants(
  p_expense jsonb,
  p_participants jsonb,
  p_expense_id bigint DEFAULT NULL,
  p_client_id uuid DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_id bigint;
  v_exp public.expenses;
  v_total_cents bigint;
  v_share_cents bigint;
  v_paid_cents bigint;
  v_count int;
  v_event_group_id bigint;
  v_bad_participant text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  PERFORM set_config('shaire.validated_expense_write', 'on', true);

  IF p_participants IS NULL
     OR jsonb_typeof(p_participants) <> 'array'
     OR jsonb_array_length(p_participants) = 0 THEN
    RAISE EXCEPTION 'An expense needs at least one participant';
  END IF;

  v_exp := jsonb_populate_record(NULL::public.expenses, p_expense);

  IF v_exp.total_amount IS NULL OR v_exp.total_amount <= 0 THEN
    RAISE EXCEPTION 'Expense total must be greater than zero';
  END IF;

  v_total_cents := round(v_exp.total_amount * 100);

  SELECT count(*),
         coalesce(sum(round(coalesce(r.share_amount, 0) * 100)), 0),
         coalesce(sum(round(coalesce(r.paid_amount, 0) * 100)), 0)
    INTO v_count, v_share_cents, v_paid_cents
    FROM jsonb_populate_recordset(NULL::public.expense_participants,
                                  p_participants) r;

  IF v_share_cents <> v_total_cents THEN
    RAISE EXCEPTION 'Shares add up to % but the total is % (in cents)',
      v_share_cents, v_total_cents;
  END IF;

  IF v_paid_cents <> v_total_cents THEN
    RAISE EXCEPTION 'Payments add up to % but the total is % (in cents)',
      v_paid_cents, v_total_cents;
  END IF;

  -- Creating a group expense requires membership in that group.
  IF v_exp.group_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.group_members gm
     WHERE gm.group_id = v_exp.group_id AND gm.user_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Access denied: not a member of group %', v_exp.group_id;
  END IF;

  IF v_exp.event_id IS NOT NULL THEN
    SELECT ge.group_id INTO v_event_group_id
      FROM public.group_events ge
     WHERE ge.id = v_exp.event_id;

    IF v_event_group_id IS NULL THEN
      RAISE EXCEPTION 'Event % not found', v_exp.event_id;
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM public.group_members gm
       WHERE gm.group_id = v_event_group_id AND gm.user_id = v_uid
    ) THEN
      RAISE EXCEPTION 'Access denied: not a member of group %', v_event_group_id;
    END IF;

    v_exp.group_id := v_event_group_id;

    SELECT coalesce(r.user_id::text, r.custom_friend_id::text)
      INTO v_bad_participant
      FROM jsonb_populate_recordset(NULL::public.expense_participants,
                                    p_participants) r
     WHERE NOT EXISTS (
       SELECT 1
         FROM public.group_event_members gem
        WHERE gem.event_id = v_exp.event_id
          AND (
            (r.user_id IS NOT NULL AND gem.user_id = r.user_id)
            OR (r.custom_friend_id IS NOT NULL
                AND gem.custom_friend_id::text = r.custom_friend_id::text)
            OR (r.user_id IS NOT NULL
                AND gem.custom_friend_id::text = r.user_id::text)
          )
     )
     LIMIT 1;

    IF v_bad_participant IS NOT NULL THEN
      RAISE EXCEPTION 'Participant % is not a member of this event', v_bad_participant;
    END IF;
  END IF;

  IF p_expense_id IS NULL THEN
    IF p_client_id IS NOT NULL THEN
      SELECT e.id INTO v_id
        FROM public.expenses e
       WHERE e.client_id = p_client_id;
      IF FOUND THEN
        RETURN v_id;
      END IF;
    END IF;

    INSERT INTO public.expenses (
      description, total_amount, currency, date, created_by, updated_by,
      group_id, event_id, category_id, receipt_image_url, split_type,
      client_id, kind, created_at, updated_at
    ) VALUES (
      v_exp.description, v_exp.total_amount, v_exp.currency,
      coalesce(v_exp.date, now()), v_uid, v_uid,
      v_exp.group_id, v_exp.event_id, v_exp.category_id, v_exp.receipt_image_url,
      coalesce(v_exp.split_type, 'equal'), p_client_id,
      coalesce(v_exp.kind, 'expense'),
      now(), now()
    )
    RETURNING id INTO v_id;
  ELSE
    IF NOT EXISTS (SELECT 1 FROM public.expenses e WHERE e.id = p_expense_id) THEN
      RAISE EXCEPTION 'Expense % not found or not editable', p_expense_id;
    END IF;

    IF NOT public.can_user_edit_expense(p_expense_id, v_uid) THEN
      RAISE EXCEPTION 'Expense % not found or not editable', p_expense_id;
    END IF;

    UPDATE public.expenses e
       SET description = v_exp.description,
           total_amount = v_exp.total_amount,
           currency = v_exp.currency,
           date = coalesce(v_exp.date, e.date),
           group_id = v_exp.group_id,
           event_id = v_exp.event_id,
           category_id = v_exp.category_id,
           receipt_image_url = coalesce(v_exp.receipt_image_url,
                                        e.receipt_image_url),
           split_type = coalesce(v_exp.split_type, e.split_type),
           kind = coalesce(v_exp.kind, e.kind),
           updated_by = v_uid,
           updated_at = now()
     WHERE e.id = p_expense_id
    RETURNING e.id INTO v_id;

    DELETE FROM public.expense_participants ep
     WHERE ep.expense_id = v_id;
  END IF;

  INSERT INTO public.expense_participants (
    expense_id, user_id, custom_friend_id, share_amount, paid_amount, settled
  )
  SELECT v_id, r.user_id, r.custom_friend_id,
         coalesce(r.share_amount, 0), coalesce(r.paid_amount, 0),
         coalesce(r.settled, false)
    FROM jsonb_populate_recordset(NULL::public.expense_participants,
                                  p_participants) r;

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_expense_with_participants(jsonb, jsonb, bigint, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.save_expense_with_participants(jsonb, jsonb, bigint, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. SECURITY DEFINER get_counterparty_balances() so group/event expenses
--    created by others + adopted name-only friends always reflect in balances
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_counterparty_balances()
RETURNS TABLE (counterparty_id text, currency text, net numeric)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH me AS (
    SELECT auth.uid() AS uid,
           coalesce(
             (SELECT nullif(p.currency, '') FROM public.profiles p
               WHERE p.id = auth.uid()),
             'INR') AS home
  ),
  my_adopted_cf AS (
    SELECT cf.id::text AS my_cf_id,
           cf.shared_source_id::text AS source_cf_id
      FROM public.custom_friends cf, me
     WHERE cf.user_id = me.uid
       AND cf.shared_source_id IS NOT NULL
  ),
  mine AS (
    SELECT ep.expense_id,
           coalesce(ep.share_amount, 0) AS share,
           coalesce(ep.paid_amount, 0) AS paid
      FROM public.expense_participants ep, me
     WHERE ep.user_id = me.uid
  ),
  expense_deltas AS (
    SELECT coalesce(mac.my_cf_id, coalesce(o.user_id::text, o.custom_friend_id::text)) AS cp,
           coalesce(nullif(e.currency, ''), me.home) AS cur,
           CASE WHEN mine.paid > 0 AND coalesce(o.share_amount, 0) > 0 THEN
             coalesce(o.share_amount, 0) *
             CASE WHEN e.total_amount > 0
                  THEN least(greatest(mine.paid / e.total_amount, 0), 1)
                  ELSE 1 END
           ELSE 0 END
           -
           CASE WHEN coalesce(o.paid_amount, 0) > 0 AND mine.share > 0 THEN
             mine.share *
             CASE WHEN e.total_amount > 0
                  THEN least(greatest(coalesce(o.paid_amount, 0)
                                      / e.total_amount, 0), 1)
                  ELSE 1 END
           ELSE 0 END AS delta
      FROM mine
      JOIN public.expenses e ON e.id = mine.expense_id
      JOIN public.expense_participants o ON o.expense_id = mine.expense_id
      LEFT JOIN my_adopted_cf mac
        ON mac.source_cf_id = coalesce(o.custom_friend_id::text, o.user_id::text)
      CROSS JOIN me
     WHERE me.uid IS NOT NULL
       AND coalesce(o.user_id::text, o.custom_friend_id::text) IS NOT NULL
       AND coalesce(o.user_id::text, o.custom_friend_id::text) <> me.uid::text
  ),
  payment_deltas AS (
    SELECT coalesce(
             mac.my_cf_id,
             CASE WHEN p.from_user_id = me.uid THEN p.to_user_id::text
                  ELSE p.from_user_id::text END
           ) AS cp,
           coalesce(nullif(p.currency, ''), me.home) AS cur,
           CASE WHEN p.from_user_id = me.uid THEN p.amount
                ELSE -p.amount END AS delta
      FROM public.payments p
      CROSS JOIN me
      LEFT JOIN my_adopted_cf mac
        ON mac.source_cf_id = CASE WHEN p.from_user_id = me.uid THEN p.to_user_id::text
                                   ELSE p.from_user_id::text END
     WHERE me.uid IS NOT NULL
       AND (p.from_user_id = me.uid OR p.to_user_id = me.uid)
       AND p.from_user_id IS DISTINCT FROM p.to_user_id
  )
  SELECT d.cp, d.cur, round(sum(d.delta)::numeric, 4)
    FROM (SELECT * FROM expense_deltas
          UNION ALL
          SELECT * FROM payment_deltas) d
   WHERE d.cp IS NOT NULL
   GROUP BY d.cp, d.cur;
$$;

REVOKE ALL ON FUNCTION public.get_counterparty_balances() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_counterparty_balances() TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. Cross-member name visibility RPCs + adopt name-only friend
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_expense_participants_with_names(
  p_expense_id bigint
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_result jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF NOT public.can_user_edit_expense(p_expense_id, v_uid) THEN
    RAISE EXCEPTION 'Access denied for expense %', p_expense_id;
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', coalesce(ep.user_id::text, ep.custom_friend_id::text),
        'user_id', ep.user_id,
        'custom_friend_id', ep.custom_friend_id,
        'is_custom', (ep.custom_friend_id IS NOT NULL OR p.username LIKE 'custom_%'),
        'is_you', (ep.user_id = v_uid),
        'name', CASE
                  WHEN ep.user_id = v_uid THEN 'You'
                  ELSE coalesce(
                    nullif(p.full_name, ''),
                    nullif(cf.name, ''),
                    nullif(p.username, ''),
                    'Member'
                  )
                END,
        'username', p.username,
        'avatar_url', p.avatar_url,
        'share_amount', ep.share_amount,
        'paid_amount', ep.paid_amount,
        'settled', ep.settled
      )
      ORDER BY (ep.user_id = v_uid) DESC,
               coalesce(nullif(p.full_name, ''), nullif(cf.name, ''), p.username, '')
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.expense_participants ep
  LEFT JOIN public.profiles p ON p.id = ep.user_id
  LEFT JOIN public.custom_friends cf
    ON cf.id::text = coalesce(ep.custom_friend_id::text, ep.user_id::text)
  WHERE ep.expense_id = p_expense_id;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_expense_participants_with_names(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_expense_participants_with_names(bigint) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_group_members_with_names(p_group_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_result jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.group_members gm
     WHERE gm.group_id = p_group_id AND gm.user_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Access denied: not a member of group %', p_group_id;
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'user_id', coalesce(gm.user_id::text, gm.custom_friend_id::text),
        'role', gm.role,
        'joined_at', gm.joined_at,
        'is_custom', (gm.custom_friend_id IS NOT NULL OR p.username LIKE 'custom_%'),
        'username', CASE WHEN gm.custom_friend_id IS NOT NULL THEN 'custom_friend' ELSE p.username END,
        'full_name', coalesce(nullif(p.full_name, ''), nullif(cf.name, ''), p.username, 'Member'),
        'avatar_url', p.avatar_url,
        'linked_user_id', cf.linked_user_id
      )
      ORDER BY coalesce(nullif(p.full_name, ''), nullif(cf.name, ''), p.username, '')
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.group_members gm
  LEFT JOIN public.profiles p ON p.id = gm.user_id
  LEFT JOIN public.custom_friends cf
    ON cf.id::text = coalesce(gm.custom_friend_id::text, gm.user_id::text)
  WHERE gm.group_id = p_group_id;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_group_members_with_names(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_group_members_with_names(bigint) TO authenticated;

-- Refresh get_event_details so v_participants also carries resolved names
-- (covers past event participants and another user's custom_friends).
CREATE OR REPLACE FUNCTION public.get_event_details(p_event_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_event jsonb;
  v_group_id bigint;
  v_members jsonb;
  v_expenses jsonb;
  v_participants jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT to_jsonb(ge), ge.group_id
    INTO v_event, v_group_id
    FROM public.group_events ge
   WHERE ge.id = p_event_id;

  IF v_event IS NULL THEN
    RAISE EXCEPTION 'Event % not found', p_event_id;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.group_members gm
     WHERE gm.group_id = v_group_id AND gm.user_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Access denied: not a member of group %', v_group_id;
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'user_id', coalesce(gem.user_id, gem.custom_friend_id),
        'is_custom', (gem.custom_friend_id IS NOT NULL OR p.username LIKE 'custom_%'),
        'username', coalesce(p.username, 'custom_friend'),
        'full_name', coalesce(nullif(p.full_name, ''), cf.name, p.username, 'Member'),
        'avatar_url', p.avatar_url
      )
      ORDER BY coalesce(nullif(p.full_name, ''), cf.name, p.username, '')
    ),
    '[]'::jsonb
  )
  INTO v_members
  FROM public.group_event_members gem
  LEFT JOIN public.profiles p ON p.id = gem.user_id
  LEFT JOIN public.custom_friends cf
    ON cf.id::text = coalesce(gem.custom_friend_id::text, gem.user_id::text)
  WHERE gem.event_id = p_event_id;

  WITH event_exps AS (
    SELECT e.*,
           jsonb_build_object(
             'username', cp.username,
             'full_name', cp.full_name
           ) AS creator
      FROM public.expenses e
      LEFT JOIN public.profiles cp ON cp.id = e.created_by
     WHERE e.event_id = p_event_id
     ORDER BY coalesce(e.date, e.created_at) DESC, e.id DESC
  )
  SELECT COALESCE(jsonb_agg(to_jsonb(ee)), '[]'::jsonb)
    INTO v_expenses
    FROM event_exps ee;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'expense_id', ep.expense_id,
        'user_id', ep.user_id,
        'custom_friend_id', ep.custom_friend_id,
        'is_custom', (ep.custom_friend_id IS NOT NULL OR p.username LIKE 'custom_%'),
        'display_name', CASE
                          WHEN ep.user_id = v_uid THEN 'You'
                          ELSE coalesce(
                            nullif(p.full_name, ''),
                            nullif(cf.name, ''),
                            nullif(p.username, ''),
                            'Member'
                          )
                        END,
        'share_amount', ep.share_amount,
        'paid_amount', ep.paid_amount,
        'settled', ep.settled
      )
    ),
    '[]'::jsonb
  )
  INTO v_participants
  FROM public.expense_participants ep
  LEFT JOIN public.profiles p ON p.id = ep.user_id
  LEFT JOIN public.custom_friends cf
    ON cf.id::text = coalesce(ep.custom_friend_id::text, ep.user_id::text)
  WHERE ep.expense_id IN (
    SELECT (elem->>'id')::bigint
      FROM jsonb_array_elements(v_expenses) elem
  );

  RETURN jsonb_build_object(
    'event', v_event,
    'members', v_members,
    'expenses', v_expenses,
    'participants', v_participants
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_event_details(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_event_details(bigint) TO authenticated;

-- Adopts a name-only friend from a shared group into the caller's custom_friends
-- while keeping balance linkage via shared_source_id.
CREATE OR REPLACE FUNCTION public.adopt_group_custom_friend(
  p_group_id bigint,
  p_custom_friend_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_name text;
  v_existing public.custom_friends;
  v_inserted public.custom_friends;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.group_members gm
     WHERE gm.group_id = p_group_id AND gm.user_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Access denied: not a member of group %', p_group_id;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.group_members gm
     WHERE gm.group_id = p_group_id
       AND (gm.custom_friend_id = p_custom_friend_id OR gm.user_id = p_custom_friend_id)
  ) AND NOT EXISTS (
    SELECT 1
      FROM public.group_event_members gem
      JOIN public.group_events ge ON ge.id = gem.event_id
     WHERE ge.group_id = p_group_id
       AND (gem.custom_friend_id = p_custom_friend_id OR gem.user_id = p_custom_friend_id)
  ) THEN
    RAISE EXCEPTION 'Member not found in this group';
  END IF;

  -- Already owned or already adopted?
  SELECT * INTO v_existing
    FROM public.custom_friends cf
   WHERE cf.user_id = v_uid
     AND (cf.id = p_custom_friend_id OR cf.shared_source_id = p_custom_friend_id)
   LIMIT 1;

  IF FOUND THEN
    RETURN to_jsonb(v_existing);
  END IF;

  SELECT coalesce(nullif(cf.name, ''), nullif(p.full_name, ''), nullif(p.username, ''), 'Friend')
    INTO v_name
    FROM (SELECT p_custom_friend_id AS target_id) q
    LEFT JOIN public.custom_friends cf ON cf.id = q.target_id
    LEFT JOIN public.profiles p ON p.id = q.target_id;

  INSERT INTO public.custom_friends (user_id, name, shared_source_id)
  VALUES (v_uid, coalesce(v_name, 'Friend'), p_custom_friend_id)
  RETURNING * INTO v_inserted;

  RETURN to_jsonb(v_inserted);
END;
$$;

REVOKE ALL ON FUNCTION public.adopt_group_custom_friend(bigint, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.adopt_group_custom_friend(bigint, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. In-app Feedback table, RLS & idempotent RPC
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.app_feedback (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  category text NOT NULL DEFAULT 'other'
    CHECK (category IN ('bug', 'feature', 'other')),
  message text NOT NULL
    CHECK (char_length(trim(message)) BETWEEN 1 AND 4000),
  app_version text,
  platform text,
  logs text,
  client_id uuid UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.app_feedback ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS app_feedback_insert_own ON public.app_feedback;
CREATE POLICY app_feedback_insert_own
  ON public.app_feedback
  FOR INSERT
  TO authenticated
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS app_feedback_select_own ON public.app_feedback;
CREATE POLICY app_feedback_select_own
  ON public.app_feedback
  FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

CREATE OR REPLACE FUNCTION public.submit_app_feedback(
  p_category text,
  p_message text,
  p_app_version text DEFAULT NULL,
  p_platform text DEFAULT NULL,
  p_logs text DEFAULT NULL,
  p_client_id uuid DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_id bigint;
  v_cat text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF p_client_id IS NOT NULL THEN
    SELECT f.id INTO v_id
      FROM public.app_feedback f
     WHERE f.client_id = p_client_id;
    IF FOUND THEN
      RETURN v_id;
    END IF;
  END IF;

  v_cat := lower(trim(coalesce(p_category, 'other')));
  IF v_cat NOT IN ('bug', 'feature', 'other') THEN
    v_cat := 'other';
  END IF;

  INSERT INTO public.app_feedback (
    user_id, category, message, app_version, platform, logs, client_id
  ) VALUES (
    v_uid, v_cat, trim(coalesce(p_message, '')),
    p_app_version, p_platform, p_logs, p_client_id
  )
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_app_feedback(text, text, text, text, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_app_feedback(text, text, text, text, text, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
