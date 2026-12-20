# National name statistics import (issue #13, part of #4)

Adds names and per-market popularity from public statistics. Nothing here has been run against a live Supabase project.

## Run it (to refresh or extend)

```
node scripts/names/clean-norway-history.mjs <girls.csv> <boys.csv>   # once: writes source-data/norway-top10-history.csv
node scripts/names/clean-norway-top50.mjs <girls.csv> <boys.csv>     # once: writes source-data/norway-top50-2025.csv
node scripts/names/fetch-sources.mjs <raw-dir>          # SCB, DST, Italy page, IBGE API
node scripts/names/build-candidates.mjs --raw <raw-dir> --ssa <dir of yobYYYY.txt> \
     --ons babynames1996to2025.xlsx                     # writes scripts/names/source-data/candidates.json
node scripts/names/next-batch.mjs --gender girl --n 300 # untagged names, most widespread first
# write scripts/names/source-data/tags/batch-NNN.txt (format: header of scripts/names/tags.mjs)
node scripts/names/build-sql.mjs                        # writes supabase/seed/names_import.sql
node scripts/names/validate-import.mjs                  # must print OK
```

The SSA zip and the ONS workbook were supplied by hand (`www.ssa.gov` answers automated clients with 403). The Norway files are the supplied top-50 CSVs for 2025 (real counts, with a count per spelling; cleaned into `scripts/names/source-data/norway-top50-2025.csv`: gender, rank, group, group_count, spelling, spelling_count) and the two historical top-10 CSVs (ranks only; cleaned into `norway-top10-history.csv`: year, gender, rank, name, combined_spellings; capitals become Title Case, the `*` becomes `combined_spellings`). `data.ssb.no` is blocked from the build environment.

To apply: review `supabase/seed/names_import.sql`, then run it in the Supabase SQL editor after `names_starter.sql`. It is one transaction and safe to run repeatedly. Test locally with `supabase/tests/run_local.sh` (`names_import_test.sql`).

## What the import does

- One row per (name, gender). Existing rows keep their ids, `is_starter` flag and every filled field; only empty fields are filled (none are today). The SQL never updates or clears `is_starter`.
- Accents fold into one Name (`ø`→`o`, `æ`→`ae`, and so on); the display spelling is the most common accented spelling seen, or an explicit override in the tag batch (for example Brazil, whose API has no accents).
- Gender per Name is decided across all markets: a minority sex of at least 30% of births makes it `neutral`, else the majority sex. A name already in the starter seed keeps its seeded gender.
- `meaning` is "Meaning uncertain" for every new row (no reference source used). Origin, style tags and syllables were tagged by Claude from its own knowledge, in batches; **they have not been human-reviewed**. The blurb (one line, at most 90 characters) is **built from the origin and style tags only** by `featureBlurb` in `build-sql.mjs` (for example "Soft and elegant, with Indian roots."), and says nothing about meaning: the lines Claude first wrote for the batches sometimes read like meanings ("Prosperous and noble") while every imported meaning is "Meaning uncertain". The blurb column in the tag batch files is kept but no longer used. To update names already in a database, run `scripts/names/rewrite-blurbs.sql` (idempotent, imported names only); `scripts/names/check-blurbs-match.sh` checks the SQL and the generator write the same lines.
- `name_market_popularity` gets a row for each market where the name clears the floor, or where a starter name appears at all.
- New rows get `names.popularity` 1 to 100 on a log scale of the largest per-million figure in UK, US or Scandinavia (40 when only Italy or Brazil has it). Existing popularity is kept.

## Floors, windows and units

Recorded in `scripts/names/build-candidates.mjs` (`FLOORS`). Popularity is births per million in the market's window; windows are 2011 to 2025 (UK, US) and 2011 to 2021 (Sweden); Denmark and Norway are 2025 only.

| Market | Source | Floor (boy / girl / neutral) | Names kept (boy / girl / neutral) |
|---|---|---|---|
| UK | ONS, England and Wales | 25 / 34 / 8 | 1,549 / 1,516 / 316 |
| US | SSA | 29 / 38 / 14 | 1,531 / 1,525 / 317 |
| Scandinavia | SCB top 100 a year, DST top 50, Norway top 50 for 2025 (counts) plus yearly top 10 since 1880 (ranks only) | all | 225 / 240 / 8 |
| Italy | euronamecheck.eu top 30 (ranks, no counts) | all | 27 / 30 / 2 |
| Brazil | IBGE 2010 census, top 20 per decade and state | all | 64 / 103 / 2 |

**Norway 2025 has real counts; the history before it is rank-only.** Respellings are separate Names (Sofie 336 and Sophie 28), and of a group's spellings only the group name and spellings of at least 20 births are kept. Source quirks handled in `clean-norway-top50.mjs`: Hanna's breakdown names Hannah twice (125 and 49), so the first is taken to be Hanna; Mohammad's breakdown names Muhammed twice (71 and 11), and the second, of unknown spelling, is dropped; Nora and Mathias list 3 births fewer in their spellings than in their group totals (not imported). ASSUMPTION for 2011 to 2024: a rank gets the count that the 2025 file shows for that rank (girls 386 down to 308, boys 477 down to 337), so that part of Norway's figure is an estimate. A name that was in Norway's top 10 only before 2011 gets popularity 1. The files do not name their publisher; Norway (SSB) is an inference. Two rare Norwegian names that the 30% rule would call neutral (Åse, Kåre) are fixed to the Norwegian lists' sex (`GENDER_OVERRIDES`).

Scandinavia is a per-million average over the three countries; the approximate yearly births used (SE 110,000, NO 55,000, DK 60,000) are an assumption, not from a source file. Italy's figure is `31 - rank`; Brazil's is census frequency divided by 1,000. Numbers are not comparable across markets.

**The 1,500 target is only reachable for the UK and the US.** The Scandinavian, Italian and Brazilian sources publish short lists, so those markets are thin. A nursery filtered to Scandinavia, Italy or Brazil will see few names.

## What is tagged so far

Only tagged names are inserted. At the time of this PR: 945 boys, 949 girls and 347 neutral names are tagged, so after import the table holds 1,060 boys, 1,059 girls and 427 neutral names (starters included). Every Norwegian name from the Norway files is tagged. 2,650 candidates are untagged: mostly rarer UK and US names below the most widespread ones (see `next-batch.mjs`), and some word-names left out on purpose (baby, unknown, amen, praise and similar). Yoruba and Igbo names that are longer than five syllables are left out because the app's syllable range stops at five.

## Attribution

Show one credits line for the markets in use (see `docs/data-sources.md`). ONS requires: "Source: Office for National Statistics licensed under the Open Government Licence." SCB: "Source: Statistics Sweden" (not for data you have processed, which this import does).
