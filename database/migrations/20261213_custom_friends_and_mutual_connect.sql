-- 20261213: Canonical custom-friend visibility, bidirectional shared_source_id
-- balance/expense sync (including direct group-member settlements), non-friend
-- counterparty profile resolution, and direct add for mutual connections.
--
-- Safe to run more than once. Run after 20261212_collab_edit_and_feedback.sql.

-- ---------------------------------------------------------------------------
-- 1. SECURITY DEFINER profile resolution for friends & non-friend balances
-- ---------------------------------------------------------------------------
-- Lets an authenticated user resolve display metadata for any registered profile
-- or any custom_friends row they share a group, event, expense, or payment
-- with (bypassing custom_friends RLS only within authorized shared contexts).

CREATE OR REPLACE FUNCTION public.get_counterparty_profiles(
  p_ids uuid[]
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_result jsonb := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF p_ids IS NULL OR coalesce(array_length(p_ids, 1), 0) = 0 THEN
    RETURN '[]'::jsonb;
  END IF;

  WITH req AS (
    SELECT DISTINCT unnest(p_ids) AS id
  ),
  authorized AS (
    SELECT r.id
      FROM req r
     WHERE r.id IS NOT NULL
       AND r.id <> v_uid
       AND (
         -- Registered friend or pending invite
         EXISTS (
           SELECT 1 FROM public.friendships f
            WHERE (f.user_id_1 = v_uid AND f.user_id_2 = r.id)
               OR (f.user_id_2 = v_uid AND f.user_id_1 = r.id)
         )
         -- Own custom friend (or its source)
         OR EXISTS (
           SELECT 1 FROM public.custom_friends cf
            WHERE cf.user_id = v_uid
              AND (cf.id = r.id OR cf.shared_source_id = r.id)
         )
         -- Shares an expense (checking both user_id and custom_friend_id)
         OR EXISTS (
           SELECT 1
             FROM public.expense_participants mine
             JOIN public.expense_participants other ON other.expense_id = mine.expense_id
            WHERE mine.user_id = v_uid
              AND (other.user_id = r.id OR other.custom_friend_id = r.id)
         )
         -- Shares a payment
         OR EXISTS (
           SELECT 1 FROM public.payments pm
            WHERE (pm.from_user_id = v_uid AND pm.to_user_id = r.id)
               OR (pm.to_user_id = v_uid AND pm.from_user_id = r.id)
         )
         -- Shares a group
         OR EXISTS (
           SELECT 1
             FROM public.group_members gm_me
             JOIN public.group_members gm_other ON gm_other.group_id = gm_me.group_id
            WHERE gm_me.user_id = v_uid
              AND (gm_other.user_id = r.id OR gm_other.custom_friend_id = r.id)
         )
         -- Shares a group event
         OR EXISTS (
           SELECT 1
             FROM public.group_event_members gem_other
             JOIN public.group_events ge ON ge.id = gem_other.event_id
             JOIN public.group_members gm_me ON gm_me.group_id = ge.group_id
            WHERE gm_me.user_id = v_uid
              AND (gem_other.user_id = r.id OR gem_other.custom_friend_id = r.id)
         )
       )
  )
  SELECT COALESCE(
    jsonb_agg(
      CASE
        WHEN p.id IS NOT NULL THEN
          jsonb_build_object(
            'id', p.id::text,
            'full_name', coalesce(nullif(btrim(p.full_name), ''), nullif(btrim(p.username), ''), 'User'),
            'username', nullif(btrim(p.username), ''),
            'avatar_url', p.avatar_url,
            'is_custom', (p.username LIKE 'custom_%'),
            'linked_user_id', null,
            'shared_source_id', null,
            'resolved_friend_id', null,
            'source_group_id', null
          )
        WHEN cf.id IS NOT NULL THEN
          jsonb_build_object(
            'id', cf.id::text,
            'full_name', coalesce(nullif(btrim(cf.name), ''), 'Friend'),
            'username', null,
            'avatar_url', null,
            'is_custom', true,
            'linked_user_id', cf.linked_user_id::text,
            'shared_source_id', cf.shared_source_id::text,
            'resolved_friend_id', (
              SELECT my_cf.id::text
                FROM public.custom_friends my_cf
               WHERE my_cf.user_id = v_uid
                 AND (
                   my_cf.id = cf.id
                   OR my_cf.shared_source_id = coalesce(cf.shared_source_id, cf.id)
                   OR my_cf.id = cf.shared_source_id
                 )
               LIMIT 1
            ),
            'source_group_id', (
              SELECT gm_other.group_id
                FROM public.group_members gm_me
                JOIN public.group_members gm_other ON gm_other.group_id = gm_me.group_id
               WHERE gm_me.user_id = v_uid
                 AND (
                   gm_other.custom_friend_id = coalesce(cf.shared_source_id, cf.id)
                   OR gm_other.user_id = coalesce(cf.shared_source_id, cf.id)
                 )
               ORDER BY gm_other.group_id DESC
               LIMIT 1
            )
          )
        ELSE NULL
      END
    ) FILTER (WHERE p.id IS NOT NULL OR cf.id IS NOT NULL),
    '[]'::jsonb
  )
  INTO v_result
  FROM authorized a
  LEFT JOIN public.profiles p ON p.id = a.id
  LEFT JOIN public.custom_friends cf ON cf.id = a.id;

  RETURN COALESCE(v_result, '[]'::jsonb);
END;
$$;

REVOKE ALL ON FUNCTION public.get_counterparty_profiles(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_counterparty_profiles(uuid[]) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. SECURITY DEFINER get_shared_expenses_v2(p_target_id uuid)
-- ---------------------------------------------------------------------------
-- Replaces reliance on RLS-restricted direct expense_participants selects
-- when viewing expenses shared with any friend or non-friend (including custom
-- friends owned by another group member and shared_source_id aliases).
-- Keeps legacy get_shared_expenses(uuid, uuid) untouched for older clients.

DROP FUNCTION IF EXISTS public.get_shared_expenses_v2(uuid);

CREATE OR REPLACE FUNCTION public.get_shared_expenses_v2(
  p_target_id uuid
)
RETURNS TABLE (
  id bigint,
  description text,
  total_amount numeric,
  currency text,
  kind text,
  date timestamptz,
  creator_name text,
  payer_name text,
  group_id bigint,
  group_name text,
  your_share numeric,
  friend_share numeric,
  you_paid numeric,
  friend_paid numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_root_id uuid;
  v_linked_id uuid;
  v_target_ids uuid[];
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF p_target_id IS NULL THEN
    RETURN;
  END IF;

  SELECT coalesce(cf.shared_source_id, cf.id), cf.linked_user_id
    INTO v_root_id, v_linked_id
    FROM public.custom_friends cf
   WHERE cf.id = p_target_id
   LIMIT 1;

  IF v_root_id IS NULL THEN
    v_root_id := p_target_id;
  END IF;

  SELECT COALESCE(array_agg(DISTINCT x), ARRAY[p_target_id]::uuid[])
    INTO v_target_ids
    FROM (
      SELECT p_target_id AS x
      UNION
      SELECT v_root_id AS x
      UNION
      SELECT cf.id AS x
        FROM public.custom_friends cf
       WHERE cf.shared_source_id = v_root_id
          OR cf.id = v_root_id
      UNION
      SELECT v_linked_id AS x
       WHERE v_linked_id IS NOT NULL
         AND EXISTS (
           SELECT 1 FROM public.friendships f
            WHERE f.status = 'accepted'
              AND (
                (f.user_id_1 = v_uid AND f.user_id_2 = v_linked_id)
                OR (f.user_id_2 = v_uid AND f.user_id_1 = v_linked_id)
              )
         )
    ) t
   WHERE x IS NOT NULL;

  RETURN QUERY
  WITH ep_me AS (
    SELECT ep.expense_id,
           sum(coalesce(ep.share_amount, 0)) AS share_amount,
           sum(coalesce(ep.paid_amount, 0)) AS paid_amount
      FROM public.expense_participants ep
     WHERE ep.user_id = v_uid
     GROUP BY ep.expense_id
  ),
  ep_fr AS (
    SELECT ep.expense_id,
           sum(coalesce(ep.share_amount, 0)) AS share_amount,
           sum(coalesce(ep.paid_amount, 0)) AS paid_amount
      FROM public.expense_participants ep
     WHERE (ep.user_id = ANY(v_target_ids) OR ep.custom_friend_id = ANY(v_target_ids))
     GROUP BY ep.expense_id
  )
  SELECT e.id::bigint,
         e.description,
         e.total_amount,
         coalesce(nullif(e.currency, ''), 'INR') AS currency,
         coalesce(nullif(e.kind, ''), 'expense') AS kind,
         e.date,
         coalesce(nullif(btrim(cp.full_name), ''), nullif(btrim(cp.username), ''), 'Unknown') AS creator_name,
         (
           SELECT CASE
                    WHEN count(*) = 0 THEN NULL
                    WHEN count(*) = 1 THEN min(pl.label)
                    WHEN count(*) = 2 THEN string_agg(pl.label, ' & ' ORDER BY pl.ord)
                    ELSE count(*)::text || ' people'
                  END
             FROM (
               SELECT DISTINCT ON (label)
                      CASE
                        WHEN ep_p.user_id = v_uid THEN 'You'
                        ELSE coalesce(
                          nullif(btrim(pp.full_name), ''),
                          nullif(btrim(pcf.name), ''),
                          nullif(btrim(pp.username), ''),
                          'Someone'
                        )
                      END AS label,
                      CASE WHEN ep_p.user_id = v_uid THEN 0 ELSE 1 END AS ord
                 FROM public.expense_participants ep_p
                 LEFT JOIN public.profiles pp ON pp.id = ep_p.user_id
                 LEFT JOIN public.custom_friends pcf
                   ON pcf.id = coalesce(ep_p.custom_friend_id, ep_p.user_id)
                WHERE ep_p.expense_id = e.id
                  AND coalesce(ep_p.paid_amount, 0) > 0.01
             ) pl
         ) AS payer_name,
         e.group_id,
         g.name AS group_name,
         coalesce(ep_me.share_amount, 0) AS your_share,
         coalesce(ep_fr.share_amount, 0) AS friend_share,
         coalesce(ep_me.paid_amount, 0) AS you_paid,
         coalesce(ep_fr.paid_amount, 0) AS friend_paid
    FROM public.expenses e
    JOIN ep_me ON ep_me.expense_id = e.id
    JOIN ep_fr ON ep_fr.expense_id = e.id
    LEFT JOIN public.profiles cp ON cp.id = e.created_by
    LEFT JOIN public.groups g ON g.id = e.group_id
   ORDER BY e.date DESC NULLS LAST, e.id DESC;
END;
$$;

REVOKE ALL ON FUNCTION public.get_shared_expenses_v2(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_shared_expenses_v2(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. Symmetric get_counterparty_balances() for shared_source_id aliases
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
  cf_alias AS (
    -- 1. Caller adopted a custom friend: map source_cf_id -> caller's cf.id
    SELECT cf.shared_source_id::text AS external_id,
           cf.id::text AS my_cf_id
      FROM public.custom_friends cf, me
     WHERE cf.user_id = me.uid
       AND cf.shared_source_id IS NOT NULL
    UNION
    -- 2. Someone else adopted caller's custom friend: map adopted id -> caller's cf.id
    SELECT other_cf.id::text AS external_id,
           my_cf.id::text AS my_cf_id
      FROM public.custom_friends my_cf
      JOIN public.custom_friends other_cf
        ON other_cf.shared_source_id = my_cf.id
      CROSS JOIN me
     WHERE my_cf.user_id = me.uid
    UNION
    -- 3. Sibling adoptions of the same source custom friend: map sibling -> caller's cf.id
    SELECT sibling.id::text AS external_id,
           my_cf.id::text AS my_cf_id
      FROM public.custom_friends my_cf
      JOIN public.custom_friends sibling
        ON sibling.shared_source_id = my_cf.shared_source_id
       AND sibling.id <> my_cf.id
      CROSS JOIN me
     WHERE my_cf.user_id = me.uid
       AND my_cf.shared_source_id IS NOT NULL
  ),
  mine AS (
    SELECT ep.expense_id,
           coalesce(ep.share_amount, 0) AS share,
           coalesce(ep.paid_amount, 0) AS paid
      FROM public.expense_participants ep, me
     WHERE ep.user_id = me.uid
  ),
  expense_deltas AS (
    SELECT coalesce(ca.my_cf_id, coalesce(o.user_id::text, o.custom_friend_id::text)) AS cp,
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
      LEFT JOIN cf_alias ca
        ON ca.external_id = coalesce(o.custom_friend_id::text, o.user_id::text)
      CROSS JOIN me
     WHERE me.uid IS NOT NULL
       AND coalesce(o.user_id::text, o.custom_friend_id::text) IS NOT NULL
       AND coalesce(o.user_id::text, o.custom_friend_id::text) <> me.uid::text
  ),
  payment_deltas AS (
    SELECT coalesce(
             ca.my_cf_id,
             CASE WHEN p.from_user_id = me.uid THEN p.to_user_id::text
                  ELSE p.from_user_id::text END
           ) AS cp,
           coalesce(nullif(p.currency, ''), me.home) AS cur,
           CASE WHEN p.from_user_id = me.uid THEN p.amount
                ELSE -p.amount END AS delta
      FROM public.payments p
      CROSS JOIN me
      LEFT JOIN cf_alias ca
        ON ca.external_id = CASE WHEN p.from_user_id = me.uid THEN p.to_user_id::text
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
-- 4. Fix get_group_expenses_for_member to include custom-friend members &
--    adopted shared_source_id aliases in direct expenses/settlements
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_group_expenses_for_member(p_group_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_is_member boolean;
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

  WITH member_aliases AS (
    -- Direct registered members
    SELECT gm.user_id AS match_id,
           gm.user_id AS canonical_id,
           false AS is_custom
      FROM public.group_members gm
     WHERE gm.group_id = p_group_id
       AND gm.user_id IS NOT NULL
    UNION
    -- Direct custom friend members
    SELECT gm.custom_friend_id AS match_id,
           gm.custom_friend_id AS canonical_id,
           true AS is_custom
      FROM public.group_members gm
     WHERE gm.group_id = p_group_id
       AND gm.custom_friend_id IS NOT NULL
    UNION
    -- Adopted aliases (someone adopted gm.custom_friend_id via shared_source_id,
    -- or gm.custom_friend_id itself has a shared_source_id root)
    SELECT cf.id AS match_id,
           gm.custom_friend_id AS canonical_id,
           true AS is_custom
      FROM public.group_members gm
      JOIN public.custom_friends cf_member ON cf_member.id = gm.custom_friend_id
      JOIN public.custom_friends cf
        ON cf.shared_source_id = coalesce(cf_member.shared_source_id, gm.custom_friend_id)
        OR cf.id = cf_member.shared_source_id
     WHERE gm.group_id = p_group_id
       AND gm.custom_friend_id IS NOT NULL
  ),
  group_exps AS (
    -- 1) Expenses explicitly tagged with this group_id
    SELECT e.*
      FROM public.expenses e
     WHERE e.group_id = p_group_id

    UNION

    -- 2) Direct (group_id IS NULL) expenses/settlements shared between 2+
    --    canonical members of this group (registered or name-only/custom).
    SELECT e.*
      FROM public.expenses e
     WHERE e.group_id IS NULL
       AND (
         SELECT COUNT(DISTINCT ma.canonical_id)
           FROM public.expense_participants ep
           JOIN member_aliases ma
             ON ma.match_id = coalesce(ep.user_id, ep.custom_friend_id)
          WHERE ep.expense_id = e.id
       ) >= 2
  ),
  ordered_exps AS (
    SELECT ge.*,
           jsonb_build_object(
             'username', p.username,
             'full_name', p.full_name
           ) AS creator
      FROM group_exps ge
      LEFT JOIN public.profiles p ON p.id = ge.created_by
     ORDER BY COALESCE(ge.date, ge.created_at) DESC, ge.id DESC
     LIMIT 150
  )
  SELECT COALESCE(jsonb_agg(to_jsonb(oe)), '[]'::jsonb)
    INTO v_expenses
    FROM ordered_exps oe;

  WITH member_aliases AS (
    SELECT gm.user_id AS match_id,
           gm.user_id AS canonical_id,
           false AS is_custom
      FROM public.group_members gm
     WHERE gm.group_id = p_group_id
       AND gm.user_id IS NOT NULL
    UNION
    SELECT gm.custom_friend_id AS match_id,
           gm.custom_friend_id AS canonical_id,
           true AS is_custom
      FROM public.group_members gm
     WHERE gm.group_id = p_group_id
       AND gm.custom_friend_id IS NOT NULL
    UNION
    SELECT cf.id AS match_id,
           gm.custom_friend_id AS canonical_id,
           true AS is_custom
      FROM public.group_members gm
      JOIN public.custom_friends cf_member ON cf_member.id = gm.custom_friend_id
      JOIN public.custom_friends cf
        ON cf.shared_source_id = coalesce(cf_member.shared_source_id, gm.custom_friend_id)
        OR cf.id = cf_member.shared_source_id
     WHERE gm.group_id = p_group_id
       AND gm.custom_friend_id IS NOT NULL
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'expense_id', ep.expense_id,
        'user_id', CASE
                     WHEN ma.is_custom IS TRUE AND ep.user_id IS NOT NULL THEN ma.canonical_id
                     ELSE ep.user_id
                   END,
        'custom_friend_id', CASE
                              WHEN ma.is_custom IS TRUE THEN ma.canonical_id
                              ELSE ep.custom_friend_id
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
    LEFT JOIN member_aliases ma
      ON ma.match_id = coalesce(ep.user_id, ep.custom_friend_id)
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

-- ---------------------------------------------------------------------------
-- 5. General custom-friend adoption (groups, events, OR shared expenses)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.adopt_custom_friend(
  p_custom_friend_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_source_id uuid;
  v_name text;
  v_existing public.custom_friends;
  v_inserted public.custom_friends;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF p_custom_friend_id IS NULL THEN
    RAISE EXCEPTION 'Invalid friend ID';
  END IF;

  -- Authorize via own row, shared group, shared event, or shared expense/payment
  IF NOT (
    EXISTS (
      SELECT 1 FROM public.custom_friends cf
       WHERE cf.user_id = v_uid
         AND (cf.id = p_custom_friend_id OR cf.shared_source_id = p_custom_friend_id)
    )
    OR EXISTS (
      SELECT 1
        FROM public.group_members gm_me
        JOIN public.group_members gm_other ON gm_other.group_id = gm_me.group_id
       WHERE gm_me.user_id = v_uid
         AND (gm_other.custom_friend_id = p_custom_friend_id OR gm_other.user_id = p_custom_friend_id)
    )
    OR EXISTS (
      SELECT 1
        FROM public.group_event_members gem
        JOIN public.group_events ge ON ge.id = gem.event_id
        JOIN public.group_members gm_me ON gm_me.group_id = ge.group_id
       WHERE gm_me.user_id = v_uid
         AND (gem.custom_friend_id = p_custom_friend_id OR gem.user_id = p_custom_friend_id)
    )
    OR EXISTS (
      SELECT 1
        FROM public.expense_participants mine
        JOIN public.expense_participants other ON other.expense_id = mine.expense_id
       WHERE mine.user_id = v_uid
         AND (other.custom_friend_id = p_custom_friend_id OR other.user_id = p_custom_friend_id)
    )
  ) THEN
    RAISE EXCEPTION 'Cannot add custom friend: no shared group, event, or expense';
  END IF;

  SELECT coalesce(cf.shared_source_id, p_custom_friend_id),
         coalesce(nullif(btrim(cf.name), ''), nullif(btrim(p.full_name), ''), nullif(btrim(p.username), ''), 'Friend')
    INTO v_source_id, v_name
    FROM (SELECT p_custom_friend_id AS target_id) q
    LEFT JOIN public.custom_friends cf ON cf.id = q.target_id
    LEFT JOIN public.profiles p ON p.id = q.target_id;

  SELECT * INTO v_existing
    FROM public.custom_friends cf
   WHERE cf.user_id = v_uid
     AND (
       cf.id = p_custom_friend_id
       OR cf.id = v_source_id
       OR cf.shared_source_id = v_source_id
     )
   LIMIT 1;

  IF FOUND THEN
    RETURN to_jsonb(v_existing);
  END IF;

  INSERT INTO public.custom_friends (user_id, name, shared_source_id)
  VALUES (v_uid, coalesce(v_name, 'Friend'), v_source_id)
  RETURNING * INTO v_inserted;

  RETURN to_jsonb(v_inserted);
END;
$$;

REVOKE ALL ON FUNCTION public.adopt_custom_friend(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.adopt_custom_friend(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.adopt_group_custom_friend(
  p_group_id bigint,
  p_custom_friend_id uuid
)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.adopt_custom_friend(p_custom_friend_id);
$$;

REVOKE ALL ON FUNCTION public.adopt_group_custom_friend(bigint, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.adopt_group_custom_friend(bigint, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. Direct connect for mutual connections (skip request when shared group,
--    mutual friend, or shared expense exists)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.connect_with_user(
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_existing public.friendships;
  v_has_mutual boolean := false;
  v_status text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF p_target_user_id IS NULL OR p_target_user_id = v_uid THEN
    RAISE EXCEPTION 'You cannot send a friend request to yourself.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = p_target_user_id) THEN
    RAISE EXCEPTION 'User not found.';
  END IF;

  SELECT * INTO v_existing
    FROM public.friendships f
   WHERE (f.user_id_1 = v_uid AND f.user_id_2 = p_target_user_id)
      OR (f.user_id_2 = v_uid AND f.user_id_1 = p_target_user_id)
   ORDER BY f.id DESC
   LIMIT 1;

  IF v_existing.id IS NOT NULL AND v_existing.status = 'accepted' THEN
    RETURN jsonb_build_object(
      'status', 'accepted',
      'direct', true,
      'already_friends', true
    );
  END IF;

  -- Mutual connection exists if they share a group, a mutual accepted friend,
  -- or an existing expense. Also auto-accept if target had already sent us
  -- an incoming pending request.
  SELECT (
    EXISTS (
      SELECT 1
        FROM public.group_members gm1
        JOIN public.group_members gm2 ON gm2.group_id = gm1.group_id
       WHERE gm1.user_id = v_uid
         AND gm2.user_id = p_target_user_id
    )
    OR EXISTS (
      SELECT 1
        FROM public.friendships f1
        JOIN public.friendships f2
          ON (CASE WHEN f1.user_id_1 = v_uid THEN f1.user_id_2 ELSE f1.user_id_1 END)
           = (CASE WHEN f2.user_id_1 = p_target_user_id THEN f2.user_id_2 ELSE f2.user_id_1 END)
       WHERE (f1.user_id_1 = v_uid OR f1.user_id_2 = v_uid)
         AND f1.status = 'accepted'
         AND (f2.user_id_1 = p_target_user_id OR f2.user_id_2 = p_target_user_id)
         AND f2.status = 'accepted'
    )
    OR EXISTS (
      SELECT 1
        FROM public.expense_participants ep1
        JOIN public.expense_participants ep2 ON ep2.expense_id = ep1.expense_id
       WHERE ep1.user_id = v_uid
         AND ep2.user_id = p_target_user_id
    )
  ) INTO v_has_mutual;

  IF v_existing.id IS NOT NULL AND v_existing.status = 'pending' THEN
    IF v_existing.user_id_2 = v_uid OR v_has_mutual THEN
      UPDATE public.friendships
         SET status = 'accepted'
       WHERE id = v_existing.id;
      v_status := 'accepted';
      RETURN jsonb_build_object(
        'status', v_status,
        'direct', true,
        'already_friends', false
      );
    ELSE
      RAISE EXCEPTION 'A friend request already exists with this user.';
    END IF;
  END IF;

  v_status := CASE WHEN v_has_mutual THEN 'accepted' ELSE 'pending' END;

  IF v_existing.id IS NOT NULL THEN
    -- Previous 'rejected' (or other non-accepted/non-pending) row
    UPDATE public.friendships
       SET user_id_1 = v_uid,
           user_id_2 = p_target_user_id,
           status = v_status
     WHERE id = v_existing.id;
  ELSE
    INSERT INTO public.friendships (user_id_1, user_id_2, status)
    VALUES (v_uid, p_target_user_id, v_status);
  END IF;

  RETURN jsonb_build_object(
    'status', v_status,
    'direct', (v_status = 'accepted'),
    'already_friends', false
  );
END;
$$;

REVOKE ALL ON FUNCTION public.connect_with_user(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.connect_with_user(uuid) TO authenticated;
