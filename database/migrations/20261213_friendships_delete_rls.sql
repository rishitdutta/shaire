-- Allow either participant in a friendship to remove/cancel it.
-- Needed if `public.friendships` was initially created without a permissive
-- DELETE policy for both `user_id_1` and `user_id_2`.
-- Safe to run more than once.

DROP POLICY IF EXISTS "friendships_delete_participant" ON public.friendships;

CREATE POLICY "friendships_delete_participant"
  ON public.friendships
  FOR DELETE
  TO authenticated
  USING (user_id_1 = auth.uid() OR user_id_2 = auth.uid());
