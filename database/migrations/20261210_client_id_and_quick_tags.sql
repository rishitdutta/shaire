-- 20261210: repair a missing expenses.client_id column, and keep quick tags
-- on the account.
--
-- Safe to run more than once.
--
-- 1. save_expense_with_participants (20261207 / 08 / 09) reads
--    expenses.client_id to de-duplicate creates. If 20261207 was skipped,
--    every save fails with "column e.client_id does not exist" (42703).
--    This adds the column and its unique index if they're missing.
-- 2. profiles.quick_tags: the user's custom quick-expense tags, so they
--    follow the account to a new device instead of living only on the phone.
--    profiles' existing "update your own row" policy covers writes to it.

-- 1. client_id --------------------------------------------------------------

ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS client_id uuid;

CREATE UNIQUE INDEX IF NOT EXISTS expenses_client_id_key
  ON public.expenses (client_id)
  WHERE client_id IS NOT NULL;

-- 2. quick_tags --------------------------------------------------------------

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS quick_tags text[];

-- Make PostgREST see the new columns straight away.
NOTIFY pgrst, 'reload schema';
