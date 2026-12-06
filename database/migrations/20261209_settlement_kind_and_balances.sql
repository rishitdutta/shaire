-- 20261209: settlements get an explicit kind, and balances are computed in
-- one place on the server.
--
-- Run after 20261208_safe_reset_and_write_rules.sql. Safe to run more than
-- once: every step checks before it changes anything.
--
-- 1. expenses.kind ('expense' | 'settlement'). Settlements used to be told
--    apart only by a "Settlement — " description prefix, which anyone could
--    type and which breaks as soon as the text is translated. Existing rows
--    are backfilled from that prefix (and the old 'settlement' split_type);
--    from now on the app reads kind and writes it on every save.
-- 2. save_expense_with_participants also stores kind.
-- 3. get_counterparty_balances(): the per-person, per-currency balances the
--    friends list and home totals show, computed in the database instead of
--    downloading every participant row to the phone. Same model as the app's
--    BalanceService.computeNets (which stays as the fallback).

-- 1. kind -------------------------------------------------------------------

ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'expense';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'expenses_kind_check'
       AND conrelid = 'public.expenses'::regclass
  ) THEN
    ALTER TABLE public.expenses
      ADD CONSTRAINT expenses_kind_check
      CHECK (kind IN ('expense', 'settlement'));
  END IF;
END;
$$;

UPDATE public.expenses
   SET kind = 'settlement'
 WHERE kind = 'expense'
   AND (split_type = 'settlement' OR description LIKE 'Settlement — %');

-- 2. save_expense_with_participants stores kind ------------------------------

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
      category_id, receipt_image_url, split_type, client_id, kind,
      created_at, updated_at
    ) VALUES (
      v_exp.description, v_exp.total_amount, v_exp.currency,
      coalesce(v_exp.date, now()), v_uid, v_exp.group_id,
      v_exp.category_id, v_exp.receipt_image_url,
      coalesce(v_exp.split_type, 'equal'), p_client_id,
      coalesce(v_exp.kind, 'expense'),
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
           kind = coalesce(v_exp.kind, e.kind),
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

-- 3. get_counterparty_balances ----------------------------------------------
--
-- One row per (counterparty, currency) for the signed-in user. net > 0 means
-- the counterparty owes the user. counterparty_id is a user id or, for a
-- name-only friend stored without a profile, the custom friend id.
--
-- For each shared expense a counterparty owes you their share times the
-- fraction of the bill you paid, and you owe them your share times the
-- fraction they paid. Payments move the balance directly. Amounts are never
-- added across currencies. Runs with the caller's permissions (RLS applies),
-- so it sees exactly the rows the app could read itself.

CREATE OR REPLACE FUNCTION public.get_counterparty_balances()
RETURNS TABLE (counterparty_id text, currency text, net numeric)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  WITH me AS (
    SELECT auth.uid() AS uid,
           coalesce(
             (SELECT nullif(p.currency, '') FROM public.profiles p
               WHERE p.id = auth.uid()),
             'INR') AS home
  ),
  mine AS (
    SELECT ep.expense_id,
           coalesce(ep.share_amount, 0) AS share,
           coalesce(ep.paid_amount, 0) AS paid
      FROM public.expense_participants ep, me
     WHERE ep.user_id = me.uid
  ),
  expense_deltas AS (
    SELECT coalesce(o.user_id::text, o.custom_friend_id::text) AS cp,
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
      CROSS JOIN me
     WHERE coalesce(o.user_id::text, o.custom_friend_id::text) IS NOT NULL
       AND coalesce(o.user_id::text, o.custom_friend_id::text) <> me.uid::text
  ),
  payment_deltas AS (
    SELECT CASE WHEN p.from_user_id = me.uid THEN p.to_user_id::text
                ELSE p.from_user_id::text END AS cp,
           coalesce(nullif(p.currency, ''), me.home) AS cur,
           CASE WHEN p.from_user_id = me.uid THEN p.amount
                ELSE -p.amount END AS delta
      FROM public.payments p, me
     WHERE (p.from_user_id = me.uid OR p.to_user_id = me.uid)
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
