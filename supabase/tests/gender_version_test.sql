-- Tests for migration 20261129000200_hide_other_gender_version.sql (issue #9, part of #4).
-- Run on a scratch database with ALL migrations applied and NO name data, e.g. via
-- supabase/tests/run_local.sh. One transaction, rolled back at the end; any failed
-- assertion raises and aborts the run.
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

-- N1: P and Q, two genders allowed (boy, girl), P has few swipes so P gets the starter deck.
-- N2: R and S, all three genders, R has 17 likes so R gets the taste-ranked deck.
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'p@t'), ('00000000-0000-0000-0000-0000000000b1', 'q@t'),
  ('00000000-0000-0000-0000-0000000000c1', 'r@t'), ('00000000-0000-0000-0000-0000000000d1', 's@t');
insert into public.nurseries (id, invite_code, created_by, genders) values
  ('00000000-0000-0000-0000-00000000aaa1', 'BABY-GV01', '00000000-0000-0000-0000-0000000000a1', array['boy', 'girl']),
  ('00000000-0000-0000-0000-00000000aaa2', 'BABY-GV02', '00000000-0000-0000-0000-0000000000c1', array['boy', 'girl', 'neutral']);
insert into public.nursery_members (nursery_id, user_id) values
  ('00000000-0000-0000-0000-00000000aaa1', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000aaa1', '00000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-00000000aaa2', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000aaa2', '00000000-0000-0000-0000-0000000000d1');

-- Pairs that are one Name once folded, a respelling pair that is not, and filler names.
insert into public.names (name, gender, origins, style_tags, syllables, popularity, is_starter) values
  ('Charlie', 'boy',     array['English'],      array['classic'], 2, 50, true),
  ('Charlie', 'girl',    array['English'],      array['classic'], 2, 50, true),
  ('Charlie', 'neutral', array['English'],      array['classic'], 2, 50, true),
  ('Søren',   'boy',     array['Scandinavian'], array['classic'], 2, 50, true),
  ('Soren',   'girl',    array['Scandinavian'], array['classic'], 2, 50, true),
  ('Zoë',     'girl',    array['Greek'],        array['classic'], 2, 50, true),
  ('Zoe',     'boy',     array['Greek'],        array['classic'], 2, 50, true),
  ('ÉLODIE',  'girl',    array['French'],       array['classic'], 3, 50, true),
  ('Elodie',  'boy',     array['French'],       array['classic'], 3, 50, true),
  ('Sofia',   'girl',    array['Italian'],      array['classic'], 3, 50, true),
  ('Sophia',  'girl',    array['Greek'],        array['classic'], 3, 50, true);
insert into public.names (name, gender, origins, style_tags, syllables, popularity)
select 'GV_F_' || i, 'girl', array['English'], array['filler'], 2, 50 from generate_series(1, 20) i;
insert into public.names (name, gender, origins, style_tags, syllables, popularity)
select 'GV_PC_' || i, 'girl', array['English'], array['filler'], 2, 50 from generate_series(1, 6) i;

create function pg_temp.nid(p_name text, p_gender text) returns bigint language sql as $$
  select id from public.names where name = p_name and gender = p_gender
$$;
create function pg_temp.swipe(p_user text, p_name text, p_gender text, p_liked boolean) returns void
language sql as $$
  insert into public.swipes (user_id, name_id, liked)
  values (('00000000-0000-0000-0000-0000000000' || p_user || '1')::uuid, pg_temp.nid(p_name, p_gender), p_liked);
$$;
create function pg_temp.batch(p_user text, p_n int) returns table (id bigint, name text, gender text)
language plpgsql as $$
begin
  perform set_config('request.uid', ('00000000-0000-0000-0000-0000000000' || p_user || '1'), true);
  return query select t.id, t.name, t.gender from public.suggest_names(p_n) as t;
end $$;
create function pg_temp.offered(p_user text, p_name text, p_gender text) returns boolean language sql as $$
  select exists (select 1 from pg_temp.batch(p_user, 500) b where b.name = p_name and b.gender = p_gender)
$$;

-- ---------------------------------------------------------------------------
-- The folding helper
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.chk(public.fold_name('Søren') = 'soren', 'Søren folds to soren');
  perform pg_temp.chk(public.fold_name('Zoë') = public.fold_name('ZOE'), 'Zoë and ZOE fold to the same text');
  perform pg_temp.chk(public.fold_name('ÉLODIE') = public.fold_name('Elodie'), 'ÉLODIE and Elodie fold to the same text');
  perform pg_temp.chk(public.fold_name('Sofia') <> public.fold_name('Sophia'), 'respellings Sofia and Sophia stay separate');
  perform pg_temp.chk(not has_function_privilege('authenticated', 'public.fold_name(text)', 'execute'), 'fold_name is internal (authenticated cannot call it)');
  perform pg_temp.chk(not has_function_privilege('anon', 'public.fold_name(text)', 'execute'), 'fold_name is internal (anon cannot call it)');
  perform pg_temp.chk(pg_get_function_result('public.suggest_names(int)'::regprocedure) =
    'TABLE(id bigint, name text, gender text, origins text[], meaning text, style_tags text[], syllables smallint, popularity integer, blurb text)',
    'suggest_names returns the same nine columns');
end $$;

-- ---------------------------------------------------------------------------
-- Before any swipe, every version is offered (N1 allows boy and girl, so not the neutral one).
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.chk((select count(*) from pg_temp.batch('a', 500)) = 10 + 20 + 6, 'P starts with every boy and girl name: 36 names (Charlie neutral is outside the filter)');
  perform pg_temp.chk(pg_temp.offered('a', 'Charlie', 'boy') and pg_temp.offered('a', 'Charlie', 'girl'), 'both Charlie versions are offered before any swipe');
end $$;

-- ---------------------------------------------------------------------------
-- Starter deck (P has 5 swipes). Mixed likes and dislikes, both directions, accents, case.
-- ---------------------------------------------------------------------------
do $$ declare r int; v_ids bigint[]; begin
  perform pg_temp.swipe('a', 'Charlie', 'boy', true);
  perform pg_temp.swipe('a', 'Søren', 'boy', false);
  perform pg_temp.swipe('a', 'Zoe', 'boy', true);
  perform pg_temp.swipe('a', 'ÉLODIE', 'girl', true);
  perform pg_temp.swipe('a', 'Sofia', 'girl', true);

  perform pg_temp.chk(not pg_temp.offered('a', 'Charlie', 'girl'), 'P swiped Charlie (boy): Charlie (girl) is not offered');
  perform pg_temp.chk(not pg_temp.offered('a', 'Charlie', 'boy'), 'P swiped Charlie (boy): it is not offered again either');
  perform pg_temp.chk(not pg_temp.offered('a', 'Soren', 'girl'), 'P disliked Søren (boy): Soren (girl) is not offered (accent folded, dislike counts)');
  perform pg_temp.chk(not pg_temp.offered('a', 'Zoë', 'girl'), 'P swiped Zoe (boy): Zoë (girl) is not offered (accent folded the other way)');
  perform pg_temp.chk(not pg_temp.offered('a', 'Elodie', 'boy'), 'P swiped ÉLODIE (girl): Elodie (boy) is not offered (accents and case folded)');
  perform pg_temp.chk(pg_temp.offered('a', 'Sophia', 'girl'), 'P swiped Sofia: the respelling Sophia is still a separate Name and is offered');
  perform pg_temp.chk((select count(*) from pg_temp.batch('a', 500)) = 36 - 5 - 4, 'P is offered exactly the 27 names left: 36 minus 5 swiped minus 4 other-gender versions');

  -- Small batches in the starter deck never include a hidden version either.
  for r in 1..30 loop
    select array_agg(b.id) into v_ids from pg_temp.batch('a', 12) b;
    perform pg_temp.chk(not (v_ids && array[pg_temp.nid('Charlie', 'girl'), pg_temp.nid('Soren', 'girl'),
                                            pg_temp.nid('Zoë', 'girl'), pg_temp.nid('Elodie', 'boy')]),
                        'a starter batch never holds the other gender version of a swiped name');
    perform pg_temp.chk(cardinality(v_ids) = (select count(distinct x) from unnest(v_ids) x), 'no duplicates in a starter batch');
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- A Match needs the same Name: Q likes Charlie (girl), P liked Charlie (boy): no match.
-- Only the caller's own swipes hide names, so Q's partner swipes do not hide anything from Q.
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.chk(pg_temp.offered('b', 'Charlie', 'girl') and pg_temp.offered('b', 'Charlie', 'boy'),
                      'P''s swipes do not hide anything from the partner Q');
  perform pg_temp.swipe('b', 'Charlie', 'girl', true);
  perform pg_temp.chk((select count(*) from public.matches) = 0, 'Charlie (boy) and Charlie (girl) never match each other');
  perform pg_temp.chk(not pg_temp.offered('b', 'Charlie', 'boy'), 'Q swiped Charlie (girl): Charlie (boy) is not offered to Q');
  perform pg_temp.swipe('b', 'Zoë', 'girl', true);
  perform pg_temp.chk((select count(*) from public.matches) = 0, 'Zoe (boy, P) and Zoë (girl, Q) do not match either');
  -- the same Name still matches: both like Sophia
  perform pg_temp.swipe('a', 'Sophia', 'girl', true);
  perform pg_temp.swipe('b', 'Sophia', 'girl', true);
  perform pg_temp.chk((select count(*) from public.matches m join public.names n on n.id = m.name_id where n.name = 'Sophia') = 1,
                      'both liking the same Name is still a Match');
end $$;

-- ---------------------------------------------------------------------------
-- Taste-ranked deck (R has 17 likes). S liked Charlie (girl) and Charlie (neutral), so they
-- are Pending for R, and S liked six control names that stay Pending and stay boosted.
-- R swiped Charlie (boy), so neither other version may be offered, boosted or not.
-- ---------------------------------------------------------------------------
do $$ declare r int; v_hidden int; v_ctl int; v_min int := 99; v_rows int; v_distinct int; begin
  insert into public.swipes (user_id, name_id, liked)
  select '00000000-0000-0000-0000-0000000000c1', id, true from public.names where name like 'GV\_F\_%' and (substring(name from '[0-9]+$'))::int <= 16;
  perform pg_temp.swipe('c', 'Charlie', 'boy', true);
  perform pg_temp.swipe('c', 'Soren', 'girl', false);
  perform pg_temp.swipe('d', 'Charlie', 'girl', true);
  perform pg_temp.swipe('d', 'Charlie', 'neutral', true);
  insert into public.swipes (user_id, name_id, liked)
  select '00000000-0000-0000-0000-0000000000d1', id, true from public.names where name like 'GV\_PC\_%';
  perform pg_temp.chk((select count(*) from public.swipes where user_id = '00000000-0000-0000-0000-0000000000c1' and liked) = 17, 'R has 17 likes');
  perform pg_temp.chk((select count(*) from public.matches m where m.nursery_id = '00000000-0000-0000-0000-00000000aaa2') = 0, 'no matches in the second nursery');

  perform pg_temp.chk(not pg_temp.offered('c', 'Charlie', 'girl') and not pg_temp.offered('c', 'Charlie', 'neutral'),
                      'R swiped Charlie (boy): neither other version is offered, in a nursery that allows three genders');
  perform pg_temp.chk(not pg_temp.offered('c', 'Søren', 'boy'), 'R disliked Soren (girl): Søren (boy) is not offered');
  perform pg_temp.chk(pg_temp.offered('c', 'Zoë', 'girl') and pg_temp.offered('c', 'Sofia', 'girl') and pg_temp.offered('c', 'Sophia', 'girl'),
                      'unrelated names are still offered');

  for r in 1..60 loop
    select count(*), count(distinct b.id),
           count(*) filter (where b.name = 'Charlie' and b.gender <> 'boy' or b.name = 'Søren'),
           count(*) filter (where b.name like 'GV\_PC\_%')
      into v_rows, v_distinct, v_hidden, v_ctl from pg_temp.batch('c', 10) b;
    perform pg_temp.chk(v_rows = 10 and v_distinct = 10, 'a taste batch has 10 distinct names');
    perform pg_temp.chk(v_hidden = 0, 'a Pending name that is the other gender version of a swiped name is never offered');
    v_min := least(v_min, v_ctl);
  end loop;
  perform pg_temp.chk(v_min >= 3, 'the Pending boost still works for the other Pending names (min ' || v_min || ' of 10)');
end $$;

-- The partner S swiped two versions of Charlie, so S is not offered the third.
do $$ begin
  perform pg_temp.chk(pg_temp.offered('d', 'Charlie', 'boy') = false, 'S swiped Charlie (girl) and (neutral): Charlie (boy) is not offered to S');
end $$;

do $$ begin raise notice 'ALL % ASSERTIONS PASSED', current_setting('t.n'); end $$;
rollback;
