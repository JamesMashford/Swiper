-- Tests for migration 20261222000000_starter_per_market.sql (issue #14).
-- Loads the real seeds (starters, import, per-market starter sets) into an EMPTY scratch database
-- (supabase/tests/run_local.sh), checks the sets, and checks what suggest_names serves.
-- Leaves the names table empty at the end, like names_import_test.sql.
\set ON_ERROR_STOP on
\ir ../seed/names_starter.sql
\ir ../seed/names_import.sql
create temp table existing_starters as select id from public.names where is_starter;
\ir ../seed/starter_markets.sql

begin;

create function pg_temp.chk(p_ok boolean, p_msg text) returns void
language plpgsql as $$
begin
  if p_ok is not true then raise exception 'ASSERTION FAILED: %', p_msg; end if;
  perform set_config('t.n', (coalesce(nullif(current_setting('t.n', true), ''), '0')::int + 1)::text, true);
end $$;

-- ---------------------------------------------------------------------------
-- The sets
-- ---------------------------------------------------------------------------
select pg_temp.chk((select count(*) from public.markets) = 5, 'five markets');
select pg_temp.chk((select count(distinct market) from public.starter_market) = 5, 'every market has a starter set');
select pg_temp.chk(not exists (select 1 from (select market, count(*) c from public.starter_market group by market) x where c < 25 or c > 35), 'each set is about 30 names (25 to 35)');
select pg_temp.chk(not exists (
  select 1 from public.starter_market sm
  where not exists (select 1 from public.name_market_popularity p where p.name_id = sm.name_id and p.market = sm.market)), 'every starter belongs to its market (has a market row there)');
select pg_temp.chk(not exists (select 1 from (select market, count(distinct n.gender) g from public.starter_market sm join public.names n on n.id = sm.name_id group by market) x where g < 2), 'each set spans at least two genders');
select pg_temp.chk(not exists (select 1 from (select market, count(*) c from public.starter_market sm join public.names n on n.id = sm.name_id where n.gender = 'boy' group by market) x where c < 8), 'each set has at least 8 boys');
select pg_temp.chk(not exists (select 1 from (select market, count(*) c from public.starter_market sm join public.names n on n.id = sm.name_id where n.gender = 'girl' group by market) x where c < 8), 'each set has at least 8 girls');
select pg_temp.chk(not exists (select 1 from (select market, count(distinct o) c from public.starter_market sm join public.names n on n.id = sm.name_id, unnest(n.origins) o group by market) x where c < 6), 'each set spans at least 6 origins');
select pg_temp.chk(not exists (select 1 from (select market, count(distinct t) c from public.starter_market sm join public.names n on n.id = sm.name_id, unnest(n.style_tags) t group by market) x where c < 8), 'each set spans at least 8 styles');
select pg_temp.chk((select count(*) from public.names where is_starter) = (select count(distinct name_id) from public.starter_market), 'is_starter is true exactly for names in some set');
select pg_temp.chk((select count(*) from existing_starters) = 32, 'there were 32 starters before the sets were loaded');
select pg_temp.chk((select count(*) from existing_starters e join public.names n using (id) where n.is_starter) = 32, 'the 32 existing starters keep their flag');
select pg_temp.chk(not exists (select 1 from existing_starters e where not exists (select 1 from public.starter_market sm where sm.name_id = e.id)), 'every existing starter is in at least one set');
select pg_temp.chk((select count(*) from (select array_agg(name_id order by name_id) a from public.starter_market group by market) x group by a having count(*) > 1) is null, 'no two markets have the same set');

-- Idempotent: loading the sets again changes nothing.
create temp table sm_before as select * from public.starter_market;
create temp table starters_before as select id from public.names where is_starter;
commit;
\ir ../seed/starter_markets.sql
begin;
select pg_temp.chk((select count(*) from public.starter_market) = (select count(*) from sm_before), 'second load adds no rows');
select pg_temp.chk((select count(*) from public.names where is_starter) = (select count(*) from starters_before), 'second load flags nothing new');

-- ---------------------------------------------------------------------------
-- What suggest_names serves
-- ---------------------------------------------------------------------------
-- Nurseries (two partners each; the caller is the first):
--   S_UK (UK), S_IT (Italy), S_BR (Brazil), S_UKIT (UK + Italy), S_ALL (no market filter),
--   S_GIRL (UK, girls only, Irish or English), S_PEND (UK, partner has liked lots of non-starters).
insert into auth.users (id, email)
select ('00000000-0000-0000-0000-0000000000' || lpad(i::text, 2, '0'))::uuid, 'u' || i || '@t' from generate_series(1, 14) i;
insert into public.nurseries (id, invite_code, created_by, genders, origins, markets) values
  ('00000000-0000-0000-0000-00000000aa01', 'BABY-S0001', '00000000-0000-0000-0000-000000000001', '{boy,girl,neutral}', '{}', '{UK}'),
  ('00000000-0000-0000-0000-00000000aa02', 'BABY-S0002', '00000000-0000-0000-0000-000000000003', '{boy,girl,neutral}', '{}', '{Italy}'),
  ('00000000-0000-0000-0000-00000000aa03', 'BABY-S0003', '00000000-0000-0000-0000-000000000005', '{boy,girl,neutral}', '{}', '{Brazil}'),
  ('00000000-0000-0000-0000-00000000aa04', 'BABY-S0004', '00000000-0000-0000-0000-000000000007', '{boy,girl,neutral}', '{}', '{UK,Italy}'),
  ('00000000-0000-0000-0000-00000000aa05', 'BABY-S0005', '00000000-0000-0000-0000-000000000009', '{boy,girl,neutral}', '{}', '{}'),
  ('00000000-0000-0000-0000-00000000aa06', 'BABY-S0006', '00000000-0000-0000-0000-000000000011', '{girl}', '{English,Irish}', '{UK}'),
  ('00000000-0000-0000-0000-00000000aa07', 'BABY-S0007', '00000000-0000-0000-0000-000000000013', '{boy,girl,neutral}', '{}', '{UK}');
insert into public.nursery_members (nursery_id, user_id)
select ('00000000-0000-0000-0000-00000000aa0' || ((i + 1) / 2))::uuid, ('00000000-0000-0000-0000-0000000000' || lpad(i::text, 2, '0'))::uuid from generate_series(1, 14) i;

-- Deal n starter cards to user u (no swipes yet), as the app would.
create function pg_temp.deal(u int, n int) returns table (id bigint) language plpgsql as $$
begin
  perform set_config('request.uid', ('00000000-0000-0000-0000-0000000000' || lpad(u::text, 2, '0')), true);
  return query select s.id from public.suggest_names(n) s;
end $$;
create function pg_temp.set_of(m text) returns table (id bigint) language sql as $$ select name_id from public.starter_market where market = m $$;

-- Single market: the first cards are exactly that market's set, nothing from elsewhere.
do $$ declare m text; u int; v_set bigint[]; v_got bigint[]; v_n int; begin
  for m, u in select * from (values ('UK', 1), ('Italy', 3), ('Brazil', 5)) x(m, u) loop
    select array_agg(id order by id), count(*) into v_set, v_n from pg_temp.set_of(m);
    select array_agg(id order by id) into v_got from (select id from pg_temp.deal(u, v_n)) d;
    perform pg_temp.chk(v_got = v_set, 'single market ' || m || ': the first ' || v_n || ' cards are exactly its starter set');
  end loop;
end $$;
-- And none of the first 60 cards for a one-market nursery is a starter of another market only.
do $$ declare v_bad int; begin
  select count(*) into v_bad from pg_temp.deal(5, 60) d
   where exists (select 1 from public.starter_market sm where sm.name_id = d.id and sm.market <> 'Brazil')
     and not exists (select 1 from public.starter_market sm where sm.name_id = d.id and sm.market = 'Brazil');
  perform pg_temp.chk(v_bad = 0, 'a Brazil-only nursery is never served another market''s starter');
end $$;

-- Several markets: the union of their sets, dealt one market after another.
do $$ declare v_set bigint[]; v_got bigint[]; v_n int; v_uk int; v_it int; begin
  select array_agg(distinct id order by id), count(distinct id) into v_set, v_n from (select id from pg_temp.set_of('UK') union all select id from pg_temp.set_of('Italy')) x;
  select array_agg(id order by id) into v_got from (select id from pg_temp.deal(7, v_n)) d;
  perform pg_temp.chk(v_got = v_set, 'UK + Italy nursery: the first cards are exactly the union of the two sets');
  -- Round robin: among the first 4 cards there is at least one from each market's set.
  select count(*) filter (where d.id in (select id from pg_temp.set_of('UK'))),
         count(*) filter (where d.id in (select id from pg_temp.set_of('Italy')))
    into v_uk, v_it from (select id from pg_temp.deal(7, 4)) d;
  perform pg_temp.chk(v_uk >= 1 and v_it >= 1, 'UK + Italy nursery: the first 4 cards draw from both sets (UK ' || v_uk || ', Italy ' || v_it || ')');
end $$;

-- No market filter: all five sets.
do $$ declare v_set bigint[]; v_got bigint[]; v_n int; begin
  select array_agg(distinct name_id order by name_id), count(distinct name_id) into v_set, v_n from public.starter_market;
  select array_agg(id order by id) into v_got from (select id from pg_temp.deal(9, v_n)) d;
  perform pg_temp.chk(v_got = v_set, 'no market filter: the first cards are exactly the union of all five sets');
end $$;

-- Other filters still apply inside the starter deck: girls only, English or Irish.
do $$ declare v_bad int; v_n int; begin
  select count(*) into v_n from pg_temp.deal(11, 30);
  select count(*) into v_bad from pg_temp.deal(11, 30) d join public.names n on n.id = d.id
   where n.gender <> 'girl' or not (n.origins && array['English', 'Irish']);
  perform pg_temp.chk(v_n = 30 and v_bad = 0, 'gender and origin filters apply to the starter deck (served ' || v_n || ', outside filters ' || v_bad || ')');
  -- Of the UK starters that fit the filters (k of them), the first k cards are exactly those.
  select count(*) into v_n from pg_temp.set_of('UK') s join public.names n on n.id = s.id where n.gender = 'girl' and n.origins && array['English', 'Irish'];
  perform pg_temp.chk(v_n >= 1, 'some UK starters fit the girls + English/Irish filters (' || v_n || ')');
  select count(*) into v_bad from (select id from pg_temp.deal(11, v_n)) d where d.id not in (select id from pg_temp.set_of('UK'));
  perform pg_temp.chk(v_bad = 0, 'the first cards of a filtered UK nursery are the UK starters that fit the filters');
end $$;

-- Fixed and never repeated: swipe the first 10, the next 10 share none of them; swiping every
-- starter leaves only non-starters, still never a repeat.
do $$ declare v_dup int; v_u uuid := '00000000-0000-0000-0000-000000000001'; v_left int; v_starter_left int; begin
  create temp table first10 on commit drop as select id from pg_temp.deal(1, 10);
  insert into public.swipes (user_id, name_id, liked) select v_u, id, false from first10;
  select count(*) into v_dup from pg_temp.deal(1, 30) d join first10 f using (id);
  perform pg_temp.chk(v_dup = 0, 'no name is offered twice to the same partner');
  insert into public.swipes (user_id, name_id, liked)
    select v_u, sm.name_id, false from public.starter_market sm
    where sm.market = 'UK' and not exists (select 1 from public.swipes s where s.user_id = v_u and s.name_id = sm.name_id);
  select count(*), count(*) filter (where d.id in (select id from pg_temp.set_of('UK'))) into v_left, v_starter_left from pg_temp.deal(1, 25) d;
  perform pg_temp.chk(v_left = 25 and v_starter_left = 0, 'once the UK starters are all swiped the deck carries on with other names (' || v_left || ' served, ' || v_starter_left || ' starters)');
end $$;

-- The Pending boost is not used before 15 likes: the partner likes 40 non-starter UK names,
-- yet none of them is served to someone with no likes.
do $$ declare v_bad int; v_p uuid := '00000000-0000-0000-0000-000000000014'; begin
  insert into public.swipes (user_id, name_id, liked)
    select v_p, n.id, true from public.names n
    where not n.is_starter and exists (select 1 from public.name_market_popularity pm where pm.name_id = n.id and pm.market = 'UK') order by n.id limit 40;
  select count(*) into v_bad from pg_temp.deal(13, 30) d where d.id in (select name_id from public.swipes where user_id = v_p);
  perform pg_temp.chk(v_bad = 0, 'no Pending boost in the starter deck (' || v_bad || ' partner-liked names served)');
end $$;

-- An older database: starters with no set are served first, as before.
do $$ declare v_bad int; begin
  delete from public.starter_market;
  select count(*) into v_bad from pg_temp.deal(9, 20) d join public.names n on n.id = d.id where not n.is_starter;
  perform pg_temp.chk(v_bad = 0, 'with no sets loaded, flagged starters are still served first');
end $$;

select 'starter_market_test OK (' || current_setting('t.n') || ' assertions)' as result;
rollback;
-- leave an empty names table for the tests that refuse to run on a populated one
truncate public.names restart identity cascade;
