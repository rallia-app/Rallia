-- Tournaments, leagues and organizer payout accounts are written by the
-- server's own functions only. Apps never write these tables directly.
ALTER POLICY tournaments_insert ON public.tournaments WITH CHECK (false);
ALTER POLICY tournaments_update ON public.tournaments USING (false) WITH CHECK (false);
ALTER POLICY tournaments_delete ON public.tournaments USING (false);
ALTER POLICY leagues_insert ON public.leagues WITH CHECK (false);
ALTER POLICY leagues_update ON public.leagues USING (false) WITH CHECK (false);
ALTER POLICY leagues_delete ON public.leagues USING (false);

-- Written by the payout functions after asking Stripe; organizers only read it.
DROP POLICY psa_owner ON public.player_stripe_account;
CREATE POLICY psa_select_own ON public.player_stripe_account
  FOR SELECT TO authenticated USING (player_id = (SELECT auth.uid()));
