-- Fix get_shared_expenses_v2 group_id type mismatch (expenses.group_id is
-- integer while RETURNS TABLE declares group_id bigint), which caused
-- PostgreSQL 42804 runtime errors and forced clients onto legacy fallbacks.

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
         e.group_id::bigint,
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
