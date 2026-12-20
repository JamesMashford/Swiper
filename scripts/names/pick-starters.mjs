#!/usr/bin/env node
// Picks each market's starter set (about 30 names) from the names and market popularity in a
// LOCAL database and prints supabase/seed/starter_markets.sql.
//
//   PGHOST=/socket/dir PGPORT=5497 PGUSER=postgres bash scripts/sim/setup-local-db.sh   # builds "swiper_sim"
//   PGHOST=... PGDATABASE=swiper_sim node scripts/names/pick-starters.mjs > supabase/seed/starter_markets.sql
//
// Rules (issue #14): about 30 names per market, all of them popular in that market (they have a
// market row there), spread across genders, origins and styles. The 32 existing starters keep
// their flag and join every market they have a row in. Deterministic: same data, same sets.
import { execFileSync } from 'node:child_process'

const MARKETS = ['UK', 'US', 'Scandinavia', 'Italy', 'Brazil']
const TARGET = 30
const GENDER_SHARE = { boy: 12, girl: 12, neutral: 6 } // before redistribution when a gender runs short
const POOL = 120 // most popular names per gender in a market that may be picked
const MAX_PER_ORIGIN = 6

const psql = (sql) =>
  execFileSync('psql', ['-X', '-At', '-v', 'ON_ERROR_STOP=1', '-c', sql], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 }).trim()

const rows = JSON.parse(
  psql(`
  select coalesce(json_agg(r), '[]') from (
    select nm.id, nm.name, nm.gender, nm.origins, nm.style_tags, nm.is_starter, p.market, p.popularity,
           rank() over (partition by p.market, nm.gender order by p.popularity desc, nm.name) as rk,
           count(*) over (partition by p.market, nm.gender) as n_gender
    from public.names nm join public.name_market_popularity p on p.name_id = nm.id
  ) r`),
)

// An existing starter joins every market where it is genuinely popular (top 300 among names of its
// gender there); one that is popular nowhere (Kofi, Aisling, Sakura: kept for diversity) joins the
// market where it ranks best. So the sets differ between markets.
const EXISTING_RANK = 300
const existingByName = new Map()
for (const r of rows.filter((x) => x.is_starter)) {
  const k = r.name + '|' + r.gender
  if (!existingByName.has(k)) existingByName.set(k, [])
  existingByName.get(k).push(r)
}
const existingIn = new Map(MARKETS.map((m) => [m, new Set()]))
for (const [k, list] of existingByName) {
  const popular = list.filter((r) => r.rk <= EXISTING_RANK)
  const home = popular.length ? popular : [[...list].sort((a, b) => a.rk - b.rk || a.market.localeCompare(b.market))[0]]
  for (const r of home) existingIn.get(r.market).add(k)
}

const esc = (s) => s.replace(/'/g, "''")
const picks = [] // [name, gender, market]
const summary = []

for (const market of MARKETS) {
  const inMarket = rows.filter((r) => r.market === market)
  const chosen = inMarket.filter((r) => existingIn.get(market).has(r.name + '|' + r.gender)).sort((a, b) => a.name.localeCompare(b.name))
  const chosenKey = new Set(chosen.map((r) => r.name + '|' + r.gender))
  // Other existing starters are not picked again here: they belong to the markets chosen above.
  const pool = inMarket.filter((r) => r.rk <= POOL && !chosenKey.has(r.name + '|' + r.gender) && !r.is_starter && r.origins.length > 0 && r.style_tags.length > 0)
  const count = (g) => chosen.filter((r) => r.gender === g).length
  const avail = (g) => pool.filter((r) => r.gender === g && !chosenKey.has(r.name + '|' + r.gender)).length

  // Gender targets: the shares, then any shortfall (a gender with too few names) goes to the others.
  const target = { ...GENDER_SHARE }
  for (let pass = 0; pass < 3; pass++) {
    let spare = 0
    for (const g of Object.keys(target)) {
      const can = count(g) + avail(g)
      if (can < target[g]) {
        spare += target[g] - can
        target[g] = can
      }
    }
    const order = ['girl', 'boy', 'neutral']
    while (spare > 0) {
      const g = order.find((x) => count(x) + avail(x) > target[x])
      if (!g) break
      target[g]++
      spare--
    }
  }

  while (chosen.length < TARGET) {
    const deficit = (g) => target[g] - count(g)
    const gs = Object.keys(target).filter((g) => deficit(g) > 0 && avail(g) > 0).sort((a, b) => deficit(b) - deficit(a))
    if (gs.length === 0) break
    const g = gs[0]
    const seenOrigins = new Map()
    const seenStyles = new Set()
    for (const r of chosen) {
      for (const o of r.origins) seenOrigins.set(o, (seenOrigins.get(o) ?? 0) + 1)
      for (const t of r.style_tags) seenStyles.add(t)
    }
    let best = null
    for (const r of pool) {
      if (r.gender !== g || chosenKey.has(r.name + '|' + r.gender)) continue
      if (r.origins.some((o) => (seenOrigins.get(o) ?? 0) >= MAX_PER_ORIGIN) && pool.some((x) => x.gender === g && !chosenKey.has(x.name + '|' + x.gender) && !x.origins.some((o) => (seenOrigins.get(o) ?? 0) >= MAX_PER_ORIGIN))) continue
      const pop = 1 - (r.rk - 1) / Math.max(r.n_gender, 1) // 1 = most popular in its market and gender
      const newOrigin = r.origins.filter((o) => !seenOrigins.has(o)).length
      const newStyle = r.style_tags.filter((t) => !seenStyles.has(t)).length
      const score = 1.2 * pop + 0.9 * Math.min(newOrigin, 1) + 0.25 * Math.min(newStyle, 2)
      if (!best || score > best.score + 1e-9 || (Math.abs(score - best.score) <= 1e-9 && r.name < best.r.name)) best = { r, score }
    }
    if (!best) break
    chosen.push(best.r)
    chosenKey.add(best.r.name + '|' + best.r.gender)
  }

  for (const r of chosen) picks.push([r.name, r.gender, market])
  const origins = new Set(chosen.flatMap((r) => r.origins))
  const styles = new Set(chosen.flatMap((r) => r.style_tags))
  summary.push(`${market}: ${chosen.length} names (boy ${count('boy')}, girl ${count('girl')}, neutral ${count('neutral')}), ${origins.size} origins, ${styles.size} styles`)
}

const lines = picks.sort((a, b) => a[2].localeCompare(b[2]) || a[1].localeCompare(b[1]) || a[0].localeCompare(b[0])).map(([n, g, m]) => `  ('${esc(n)}', '${g}', '${m}')`)
console.log(`-- Per-market starter sets (issue #14, part of #4). Generated by scripts/names/pick-starters.mjs; do not edit by hand.
${summary.map((s) => '-- ' + s).join('\n')}
-- The 32 existing starters keep their flag and join every market they have a market row in; the
-- rest are flagged here. Idempotent: safe to run repeatedly. Requires migration 20261222000000.
-- Run after names_starter.sql and names_import.sql.

begin;

create temp table starter_pick (name text, gender text, market text) on commit drop;
insert into starter_pick values
${lines.join(',\n')};

do $$ begin
  if (select count(*) from starter_pick p join public.names n on n.name = p.name and n.gender = p.gender) <> (select count(*) from starter_pick) then
    raise exception 'a starter name is not in public.names: load names_starter.sql and names_import.sql first';
  end if;
end $$;

update public.names n set is_starter = true
from starter_pick p where n.name = p.name and n.gender = p.gender and not n.is_starter;

insert into public.starter_market (name_id, market)
select n.id, p.market from starter_pick p join public.names n on n.name = p.name and n.gender = p.gender
on conflict do nothing;

commit;`)
console.error(summary.join('\n'))
