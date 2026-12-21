-- Tests for migration 20261221000000_origin_name_counts.sql (issue #19).
-- Run on a scratch database with ALL migrations applied and NO name data (run_local.sh).
begin;

create function pg_temp.chk(p_ok boolean, p_msg text) returns void
language plpgsql as $$
begin
  if p_ok is not true then raise exception 'ASSERTION FAILED: %', p_msg; end if;
  perform set_config('t.n', (coalesce(nullif(current_setting('t.n', true), ''), '0')::int + 1)::text, true);
end $$;

do $$ begin
  if exists (select 1 from public.names) then raise exception 'Refusing to run: public.names is not empty'; end if;
end $$;

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'a@t');

-- 60 names OC_1..OC_60. Gender cycles boy/girl/neutral. Origins: i%4=0 English; 1 Irish;
-- 2 Irish + Greek (two origins); 3 none. Market: i%5=0 Italy only; 1 UK only; 2 no rows; others UK + Italy.
insert into public.names (name, gender, origins, style_tags, syllables, popularity)
select 'OC_' || i, (array['boy', 'girl', 'neutral'])[1 + i % 3],
       case i % 4 when 0 then array['English'] when 1 then array['Irish'] when 2 then array['Irish', 'Greek'] else array[]::text[] end,
       array['classic'], 2, 50
from generate_series(1, 60) i;
insert into public.name_market_popularity (name_id, market, popularity)
select nm.id, m.market, 10
from public.names nm
cross join lateral (
  select unnest(case substr(nm.name, 4)::int % 5 when 0 then array['Italy'] when 1 then array['UK'] when 2 then array[]::text[] else array['UK', 'Italy'] end) as market
) m;

create function pg_temp.cnt(p_genders text[], p_markets text[], p_origin text) returns integer
language sql as $$
  select coalesce((select names from public.origin_name_counts(p_genders, p_markets) where origin = p_origin), 0)
$$;

-- Privileges: signed-in only.
select pg_temp.chk(has_function_privilege('authenticated', 'public.origin_name_counts(text[], text[])', 'execute'), 'authenticated can call');
select pg_temp.chk(not has_function_privilege('anon', 'public.origin_name_counts(text[], text[])', 'execute'), 'anon cannot call');

-- Counts only: the result has two columns, origin and names, and no name text.
select pg_temp.chk((select array_agg(a order by a) from (select unnest(proargnames) a from pg_proc where proname = 'origin_name_counts') x where a in ('origin', 'names')) = array['names', 'origin'], 'columns are origin and names');

set local role authenticated;
select set_config('request.uid', '00000000-0000-0000-0000-0000000000a1', true);

-- Without a signed-in caller nothing comes back.
select set_config('request.uid', '', true);
select pg_temp.chk((select count(*) from public.origin_name_counts(array['boy', 'girl', 'neutral'], '{}')) = 0, 'no caller -> no rows');
select set_config('request.uid', '00000000-0000-0000-0000-0000000000a1', true);

-- All genders, all markets: 15 English (i%4=0), 15 Irish + 15 Irish/Greek = 30 Irish, 15 Greek, 15 with no origin (not counted).
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], '{}', 'English') = 15, 'English, all genders');
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], '{}', 'Irish') = 30, 'Irish counts both Irish and Irish+Greek names');
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], '{}', 'Greek') = 15, 'a two-origin name also counts under its second origin');
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], '{}', 'Slavic') = 0, 'an origin with no names has no row (the page shows 0)');
select pg_temp.chk((select count(*) from public.origin_name_counts(array['boy', 'girl', 'neutral'], '{}')) = 3, 'only origins that have names appear');

-- Gender filter: one gender is a third of everything (i % 3 and i % 4 are independent over 60).
select pg_temp.chk(pg_temp.cnt(array['boy'], '{}', 'English') = 5, 'English boys');
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl'], '{}', 'English') = 10, 'English boys + girls');
select pg_temp.chk(pg_temp.cnt(array['neutral'], '{}', 'Irish') = 10, 'Irish neutral');

-- Market filter. Group by i%5: 0 Italy only; 1 UK only; 2 no market rows (passes every filter); 3 and 4 UK + Italy.
-- Names with an origin = every i except i%4=3.
-- Brazil: only the i%5=2 names pass, and of those the ones with an origin; English needs i%4=0 and i%5=2: i = 12, 32, 52.
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], array['Brazil'], 'English') = 3, 'Brazil: only the 3 English names with no market data pass');
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], array['UK', 'Italy'], 'English') = 15, 'UK + Italy together keep every English name');
reset role;
select set_config('t.expected', (select count(*) from public.names nm
                                 where nm.gender = any (array['girl']) and 'Irish' = any (nm.origins)
                                   and public.name_allowed_in_markets(nm.id, array['Italy']))::text, true);
select set_config('t.expected_uk', (select count(*) from public.names nm
                                    where 'English' = any (nm.origins) and public.name_allowed_in_markets(nm.id, array['UK']))::text, true);
set local role authenticated;
select pg_temp.chk(current_setting('t.expected')::int > 0, 'the Italy girl Irish check has something to count');
select pg_temp.chk(pg_temp.cnt(array['girl'], array['Italy'], 'Irish') = current_setting('t.expected')::int, 'count equals the names the same filters allow (Italy, girl, Irish)');
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], array['UK'], 'English') = current_setting('t.expected_uk')::int, 'count equals the names the same filters allow (UK, English)');
select pg_temp.chk(pg_temp.cnt(array['boy', 'girl', 'neutral'], array['UK'], 'English') < 15, 'a market filter really removes names');

select 'origin_counts_test OK (' || current_setting('t.n') || ' assertions)' as result;
rollback;
