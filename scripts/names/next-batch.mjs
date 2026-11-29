#!/usr/bin/env node
// Prints the next untagged candidates, most widely popular first, for tagging.
// Usage: node scripts/names/next-batch.mjs [--gender boy|girl|neutral] [--n 150] [--candidates f] [--tags dir]
import { readFileSync } from 'node:fs'
import { parseArgs } from 'node:util'
import { readTags } from './tags.mjs'

const { values } = parseArgs({ options: {
  gender: { type: 'string' }, n: { type: 'string', default: '150' },
  candidates: { type: 'string', default: 'scripts/names/source-data/candidates.json' }, tags: { type: 'string', default: 'scripts/names/source-data/tags' },
} })
const cands = JSON.parse(readFileSync(values.candidates, 'utf8'))
const done = new Set(readTags(values.tags).tags.map((t) => `${t.key}/${t.gender}`))
const rank = (r) => Object.keys(r.markets).length * 1e9 + Math.max(...Object.entries(r.markets).map(([m, p]) => (m === 'Italy' ? p * 100 : m === 'Brazil' ? p * 10 : p)))
const todo = cands.filter((r) => !r.existing && !done.has(`${r.key}/${r.gender}`) && (!values.gender || r.gender === values.gender))
  .sort((a, b) => rank(b) - rank(a)).slice(0, Number(values.n))
for (const r of todo) console.log(`${r.key}\t${r.gender[0]}\t${r.display}\t${Object.keys(r.markets).join(',')}`)
console.error(`untagged total: ${cands.filter((r) => !r.existing && !done.has(`${r.key}/${r.gender}`)).length}`)
