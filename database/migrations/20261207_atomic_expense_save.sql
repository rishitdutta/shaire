-- Atomic, idempotent expense save.
--
-- Before this, the app wrote an expense and its participant rows in separate
-- requests (and edits deleted every participant row before re-inserting
-- them), so a dropped connection could leave an expense with no participants
-- or a duplicate expense. This function does the whole write in one
-- transaction.
--
-- * SECURITY INVOKER: runs with the caller's Row Level Security, exactly like
--   the direct table writes it replaces, so it grants no new permissions.
-- * Idempotent creates: the client sends a `client_id` it generated once per
--   expense. Replaying the same create (a retry after a timeout, or the
--   offline queue flushing twice) returns the existing expense instead of
--   inserting a second copy.
-- * Validates that shares and payments both add up to the total, to the cent.

ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS client_id uuid;

CREATE UNIQUE INDEX IF NOT EXISTS expenses_client_id_key
  ON public.expenses (client_id)
  WHERE client_id IS NOT NULL;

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
    -- Replay of a create that already went through: return it unchanged.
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
