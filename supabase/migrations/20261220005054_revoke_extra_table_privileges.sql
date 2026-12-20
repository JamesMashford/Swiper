-- Remove privileges the app never uses (Supabase grants them by default on new tables).
-- RLS does not apply to TRUNCATE, so these are removed from the API roles.
-- Already applied to the live project on 20 Dec 2026.
revoke truncate, trigger, references on
  public.profiles, public.nurseries, public.nursery_members, public.names,
  public.swipes, public.matches, public.rankings, public.duels,
  public.join_failures, public.markets, public.name_market_popularity
from anon, authenticated;
