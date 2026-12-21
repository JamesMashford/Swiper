#!/usr/bin/env bash
# Simulated couples against public.suggest_names on a LOCAL database. See docs/simulated-couples.md.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export PGDATABASE="${PGDATABASE:-swiper_sim}"
P=(psql -X -q -v ON_ERROR_STOP=1)

# Local only: refuse anything that is not a unix socket or loopback connection.
addr="$("${P[@]}" -At -c "select coalesce(host(inet_server_addr()), 'socket')")"
case "$addr" in socket|127.*|::1) ;; *) echo "Refusing: connected to non-local server ($addr)" >&2; exit 1;; esac
"${P[@]}" -At -c "select 1 from pg_proc where proname = 'suggest_names'" | grep -q 1 \
  || { echo "public.suggest_names not found: run scripts/sim/setup-local-db.sh first" >&2; exit 1; }

# Variants to compare. sim.* are copies of the current suggest_names with one feature switched off,
# made by scripts/sim/make-variants.sql: no_pending (no Pending boost), no_rejected (no Rejected
# signal), plain (neither). "random=random" is a control deck with no taste at all.
"${P[@]}" -f "$HERE/sim/make-variants.sql"
exec "${P[@]}" \
  -v couples="${COUPLES:-30}" -v overlaps="${OVERLAPS:-0,0.5,0.9}" -v like_rate="${LIKE_RATE:-0.25}" \
  -v noise="${NOISE:-0.5}" -v seed="${SEED:-0.42}" -v genders="${GENDERS:-girl}" -v markets="${MARKETS:-}" \
  -v variants="${VARIANTS:-full=public.suggest_names,no_pending=sim.suggest_nopending,no_rejected=sim.suggest_norejected,plain=sim.suggest_plain,random=random}" -v batch="${BATCH:-10}" \
  -v max_swipes="${MAX_SWIPES:-20000}" -f "$HERE/sim/simulate-couples.sql"
