import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { supabase } from '../lib/supabase'
import { friendlyError } from '../lib/errors'
import { knownMeaning, type Gender, type ScreenProps } from '../lib/types'
import { describeError } from '../shortlist/errors'
import { fullName } from '../shortlist/names'
import { EmptyState, ErrorBox, GenderChip, SkeletonList, focusRing } from '../shortlist/ui'

type Swipe = { name_id: number; liked: boolean }
type NameInfo = { id: number; name: string; gender: Gender; origins: string[]; meaning: string | null }

const PAGE = 30
const ROWS = 1000 // the most rows the API returns per request

/** Everything this person has swiped, newest first, fetched in pages of 1000. */
async function loadMySwipes(): Promise<{ rows: Swipe[]; error: string | null }> {
  const rows: Swipe[] = []
  for (let from = 0; ; from += ROWS) {
    const res = await supabase
      .from('swipes')
      .select('name_id, liked')
      .order('created_at', { ascending: false })
      .range(from, from + ROWS - 1)
    const err = describeError(res)
    if (err) return { rows, error: err }
    const batch = (res.data ?? []) as Swipe[]
    rows.push(...batch)
    if (batch.length < ROWS) return { rows, error: null }
  }
}

export default function LikesScreen({ nursery }: ScreenProps) {
  const [swipes, setSwipes] = useState<Swipe[] | null>(null)
  const [matchIds, setMatchIds] = useState<Set<number>>(new Set())
  const [info, setInfo] = useState<Map<number, NameInfo>>(new Map())
  const [view, setView] = useState<'likes' | 'dislikes'>('likes')
  const [shown, setShown] = useState(PAGE)
  const [loadError, setLoadError] = useState<string | null>(null)
  const [saveError, setSaveError] = useState<string | null>(null)
  const [busyId, setBusyId] = useState<number | null>(null)
  const [confirming, setConfirming] = useState<number | null>(null)
  const nurseryId = nursery.id

  const load = useCallback(async () => {
    const [mine, m] = await Promise.all([
      loadMySwipes(),
      supabase.from('matches').select('name_id').eq('nursery_id', nurseryId),
    ])
    const mErr = describeError(m)
    if (mine.error || mErr) {
      setLoadError(mine.error ?? mErr)
      return
    }
    setMatchIds(new Set((m.data ?? []).map((r) => r.name_id as number)))
    setSwipes(mine.rows)
    setLoadError(null)
  }, [nurseryId])

  useEffect(() => {
    const t = window.setTimeout(() => void load(), 0)
    return () => window.clearTimeout(t)
  }, [load])

  const list = useMemo(
    () => (swipes ?? []).filter((s) => s.liked === (view === 'likes')),
    [swipes, view],
  )
  const likeCount = useMemo(() => (swipes ?? []).filter((s) => s.liked).length, [swipes])
  const dislikeCount = (swipes?.length ?? 0) - likeCount
  const visible = list.slice(0, shown)

  // Fetch the details only for the names on screen.
  const need = visible.map((s) => s.name_id).filter((id) => !info.has(id))
  const needKey = need.join(',')
  useEffect(() => {
    if (!needKey) return
    let stopped = false
    void (async () => {
      const ids = needKey.split(',').map(Number)
      const found: NameInfo[] = []
      for (let i = 0; i < ids.length; i += 100) {
        const res = await supabase
          .from('names')
          .select('id, name, gender, origins, meaning')
          .in('id', ids.slice(i, i + 100))
        const err = describeError(res)
        if (err) {
          if (!stopped) setLoadError(err)
          return
        }
        found.push(...((res.data ?? []) as NameInfo[]))
      }
      if (!stopped) setInfo((prev) => new Map([...prev, ...found.map((n) => [n.id, n] as const)]))
    })()
    return () => {
      stopped = true
    }
  }, [needKey])

  async function flip(id: number, liked: boolean) {
    setBusyId(id)
    setSaveError(null)
    const { error } = await supabase.from('swipes').upsert({ name_id: id, liked }, { onConflict: 'user_id,name_id' })
    setBusyId(null)
    if (error) {
      setSaveError(`Could not save that change. ${friendlyError(error.message)}`)
      return
    }
    setSwipes((prev) => (prev ?? []).map((s) => (s.name_id === id ? { ...s, liked } : s)))
    // Flipping a like to a dislike removes its match (the database does it); flipping back may
    // make one again if the partner still likes it, so look at the matches again.
    void load()
  }

  function onFlip(s: Swipe) {
    if (s.liked && matchIds.has(s.name_id)) setConfirming(s.name_id)
    else void flip(s.name_id, !s.liked)
  }

  const confirmingName = confirming != null ? info.get(confirming) : undefined

  return (
    <section className="mx-auto flex max-w-md flex-col gap-4 p-4">
      <header>
        <h1 className="text-2xl font-semibold text-neutral-900">Likes and dislikes</h1>
        <p className="text-sm text-neutral-600">Only you can see this. Change your mind any time.</p>
      </header>

      <div role="group" aria-label="Show" className="grid grid-cols-2 gap-1 rounded-xl bg-neutral-100 p-1">
        {(['likes', 'dislikes'] as const).map((v) => (
          <button
            key={v}
            type="button"
            aria-pressed={view === v}
            onClick={() => {
              setView(v)
              setShown(PAGE)
            }}
            className={`min-h-11 rounded-lg px-3 text-sm font-medium ${focusRing} ${
              view === v ? 'bg-white text-neutral-900 shadow-sm' : 'text-neutral-600'
            }`}
          >
            {v === 'likes' ? 'Likes' : 'Dislikes'}
            {swipes && <span className="text-neutral-600"> ({v === 'likes' ? likeCount : dislikeCount})</span>}
          </button>
        ))}
      </div>

      {loadError && <ErrorBox message={loadError} onRetry={() => void load()} />}
      {saveError && (
        <p role="alert" className="rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-800">
          {saveError}
        </p>
      )}
      {!swipes && !loadError && <SkeletonList />}
      {swipes && list.length === 0 && (
        <EmptyState title={view === 'likes' ? 'No likes yet' : 'No dislikes yet'}>
          Names you {view === 'likes' ? 'like' : 'dislike'} while swiping show up here.
        </EmptyState>
      )}
      {list.length > 0 && (
        <ul className="flex flex-col gap-3">
          {visible.map((s) => {
            const n = info.get(s.name_id)
            const isMatch = s.liked && matchIds.has(s.name_id)
            return (
              <li key={s.name_id} className="rounded-2xl border border-neutral-200 bg-white p-4 shadow-sm">
                {n ? (
                  <>
                    <div className="flex flex-wrap items-center gap-2">
                      <h2 className="text-lg font-semibold text-neutral-900">{fullName(n.name, nursery.surname)}</h2>
                      <GenderChip gender={n.gender} />
                      {isMatch && (
                        <span className="rounded-full bg-indigo-50 px-2 py-0.5 text-xs font-medium text-indigo-800">
                          Match
                        </span>
                      )}
                    </div>
                    {n.origins.length > 0 && <p className="mt-1 text-xs text-neutral-500">{n.origins.join(', ')}</p>}
                    {knownMeaning(n.meaning) && <p className="mt-2 text-sm text-neutral-800">{knownMeaning(n.meaning)}</p>}
                  </>
                ) : (
                  <div className="h-10 animate-pulse rounded-lg bg-neutral-100 motion-reduce:animate-none" aria-hidden />
                )}
                <button
                  type="button"
                  disabled={busyId === s.name_id}
                  onClick={() => onFlip(s)}
                  aria-label={`${s.liked ? 'Change to dislike' : 'Change to like'}: ${n ? n.name : 'this name'}`}
                  className={`mt-3 min-h-11 rounded-lg border border-neutral-300 px-4 text-sm font-medium text-neutral-800 disabled:opacity-60 ${focusRing}`}
                >
                  {busyId === s.name_id ? 'Saving…' : s.liked ? 'Change to dislike' : 'Change to like'}
                </button>
              </li>
            )
          })}
        </ul>
      )}
      {list.length > shown && (
        <button
          type="button"
          onClick={() => setShown((c) => c + PAGE)}
          className={`min-h-11 rounded-lg border border-neutral-300 px-4 text-sm font-medium text-neutral-800 ${focusRing}`}
        >
          Show more
        </button>
      )}

      {confirming != null && (
        <ConfirmRemoveMatch
          name={confirmingName ? fullName(confirmingName.name, nursery.surname) : 'This name'}
          onCancel={() => setConfirming(null)}
          onConfirm={() => {
            const id = confirming
            setConfirming(null)
            void flip(id, false)
          }}
        />
      )}
    </section>
  )
}

function ConfirmRemoveMatch({ name, onCancel, onConfirm }: { name: string; onCancel: () => void; onConfirm: () => void }) {
  const keep = useRef<HTMLButtonElement>(null)
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => {
    keep.current?.focus()
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onCancel()
      if (e.key !== 'Tab' || !box.current) return
      const items = [...box.current.querySelectorAll<HTMLElement>('button')]
      const first = items[0]
      const last = items[items.length - 1]
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault()
        last.focus()
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault()
        first.focus()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onCancel])

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-neutral-900/60 p-4 sm:items-center">
      <div
        ref={box}
        role="alertdialog"
        aria-modal="true"
        aria-labelledby="remove-match-title"
        aria-describedby="remove-match-body"
        className="w-full max-w-sm rounded-3xl bg-white p-6 shadow-2xl"
      >
        <h2 id="remove-match-title" className="text-xl font-semibold text-neutral-900">
          Remove this match?
        </h2>
        <p id="remove-match-body" className="mt-2 text-neutral-700">
          {name} is a match. Changing it to a dislike removes it from the shortlist for both of you, along with any
          ranking and head-to-head results for it. Your partner is not told.
        </p>
        <div className="mt-6 flex flex-col gap-3">
          <button
            ref={keep}
            type="button"
            onClick={onCancel}
            className={`min-h-12 rounded-full bg-indigo-600 px-6 font-semibold text-white ${focusRing}`}
          >
            Keep it as a like
          </button>
          <button
            type="button"
            onClick={onConfirm}
            className={`min-h-12 rounded-full px-6 font-semibold text-rose-700 ring-1 ring-rose-300 ${focusRing}`}
          >
            Remove match
          </button>
        </div>
      </div>
    </div>
  )
}
