-- Tests for migration 20261129000000_pending_boost.sql (issue #7, part of #4).
-- Run on a scratch database with ALL migrations applied and NO name data, e.g. via
-- supabase/tests/run_local.sh. One transaction, rolled back at the end; any failed
-- assertion raises and aborts the run.
-- The batch checks are statistical (suggest_names is random by design), so each one runs many
-- batches and asserts a bound that holds on every batch, not an average that could wobble.
begin;

create function pg_temp.chk(p_ok boolean, p_msg text) returns void
language plpgsql as $$
begin
  if p_ok is not true then
    raise exception 'ASSERTION FAILED: %', p_msg;
  end if;
  perform set_config('t.n', (coalesce(nullif(current_setting('t.n', true), ''), '0')::int + 1)::text, true);
end $$;

do $$ begin
  if exists (select 1 from public.names) then
    raise exception 'Refusing to run: public.names is not empty (use a scratch database)';
  end if;
end $$;

-- A and B share nursery N1 (girl names, English origin, UK market). C and D share N2 (no filters).
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'a@t'), ('00000000-0000-0000-0000-0000000000b1', 'b@t'),
  ('00000000-0000-0000-0000-0000000000c1', 'c@t'), ('00000000-0000-0000-0000-0000000000d1', 'd@t');
insert into public.nurseries (id, invite_code, created_by, genders, origins, markets) values
  ('00000000-0000-0000-0000-00000000aaa1', 'BABY-PND1', '00000000-0000-0000-0000-0000000000a1', array['girl'], array['English'], array['UK']),
  ('00000000-0000-0000-0000-00000000aaa2', 'BABY-PND2', '00000000-0000-0000-0000-0000000000c1', default, default, default);
insert into public.nursery_members (nursery_id, user_id) values
  ('00000000-0000-0000-0000-00000000aaa1', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000aaa1', '00000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-00000000aaa2', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000aaa2', '00000000-0000-0000-0000-0000000000d1');

-- Every name is a two-syllable girl English name unless said otherwise; the tag tells the groups apart.
--   PB_L_1..20  tag likt    A likes all 20, C likes 14 then 15
--   PB_P_1..13  tag pendt   B likes 1..13 (Pending for A); D likes 1..12 (Pending for C); A dislikes 13
--   PB_O_1..60  tag othert  nobody swiped; 1..12 are starters
--   PB_B_1..6   tag pendt   boy names, liked by B (outside A's gender filter)
--   PB_I_1..6   tag pendt   Italian origin, liked by B (outside A's origin filter)
--   PB_M_1..6   tag pendt   popular only in Italy, liked by B (outside A's market filter)
insert into public.names (name, gender, origins, style_tags, syllables, popularity, is_starter)
select 'PB_L_' || i, 'girl', array['English'], array['likt'], 2, 50, false from generate_series(1, 20) i
union all select 'PB_P_' || i, 'girl', array['English'], array['pendt'], 2, 50, false from generate_series(1, 13) i
union all select 'PB_O_' || i, 'girl', array['English'], array['othert'], 2, 50, i <= 12 from generate_series(1, 60) i
union all select 'PB_B_' || i, 'boy', array['English'], array['pendt'], 2, 50, false from generate_series(1, 6) i
union all select 'PB_I_' || i, 'girl', array['Italian'], array['pendt'], 2, 50, false from generate_series(1, 6) i
union all select 'PB_M_' || i, 'girl', array['English'], array['pendt'], 2, 50, false from generate_series(1, 6) i;

insert into public.name_market_popularity (name_id, market, popularity)
select id, 'Italy', 40 from public.names where name like 'PB\_M\_%';
insert into public.name_market_popularity (name_id, market, popularity)
select id, 'UK', 40 from public.names where name like 'PB\_P\_%';

create function pg_temp.uid(p text) returns uuid language sql as $$
  select ('00000000-0000-0000-0000-0000000000' || p || '1')::uuid
$$;
create function pg_temp.swipe(p_user text, p_prefix text, p_from int, p_to int, p_liked boolean) returns void
language sql as $$
  insert into public.swipes (user_id, name_id, liked)
  select pg_temp.uid(p_user), n.id, p_liked from public.names n
  where n.name ~ ('^' || p_prefix || '_[0-9]+$')
    and substring(n.name from '[0-9]+$')::int between p_from and p_to;
$$;
-- One batch as a user: the names, in the order returned.
create function pg_temp.batch(p_user text, p_n int) returns table (pos bigint, id bigint, name text)
language plpgsql as $$
begin
  perform set_config('request.uid', pg_temp.uid(p_user)::text, true);
  return query select t.ordinality, t.id, t.name from public.suggest_names(p_n) with ordinality as t;
end $$;

create temp table obs (grp text, run int, pos int, pend boolean) on commit drop;

do $$ begin perform pg_temp.swipe('a', 'PB_L', 1, 20, true); end $$;
do $$ begin perform pg_temp.swipe('a', 'PB_P', 13, 13, false); end $$;
do $$ begin perform pg_temp.swipe('b', 'PB_P', 1, 13, true); end $$;
do $$ begin perform pg_temp.swipe('b', 'PB_B', 1, 6, true); end $$;
do $$ begin perform pg_temp.swipe('b', 'PB_I', 1, 6, true); end $$;
do $$ begin perform pg_temp.swipe('b', 'PB_M', 1, 6, true); end $$;
do $$ begin perform pg_temp.swipe('c', 'PB_L', 1, 14, true); end $$;
do $$ begin perform pg_temp.swipe('d', 'PB_P', 1, 12, true); end $$;

-- ---------------------------------------------------------------------------
-- Interface unchanged: same signature, same nine columns, nothing added to mark a card
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.chk(pg_get_function_result('public.suggest_names(int)'::regprocedure) =
    'TABLE(id bigint, name text, gender text, origins text[], meaning text, style_tags text[], syllables smallint, popularity integer, blurb text)',
    'suggest_names returns the same nine columns (no Pending marker)');
  perform pg_temp.chk(not has_function_privilege('anon', 'public.suggest_names(int)', 'execute'), 'anon still cannot suggest_names');
  perform pg_temp.chk(has_function_privilege('authenticated', 'public.suggest_names(int)', 'execute'), 'authenticated can suggest_names');
end $$;

-- ---------------------------------------------------------------------------
-- Boost share (A, 20 likes, batch of 10: 3 Pending slots, 2 random, 5 other taste).
-- Pending names score above everything else here, so without a cap they would take all 8
-- taste slots. With the boost they take exactly 3, and the random part can add a few more.
-- ---------------------------------------------------------------------------
do $$ declare r int; v_min int := 99; v_max int := 0; v_tot int := 0; v_c int; v_rows int; v_distinct int; v_bad int;
begin
  for r in 1..80 loop
    select count(*), count(distinct b.id), count(*) filter (where b.name like 'PB\_P\_%'),
           count(*) filter (where b.name ~ '^PB_(B|I|M)_' or b.name like 'PB\_L\_%' or b.name = 'PB_P_13')
      into v_rows, v_distinct, v_c, v_bad from pg_temp.batch('a', 10) b;
    perform pg_temp.chk(v_rows = 10, 'a batch of 10 returns 10 names');
    perform pg_temp.chk(v_distinct = v_rows, 'no duplicate names in a batch');
    perform pg_temp.chk(v_bad = 0, 'never a name A swiped, and never a Pending name outside the gender, origin or market filter');
    v_min := least(v_min, v_c); v_max := greatest(v_max, v_c); v_tot := v_tot + v_c;
  end loop;
  perform pg_temp.chk(v_min >= 3, 'every batch has at least 3 Pending names, 30% of 10 (min ' || v_min || ')');
  perform pg_temp.chk(v_max <= 5, 'Pending never exceeds its 3 slots by more than the random part can add (max ' || v_max || ')');
  perform pg_temp.chk(v_tot::numeric / 800 between 0.30 and 0.40, 'Pending share is about 30% over 80 batches (' || round(v_tot / 8.0, 1) || '%)');
end $$;

-- Pending cards are mixed in: their positions in the returned order are spread over the batch,
-- not clustered at one end. (Uniform over 0..9 has mean 4.5.)
do $$ declare r int; v_mean numeric;
begin
  for r in 1..120 loop
    insert into obs select 'pos', r, (b.pos - 1)::int, b.name like 'PB\_P\_%' from pg_temp.batch('a', 10) b;
  end loop;
  select avg(pos) into v_mean from obs where grp = 'pos' and pend;
  perform pg_temp.chk(v_mean between 3.5 and 5.5, 'Pending cards sit in the middle on average, no separate ordering (mean position ' || round(v_mean, 2) || ')');
  perform pg_temp.chk((select count(distinct pos) from obs where grp = 'pos' and pend) = 10, 'Pending cards turn up at every position 0..9');
  perform pg_temp.chk((select avg(pos) from obs where grp = 'pos' and not pend) between 3.5 and 5.5, 'other cards also average the middle');
end $$;

-- The partner sees the same behaviour (B has 31 likes; A's 20 likes are Pending for B).
do $$ declare r int; v_min int := 99; v_max int := 0; v_c int; v_bad int;
begin
  for r in 1..40 loop
    select count(*) filter (where b.name like 'PB\_L\_%'),
           count(*) filter (where b.name ~ '^PB_(B|I|M|P)_')
      into v_c, v_bad from pg_temp.batch('b', 10) b;
    perform pg_temp.chk(v_bad = 0, 'B is never offered a name B swiped');
    v_min := least(v_min, v_c); v_max := greatest(v_max, v_c);
  end loop;
  perform pg_temp.chk(v_min >= 3 and v_max <= 5, 'B also gets about 30% Pending (min ' || v_min || ', max ' || v_max || ')');
end $$;

-- Small and odd batch sizes still behave: never duplicates, never more than asked for.
do $$ declare v_n int; v_d int; r int; begin
  for v_n in 0..12 loop
    select count(*), count(distinct b.id) into r, v_d from pg_temp.batch('a', v_n) b;
    perform pg_temp.chk(r = v_n and v_d = r, 'batch of ' || v_n || ' returns ' || v_n || ' distinct names');
  end loop;
  select count(*) into r from pg_temp.batch('a', 1) b where b.name like 'PB\_P\_%';
  perform pg_temp.chk(r <= 1, 'a batch of 1 has no Pending slot');
end $$;

-- ---------------------------------------------------------------------------
-- Filters. With a huge batch every candidate comes back, so the returned set shows exactly
-- which names are eligible. A's nursery: girl, English, UK. 60 PB_O + PB_P_1..12 = 72.
-- ---------------------------------------------------------------------------
do $$ declare v_n int; v_b int; v_i int; v_m int; begin
  select count(*), count(*) filter (where b.name like 'PB\_B\_%'), count(*) filter (where b.name like 'PB\_I\_%'),
         count(*) filter (where b.name like 'PB\_M\_%') into v_n, v_b, v_i, v_m from pg_temp.batch('a', 500) b;
  perform pg_temp.chk(v_n = 72, 'all filters on: 72 eligible names');
  perform pg_temp.chk(v_b = 0, 'a boy name the partner liked is not eligible under a girl filter');
  perform pg_temp.chk(v_i = 0, 'an Italian name the partner liked is not eligible under an English filter');
  perform pg_temp.chk(v_m = 0, 'a name popular only in Italy is not eligible under a UK filter');

  -- Each filter alone: only its own group drops out.
  update public.nurseries set origins = '{}', markets = '{}' where invite_code = 'BABY-PND1';
  select count(*) filter (where b.name like 'PB\_B\_%'), count(*) filter (where b.name like 'PB\_I\_%'), count(*) filter (where b.name like 'PB\_M\_%')
    into v_b, v_i, v_m from pg_temp.batch('a', 500) b;
  perform pg_temp.chk((v_b, v_i, v_m) = (0, 6, 6), 'gender filter alone drops only the boy names');
  update public.nurseries set genders = array['boy', 'girl', 'neutral'], origins = array['English'] where invite_code = 'BABY-PND1';
  select count(*) filter (where b.name like 'PB\_B\_%'), count(*) filter (where b.name like 'PB\_I\_%'), count(*) filter (where b.name like 'PB\_M\_%')
    into v_b, v_i, v_m from pg_temp.batch('a', 500) b;
  perform pg_temp.chk((v_b, v_i, v_m) = (6, 0, 6), 'origin filter alone drops only the Italian names');
  update public.nurseries set origins = '{}', markets = array['UK'] where invite_code = 'BABY-PND1';
  select count(*) filter (where b.name like 'PB\_B\_%'), count(*) filter (where b.name like 'PB\_I\_%'), count(*) filter (where b.name like 'PB\_M\_%')
    into v_b, v_i, v_m from pg_temp.batch('a', 500) b;
  perform pg_temp.chk((v_b, v_i, v_m) = (6, 6, 0), 'market filter alone drops only the Italy-only names (Italian origin names have no market rows and pass)');

  -- Widened: all three groups are eligible again, and Pending names from them are boosted.
  update public.nurseries set genders = array['boy', 'girl', 'neutral'], origins = '{}', markets = '{}' where invite_code = 'BABY-PND1';
  select count(*), count(*) filter (where b.name like 'PB\_B\_%'), count(*) filter (where b.name like 'PB\_I\_%'), count(*) filter (where b.name like 'PB\_M\_%')
    into v_n, v_b, v_i, v_m from pg_temp.batch('a', 500) b;
  perform pg_temp.chk((v_n, v_b, v_i, v_m) = (90, 6, 6, 6), 'widening the filters makes the filtered Pending names eligible again');
end $$;

do $$ declare r int; v_min int := 99; v_max int := 0; v_c int; begin
  for r in 1..60 loop
    select count(*) filter (where b.name ~ '^PB_(P|B|I|M)_') into v_c from pg_temp.batch('a', 10) b;
    v_min := least(v_min, v_c); v_max := greatest(v_max, v_c);
  end loop;
  perform pg_temp.chk(v_min >= 3 and v_max <= 5, 'with wide filters the boost still gives about 30% (min ' || v_min || ', max ' || v_max || ')');
  update public.nurseries set genders = array['girl'], origins = array['English'], markets = array['UK'] where invite_code = 'BABY-PND1';
end $$;

-- ---------------------------------------------------------------------------
-- No boost under 15 likes (C: 14 likes; D: 12 likes), boost from exactly 15.
-- The starter deck is 12 starters, so a batch of 10 is all starters.
-- ---------------------------------------------------------------------------
do $$ declare r int; v_p int; v_ns int; v_min int := 99; begin
  for r in 1..30 loop
    select count(*) filter (where b.name like 'PB\_P\_%'), count(*) filter (where b.name not like 'PB\_O\_%')
      into v_p, v_ns from pg_temp.batch('c', 10) b;
    perform pg_temp.chk(v_p = 0, 'C has 14 likes: no Pending names (D liked PB_P_1..12)');
    perform pg_temp.chk(v_ns = 0, 'C has 14 likes: the batch is the starter deck');
    select count(*) filter (where b.name like 'PB\_L\_%') into v_p from pg_temp.batch('d', 10) b;
    perform pg_temp.chk(v_p = 0, 'D has 12 likes: no Pending names (C liked PB_L_1..14)');
  end loop;
  perform pg_temp.chk((select count(*) from public.swipes where user_id = pg_temp.uid('c') and liked) = 14, 'C has exactly 14 likes');

  perform pg_temp.swipe('c', 'PB_L', 15, 15, true);
  perform pg_temp.chk((select count(*) from public.swipes where user_id = pg_temp.uid('c') and liked) = 15, 'C now has exactly 15 likes');
  for r in 1..30 loop
    select count(*) filter (where b.name like 'PB\_P\_%') into v_p from pg_temp.batch('c', 10) b;
    v_min := least(v_min, v_p);
  end loop;
  perform pg_temp.chk(v_min >= 3, 'at 15 likes the boost starts: at least 3 Pending names in every batch (min ' || v_min || ')');
end $$;

do $$ begin raise notice 'ALL % ASSERTIONS PASSED', current_setting('t.n'); end $$;
rollback;
