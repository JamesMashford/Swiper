-- One-off: give every imported name (id > 305, the starter seed holds ids 1 to 305) the same
-- tag-only description the import now generates (featureBlurb in scripts/names/build-sql.mjs).
-- The imported lines were written by an AI from its general knowledge and some read like meanings
-- ("Prosperous and noble") although every imported meaning is "Meaning uncertain".
-- Idempotent. Check it matches the generator with scripts/names/check-blurbs-match.sh.
create function pg_temp.feature_blurb(p_name text, p_origins text[], p_styles text[]) returns text
language plpgsql immutable as $$
declare
  o text[] := array(select case when x = 'Other' then 'varied' else x end from unnest(p_origins) with ordinality t(x, i) order by i);
  n int := coalesce(cardinality(o), 0);
  place text;
  a text; b text;
  adj constant jsonb := '{"classic":"classic","modern":"modern","vintage":"vintage","nature":"nature-inspired","short":"short","long":"long","strong":"strong","soft":"soft","royal":"regal","literary":"literary","biblical":"biblical","mythological":"mythic","unisex-feel":"gender-neutral","playful":"playful","elegant":"elegant"}';
begin
  place := case when n = 0 then 'varied' when n = 1 then o[1]
                else array_to_string(o[1:n - 1], ', ') || ' and ' || o[n] end;
  a := adj ->> p_styles[1];
  b := case when cardinality(p_styles) >= 2 then adj ->> p_styles[2] end;
  return case length(p_name) % 3
    when 0 then case when b is not null then upper(left(a, 1)) || substr(a, 2) || ' and ' || b || ', with ' || place || ' roots.'
                     else upper(left(a, 1)) || substr(a, 2) || ', with ' || place || ' roots.' end
    when 1 then case when b is not null then (case when a ~ '^[aeiou]' then 'An ' else 'A ' end) || a || ', ' || b || ' name of ' || place || ' origin.'
                     else (case when a ~ '^[aeiou]' then 'An ' else 'A ' end) || a || ' name of ' || place || ' origin.' end
    else case when b is not null then upper(left(place, 1)) || substr(place, 2) || ' origin, ' || a || ' and ' || b || ' in feel.'
              else upper(left(place, 1)) || substr(place, 2) || ' origin, ' || a || ' in feel.' end
  end;
end $$;

update public.names
set blurb = pg_temp.feature_blurb(name, origins, style_tags)
where id > 305 and not is_starter and meaning = 'Meaning uncertain'
  and blurb is distinct from pg_temp.feature_blurb(name, origins, style_tags);
