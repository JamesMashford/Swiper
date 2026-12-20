#!/usr/bin/env bash
# Checks that scripts/names/rewrite-blurbs.sql (SQL) writes exactly the descriptions the import
# generator (featureBlurb in build-sql.mjs) put in supabase/seed/names_import.sql.
# LOCAL scratch database only:  PSQL="psql -h /socket/dir -p 5497 -U postgres" bash scripts/names/check-blurbs-match.sh
set -euo pipefail
: "${PSQL:?set PSQL to a psql command line without -d}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DB="swiper_blurbs_$$"
$PSQL -d postgres -q -c "create database $DB encoding 'UTF8' template template0"
trap '$PSQL -d postgres -q -c "drop database if exists $DB"' EXIT
run() { $PSQL -d "$DB" -q -v ON_ERROR_STOP=1 "$@"; }
run <<'SQL'
create table public.names (
  id bigint generated always as identity primary key, name text not null, gender text not null,
  origins text[] not null default '{}', meaning text, style_tags text[] not null default '{}',
  syllables smallint, popularity integer not null default 0, blurb text, is_starter boolean not null default false,
  unique (name, gender));
create table public.name_market_popularity (name_id bigint not null references public.names (id), market text not null,
  popularity integer not null, primary key (name_id, market));
SQL
run -f "$ROOT/supabase/seed/names_starter.sql" >/dev/null
run -f "$ROOT/supabase/seed/names_import.sql" >/dev/null
run -c "create table expected as select id, blurb from public.names where id > 305" -c "update public.names set blurb = 'x' where id > 305"
run -f "$ROOT/scripts/names/rewrite-blurbs.sql" >/dev/null
bad="$(run -At -c "select count(*) from public.names n join expected e using (id) where n.blurb is distinct from e.blurb")"
total="$(run -At -c "select count(*) from expected")"
echo "descriptions compared: $total, different: $bad"
[ "$bad" = "0" ] && [ "$total" -gt 2000 ] && echo "OK" || { echo "FAIL"; exit 1; }
