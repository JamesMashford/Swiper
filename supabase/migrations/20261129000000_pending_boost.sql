-- Pending boost in suggest_names (issue #7, part of #4). See GLOSSARY.md (Pending).
--
-- A Pending name is one the partner liked and the caller has not swiped. Once the caller
-- has 15 likes, about 30% of each batch is Pending names, taken from the taste-ranked part
-- of the batch (never from the 20% random part). They come from the same candidate pool as
-- everything else, so the gender, origin and market filters apply to them; a Pending name
-- outside the filters is simply not a candidate, and is again if the filters widen.
--
-- Pending cards carry no marker and no ordering of their own: the batch is shuffled and
-- the returned columns are unchanged. Nothing about an individual swipe is returned.
--
-- Choices the issue left open:
--  * Slots: round(0.3 * p_n), capped at the taste slots (p_n minus the random slots). So a
--    batch of 10 has 3 Pending, a batch of 1 has none.
--  * Which Pending names: the highest taste score among Pending names fill the Pending
--    slots. If there are fewer Pending names than slots, the ordinary taste ranking fills
--    the rest of the taste part.
--  * Pending names that do not get a slot are not in the ordinary taste ranking (that would
--    push the share past 30%); like any other name they can still come out of the random part.
--  * The starter deck (fewer than 15 likes) is unchanged and uses no Pending names.
--
-- Everything else is copied unchanged from 20261127000000_market_and_portuguese_origin.sql.

create or replace function public.suggest_names(p_n int default 10)
returns table (
  id bigint,
  name text,
  gender text,
  origins text[],
  meaning text,
  style_tags text[],
  syllables smallint,
  popularity integer,
  blurb text
)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_user uuid := auth.uid();
  v_nursery uuid;
  v_genders text[];
  v_origins text[];
  v_markets text[];
  v_likes bigint;
  v_n int := greatest(coalesce(p_n, 10), 0);
  v_random int;
  v_pending int;
begin
  if v_user is null then
    raise exception 'Not signed in' using errcode = '28000';
  end if;
  if v_n = 0 then
    return;
  end if;

  select n.id, n.genders, n.origins, n.markets into v_nursery, v_genders, v_origins, v_markets
  from public.nursery_members m
  join public.nurseries n on n.id = m.nursery_id
  where m.user_id = v_user;

  if v_nursery is null then
    return;
  end if;

  select count(*) into v_likes from public.swipes s where s.user_id = v_user and s.liked;

  if v_likes < 15 then
    -- Starter deck: starters first (random), then everything else (random).
    return query
    select nm.id, nm.name, nm.gender, nm.origins, nm.meaning, nm.style_tags,
           nm.syllables, nm.popularity, nm.blurb
    from public.names nm
    where nm.gender = any (v_genders)
      and (cardinality(v_origins) = 0 or nm.origins && v_origins)
      and (cardinality(v_markets) = 0 or public.name_allowed_in_markets(nm.id, v_markets))
      and not exists (
        select 1 from public.swipes s where s.user_id = v_user and s.name_id = nm.id
      )
    order by nm.is_starter desc, random()
    limit v_n;
    return;
  end if;

  v_random := case when v_n >= 5 then greatest(1, floor(v_n * 0.2)::int) else 0 end;
  v_pending := least(round(v_n * 0.3)::int, v_n - v_random);

  return query
  with partner as (
    select m.user_id
    from public.nursery_members m
    where m.nursery_id = v_nursery and m.user_id <> v_user
  ),
  -- Signal names with weights: matches 3x, own likes 1x, partner likes 1x, own dislikes -1x.
  sig as (
    select mt.name_id, 3 as w from public.matches mt where mt.nursery_id = v_nursery
    union all
    select s.name_id, case when s.liked then 1 else -1 end
    from public.swipes s where s.user_id = v_user
    union all
    select s.name_id, 1
    from public.swipes s join partner p on p.user_id = s.user_id
    where s.liked
  ),
  sigw as (
    select name_id, sum(w) as w from sig group by name_id
  ),
  sig_tok as (
    select 'g:' || nm.gender as tok, sw.w from sigw sw join public.names nm on nm.id = sw.name_id
    union all
    select 's:' || nm.syllables::text, sw.w
    from sigw sw join public.names nm on nm.id = sw.name_id where nm.syllables is not null
    union all
    select 't:' || t, sw.w
    from sigw sw join public.names nm on nm.id = sw.name_id, unnest(nm.style_tags) as t
    union all
    select 'o:' || o, sw.w
    from sigw sw join public.names nm on nm.id = sw.name_id, unnest(nm.origins) as o
  ),
  profile as (
    select tok, sum(w)::numeric as w from sig_tok group by tok
  ),
  cand as (
    select nm.id
    from public.names nm
    where nm.gender = any (v_genders)
      and (cardinality(v_origins) = 0 or nm.origins && v_origins)
      and (cardinality(v_markets) = 0 or public.name_allowed_in_markets(nm.id, v_markets))
      and not exists (
        select 1 from public.swipes s where s.user_id = v_user and s.name_id = nm.id
      )
  ),
  cand_tok as (
    select c.id, 'g:' || nm.gender as tok from cand c join public.names nm on nm.id = c.id
    union all
    select c.id, 's:' || nm.syllables::text
    from cand c join public.names nm on nm.id = c.id where nm.syllables is not null
    union all
    select c.id, 't:' || t
    from cand c join public.names nm on nm.id = c.id, unnest(nm.style_tags) as t
    union all
    select c.id, 'o:' || o
    from cand c join public.names nm on nm.id = c.id, unnest(nm.origins) as o
  ),
  scored as (
    select c.id,
           coalesce(sum(p.w), 0) / sqrt(greatest(count(*), 1)) as score
    from cand_tok c
    left join profile p on p.tok = c.tok
    group by c.id
  ),
  -- Pending: the partner liked it. Candidates already exclude anything the caller swiped and
  -- anything outside the nursery's gender, origin and market filters.
  pend as (
    select s.name_id as id
    from public.swipes s join partner p on p.user_id = s.user_id
    where s.liked
  ),
  ranked_p as (
    select sc.id, row_number() over (order by sc.score desc, random()) as rn
    from scored sc
    where exists (select 1 from pend pe where pe.id = sc.id)
  ),
  pend_pick as (
    select r.id from ranked_p r where r.rn <= v_pending
  ),
  ranked_o as (
    select sc.id, row_number() over (order by sc.score desc, random()) as rn
    from scored sc
    where not exists (select 1 from pend pe where pe.id = sc.id)
  ),
  taste_o as (
    select r.id from ranked_o r
    where r.rn <= (v_n - v_random) - (select count(*) from pend_pick)
  ),
  rnd as (
    select sc.id from scored sc
    where not exists (select 1 from pend_pick x where x.id = sc.id)
      and not exists (select 1 from taste_o x where x.id = sc.id)
    order by random()
    limit v_random
  ),
  picked as (
    select t.id from pend_pick t
    union
    select t.id from taste_o t
    union
    select r.id from rnd r
  )
  select nm.id, nm.name, nm.gender, nm.origins, nm.meaning, nm.style_tags,
         nm.syllables, nm.popularity, nm.blurb
  from picked pk
  join public.names nm on nm.id = pk.id
  order by random()
  limit v_n;
end;
$$;

revoke execute on function public.suggest_names(int) from public, anon;
grant execute on function public.suggest_names(int) to authenticated;
