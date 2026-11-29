-- Import of national name statistics (issue #13): loads the starter seed, runs the generated
-- import twice, and checks that ids and starter flags survive, nothing changes on re-run, and
-- the default boy deck reaches 1,000 names. Run with supabase/tests/run_local.sh.
\set ON_ERROR_STOP on
\ir ../seed/names_starter.sql

create temp table before_ids as select id, name, gender, is_starter, meaning, blurb, origins, popularity from public.names;
do $$ begin
  assert (select count(*) from before_ids) = 305, 'starter seed should be 305 names';
  assert (select count(*) from before_ids where is_starter) = 32, 'starter seed should have 32 starters';
end $$;

\ir ../seed/names_import.sql

-- existing ids, starter flags and hand-written fields unchanged
do $$ begin
  assert (select count(*) from before_ids b join public.names n using (id)
          where n.name = b.name and n.gender = b.gender and n.is_starter = b.is_starter
            and n.meaning is not distinct from b.meaning and n.blurb is not distinct from b.blurb
            and n.origins = b.origins and n.popularity = b.popularity) = 305, 'existing rows changed';
  assert (select count(*) from public.names where is_starter) = 32, 'starter count changed';
  assert (select count(*) from public.names where gender = 'boy') >= 1000, 'default boy deck under 1,000';
  assert (select count(*) from public.names where gender = 'girl') >= 1000, 'default girl deck under 1,000';
  assert not exists (select 1 from public.names n where id not in (select id from before_ids) and meaning <> 'Meaning uncertain'), 'new names must default to Meaning uncertain';
  assert not exists (select 1 from public.names where name !~ '^[A-ZÀ-Þ][A-Za-zÀ-ÿ''-]{1,19}$'), 'bad name format';
  assert not exists (select 1 from public.names where origins <> '{}' and not (origins <@ array['English','Irish','Scottish','Welsh','French','Spanish','Italian','German','Scandinavian','Portuguese','Greek','Latin','Hebrew','Arabic','Indian','Japanese','African','Slavic','Celtic','Other'])), 'bad origin';
  assert exists (select 1 from public.name_market_popularity), 'no market rows';
end $$;

create temp table snap_names as select * from public.names;
create temp table snap_market as select * from public.name_market_popularity;
select count(*) as names_after_first_run from public.names \gset
select count(*) as market_rows_after_first_run from public.name_market_popularity \gset

\ir ../seed/names_import.sql

-- second run: identical tables (same ids, same rows, same values), no new identity values used
do $$ begin
  assert (select count(*) from public.names) = (select count(*) from snap_names), 'row count changed on re-run';
  assert not exists (select 1 from (select * from public.names except select * from snap_names) x), 'names changed on re-run';
  assert not exists (select 1 from (select * from snap_names except select * from public.names) x), 'names lost on re-run';
  assert not exists (select 1 from (select * from public.name_market_popularity except select * from snap_market) x), 'market rows changed on re-run';
  assert (select count(*) from public.name_market_popularity) = (select count(*) from snap_market), 'market row count changed on re-run';
end $$;
-- leave an empty names table for the tests that refuse to run on a populated one
truncate public.names restart identity cascade;
select 'names_import_test OK' as result;
