-- Copies of the current public.suggest_names with one feature switched off, for the couples
-- simulation (scripts/simulate-couples.sh). Built from the live function text, so they always
-- match what is installed:
--   sim.suggest_nopending   no Pending boost  (v_pending is 0)
--   sim.suggest_norejected  no Rejected signal (the extra -2 for a name both partners disliked is 0)
--   sim.suggest_plain       neither
-- Scratch database only: simulate-couples.sh refuses non-local servers before it gets here.
\set ON_ERROR_STOP on
create schema if not exists sim;
do $$
declare
  v_def text := pg_get_functiondef('public.suggest_names(int)'::regprocedure);
  v_nopend text := 'v_pending := least(round(v_n * 0.3)::int, v_n - v_random);';
  v_norej text := 'select me.name_id, -2';
begin
  if position(v_nopend in v_def) = 0 or position(v_norej in v_def) = 0 then
    raise exception 'suggest_names no longer has the Pending / Rejected lines these variants switch off; update make-variants.sql';
  end if;
  execute replace(replace(v_def, 'public.suggest_names', 'sim.suggest_nopending'), v_nopend, 'v_pending := 0;');
  execute replace(replace(v_def, 'public.suggest_names', 'sim.suggest_norejected'), v_norej, 'select me.name_id, 0');
  execute replace(replace(replace(v_def, 'public.suggest_names', 'sim.suggest_plain'), v_nopend, 'v_pending := 0;'), v_norej, 'select me.name_id, 0');
end $$;
grant usage on schema sim to authenticated;
