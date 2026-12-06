-- Safer account reset, and write rules that stop one user changing another
-- user's balances.
--
-- Run after 20261207_atomic_expense_save.sql. Safe to run more than once.
--
-- 1. reset_user_account_data(): only deletes data that is yours alone.
--    Expenses and settlements shared with other people are KEPT, because
--    they are part of those people's balances. Returns a summary.
-- 2. payments: a payment can only be deleted by the person who paid it.
--    (Deleting "A paid B" makes A owe B again, so letting B delete it would
--    let B erase money they received.)
-- 3. expense_participants: rows can only be inserted, changed or deleted by
--    the expense's creator, or through save_expense_with_participants (which
--    validates that shares and payments add up). Without this, any
--    participant could delete or zero their own share over the API and make
--    their debt disappear. This part checks your setup first and is skipped
--    (with a NOTICE) if it could break deleting expenses.
--
-- All new rules are RESTRICTIVE policies: they narrow what your existing
-- policies allow and never grant anything new.

-- ---------------------------------------------------------------------------
-- 1. Safe account reset
-- ---------------------------------------------------------------------------
-- The previous version returned a different type, which CREATE OR REPLACE
-- cannot change, so drop it first (it is recreated, with grants, below).
DROP FUNCTION IF EXISTS public.reset_user_account_data();

CREATE OR REPLACE FUNCTION public.reset_user_account_data()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_my_cf text[];          -- your name-only friends (ids as text)
  v_private bigint[];      -- expenses that involve nobody else with an account
  v_deleted_cf text[];
  v_kept int;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT coalesce(array_agg(cf.id::text), '{}')
    INTO v_my_cf
    FROM public.custom_friends cf
   WHERE cf.user_id = v_uid;

  -- Expenses you created whose only participants are you and your own
  -- name-only friends (stored either as custom_friend_id or as a shadow
  -- profile user_id).
  SELECT coalesce(array_agg(e.id), '{}')
    INTO v_private
    FROM public.expenses e
   WHERE e.created_by = v_uid
     AND NOT EXISTS (
       SELECT 1
         FROM public.expense_participants p
        WHERE p.expense_id = e.id
          AND p.user_id IS NOT NULL
          AND p.user_id <> v_uid
          AND NOT (p.user_id::text = ANY (v_my_cf))
     );

  DELETE FROM public.expense_participants p WHERE p.expense_id = ANY (v_private);
  UPDATE public.receipts r SET expense_id = NULL WHERE r.expense_id = ANY (v_private);
  DELETE FROM public.expenses e WHERE e.id = ANY (v_private);

  -- Payments between you and your own name-only friends only.
  DELETE FROM public.payments pm
   WHERE (pm.from_user_id = v_uid AND pm.to_user_id::text = ANY (v_my_cf))
      OR (pm.to_user_id = v_uid AND pm.from_user_id::text = ANY (v_my_cf));

  -- Name-only friends no longer referenced anywhere.
  WITH gone AS (
    DELETE FROM public.custom_friends cf
     WHERE cf.user_id = v_uid
       AND NOT EXISTS (
         SELECT 1 FROM public.expense_participants p
          WHERE p.custom_friend_id::text = cf.id::text
             OR p.user_id::text = cf.id::text)
       AND NOT EXISTS (
         SELECT 1 FROM public.group_members gm
          WHERE gm.custom_friend_id::text = cf.id::text)
    RETURNING cf.id::text AS id
  )
  SELECT coalesce(array_agg(id), '{}') INTO v_deleted_cf FROM gone;

  -- Leave groups where you have nothing left (keeping memberships that
  -- other members' group balances still depend on).
  DELETE FROM public.group_members gm
   WHERE gm.user_id = v_uid
     AND NOT EXISTS (
       SELECT 1
         FROM public.expenses e
         JOIN public.expense_participants p ON p.expense_id = e.id
        WHERE e.group_id = gm.group_id
          AND p.user_id = v_uid);

  -- Unfriend only people you no longer share anything with.
  DELETE FROM public.friendships f
   WHERE (f.user_id_1 = v_uid OR f.user_id_2 = v_uid)
     AND NOT EXISTS (
       SELECT 1
         FROM public.expense_participants mine
         JOIN public.expense_participants theirs
           ON theirs.expense_id = mine.expense_id
        WHERE mine.user_id = v_uid
          AND theirs.user_id = CASE WHEN f.user_id_1 = v_uid
                                    THEN f.user_id_2 ELSE f.user_id_1 END)
     AND NOT EXISTS (
       SELECT 1 FROM public.payments pm
        WHERE (pm.from_user_id = f.user_id_1 AND pm.to_user_id = f.user_id_2)
           OR (pm.from_user_id = f.user_id_2 AND pm.to_user_id = f.user_id_1));

  DELETE FROM public.notifications n WHERE n.user_id = v_uid;

  SELECT count(DISTINCT p.expense_id)
    INTO v_kept
    FROM public.expense_participants p
   WHERE p.user_id = v_uid;

  RETURN jsonb_build_object(
    'deleted_expenses', coalesce(array_length(v_private, 1), 0),
    'kept_shared_expenses', v_kept,
    'deleted_custom_friend_ids', to_jsonb(v_deleted_cf)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reset_user_account_data() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reset_user_account_data() TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. Only the payer can delete a payment
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS payments_delete_only_by_payer ON public.payments;
CREATE POLICY payments_delete_only_by_payer
  ON public.payments
  AS RESTRICTIVE
  FOR DELETE
  TO authenticated
  USING (from_user_id = auth.uid());

-- ---------------------------------------------------------------------------
-- 3. Participant rows: creator or the validated save function only
-- ---------------------------------------------------------------------------

-- save_expense_with_participants marks its own transaction so the policies
-- below let it through. Clients cannot set this: every API request is its own
-- transaction and set_config is not exposed over the API.
CREATE OR REPLACE FUNCTION public.save_expense_with_participants(
  p_expense jsonb,
  p_participants jsonb,
  p_expense_id bigint DEFAULT NULL,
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
  v_exp public.expenses;
  v_total_cents bigint;
  v_share_cents bigint;
  v_paid_cents bigint;
  v_count int;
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
      description, total_amount, currency, date, created_by, group_id,
      category_id, receipt_image_url, split_type, client_id,
      created_at, updated_at
    ) VALUES (
      v_exp.description, v_exp.total_amount, v_exp.currency,
      coalesce(v_exp.date, now()), v_uid, v_exp.group_id,
      v_exp.category_id, v_exp.receipt_image_url,
      coalesce(v_exp.split_type, 'equal'), p_client_id,
      now(), now()
    )
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.expenses e
       SET description = v_exp.description,
           total_amount = v_exp.total_amount,
           currency = v_exp.currency,
           date = coalesce(v_exp.date, e.date),
           group_id = v_exp.group_id,
           category_id = v_exp.category_id,
           receipt_image_url = coalesce(v_exp.receipt_image_url,
                                        e.receipt_image_url),
           split_type = coalesce(v_exp.split_type, e.split_type),
           updated_at = now()
     WHERE e.id = p_expense_id
    RETURNING e.id INTO v_id;

    IF v_id IS NULL THEN
      RAISE EXCEPTION 'Expense % not found or not editable', p_expense_id;
    END IF;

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

DO $$
DECLARE
  v_delete_fn_bypasses_rls boolean;
  v_forced boolean;
  v_rule text :=
    'coalesce(current_setting(''shaire.validated_expense_write'', true), '''') = ''on'''
    || ' OR EXISTS (SELECT 1 FROM public.expenses e'
    || ' WHERE e.id = expense_participants.expense_id AND e.created_by = auth.uid())';
BEGIN
  -- delete_expenses_for_user must not be subject to the new rule, otherwise
  -- participants could no longer delete expenses they are allowed to delete.
  -- That holds when it is SECURITY DEFINER, owned by the table owner, and
  -- RLS is not forced on the table.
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
    RAISE NOTICE 'expense_participants write rules installed.';
  ELSE
    RAISE NOTICE 'Skipped expense_participants write rules: delete_expenses_for_user is not a SECURITY DEFINER function owned by the table owner (or RLS is forced), so the rules could block deleting expenses. Share its definition to adapt them.';
  END IF;
END;
$$;
