#!/usr/bin/env node
// Turns the national statistics into scripts/names/source-data/candidates.json (issue #13).
//
//   node scripts/names/build-candidates.mjs --raw <dir> --ssa <dir-with-yob-files> \
//        --ons <babynames1996to2025.xlsx> [--norway <top50 csv>] [--norway-history <cleaned csv>] [--out scripts/names/source-data/candidates.json]
// <dir> holds scb.xlsx, dst-2025.html, italy.html, ibge.json (scripts/names/fetch-sources.mjs).
//
// What it does
//  * One entry per (folded name, gender). Accents fold into one Name; the display spelling is
//    the most common accented spelling seen, else the most common spelling.
//  * Gender is decided once per Name from all markets together: a name whose minority sex is
//    at least 30% of its births is "neutral", else the majority sex (same rule as import-ssa.mjs).
//    A name that already exists in the starter seed keeps its seeded gender(s).
//  * Popularity per market = births per million in that market's window (UK, US), see UNITS.
//  * A name gets a row for a market only if it clears that market's floor (FLOORS), or is already
//    in the starter seed and appears in that market's data at all.
import { readFileSync, writeFileSync, readdirSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { parseArgs } from 'node:util'
import { fileURLToPath } from 'node:url'
import { fold, titleCase, readXlsx } from './lib.mjs'

// Popularity floors per market and gender (minimum market popularity to get a row), chosen so
// each of boy and girl ends up with about 1,500 names where the source is deep enough.
// Sources that publish only a short list (Sweden top 100 a year, Denmark top 50, Norway top 10,
// Italy top 30, Brazil top 20 per state) take every name they list: floor 1.
// Recompute with --calibrate (prints the floor that gives TARGET names per gender per market).
export const TARGET = 1500
export const FLOORS = {
  UK: { boy: 25, girl: 34, neutral: 8 }, // 1,500 boy / 1,500 girl / 300 neutral names at calibration (2025 ONS, 2011-2025)
  US: { boy: 29, girl: 38, neutral: 14 }, // same targets (SSA, 2011-2025)
  Scandinavia: { boy: 1, girl: 1, neutral: 1 },
  Italy: { boy: 1, girl: 1, neutral: 1 },
  Brazil: { boy: 1, girl: 1, neutral: 1 },
}
const NEUTRAL_SHARE = 0.3
// Where a rare spelling is common in the US/UK for the other sex, the 30% rule would call a clearly
// Norwegian name neutral. These follow the sex of the Norwegian lists.
const GENDER_OVERRIDES = { ase: 'girl', kare: 'boy' }
const WINDOW = { from: 2011, to: 2025 }
// Approximate live births per year, used only to put the Nordic counts on a per-million scale.
// ASSUMPTION (not from a source file): SE 110k, NO 55k, DK 60k.
const BIRTHS = { SE: 110000, NO: 55000, DK: 60000 }

const SEX = { F: 'girl', M: 'boy' }
const validName = (s) => /^[\p{L}'-]{2,19}$/u.test(s)

// hits[market][sex] = Map key -> { count, variants: Map display -> count }
const hits = {}
const totals = {} // market -> births in window, for per-million scaling
function add(market, sex, display, count) {
  if (!validName(display) || !(count > 0)) return
  const key = fold(display)
  if (key.length < 2) return
  const m = ((hits[market] ??= {})[sex] ??= new Map())
  const e = m.get(key) ?? { count: 0, variants: new Map() }
  e.count += count
  e.variants.set(display, (e.variants.get(display) ?? 0) + count)
  m.set(key, e)
}

function readSsa(dir) {
  let total = 0
  for (const f of readdirSync(dir)) {
    const y = f.match(/^yob(\d{4})\.txt$/)?.[1]
    if (!y || +y < WINDOW.from || +y > WINDOW.to) continue
    for (const line of readFileSync(join(dir, f), 'utf8').split('\n')) {
      const [name, sex, n] = line.trim().split(',')
      if (!SEX[sex]) continue
      total += +n
      add('US', sex, name, +n)
    }
  }
  totals.US = total
}

function readOns(file) {
  const sheets = readXlsx(file, (n) => n === 'Table_1' || n === 'Table_2')
  let total = 0
  for (const [sheet, sex] of [['Table_1', 'F'], ['Table_2', 'M']]) {
    const rows = sheets[sheet]
    const head = rows.find((r) => r[0] === 'Name')
    const cols = head.map((h, i) => [h, i]).filter(([h]) => /^\d{4} Count$/.test(h ?? ''))
      .filter(([h]) => +h.slice(0, 4) >= WINDOW.from && +h.slice(0, 4) <= WINDOW.to).map(([, i]) => i)
    for (const r of rows.slice(rows.indexOf(head) + 1)) {
      if (typeof r[0] !== 'string') continue
      const n = cols.reduce((s, i) => s + (typeof r[i] === 'number' ? r[i] : 0), 0) // "[x]" = 2 or fewer: not counted
      total += n
      add('UK', sex, r[0].trim(), n)
    }
  }
  totals.UK = total
}

const scandi = { SE: {}, NO: {}, DK: {} } // country -> { sex -> Map display -> count } kept for per-country scaling
function addScandi(country, sex, display, count, years) {
  const perM = (count / (BIRTHS[country] * years)) * 1000000
  add('Scandinavia', sex, display, perM / 3) // average over the three countries
}

function readScb(file) {
  const sheets = readXlsx(file, (n) => /^(Flickor|Pojkar) \d{4}$/.test(n))
  const years = new Set()
  for (const [name, rows] of Object.entries(sheets)) {
    const [, who, y] = name.match(/^(\w+) (\d{4})$/)
    if (+y < WINDOW.from || +y > WINDOW.to) continue
    years.add(y)
    for (const r of rows) if (typeof r[0] === 'number' && typeof r[2] === 'string' && typeof r[3] === 'number') {
      addScandi('SE', who === 'Flickor' ? 'F' : 'M', r[2].trim(), r[3], 1)
    }
  }
  return years.size
}

function readDst(file) {
  const html = readFileSync(file, 'utf8')
  for (const m of html.matchAll(/<caption[^>]*>(.*?)<\/caption>([\s\S]*?)<\/table>/g)) {
    const sex = /pige/i.test(m[1]) ? 'F' : 'M'
    for (const r of m[2].matchAll(/<tr>\s*<td>\d+<\/td>\s*<td>([^<]+)<\/td>\s*<td>([\d.\s]+)<\/td>/g)) {
      addScandi('DK', sex, r[1].trim(), Number(r[2].replace(/[.\s]/g, '')), 1)
    }
  }
}

// Norway: the 2025 top-50 file (clean-norway-top50.mjs) has real counts per spelling; the cleaned
// history (clean-norway-history.mjs) has top-10 ranks only, 1880 to 2025.
// ASSUMPTION: for 2011 to 2024 a rank gets the count the 2025 file shows for that rank (girls 386
// down to 308, boys 477 down to 337), so that part of the popularity is an estimate. Names that
// were top 10 only before 2011 get the smallest popularity (a vintage name).
// Respellings are separate Names. Of a group's spellings, only the group name itself and
// spellings of at least MIN_SPELLING births are kept (the rest are typo-sized).
const MIN_SPELLING = 20
function readNorway(top50File, historyFile) {
  const est = { F: [], M: [] } // count by rank 1..10 in 2025
  const years = WINDOW.to - WINDOW.from + 1
  const [h1, ...l1] = readFileSync(top50File, 'utf8').trim().split('\n')
  if (h1 !== 'gender,rank,group,group_count,spelling,spelling_count') throw new Error('unexpected Norway top-50 header')
  for (const line of l1) {
    const [g, r, group, gc, spelling, sc] = line.split(',')
    const sx = g === 'girl' ? 'F' : 'M'
    if (+r <= 10) est[sx][+r - 1] = Number(gc)
    if (spelling === group || Number(sc) >= MIN_SPELLING) addScandi('NO', sx, spelling, Number(sc), years)
  }
  const [h2, ...l2] = readFileSync(historyFile, 'utf8').trim().split('\n')
  if (h2 !== 'year,gender,rank,name,combined_spellings') throw new Error('unexpected Norway history header')
  for (const line of l2) {
    const [y, g, r, name] = line.split(',')
    const sx = g === 'girl' ? 'F' : 'M'
    if (+y >= WINDOW.to) continue // 2025 comes from the top-50 file
    if (+y < WINDOW.from) addScandi('NO', sx, name, 0.01, years)
    else addScandi('NO', sx, name, est[sx][+r - 1], years)
  }
}

function readItaly(file) {
  const html = readFileSync(file, 'utf8')
  const parts = html.split(/Most popular Italian (boy|girl) names/i) // [pre, 'boy', body, 'girl', body]
  for (let i = 1; i < parts.length; i += 2) {
    const sex = /girl/i.test(parts[i]) ? 'F' : 'M'
    for (const m of parts[i + 1].matchAll(/(\d+)\.<\/span>\s*([^<]+)</g)) add('Italy', sex, m[2].trim(), 31 - Number(m[1])) // rank 1 -> 30
  }
}

function readIbge(file) {
  for (const { sexo, loc, res } of JSON.parse(readFileSync(file, 'utf8'))) {
    if (loc === 'BR') continue // national list repeats names already in the state lists
    for (const r of res) add('Brazil', sexo, titleCase(r.nome), r.frequencia)
  }
}

/** Existing starter names: folded key -> Set of genders. */
export function readSeedNames(seedFile) {
  const sql = readFileSync(seedFile, 'utf8')
  const out = new Map()
  for (const m of sql.matchAll(/^\('((?:[^']|'')+)', '(boy|girl|neutral)'/gm)) {
    const name = m[1].replace(/''/g, "'")
    const k = fold(name)
    if (!out.has(k)) out.set(k, { display: name, genders: new Set() })
    out.get(k).genders.add(m[2])
  }
  return out
}

// popularity (integer > 0) of a Name in a market, for a sex
const scale = (market, value) => {
  if (market === 'UK' || market === 'US') return (value / totals[market]) * 1000000
  if (market === 'Brazil') return value / 1000
  return value // Scandinavia (already per million), Italy (31 - rank)
}

export function build({ seed }) {
  // 1. gather keys and per-sex popularity per market
  const keys = new Map() // key -> { pop: {market:{M,F}}, variants: Map }
  for (const [market, bySex] of Object.entries(hits)) {
    for (const [sex, m] of Object.entries(bySex)) {
      for (const [key, e] of m) {
        const k = keys.get(key) ?? { pop: {}, variants: new Map() }
        ;(k.pop[market] ??= { M: 0, F: 0 })[sex] += scale(market, e.count)
        for (const [d, c] of e.variants) k.variants.set(d, (k.variants.get(d) ?? 0) + c)
        keys.set(key, k)
      }
    }
  }
  // 2. gender(s) per key
  const rows = []
  for (const [key, k] of keys) {
    const sum = { M: 0, F: 0 }
    for (const p of Object.values(k.pop)) { sum.M += p.M; sum.F += p.F }
    const sd = seed.get(key)
    let genders
    if (sd) genders = [...sd.genders]
    else if (GENDER_OVERRIDES[key]) genders = [GENDER_OVERRIDES[key]]
    else {
      const t = sum.M + sum.F
      const minority = Math.min(sum.M, sum.F) / t
      genders = [minority >= NEUTRAL_SHARE ? 'neutral' : sum.M > sum.F ? 'boy' : 'girl']
    }
    // display: accented spelling preferred, else most common; never all-caps
    const ranked = [...k.variants].sort((a, b) => b[1] - a[1])
    const accented = ranked.find(([d]) => /[^\u0000-\u007f]/.test(d))
    let display = sd?.display ?? (accented ?? ranked[0])[0]
    if (display === display.toUpperCase()) display = titleCase(display)
    for (const gender of genders) {
      const markets = {}
      for (const [market, p] of Object.entries(k.pop)) {
        const v = gender === 'boy' ? p.M : gender === 'girl' ? p.F : p.M + p.F
        const pop = Math.max(1, Math.round(v))
        if (v <= 0) continue
        markets[market] = pop
      }
      rows.push({ key, display, gender, markets, existing: !!sd })
    }
  }
  return rows
}

/** Apply the floors: keep a market row only if it clears the floor (or the name is existing). */
export function applyFloors(rows, floors = FLOORS) {
  const out = []
  for (const r of rows) {
    const markets = {}
    for (const [m, pop] of Object.entries(r.markets)) if (r.existing || pop >= floors[m][r.gender]) markets[m] = pop
    if (Object.keys(markets).length) out.push({ ...r, markets })
  }
  return out
}

export function calibrate(rows) {
  const res = {}
  for (const m of Object.keys(FLOORS)) {
    res[m] = {}
    for (const g of ['boy', 'girl', 'neutral']) {
      const pops = rows.filter((r) => r.gender === g && r.markets[m]).map((r) => r.markets[m]).sort((a, b) => b - a)
      const t = g === 'neutral' ? 300 : TARGET
      res[m][g] = { available: pops.length, floorForTarget: pops.length > t ? pops[t - 1] : 'all' }
    }
  }
  return res
}

function main() {
  const { values } = parseArgs({ options: {
    raw: { type: 'string' }, ssa: { type: 'string' }, ons: { type: 'string' }, norway: { type: 'string', default: 'scripts/names/source-data/norway-top50-2025.csv' }, 'norway-history': { type: 'string', default: 'scripts/names/source-data/norway-top10-history.csv' },
    seed: { type: 'string', default: 'supabase/seed/names_starter.sql' },
    out: { type: 'string', default: 'scripts/names/source-data/candidates.json' },
    calibrate: { type: 'boolean', default: false },
  } })
  for (const k of ['raw', 'ssa', 'ons']) if (!values[k]) { console.error(`missing --${k}`); process.exit(1) }
  readSsa(values.ssa); readOns(values.ons)
  readScb(join(values.raw, 'scb.xlsx')); readDst(join(values.raw, 'dst-2025.html')); readNorway(values.norway, values['norway-history'])
  readItaly(join(values.raw, 'italy.html')); readIbge(join(values.raw, 'ibge.json'))
  const all = build({ seed: readSeedNames(values.seed) })
  if (values.calibrate) { console.log(JSON.stringify(calibrate(all), null, 1)); return }
  const rows = applyFloors(all).sort((a, b) => a.key.localeCompare(b.key) || a.gender.localeCompare(b.gender))
  mkdirSync(dirname(values.out), { recursive: true })
  writeFileSync(values.out, JSON.stringify(rows.map(({ key, display, gender, markets, existing }) => ({ key, display, gender, markets, existing })), null, 0).replace(/\},\{/g, '},\n{') + '\n')
  const per = {}
  for (const r of rows) for (const m of Object.keys(r.markets)) { per[m] ??= { boy: 0, girl: 0, neutral: 0 }; per[m][r.gender]++ }
  console.log(`Wrote ${rows.length} candidates to ${values.out}`); console.table(per)
}
if (process.argv[1] === fileURLToPath(import.meta.url)) main()
