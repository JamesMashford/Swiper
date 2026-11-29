// Tag batch format shared by build-sql, validate-import and next-batch (issue #13).
//
// scripts/names/source-data/tags/batch-NNN.txt, one name per line, separated by |:
//   key  gender  origins  styles  syllables  blurb  [display]
// key      folded name (matches scripts/names/source-data/candidates.json)
// gender   b | g | n   (boy | girl | neutral)
// origins  comma list of origin codes, styles comma list of style codes (below)
// blurb    one friendly line, at most 90 characters
// display  optional: the correctly accented spelling, when the source gave none (e.g. Brazil)
// Lines starting with # are comments.
import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'

export const ORIGIN_CODES = {
  En: 'English', Ir: 'Irish', Sc: 'Scottish', We: 'Welsh', Fr: 'French', Sp: 'Spanish', It: 'Italian',
  Ge: 'German', Sk: 'Scandinavian', Pt: 'Portuguese', Gr: 'Greek', La: 'Latin', He: 'Hebrew', Ar: 'Arabic',
  In: 'Indian', Ja: 'Japanese', Af: 'African', Sl: 'Slavic', Ce: 'Celtic', Ot: 'Other',
}
export const STYLE_CODES = {
  cl: 'classic', mo: 'modern', vi: 'vintage', na: 'nature', sh: 'short', lo: 'long', st: 'strong', so: 'soft',
  ro: 'royal', li: 'literary', bi: 'biblical', my: 'mythological', un: 'unisex-feel', pl: 'playful', el: 'elegant',
}
export const GENDER_CODES = { b: 'boy', g: 'girl', n: 'neutral' }

export function readTags(dir) {
  const out = []
  const errors = []
  for (const f of readdirSync(dir).filter((x) => /^batch-\d+\.txt$/.test(x)).sort()) {
    readFileSync(join(dir, f), 'utf8').split('\n').forEach((line, i) => {
      if (!line.trim() || line.startsWith('#')) return
      const where = `${f}:${i + 1}`
      const c = line.split('|')
      if (c.length < 6 || c.length > 7) return errors.push(`${where}: expected 6 or 7 columns, got ${c.length}`)
      const [key, g, o, s, syl, blurb, display] = c
      const gender = GENDER_CODES[g]
      const origins = o.split(',').map((x) => ORIGIN_CODES[x])
      const style_tags = s.split(',').map((x) => STYLE_CODES[x])
      if (!gender) errors.push(`${where} ${key}: bad gender ${g}`)
      if (origins.includes(undefined)) errors.push(`${where} ${key}: bad origin code in ${o}`)
      if (style_tags.includes(undefined)) errors.push(`${where} ${key}: bad style code in ${s}`)
      out.push({ key, gender, origins, style_tags, syllables: Number(syl), blurb, display: display || undefined, where })
    })
  }
  return { tags: out, errors }
}
