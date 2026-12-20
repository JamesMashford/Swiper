-- Name counts per origin (issue #19, part of #4).
--
-- Settings shows how many Names each origin holds under the nursery's gender and market
-- filters, so a partner can see how much choice a filter leaves. The function returns counts
-- only, never names, and applies the same filters as suggest_names: gender, and market (a name
-- with no market data passes any market filter, public.name_allowed_in_markets).
--
-- A Name with two origins counts under both. The page passes the filters as they are being
-- edited, so the counts follow the chips before anything is saved.
create function public.origin_name_counts(p_genders text[], p_markets text[] default '{}')
returns table (origin text, names integer)
language sql
stable
security definer
set search_path = ''
as $$
  select o as origin, count(*)::integer as names
  from public.names nm, unnest(nm.origins) as o
  where auth.uid() is not null
    and nm.gender = any (p_genders)
    and (cardinality(coalesce(p_markets, '{}')) = 0
         or public.name_allowed_in_markets(nm.id, p_markets))
  group by o
$$;

revoke execute on function public.origin_name_counts(text[], text[]) from public, anon;
grant execute on function public.origin_name_counts(text[], text[]) to authenticated;
