-- Tests for migration 20261129000100_rejected_signal.sql (issue #8, part of #4).
-- Run on a scratch database with ALL migrations applied and NO name data, e.g. via
-- supabase/tests/run_local.sh. One transaction, rolled back at the end; any failed
-- assertion raises and aborts the run.
--
-- How the ranking is observed: a batch of 3 has no random part (it only starts at 5), so
-- suggest_names(3) returns the three best-scoring candidates. Each scenario leaves exactly
-- two groups of candidates, one the Rejected signal pushes down and one it does not, and
-- checks which group comes back. Against the old function the two groups tie, so the test
-- fails there.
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

-- Attribute values per dimension: base names, the group the Rejected names share ("rv"),
-- and the group the own-dislike-only names share ("ov"). Only the named dimension differs.
create function pg_temp.attrs(p_dim text, p_which text)
returns table (gender text, origin text, syl smallint, tag text) language sql as $$
  select case when p_dim = 'gender'    and p_which = 'rv' then 'boy'
              when p_dim = 'gender'    and p_which = 'ov' then 'neutral' else 'girl' end,
         case when p_dim = 'origin'    and p_which = 'rv' then 'Greek'
              when p_dim = 'origin'    and p_which = 'ov' then 'Latin' else 'English' end,
         (case when p_dim = 'syllables' and p_which = 'rv' then 4
               when p_dim = 'syllables' and p_which = 'ov' then 1 else 2 end)::smallint,
         case when p_dim = 'tag'       and p_which = 'rv' then 'rt'
              when p_dim = 'tag'       and p_which = 'ov' then 'ot' else 'neut' end;
$$;

-- Insert count names named <prefix>_<i> with the attributes of p_which.
create function pg_temp.mknames(p_prefix text, p_count int, p_dim text, p_which text) returns void
language sql as $$
  insert into public.names (name, gender, origins, style_tags, syllables, popularity)
  select p_prefix || '_' || i, a.gender, array[a.origin], array[a.tag], a.syl, 50
  from generate_series(1, p_count) i, pg_temp.attrs(p_dim, p_which) a;
$$;

create function pg_temp.swipe(p_user uuid, p_prefix text, p_liked boolean) returns void
language sql as $$
  insert into public.swipes (user_id, name_id, liked)
  select p_user, n.id, p_liked from public.names n where n.name like p_prefix || '\_%';
$$;

-- A nursery of two users, returned as (u1, u2).
create function pg_temp.mknursery(p_code text, out u1 uuid, out u2 uuid) language plpgsql as $$
declare v_n uuid := gen_random_uuid();
begin
  u1 := gen_random_uuid(); u2 := gen_random_uuid();
  insert into auth.users (id, email) values (u1, p_code || '1@t'), (u2, p_code || '2@t');
  insert into public.nurseries (id, invite_code, created_by) values (v_n, p_code, u1);
  insert into public.nursery_members (nursery_id, user_id) values (v_n, u1), (v_n, u2);
end $$;

create function pg_temp.batch(p_user uuid, p_n int) returns table (id bigint, name text)
language plpgsql as $$
begin
  perform set_config('request.uid', p_user::text, true);
  return query select t.id, t.name from public.suggest_names(p_n) as t;
end $$;

-- 16 names both partners like, so both have 15+ likes and the taste ranking is on.
create function pg_temp.likes(p_code text, p_u1 uuid, p_u2 uuid) returns void language plpgsql as $$
begin
  insert into public.names (name, gender, origins, style_tags, syllables, popularity)
  select p_code || 'L_' || i, 'girl', array['English'], array['likt'], 2, 50 from generate_series(1, 16) i;
  perform pg_temp.swipe(p_u1, p_code || 'L', true);
  perform pg_temp.swipe(p_u2, p_code || 'L', true);
end $$;

-- ---------------------------------------------------------------------------
-- Rejected lowers the score of similar names, for both partners, per signal:
-- tag, origin, gender, syllables. The own-dislike-only group (X) is pushed down by -1 per
-- name; the Rejected group (R, both disliked) by -3. Candidates CO match X, CR match R.
-- Run twice per dimension, with the own-dislike partner first and second.
-- ---------------------------------------------------------------------------
do $$ declare
  v_dim text; v_flip boolean; v_code text; v_u1 uuid; v_u2 uuid; v_dis uuid; v_oth uuid; r int; v_co int; v_cr int; v_rows int; v_who uuid;
begin
  foreach v_dim in array array['tag', 'origin', 'gender', 'syllables'] loop
    foreach v_flip in array array[false, true] loop
      v_code := 'RJ' || substr(v_dim, 1, 2) || case when v_flip then 'b' else 'a' end;
      delete from public.names;  -- names are global: each scenario starts with an empty deck
      select u1, u2 into v_u1, v_u2 from pg_temp.mknursery('BABY-' || v_code);
      perform pg_temp.likes(v_code, v_u1, v_u2);
      v_dis := case when v_flip then v_u2 else v_u1 end;
      v_oth := case when v_flip then v_u1 else v_u2 end;
      perform pg_temp.mknames(v_code || 'R', 2, v_dim, 'rv');   -- both dislike: Rejected
      perform pg_temp.mknames(v_code || 'X', 2, v_dim, 'ov');   -- only v_dis dislikes
      perform pg_temp.mknames(v_code || 'CR', 3, v_dim, 'rv');  -- candidates like R
      perform pg_temp.mknames(v_code || 'CO', 3, v_dim, 'ov');  -- candidates like X
      perform pg_temp.swipe(v_u1, v_code || 'R', false);
      perform pg_temp.swipe(v_u2, v_code || 'R', false);
      perform pg_temp.swipe(v_dis, v_code || 'X', false);

      foreach v_who in array array[v_dis, v_oth] loop
        for r in 1..15 loop
          select count(*), count(*) filter (where b.name like v_code || 'CO\_%'),
                 count(*) filter (where b.name like v_code || 'CR\_%')
            into v_rows, v_co, v_cr from pg_temp.batch(v_who, 3) b;
          if v_who = v_dis then
            -- X is swiped for this partner, so the pool is CO (not Rejected) and CR (Rejected).
            perform pg_temp.chk(v_rows = 3 and v_co = 3,
              'Rejected names rank below own-dislike-only names, by ' || v_dim || ', for the partner whose dislike came on its own (' || v_co || ' of 3 from CO)');
          else
            -- X is still unseen for this partner (it adds nothing for them) and fills 2 slots;
            -- the Rejected group must never be among the top 3.
            perform pg_temp.chk(v_rows = 3 and v_cr = 0,
              'Rejected names rank last, by ' || v_dim || ', for the other partner too (' || v_cr || ' of 3 from CR)');
          end if;
        end loop;
      end loop;
    end loop;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Split adds nothing to the other partner's profile.
--   S_*: u1 dislikes, u2 likes (tag splt)      CS: candidates with tag splt
--   T_*: u1 likes, u2 dislikes (tag splt2)     CT: candidates with tag splt2
--   Z:   candidates with a tag nobody swiped
-- u2's profile: splt +1 (own like only), splt2 -1 + 1 (own dislike, partner like) = 0.
-- If u1's dislike of S counted against u2, CS would drop to 0 and stop beating CT and Z.
-- u1's profile is the mirror image: CT must beat the rest.
-- ---------------------------------------------------------------------------
do $$ declare v_u1 uuid; v_u2 uuid; r int; v_a int; v_b int; begin
  delete from public.names;
  select u1, u2 into v_u1, v_u2 from pg_temp.mknursery('BABY-RJSPLIT');
  perform pg_temp.likes('RJSP', v_u1, v_u2);
  insert into public.names (name, gender, origins, style_tags, syllables, popularity)
  select 'RJSPS_' || i, 'girl', array['English'], array['splt'], 2, 50 from generate_series(1, 2) i
  union all select 'RJSPT_' || i, 'girl', array['English'], array['splt2'], 2, 50 from generate_series(1, 2) i
  union all select 'RJSPCS_' || i, 'girl', array['English'], array['splt'], 2, 50 from generate_series(1, 3) i
  union all select 'RJSPCT_' || i, 'girl', array['English'], array['splt2'], 2, 50 from generate_series(1, 3) i
  union all select 'RJSPZ_' || i, 'girl', array['English'], array['zerot'], 2, 50 from generate_series(1, 3) i;
  perform pg_temp.swipe(v_u1, 'RJSPS', false); perform pg_temp.swipe(v_u2, 'RJSPS', true);
  perform pg_temp.swipe(v_u1, 'RJSPT', true);  perform pg_temp.swipe(v_u2, 'RJSPT', false);
  perform pg_temp.chk((select count(*) from public.matches m join public.names n on n.id = m.name_id where n.name like 'RJSPS\_%' or n.name like 'RJSPT\_%') = 0,
                      'the Split names are not matches');
  for r in 1..15 loop
    select count(*) filter (where b.name like 'RJSPCS\_%') into v_a from pg_temp.batch(v_u2, 3) b;
    perform pg_temp.chk(v_a = 3, 'u1 disliking a Split name does not change what u2 is offered (u2 still ranks tag splt first)');
    select count(*) filter (where b.name like 'RJSPCT\_%') into v_b from pg_temp.batch(v_u1, 3) b;
    perform pg_temp.chk(v_b = 3, 'u2 disliking a Split name does not change what u1 is offered (u1 still ranks tag splt2 first)');
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- A partner's dislike alone, with the caller not having swiped the name, adds nothing.
-- u2 dislikes names tagged ownp that u1 has never seen; u1's candidates tagged ownp must
-- tie with an untouched tag, not rank below it. If ownp were pushed down, only the untouched
-- group would ever come back.
-- ---------------------------------------------------------------------------
do $$ declare v_u1 uuid; v_u2 uuid; r int; v_seen_own int := 0; v_seen_free int := 0; v_c int; begin
  delete from public.names;
  select u1, u2 into v_u1, v_u2 from pg_temp.mknursery('BABY-RJALONE');
  perform pg_temp.likes('RJAL', v_u1, v_u2);
  insert into public.names (name, gender, origins, style_tags, syllables, popularity)
  select 'RJALP_' || i, 'girl', array['English'], array['ownp'], 2, 50 from generate_series(1, 2) i
  union all select 'RJALCP_' || i, 'girl', array['English'], array['ownp'], 2, 50 from generate_series(1, 3) i
  union all select 'RJALCF_' || i, 'girl', array['English'], array['freet'], 2, 50 from generate_series(1, 3) i;
  perform pg_temp.swipe(v_u2, 'RJALP', false);
  for r in 1..40 loop
    select count(*) filter (where b.name like 'RJALCP\_%') into v_c from pg_temp.batch(v_u1, 3) b;
    v_seen_own := v_seen_own + v_c;
    v_seen_free := v_seen_free + 3 - v_c;
  end loop;
  perform pg_temp.chk(v_seen_own > 0 and v_seen_free > 0,
    'a partner dislike alone changes nothing: both candidate groups tie for u1 (own ' || v_seen_own || ', free ' || v_seen_free || ')');
end $$;

-- ---------------------------------------------------------------------------
-- Nothing is exposed
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.chk(pg_get_function_result('public.suggest_names(int)'::regprocedure) =
    'TABLE(id bigint, name text, gender text, origins text[], meaning text, style_tags text[], syllables smallint, popularity integer, blurb text)',
    'suggest_names returns the same nine columns (nothing about Rejected, Split or dislikes)');
  perform pg_temp.chk(not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname ~* '(reject|split|dislike)'),
    'no public function is named for Rejected, Split or dislikes');
  perform pg_temp.chk(not has_function_privilege('anon', 'public.suggest_names(int)', 'execute'), 'anon still cannot suggest_names');
  perform pg_temp.chk(has_function_privilege('authenticated', 'public.suggest_names(int)', 'execute'), 'authenticated can suggest_names');
end $$;

do $$ begin raise notice 'ALL % ASSERTIONS PASSED', current_setting('t.n'); end $$;
rollback;
