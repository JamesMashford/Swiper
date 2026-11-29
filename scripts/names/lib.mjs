// Shared helpers for the national-statistics import (issue #13).
import { execFileSync } from 'node:child_process'

export const MARKETS = ['UK', 'US', 'Scandinavia', 'Italy', 'Brazil']

/** Fold a name to its matching key: lower case, accents removed, Nordic letters mapped. */
export function fold(name) {
  return name
    .toLowerCase()
    .replace(/ø/g, 'o')
    .replace(/æ/g, 'ae')
    .replace(/œ/g, 'oe')
    .replace(/ß/g, 'ss')
    .replace(/ð/g, 'd')
    .replace(/þ/g, 'th')
    .replace(/ł/g, 'l')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^a-z'-]/g, '')
}

export function titleCase(s) {
  return s.toLowerCase().replace(/(^|[-' ])(\p{L})/gu, (_, a, b) => a + b.toUpperCase())
}

const decode = (s) =>
  s.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(+n))

const colIndex = (ref) => [...ref.replace(/\d+/g, '')].reduce((n, ch) => n * 26 + ch.charCodeAt(0) - 64, 0) - 1

/** Minimal .xlsx reader (needs the `unzip` command). Returns { sheetName: rows[][] }. */
export function readXlsx(file, wanted) {
  const unzip = (p) => execFileSync('unzip', ['-p', file, p], { maxBuffer: 1 << 29 }).toString('utf8')
  const shared = []
  try {
    for (const m of unzip('xl/sharedStrings.xml').matchAll(/<si>([\s\S]*?)<\/si>/g)) {
      shared.push(decode([...m[1].matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((t) => t[1]).join('')))
    }
  } catch { /* no shared strings */ }
  const wb = unzip('xl/workbook.xml')
  const rels = unzip('xl/_rels/workbook.xml.rels')
  const relTarget = Object.fromEntries(
    [...rels.matchAll(/<Relationship\b[^>]*>/g)].map((m) => [
      m[0].match(/Id="([^"]+)"/)[1],
      m[0].match(/Target="([^"]+)"/)[1],
    ]),
  )
  const out = {}
  for (const m of wb.matchAll(/<sheet\b[^>]*>/g)) {
    const name = decode(m[0].match(/name="([^"]*)"/)[1])
    if (wanted && !wanted(name)) continue
    const rid = m[0].match(/r:id="([^"]+)"/)[1]
    const target = relTarget[rid].replace(/^\/?(xl\/)?/, 'xl/')
    const xml = unzip(target)
    const rows = []
    for (const r of xml.matchAll(/<row\b[^>]*>([\s\S]*?)<\/row>/g)) {
      const row = []
      for (const c of r[1].matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const ref = c[1].match(/r="([A-Z]+\d+)"/)[1]
        const t = c[1].match(/t="(\w+)"/)?.[1]
        const body = c[2] ?? ''
        let v = body.match(/<v>([\s\S]*?)<\/v>/)?.[1]
        if (t === 's' && v !== undefined) v = shared[+v]
        else if (t === 'inlineStr') v = decode([...body.matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((x) => x[1]).join(''))
        else if (v !== undefined) v = t === 'str' ? decode(v) : Number.isNaN(Number(v)) ? v : Number(v)
        row[colIndex(ref)] = v
      }
      rows.push(row)
    }
    out[name] = rows
  }
  return out
}
