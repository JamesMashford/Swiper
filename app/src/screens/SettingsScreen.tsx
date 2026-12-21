import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react'
import { friendlyError } from '../lib/errors'
import { supabase } from '../lib/supabase'
import { GENDERS, MARKETS, ORIGINS, type ScreenProps } from '../lib/types'

const card = 'rounded-xl border border-neutral-200 bg-white p-4'
const field =
  'min-h-11 w-full min-w-0 rounded-lg border border-neutral-400 px-3 py-2 text-base focus-visible:border-neutral-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-rose-600'
const primary =
  'min-h-11 rounded-lg bg-rose-600 px-4 py-2 text-base font-medium text-white focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-rose-600 disabled:opacity-60'
const secondary =
  'min-h-11 rounded-lg border border-neutral-300 px-4 py-2 text-base font-medium text-neutral-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-rose-600 disabled:opacity-60'

const danger =
  'min-h-11 rounded-lg border border-red-700 bg-white px-4 py-2 text-base font-medium text-red-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-red-700 disabled:opacity-60'

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className={`${card} flex flex-col gap-3`}>
      <h2 className="text-lg font-semibold">{title}</h2>
      {children}
    </section>
  )
}

function Chip({
  label,
  selected,
  onClick,
  count,
}: {
  label: string
  selected: boolean
  onClick: () => void
  /** How many names this chip holds under the current filters; left out when unknown. */
  count?: number
}) {
  return (
    <button
      type="button"
      aria-pressed={selected}
      onClick={onClick}
      className={`min-h-11 rounded-full border px-4 text-base capitalize focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-rose-600 ${
        selected
          ? 'border-rose-600 bg-rose-600 text-white'
          : 'border-neutral-300 bg-white text-neutral-900'
      }`}
    >
      {label}
      {count !== undefined && ' '}
      {count !== undefined && (
        <span className={`ml-0.5 text-sm tabular-nums ${selected ? 'text-white/85' : 'text-neutral-600'}`}>
          {count}
          <span className="sr-only"> names</span>
        </span>
      )}
    </button>
  )
}

const sameSet = (a: string[], b: string[]) => [...a].sort().join() === [...b].sort().join()
const toggle = (list: string[], value: string) =>
  list.includes(value) ? list.filter((v) => v !== value) : [...list, value]

export default function SettingsScreen({
  nursery,
  members,
  userId,
  email,
  refreshNursery,
  signOut,
}: ScreenProps) {
  const me = members.find((m) => m.user_id === userId)
  const partner = members.find((m) => m.user_id !== userId)

  const [surname, setSurname] = useState(nursery.surname)
  // null = not edited yet, so the field follows the saved name as soon as it arrives.
  const [nameDraft, setNameDraft] = useState<string | null>(null)
  const displayName = nameDraft ?? me?.display_name ?? ''
  const setDisplayName = setNameDraft
  const [genders, setGenders] = useState<string[]>(nursery.genders)
  const [origins, setOrigins] = useState<string[]>(nursery.origins)
  const [markets, setMarkets] = useState<string[]>(nursery.markets)
  // Names per origin under the gender and market chips as they are now (not only as saved).
  const [counts, setCounts] = useState<Record<string, number> | null>(null)
  const [busy, setBusy] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<Record<string, string>>({})
  const [copied, setCopied] = useState(false)
  const [confirmLeave, setConfirmLeave] = useState(false)
  const [rotated, setRotated] = useState<string | null>(null)
  const codeRef = useRef<HTMLParagraphElement>(null)

  const countKey = `${[...genders].sort().join()}|${[...markets].sort().join()}`
  useEffect(() => {
    let stopped = false
    const [g, m] = countKey.split('|')
    void supabase
      .rpc('origin_name_counts', { p_genders: g ? g.split(',') : [], p_markets: m ? m.split(',') : [] })
      .then(({ data, error: err }) => {
        if (stopped) return
        // An older database may not have the function yet: show the chips without counts.
        if (err || !Array.isArray(data)) return setCounts(null)
        setCounts(Object.fromEntries((data as { origin: string; names: number }[]).map((r) => [r.origin, r.names])))
      })
    return () => {
      stopped = true
    }
  }, [countKey])

  function flash(key: string, text: string) {
    setNotice((n) => ({ ...n, [key]: text }))
    setTimeout(() => setNotice((n) => ({ ...n, [key]: '' })), 2500)
  }

  async function run(key: string, action: () => Promise<string | null>, ok?: string) {
    setBusy(key)
    setError(null)
    const msg = await action()
    setBusy(null)
    if (msg) setError(msg)
    else if (ok) flash(key, ok)
  }

  async function copyCode() {
    try {
      await navigator.clipboard.writeText(nursery.invite_code)
      setCopied(true)
      setTimeout(() => setCopied(false), 1500)
    } catch {
      const el = codeRef.current
      if (el) {
        const range = document.createRange()
        range.selectNodeContents(el)
        const sel = window.getSelection()
        sel?.removeAllRanges()
        sel?.addRange(range)
      }
      setError('Could not copy automatically. The code is selected: press and hold to copy it.')
    }
  }

  const rotateCode = () =>
    run('rotate', async () => {
      const { data, error: err } = await supabase.rpc('rotate_invite_code')
      if (err) return friendlyError(err.message)
      await refreshNursery()
      setRotated(typeof data === 'string' ? data : null)
      return null
    })

  const leaveNursery = () =>
    run('leave', async () => {
      const { error: err } = await supabase.rpc('leave_nursery')
      if (err) return friendlyError(err.message)
      // The nursery is gone, so reloading sends the app back to the nursery setup screen.
      await refreshNursery()
      return null
    })

  const saveSurname = (e: FormEvent) => {
    e.preventDefault()
    run(
      'surname',
      async () => {
        const { error: err } = await supabase
          .from('nurseries')
          .update({ surname: surname.trim() })
          .eq('id', nursery.id)
        if (err) return friendlyError(err.message)
        await refreshNursery()
        return null
      },
      'Saved',
    )
  }

  const saveName = (e: FormEvent) => {
    e.preventDefault()
    const name = displayName.trim()
    if (!name) return setError('Your name cannot be empty.')
    run(
      'name',
      async () => {
        const { error: err } = await supabase
          .from('profiles')
          .update({ display_name: name })
          .eq('id', userId)
        if (err) return friendlyError(err.message)
        await refreshNursery()
        setNameDraft(null)
        return null
      },
      'Saved',
    )
  }

  const toggleGender = (g: string) => {
    if (genders.includes(g) && genders.length === 1) {
      setError('Keep at least one gender selected.')
      return
    }
    setGenders(toggle(genders, g))
  }

  const filtersChanged =
    !sameSet(genders, nursery.genders) ||
    !sameSet(origins, nursery.origins) ||
    !sameSet(markets, nursery.markets)

  const saveFilters = () =>
    run(
      'filters',
      async () => {
        const { error: err } = await supabase
          .from('nurseries')
          .update({ genders, origins, markets })
          .eq('id', nursery.id)
        if (err) return friendlyError(err.message)
        await refreshNursery()
        return null
      },
      'Saved. The new filters apply to both of you.',
    )

  return (
    <div className="mx-auto flex max-w-md flex-col gap-4 overflow-x-hidden p-4">
      <h1 className="text-2xl font-semibold">Settings</h1>

      {error && (
        <div
          role="alert"
          className="flex items-start justify-between gap-2 rounded-lg bg-red-50 py-2 pl-3 text-sm text-red-800"
        >
          <span className="py-2">{error}</span>
          <button
            type="button"
            aria-label="Dismiss error"
            onClick={() => setError(null)}
            className="-my-2 min-h-11 min-w-11 text-lg"
          >
            ×
          </button>
        </div>
      )}

      <Section title="Nursery">
        <div className="text-center">
          <p className="text-sm text-neutral-600">Invite code</p>
          <p
            ref={codeRef}
            data-testid="invite-code"
            className="my-1 select-all break-all text-3xl font-semibold tracking-widest"
          >
            {nursery.invite_code}
          </p>
          <button type="button" className={secondary} onClick={copyCode}>
            {copied ? 'Copied' : 'Copy code'}
          </button>
          <div className="mt-3 flex flex-col items-center gap-2">
            <button type="button" className={secondary} disabled={busy === 'rotate'} onClick={rotateCode}>
              {busy === 'rotate' ? 'Making a new code…' : 'New invite code'}
            </button>
            <p className="text-sm text-neutral-600">
              Use this if the code was shared by mistake. The old code stops working straight away.
            </p>
            {rotated && (
              <p role="status" className="text-sm font-medium text-green-800">
                New code: <span data-testid="rotated-code">{rotated}</span>. The old code no longer works.
              </p>
            )}
          </div>
        </div>

        {partner ? (
          <p className="text-center text-neutral-800">Linked with {partner.display_name}</p>
        ) : (
          <div className="flex flex-col items-center gap-2">
            <p className="text-neutral-800">Waiting for your partner</p>
            <button
              type="button"
              className={secondary}
              disabled={busy === 'check'}
              onClick={() =>
                run(
                  'check',
                  async () => {
                    await refreshNursery()
                    return null
                  },
                  'Checked',
                )
              }
            >
              {notice.check || 'Check'}
            </button>
          </div>
        )}

        <form onSubmit={saveSurname} className="flex flex-col gap-2">
          <label htmlFor="surname" className="text-sm text-neutral-700">
            Surname
          </label>
          <div className="flex gap-2">
            <input
              id="surname"
              className={field}
              autoComplete="family-name"
              maxLength={60}
              value={surname}
              onChange={(e) => setSurname(e.target.value)}
            />
            <button className={primary} disabled={busy === 'surname'}>
              Save
            </button>
          </div>
          {notice.surname && (
            <p role="status" className="text-sm text-green-700">
              {notice.surname}
            </p>
          )}
        </form>
      </Section>

      <Section title="Your name">
        <form onSubmit={saveName} className="flex flex-col gap-2">
          <label htmlFor="display-name" className="text-sm text-neutral-600">
            Display name
          </label>
          <div className="flex gap-2">
            <input
              id="display-name"
              className={field}
              autoComplete="name"
              maxLength={60}
              value={displayName}
              onChange={(e) => setDisplayName(e.target.value)}
            />
            <button className={primary} disabled={busy === 'name'}>
              Save
            </button>
          </div>
          {notice.name && (
            <p role="status" className="text-sm text-green-700">
              {notice.name}
            </p>
          )}
        </form>
      </Section>

      <Section title="Name filters">
        <p className="text-sm text-neutral-600">
          These filters apply to both of you. Changes affect the names each of you is shown next.
        </p>
        <fieldset className="flex flex-col gap-2">
          <legend className="mb-1 text-sm font-medium">Gender (pick at least one)</legend>
          <div className="flex flex-wrap gap-2">
            {GENDERS.map((g) => (
              <Chip key={g} label={g} selected={genders.includes(g)} onClick={() => toggleGender(g)} />
            ))}
          </div>
        </fieldset>
        <fieldset className="flex flex-col gap-2">
          <legend className="mb-1 text-sm font-medium">Origin (none selected = all origins)</legend>
          {counts && (
            <p className="text-sm text-neutral-600">
              The number on each chip is how many names it holds with your gender and market choices.
            </p>
          )}
          <div className="flex flex-wrap gap-2">
            {ORIGINS.map((o) => (
              <Chip
                key={o}
                label={o}
                selected={origins.includes(o)}
                onClick={() => setOrigins(toggle(origins, o))}
                count={counts ? (counts[o] ?? 0) : undefined}
              />
            ))}
          </div>
        </fieldset>
        <fieldset className="flex flex-col gap-2">
          <legend className="mb-1 text-sm font-medium">Market (none selected = all markets)</legend>
          <p className="text-sm text-neutral-600">
            Names that are popular in the markets you pick. Names we have no market data for are
            still shown.
          </p>
          <div className="flex flex-wrap gap-2">
            {MARKETS.map((m) => (
              <Chip
                key={m}
                label={m}
                selected={markets.includes(m)}
                onClick={() => setMarkets(toggle(markets, m))}
              />
            ))}
          </div>
        </fieldset>
        <div className="flex items-center gap-3">
          <button
            type="button"
            className={primary}
            disabled={busy === 'filters' || !filtersChanged}
            onClick={saveFilters}
          >
            Save filters
          </button>
          {notice.filters && (
            <p role="status" className="text-sm text-green-700">
              {notice.filters}
            </p>
          )}
        </div>
      </Section>

      <Section title="Account">
        <p className="break-all text-neutral-800">
          Signed in as <span className="font-medium">{email ?? 'unknown'}</span>
        </p>
        <button
          type="button"
          className={secondary}
          disabled={busy === 'signout'}
          onClick={() =>
            run('signout', async () => {
              await signOut()
              return null
            })
          }
        >
          Sign out
        </button>
      </Section>

      <Section title="Leave nursery">
        <p className="text-neutral-800">
          Leaving removes you from this nursery and clears the matches you shared, along with the
          rankings and head-to-head choices built on them. Your own swipes are kept. You can start a
          new nursery or join another one afterwards.
        </p>
        {!confirmLeave ? (
          <button type="button" className={danger} onClick={() => setConfirmLeave(true)}>
            Leave nursery
          </button>
        ) : (
          <div role="group" aria-label="Confirm leaving" className="flex flex-col gap-3 rounded-lg border border-red-300 bg-red-50 p-3">
            <p className="font-medium text-red-900">
              Leave this nursery for good? This cannot be undone.
            </p>
            <div className="flex flex-wrap gap-2">
              <button type="button" className={danger} disabled={busy === 'leave'} onClick={leaveNursery}>
                {busy === 'leave' ? 'Leaving…' : 'Yes, leave nursery'}
              </button>
              <button type="button" className={secondary} disabled={busy === 'leave'} onClick={() => setConfirmLeave(false)}>
                Cancel
              </button>
            </div>
          </div>
        )}
      </Section>

      <footer className="pb-4 text-center text-sm text-neutral-600">Swiper</footer>
    </div>
  )
}
