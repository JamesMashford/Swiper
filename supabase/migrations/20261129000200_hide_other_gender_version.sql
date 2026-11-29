-- Do not offer the other gender version of a name already swiped (issue #9, part of #4).
-- See docs/adr/0001-names-are-per-gender.md.
--
-- A Name is per gender, so Charlie (boy) and Charlie (girl) are two Names. If a partner has
-- swiped one, suggest_names no longer offers the other to that partner. Names are compared
-- with accents folded and case ignored (Soren = Søren, Zoe = Zoë). Respellings such as Sofia
-- and Sophia stay separate Names. Matching is unchanged: a Match still needs the same Name,
-- so the two gender versions never match each other.
--
-- Only the caller's own swipes count. A name the partner swiped, in either gender version,
-- is still offered (the ADR accepts that two partners can swipe different versions).
--
-- Applies to the starter deck and the taste-ranked deck alike. The Pending boost, the
-- Rejected signal and the filters are unchanged (this only removes names from the candidate
-- pool, and Pending names come from that pool).
--
-- Choices the issue left open:
--  * "Accents folded" uses the unaccent extension (Supabase ships it) plus lower().
--  * The helper fold_name is internal (not callable by users); suggest_names is security
--    definer and calls it.
--
-- Everything else is copied unchanged from 20261129000100_rejected_signal.sql.

create extension if not exists unaccent with schema extensions;

create function public.fold_name(p_name text)
returns text
language sql
stable
set search_path = ''
as $$
  select lower(btrim(extensions.unaccent('extensions.unaccent'::regdictionary, p_name)));
$$;
revoke execute on function public.fold_name(text) from public, anon, authenticated;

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
    with seen as (
      select distinct public.fold_name(sn.name) as f
      from public.swipes s join public.names sn on sn.id = s.name_id
      where s.user_id = v_user
    )
    select nm.id, nm.name, nm.gender, nm.origins, nm.meaning, nm.style_tags,
           nm.syllables, nm.popularity, nm.blurb
    from public.names nm
    where nm.gender = any (v_genders)
      and (cardinality(v_origins) = 0 or nm.origins && v_origins)
      and (cardinality(v_markets) = 0 or public.name_allowed_in_markets(nm.id, v_markets))
      and not exists (
        select 1 from public.swipes s where s.user_id = v_user and s.name_id = nm.id
      )
      -- the other gender version of a name the caller swiped (accents folded)
      and not exists (select 1 from seen where seen.f = public.fold_name(nm.name))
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
  -- Signal names with weights: matches 3x, own likes 1x, partner likes 1x, own dislikes -1x,
  -- Rejected names a further -2x.
  sig as (
    select mt.name_id, 3 as w from public.matches mt where mt.nursery_id = v_nursery
    union all
    select s.name_id, case when s.liked then 1 else -1 end
    from public.swipes s where s.user_id = v_user
    union all
    select s.name_id, 1
    from public.swipes s join partner p on p.user_id = s.user_id
    where s.liked
    union all
    -- Rejected: both partners disliked it. Extra -2 on top of the caller's own -1 above.
    select me.name_id, -2
    from public.swipes me
    join public.swipes pt on pt.name_id = me.name_id
    join partner p on p.user_id = pt.user_id
    where me.user_id = v_user and not me.liked and not pt.liked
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
  seen as (
    select distinct public.fold_name(sn.name) as f
    from public.swipes s join public.names sn on sn.id = s.name_id
    where s.user_id = v_user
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
      -- the other gender version of a name the caller swiped (accents folded)
      and not exists (select 1 from seen where seen.f = public.fold_name(nm.name))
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
