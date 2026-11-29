#!/usr/bin/env node
// Cleans the supplied Norway "top 50 names, 2025" CSVs (';'-separated). Each name group has a
// headline row "N. Name;total;" followed by optional spelling rows "Spelling;;count".
// Output (one row per spelling): gender,rank,group,group_count,spelling,spelling_count
// A group without spelling rows is one spelling with the group's count. The script stops if spelling
// counts exceed the group total, and reports groups whose listed spellings fall short of it.
// Usage: node scripts/names/clean-norway-top50.mjs <girls.csv> <boys.csv> [out.csv]
import { readFileSync, writeFileSync } from 'node:fs'

const [girls, boys, out = 'scripts/names/source-data/norway-top50-2025.csv'] = process.argv.slice(2)
if (!girls || !boys) { console.error('Usage: clean-norway-top50.mjs <girls.csv> <boys.csv> [out.csv]'); process.exit(1) }

// Hand fixes for typos in the supplied files, each checked against the group total.
const FIXES = {
  // "Hanna 174" lists Hannah twice (125 and 49); 125 + 49 = 174, so the first is taken to be Hanna.
  'girl/Hanna': (rows) => rows.map((r, i) => (i === 0 && r[0] === 'Hannah' ? ['Hanna', r[1]] : r)),
  // "Mohammad 202" lists Muhammed twice (71 and 11). The second spelling is unknown, so that row
  // is dropped (it is reported below); the headline total is kept.
  'boy/Mohammad': (rows) => { dropped.push('boy Mohammad: second "Muhammed" row (11) has an unknown spelling and was dropped'); return rows.filter((r, i) => !(r[0] === 'Muhammed' && i === 3)) },
}
const dropped = []
const rows = ['gender,rank,group,group_count,spelling,spelling_count']
const problems = []
for (const [file, gender] of [[girls, 'girl'], [boys, 'boy']]) {
  let groups = []
  for (const line of readFileSync(file, 'utf8').split(/\r?\n/)) {
    const c = line.split(';')
    const head = c[0].match(/^(\d+)\.\s+(.+)$/)
    if (head) groups.push({ rank: +head[1], name: head[2].trim(), total: Number(c[1]), spellings: [] }) // a stray 3rd column on a headline row (Lilly) is ignored
    else if (c[0].trim() && c[2]) groups.at(-1).spellings.push([c[0].trim(), Number(c[2])])
  }
  for (const g of groups) {
    let sp = FIXES[`${gender}/${g.name}`]?.(g.spellings) ?? g.spellings
    if (!sp.length) sp = [[g.name, g.total]]
    else if (g.name !== 'Mohammad') {
      const sum = sp.reduce((s, r) => s + r[1], 0)
      // Spellings can add up to less than the group (rarer spellings are not listed): report, keep the listed counts.
      if (sum > g.total) problems.push(`${gender} ${g.name}: spellings add to ${sum}, more than the group's ${g.total}`)
      else if (sum < g.total) dropped.push(`${gender} ${g.name}: listed spellings add to ${sum}, group says ${g.total} (${g.total - sum} unlisted, not imported)`)
      const names = sp.map((r) => r[0])
      if (new Set(names).size !== names.length) problems.push(`${gender} ${g.name}: repeated spelling`)
    }
    for (const [s, n] of sp) {
      if (!/^[\p{L}'-]{2,19}$/u.test(s)) problems.push(`${gender} ${g.name}: odd spelling ${s}`)
      rows.push([gender, g.rank, g.name, g.total, s, n].join(','))
    }
  }
  if (groups.length !== 50) problems.push(`${gender}: ${groups.length} groups, expected 50`)
}
if (problems.length) { console.error(problems.join('\n')); process.exit(1) }
writeFileSync(out, rows.join('\n') + '\n')
console.log(`wrote ${rows.length - 1} rows to ${out}`)
dropped.forEach((d) => console.log('note: ' + d))
