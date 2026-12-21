#!/usr/bin/env node
// Validates the national-statistics import (issue #13): candidates, tag batches, generated SQL.
// Usage: node scripts/names/validate-import.mjs
// Exit code 1 on any error. Prints deck sizes per gender and origin for the default deck.
import { readFileSync } from 'node:fs'
import { fold, MARKETS } from './lib.mjs'
import { readTags } from './tags.mjs'
import { readSeedNames, FLOORS } from './build-candidates.mjs'
import { generate, featureBlurb } from './build-sql.mjs'

const SEED = 'supabase/seed/names_starter.sql', CANDS = 'scripts/names/source-data/candidates.json', TAGS = 'scripts/names/source-data/tags', SQL = 'supabase/seed/names_import.sql'
const errors = []
const err = (m) => errors.push(m)

const seed = readSeedNames(SEED)
const cands = JSON.parse(readFileSync(CANDS, 'utf8'))
const { tags, errors: tagErrors } = readTags(TAGS)
tagErrors.forEach(err)

// --- candidates
const seen = new Set()
for (const c of cands) {
  const id = `${c.key}/${c.gender}`
  if (seen.has(id)) err(`duplicate candidate ${id}`)
  seen.add(id)
  if (!['boy', 'girl', 'neutral'].includes(c.gender)) err(`${id}: bad gender`)
  if (fold(c.display) !== c.key) err(`${id}: display ${c.display} does not fold to key`)
  if (!/^[A-ZÀ-Þ][A-Za-zÀ-ÿ'-]{1,19}$/.test(c.display)) err(`${id}: bad display format ${c.display}`)
  if (!Object.keys(c.markets).length) err(`${id}: no market rows`)
  for (const [m, p] of Object.entries(c.markets)) {
    if (!MARKETS.includes(m)) err(`${id}: unknown market ${m}`)
    if (!Number.isInteger(p) || p <= 0) err(`${id}: ${m} popularity ${p}`)
    if (!c.existing && p < FLOORS[m][c.gender]) err(`${id}: ${m} popularity ${p} below floor`)
  }
}
const existing = cands.filter((c) => c.existing)
const seedIds = new Set([...seed].flatMap(([k, v]) => [...v.genders].map((g) => `${k}/${g}`)))
for (const id of seedIds) if (!seen.has(id)) err(`starter name ${id} missing from candidates (no market data)`)
if (existing.some((c) => !seedIds.has(`${c.key}/${c.gender}`))) err('existing candidate not in the starter seed')

// --- tags
function vowelGroups(n) {
  const s = n.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z]/g, '')
  let c = (s.match(/[aeiouy]+/g) || []).length
  if (/[^aeiouy]e$/.test(s) && !/(le|ie)$/.test(s) && c > 1) c--
  return Math.max(c, 1)
}
const byId = new Map(cands.map((c) => [`${c.key}/${c.gender}`, c]))
const tagged = new Set()
let reviewSyl = 0
for (const t of tags) {
  const id = `${t.key}/${t.gender}`, at = `${t.where} ${id}`
  const c = byId.get(id)
  if (!c) { err(`${at}: no such candidate`); continue }
  if (c.existing) err(`${at}: names in the starter seed must not be tagged here`)
  if (tagged.has(id)) err(`${at}: tagged twice`)
  tagged.add(id)
  if (!t.origins.length || t.origins.length > 3) err(`${at}: 1 to 3 origins`)
  if (!t.style_tags.length || t.style_tags.length > 3) err(`${at}: 1 to 3 style tags`)
  if (!Number.isInteger(t.syllables) || t.syllables < 1 || t.syllables > 5) err(`${at}: syllables ${t.syllables}`)
  else { const v = vowelGroups(c.display); if (Math.abs(v - t.syllables) >= 3) err(`${at}: syllables ${t.syllables} vs vowel groups ${v}`); else if (v !== t.syllables) reviewSyl++ }
  if (!t.blurb || t.blurb.length > 90) err(`${at}: blurb length ${t.blurb?.length}`)
  if (t.display) {
    if (fold(t.display) !== t.key) err(`${at}: display ${t.display} does not fold to key`)
    if (!/^[A-ZÀ-Þ][A-Za-zÀ-ÿ'-]{1,19}$/.test(t.display)) err(`${at}: bad display format`)
  }
}

// --- generated descriptions: from tags only, short, and no meaning-like wording
for (const t of tags) {
  const c = byId.get(`${t.key}/${t.gender}`)
  if (!c || c.existing) continue
  const b = featureBlurb(c.display, t.origins, t.style_tags)
  if (b.length > 90) err(`${t.where} ${t.key}: generated blurb too long (${b.length})`)
  if (/\bmeaning\b|\bmeans\b/i.test(b) || b.includes('undefined')) err(`${t.where} ${t.key}: generated blurb is odd: ${b}`)
}

// --- generated SQL is in sync and never touches starters
let sql = ''
try { sql = readFileSync(SQL, 'utf8') } catch { err(`${SQL} missing: run node scripts/names/build-sql.mjs`) }
if (sql) {
  if (sql !== generate({ candidates: cands, tags, seed })) err(`${SQL} is out of date: run node scripts/names/build-sql.mjs`)
  if (/is_starter\s*=/.test(sql) || /\bdelete\b|\btruncate\b|\bdrop\s+(table|column|index|function|policy)\b/i.test(sql)) err('SQL must not touch is_starter or delete rows')
  if ((sql.match(/'Meaning uncertain'/g) ?? []).length < tagged.size) err('new names must default to "Meaning uncertain"')
}

// --- report
const deck = { boy: 0, girl: 0, neutral: 0 }
const origins = {}
for (const [k, v] of seed) for (const g of v.genders) deck[g]++
for (const t of tags) { deck[t.gender]++; if (t.gender === 'boy') for (const o of t.origins) origins[o] = (origins[o] ?? 0) + 1 }
console.log(`candidates ${cands.length} (starter ${existing.length}), tagged ${tagged.size}, untagged ${cands.length - existing.length - tagged.size}`)
console.log('names in the table after import (starter + tagged):', deck)
console.log('syllable counts differing from the vowel heuristic by 1:', reviewSyl)
if (deck.boy < 1000 && deck.girl < 1000 && deck.neutral < 1000) err('no gender reaches 1,000 names (issue #13 done-when)')
if (errors.length) { console.log(`\nERRORS (${errors.length}):`); errors.slice(0, 60).forEach((e) => console.log('  ' + e)); process.exit(1) }
console.log('\nOK')
