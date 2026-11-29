#!/usr/bin/env node
// Downloads the reachable public sources into a raw directory (not committed).
// Usage: node scripts/names/fetch-sources.mjs <raw-dir>
// Supplied by hand (their hosts block automated clients here): the SSA zip (www.ssa.gov),
// the ONS workbook, and the Norway CSV. See docs/names-import.md.
import { execFileSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const dir = process.argv[2]
if (!dir) { console.error('Usage: node scripts/names/fetch-sources.mjs <raw-dir>'); process.exit(1) }
mkdirSync(dir, { recursive: true })

// curl honours the HTTPS proxy settings of the environment; Node's fetch does not.
async function get(url, binary = false) {
  const buf = execFileSync('curl', ['-fsSL', '--max-time', '120', url], { maxBuffer: 1 << 28 })
  return binary ? buf : buf.toString('utf8')
}

// Sweden: SCB top-100 per year 1998-2021 (CC0/CC BY, see docs/data-sources.md)
writeFileSync(join(dir, 'scb.xlsx'), await get(
  'https://www.scb.se/hitta-statistik/statistik-efter-amne/befolkning-och-levnadsforhallanden/ovrigt/namnstatistik/pong/tabell-och-diagram/nyfodda--efter-namngivningsar-och-tilltalsnamn-topp-100-uppdateras-ej/namn--nyfodda-flickor-och-pojkar-19982021/', true))
// Denmark: DST newborn top 50 per sex, 2025
writeFileSync(join(dir, 'dst-2025.html'), await get(
  'https://www.dst.dk/DstDk-Global/sider/ajax.aspx?controlid=%7BE53ECEF3-D45A-4245-9544-1DE42E43A5D6%7D&p1=2025_2'))
// Italy: third-party top 30 (ranks only)
writeFileSync(join(dir, 'italy.html'), await get('https://euronamecheck.eu/top/italy'))
// Brazil: IBGE 2010 census, top 20 per sex, decade and state (plus the national list)
const states = [11,12,13,14,15,16,17,21,22,23,24,25,26,27,28,29,31,32,33,35,41,42,43,50,51,52,53]
const out = []
for (const decada of [1990, 2000, 2010]) {
  for (const sexo of ['F', 'M']) {
    for (const loc of ['BR', ...states]) {
      const url = `https://servicodados.ibge.gov.br/api/v2/censos/nomes/ranking?decada=${decada}&sexo=${sexo}` + (loc === 'BR' ? '' : `&localidade=${loc}`)
      const j = await get(url).then(JSON.parse)
      out.push({ decada, sexo, loc, res: j[0]?.res ?? [] })
    }
  }
}
writeFileSync(join(dir, 'ibge.json'), JSON.stringify(out))
console.log('fetched into', dir)
