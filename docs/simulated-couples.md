# Simulated couples (match rate and deck depth)

`scripts/simulate-couples.sh` plays simulated couples against `public.suggest_names` on a **local** Postgres and reports match rate, time to first match and deck depth. It is for issue #11 (part of #4): there are only two real users, so we tune with simulated ones.

## Run it

You need a local Postgres 14+ (`psql` on the path) and a role that can create databases.

```bash
# 1. Build a scratch database: Supabase stubs (roles, auth.users, auth.uid()), every migration, the seeds
#    (starter names, the national-statistics import, the per-market starter sets).
PGHOST=localhost PGUSER=postgres bash scripts/sim/setup-local-db.sh        # creates "swiper_sim"

# 2. Simulate.
PGHOST=localhost PGUSER=postgres scripts/simulate-couples.sh
```

Notes:
- Local only. Both scripts refuse a non-loopback / non-socket server. No Supabase credentials are used or needed. Setup drops and recreates the scratch database, so never point it at anything you care about.
- The simulation runs in one transaction that is rolled back, so it leaves the database as it found it. It takes about 30 s with the defaults.
- `pgvector` is not needed. Migration 1 only uses it for `names.embedding`, which stays null in v1, so setup swaps that column type on a temporary copy of the migration. The repo's migration files are not changed.

## Settings (environment variables)

| Variable | Default | Meaning |
|---|---|---|
| `PGDATABASE` | `swiper_sim` | Database to use |
| `COUPLES` | `30` | Couples per overlap and variant |
| `OVERLAPS` | `0,0.5,0.9` | Taste overlap values: 0 = unrelated taste, 1 = same taste |
| `LIKE_RATE` | `0.25` | Share of the deck each partner would like |
| `NOISE` | `0.5` | Per-name randomness on top of taste (higher = less predictable) |
| `GENDERS` | `girl` | Nursery gender filter, comma separated (`girl`, `boy,neutral`, ...). All origins. |
| `MARKETS` | empty (all) | Nursery market filter, comma separated (`UK`, `UK,Italy`, ...). |
| `BATCH` | `10` | Names per `suggest_names` call |
| `SEED` | `0.42` | Between -1 and 1. Same seed and same data gives the same report |
| `VARIANTS` | `full`, `no_pending`, `no_rejected`, `plain`, `random` (see below) | Comma separated `label=schema.function` pairs to compare |

## Comparing the Pending boost and the Rejected signal

The comparison is switched with `VARIANTS`. Each variant is a function with the same shape as `suggest_names(int)`. Every variant is run on the same simulated couples and tastes, so differences come from the function, not from luck. By default the script compares:

| Variant | What it is |
|---|---|
| `full` | The installed `public.suggest_names` |
| `no_pending` | The same function with the Pending boost off |
| `no_rejected` | The same function with the Rejected signal off |
| `plain` | Neither |
| `random` | A control deck with no taste ranking at all (it still respects the gender and market filters) |

`scripts/sim/make-variants.sql` builds the three `sim.*` copies from the installed function's own text, so they always match what is installed. It stops with an error if the Pending or Rejected lines it switches off are no longer there.

```bash
VARIANTS="full=public.suggest_names,plain=sim.suggest_plain" scripts/simulate-couples.sh
```

## How a simulated couple works

- Each partner has a random weight for every tag, origin and syllable count. Partner B's weights are `overlap * A + sqrt(1 - overlap^2) * independent`. A name's appeal is its mean token weight plus noise; a partner likes the top `LIKE_RATE` share of the names the filter allows.
- Partners swipe in turn, one batch each, swiping every name they are offered, until `suggest_names` returns nothing (deck dry).
- This is a model, not real taste. It rewards the same signals `suggest_names` uses (tags, origins, syllables), so it tests the mechanics, not whether people really behave that way. Likes and dislikes are only ever "like the top `LIKE_RATE`" or not.

## Reading the report

- **% matched / median swipes to 1st match**: swipes are both partners combined. The median counts couples that matched.
- **matches/100 swipes (whole run)**: once a deck runs dry every mutual like has become a match, so this number only depends on the data and the overlap; it does not separate variants. Use the `@50/@100/@200` columns, which count matches after that many combined swipes, to compare how fast variants find matches. If a deck runs dry first, the final count is used.
- **reachable matches**: names both partners would like, the ceiling on matches for that couple.
- **Deck target**: counts names per gender in the database against the 1,000 target, and checks that no name was offered twice to the same partner.
- **reachable matches** is worked out over all names of the chosen gender, so it ignores a market filter. Under a market filter the deck is smaller than the ceiling suggests.
- **Embeddings**: the script does not decide; see the verdict below.

## Practical notes

- Keep one run to about 30 simulated couples or fewer (`COUPLES` times the number of overlap values times 5 variants). The whole run is one transaction, and a very long one gets much slower. Run the overlaps one at a time (`OVERLAPS=0.5`) instead of all at once.
- Do not kill a run with `pkill` on the client: the database keeps the transaction going. Stop it with `select pg_terminate_backend(pid) from pg_stat_activity where datname = 'swiper_sim'`, and re-run `scripts/sim/setup-local-db.sh` before the next one if you did.
- A run of 6 couples per cell takes about 2 minutes.

## Results (20 December 2026, 2,546 names, 1,059 girls and 1,060 boys)

Girls, all origins, all markets. Combined swipes of both partners; 25% of names liked; seed as shown. Each cell is an average over the couples. Overlap 0.5 uses 16 couples (seed 0.17); 0 and 0.9 use 6 (seed 0.42), so those are indicative only.

| Taste overlap | Variant | Median swipes to first match | Matches by 100 swipes | Matches by 200 swipes |
|---|---|---|---|---|
| 0.5 | full | 34 | 4.3 | 12.3 |
| 0.5 | no Pending boost | 32 | 3.9 | 4.4 |
| 0.5 | no Rejected signal | 45 | 4.2 | 11.5 |
| 0.5 | neither | 29 | 4.1 | 4.4 |
| 0.5 | random deck | 203 | 0.1 | 0.4 |
| 0 | full | 54 | 3.8 | 8.7 |
| 0 | no Pending boost | 19 | 3.8 | 4.3 |
| 0 | random deck | 296 | 0.2 | 0.5 |
| 0.9 | full | 38 | 4.5 | 11.8 |
| 0.9 | no Pending boost | 46 | 4.3 | 5.2 |
| 0.9 | random deck | 237 | 0.2 | 0.5 |

Every couple matched in every run. Each partner could be offered all 1,059 names with **no name offered twice** (30 couples, 0 repeats), so the deck target (at least 1,000 names per partner for a boy or a girl deck) passes.

With a market filter (overlap 0.5, 6 couples, same settings):

| Nursery | Names in the deck | Median swipes to first match | Matches by 200 swipes (full / no Pending / random) |
|---|---|---|---|
| Boys, UK only | 893 | 20 | 9.8 / 0.8 / 0.3 |
| Girls, Italy only | 29 | 26 | 2.3 / 2.3 / 2.5 |

### What this shows

- **The ranking works in the model.** A taste-ranked deck finds a first match in about 30 to 50 combined swipes and about 12 matches in 200 swipes at overlap 0.5, against 200 swipes for a first match and under half a match in 200 for a random deck.
- **The Pending boost is the biggest effect.** Without it matches by 200 swipes fall to about 4, roughly a third. It only starts at 15 likes, which at a 25% like rate is about 60 swipes each (120 combined), so the gain shows after 100 combined swipes, not before. A boost that starts earlier would be a cheap thing to test.
- **The Rejected signal shows no measurable effect** here (11.5 against 12.3 matches, within the noise of 16 couples). Only names both partners disliked contribute, and in this model they are a small share of what each partner sees. It is kept because it was agreed, not because the simulation supports it.
- **The deck target holds for the default deck but not under a market filter.** A boy deck filtered to the UK has 893 names (names without market data still pass) and a girl deck filtered to Italy has 29. Scandinavia and Brazil are also short. The Settings chips show these counts before saving.
- **Under a single-market filter the starter set is small.** A UK-only boy deck has only about 12 starters; after those, and until 15 likes, the two partners are shown unrelated random names, so matches are rare in the first 100 swipes (0.7) until the Pending boost starts. Growing the sets, or starting the boost earlier for filtered decks, is a follow-up to consider.

### Do we need embeddings?

**No evidence of it, so they stay out.** "Low" needs a number; this is the working definition: fewer than 5 matches in the first 200 combined swipes, or a median of more than 100 swipes to a first match, at overlap 0.5. The full deck gets 12.3 and 34. The honest caveat is that the simulated taste is built from the same tags the ranker uses (style, origin, syllables, gender), so this test cannot show that the tags are too coarse for real people. It shows the mechanics work, that the deck does not run dry or repeat, and that nothing here points to embeddings. Revisit with the first real couples' match counts.
