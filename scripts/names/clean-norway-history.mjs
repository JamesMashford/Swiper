#!/usr/bin/env node
// Cleans the supplied Norway "historical top 10" CSVs (1880-2025, ';'-separated, one row per year,
// names in capitals, "*" marks a combination of spellings with the same pronunciation) into one
// long file: year,gender,rank,name,combined_spellings   (gender is girl or boy).
// Usage: node scripts/names/clean-norway-history.mjs <girls.csv> <boys.csv> [out.csv]
// The files do not name their publisher; Norway (SSB) is an inference (see docs/names-import.md).
import { readFileSync, writeFileSync } from 'node:fs'
import { titleCase } from './lib.mjs'

const [girls, boys, out = 'scripts/names/source-data/norway-top10-history.csv'] = process.argv.slice(2)
if (!girls || !boys) { console.error('Usage: clean-norway-history.mjs <girls.csv> <boys.csv> [out.csv]'); process.exit(1) }

const rows = ['year,gender,rank,name,combined_spellings']
const problems = []
for (const [file, gender] of [[girls, 'girl'], [boys, 'boy']]) {
  for (const line of readFileSync(file, 'utf8').split(/\r?\n/)) {
    const c = line.split(';')
    if (!/^\d{4}$/.test(c[0])) continue // header and footnote
    const cells = c.slice(1, 11)
    if (cells.length !== 10 || cells.some((x) => !x.trim())) { problems.push(`${gender} ${c[0]}: expected 10 names`); continue }
    const seen = new Set()
    cells.forEach((raw, i) => {
      const combined = raw.trim().endsWith('*')
      const name = titleCase(raw.trim().replace(/\*$/, ''))
      if (!/^[\p{L}'-]{2,19}$/u.test(name)) problems.push(`${gender} ${c[0]}: odd name ${raw}`)
      if (seen.has(name)) problems.push(`${gender} ${c[0]}: ${name} twice`)
      seen.add(name)
      rows.push(`${c[0]},${gender},${i + 1},${name},${combined}`)
    })
  }
}
if (problems.length) { console.error(problems.join('\n')); process.exit(1) }
writeFileSync(out, rows.join('\n') + '\n')
console.log(`wrote ${rows.length - 1} rows to ${out}`)
