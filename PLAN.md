# Swiper: baby name app plan (personal v1)

Two expectant parents link accounts, swipe on baby names, and get suggestions weighted toward names they both like.

Vocabulary (Name, Origin, Market, Pending, Match, Split, Rejected) is in [`GLOSSARY.md`](GLOSSARY.md). The decision that a Name belongs to one gender is in [`docs/adr/0001-names-are-per-gender.md`](docs/adr/0001-names-are-per-gender.md). Interfaces and exact behaviour are in [`docs/build-contract.md`](docs/build-contract.md), which wins over this file when they differ. The decisions for the name database and swipe behaviour are recorded in issue #4.

## Decisions

| Area | Decision |
|---|---|
| Platform | Mobile-first PWA: React + Vite + TypeScript (not React Native Web) |
| UI | Tailwind + shadcn/ui, Framer Motion for swipe cards; visual theme decided later |
| Backend | Supabase: Auth, Postgres, Realtime. No embeddings and no Edge Functions so far (see Suggestions) |
| Hosting | Vercel |
| Auth | Email and password (Supabase Auth). Magic link, Google and Apple dropped for simplicity |
| Linking | Invite code (e.g. `BABY-7K2Q`) creating a shared "nursery" |
| Rating | Tinder-style swipe: right = like, left = dislike |
| Visibility | Partners only ever see mutual matches. Split and Rejected names are states the app never shows to either partner |
| Dislikes | Recorded per person. One partner's dislike never hides a name from the other on its own. A Match needs both partners to like the same Name. A partner who swiped one gender version of a name is not offered the other (ADR 0001). Either partner can change their own swipes on the Likes screen; flipping a Match asks first and the partner is not notified |
| Filters | Gender (boy/girl/neutral), origin, market (UK, US, Scandinavia, Italy, Brazil; default all), surname preview. Each origin chip shows how many names it holds under the current gender and market choices |
| Name data | Public national statistics for five markets (UK, US, Scandinavia, Italy, Brazil), enriched once offline with Claude. One row per name and gender; accents fold into one Name; respellings (Sofia, Sophia) are separate Names. Popularity is stored per market. Meaning is "Meaning uncertain" unless it comes from a reference source. Goal: at least 1,000 names per partner in the default deck (one gender, all origins) |
| Suggestions | Feature tags (style, origin, gender, syllables) computed in SQL, pre-generated blurbs, no live LLM calls. **No embeddings until simulated couples show a low match rate** (`docs/simulated-couples.md`) |
| Weighting v1 | 3x mutual likes, 1x own likes, 1x partner's likes, minus own dislikes, and a further minus for Rejected names (both partners disliked); Split adds nothing extra. From 15 likes, about 30% of each batch is Pending names (the partner liked, you have not swiped), taken from the taste-ranked part and only inside the current filters. Adaptive weighting later |
| Cold start | Fixed starter deck, used until 15 likes: about 30 names per market, spread across genders, origins and styles, drawn from the sets of the nursery's markets in turn (all five when no market is chosen) and never from another market's set |
| Solo mode | Swipe before partner joins; past likes are compared on linking |
| Matches | Ranked shortlist, head-to-head, real-time match alert |
| Scope | Personal project, free tiers, no monetisation |

## Data model

| Table | Purpose |
|---|---|
| `profiles` | Display name, linked to the Supabase login |
| `nurseries` | Shared space: invite code, surname, gender, origin and market filters |
| `nursery_members` | Links people to a nursery (max 2); RLS keeps access inside the nursery |
| `names` | One row per name and gender: origins, meaning, style tags, syllables, popularity, blurb, `is_starter`. (`embedding` exists but stays empty) |
| `markets`, `name_market_popularity` | The five markets, and how popular each name is in each (a name is "in" a market when it has a row) |
| `starter_market` | Which names are in each market's starter set |
| `swipes` | One row per person per name: like or dislike |
| `matches` | Created by a trigger when both partners like a name, removed when either flips to a dislike (rankings and duels go with it); watched by Realtime |
| `rankings` | Each partner's ordering of the shortlist |
| `duels` | Head-to-head results feeding an Elo score per match |

**Privacy:** RLS prevents either partner reading the other's swipes. Comparisons run in `SECURITY DEFINER` functions, so partners only see `matches`.

## Name data pipeline (one-off, offline)

Details and how to run it: [`docs/names-import.md`](docs/names-import.md); sources and licences: [`docs/data-sources.md`](docs/data-sources.md).

1. Collect public national statistics per market (UK ONS, US SSA, Statistics Sweden, Denmark and Norway for Scandinavia, Istat via a third-party page for Italy, IBGE for Brazil). The popularity floor is chosen per market so each gender has about 1,500 names where the source is long enough; Scandinavia, Italy and Brazil are shorter.
2. Claude tags each name offline: origin, style tags and syllables. The one-line description is built from those tags only, and every meaning is "Meaning uncertain".
3. A generated, idempotent seed adds the names and per-market popularity, keeping existing ids and starter flags.
4. No embedding step: embeddings come back only if the simulated couples show a low match rate.

## Suggestion engine: `suggest_names(n)`

1. Candidates: the nursery's gender, origin and market filters; exclude names this person has swiped and the other gender version of a name they swiped (accents folded). A name the partner disliked can still appear.
2. Fewer than 15 likes: serve the fixed starter deck, dealt from the starter sets of the nursery's markets one market after another in random order; the Pending boost is not used here. If the starters run out, carry on with other names.
3. From 15 likes: taste profile = 3 x matches + 1 x own likes + 1 x partner's likes - own dislikes - a further amount for Rejected names, over style, origin, gender and syllable tags.
4. About 30% of each batch is Pending names (taken from the taste-ranked part); about 20% is random, so tastes can shift.
5. Rank by tag overlap, not by embeddings.
6. Later: adaptive weighting based on the couple's match count.

## Screens

Sign-in, create/join nursery by code, filters and surname (origin chips show name counts), Swipe (physical cards: the full name with surname, meaning, blurb), Matches (a short celebration on a new match), Shortlist (drag-to-rank and head-to-head tabs), Likes (your own likes and dislikes, changeable).

## Build phases

1. Foundation: Vite PWA, Supabase project, email/password login, nurseries and invite codes.
2. Data: import script, Claude tagging, per-market statistics (no embeddings yet).
3. Core loop: swipe deck, `suggest_names`, match trigger, matches list.
4. Realtime: in-app match alerts, then web push (iOS needs the app on the home screen).
5. Shortlist: drag-to-rank, head-to-head with Elo, combined ranking.
6. Polish: visual theme, adaptive weighting.

## Open caveats

- Imported tags (origin, style, syllables) were written by Claude without a human review; names from languages such as Yoruba, Igbo and Punjabi deserve a native-speaker check.
- Scandinavia, Italy and Brazil are thin because their sources publish short lists; a nursery filtered to one of them sees few names.
- Norway's counts before 2025 are estimated from rank.
- Popularity is per market and not comparable across markets.
