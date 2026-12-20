import {
  animate,
  motion,
  useMotionValue,
  useMotionValueEvent,
  useReducedMotion,
  useTransform,
  type MotionValue,
  type PanInfo,
} from 'framer-motion'
import { useImperativeHandle, type Ref } from 'react'
import { knownMeaning, type NameCard } from '../lib/types'

export type CardHandle = { fly: (liked: boolean) => void }

type Props = {
  card: NameCard
  surname: string
  isTop: boolean
  /** 0 to 1: how far the top card has been pulled away. The card behind rises as it grows. */
  progress: MotionValue<number>
  onCommit: (card: NameCard, liked: boolean) => void
  ref?: Ref<CardHandle>
}

const DISTANCE = 100
const VELOCITY = 500

export default function SwipeCard({ card, surname, isTop, progress, onCommit, ref }: Props) {
  const reduce = useReducedMotion()
  const x = useMotionValue(0)
  const y = useMotionValue(0)
  // The card has weight: it tilts in 3D with the drag, leans with the pull, and its shadow deepens as it lifts.
  const rotate = useTransform(x, [-220, 0, 220], reduce ? [0, 0, 0] : [-12, 0, 12])
  const rotateY = useTransform(x, [-220, 0, 220], reduce ? [0, 0, 0] : [-14, 0, 14])
  const rotateX = useTransform(y, [-120, 0, 120], reduce ? [0, 0, 0] : [8, 0, -8])
  const shadow = useTransform(
    x,
    [-220, 0, 220],
    [
      '0 24px 50px -14px rgba(15,23,42,0.40)',
      '0 10px 40px -12px rgba(15,23,42,0.25)',
      '0 24px 50px -14px rgba(15,23,42,0.40)',
    ],
  )
  // Green wash for a like, quiet grey for a pass.
  const likeWash = useTransform(x, [10, DISTANCE * 1.4], [0, 0.32])
  const passWash = useTransform(x, [-DISTANCE * 1.4, -10], [0.3, 0])
  const likeMark = useTransform(x, [20, DISTANCE], [0, 1])
  const passMark = useTransform(x, [-DISTANCE, -20], [1, 0])
  // The card behind rises to take its place as this one leaves.
  const backScale = useTransform(progress, [0, 1], [0.94, 1])
  const backY = useTransform(progress, [0, 1], [30, 0])
  useMotionValueEvent(x, 'change', (v) => {
    if (isTop) progress.set(Math.min(Math.abs(v) / DISTANCE, 1))
  })
  const last = surname.trim()

  function fly(liked: boolean, velocity = 0) {
    if (reduce) {
      onCommit(card, liked)
      return
    }
    const dir = liked ? 1 : -1
    // Carry the speed of the throw into the exit, so a hard flick leaves faster than a gentle push.
    animate(x, dir * 560, { type: 'spring', stiffness: 220, damping: 26, velocity: velocity * dir > 0 ? velocity : 0, restDelta: 40 })
    animate(y, -30, { duration: 0.3, ease: 'easeOut' })
    animate(progress, 1, { duration: 0.2 })
    window.setTimeout(() => onCommit(card, liked), 240)
  }

  useImperativeHandle(ref, () => ({ fly: (liked: boolean) => fly(liked) }))

  function onDragEnd(_: unknown, info: PanInfo) {
    const { offset, velocity } = info
    if (offset.x > DISTANCE || (velocity.x > VELOCITY && offset.x > 20)) fly(true, velocity.x)
    else if (offset.x < -DISTANCE || (velocity.x < -VELOCITY && offset.x < -20)) fly(false, velocity.x)
    else {
      // Not far enough: settle back with a small bounce.
      animate(x, 0, { type: 'spring', stiffness: 380, damping: 22 })
      animate(y, 0, { type: 'spring', stiffness: 380, damping: 22 })
    }
  }

  return (
    <motion.article
      data-testid={isTop ? 'top-card' : 'back-card'}
      aria-hidden={isTop ? undefined : true}
      aria-label={isTop ? `${card.name} ${last}`.trim() : undefined}
      initial={false}
      drag={isTop && !reduce}
      dragConstraints={{ left: 0, right: 0, top: 0, bottom: 0 }}
      dragElastic={{ left: 1, right: 1, top: 0.25, bottom: 0.25 }}
      dragMomentum={false}
      whileDrag={reduce ? undefined : { scale: 1.03 }}
      onDragEnd={isTop ? onDragEnd : undefined}
      style={{
        x: isTop ? x : 0,
        y: isTop ? y : backY,
        rotate: isTop ? rotate : 0,
        rotateY: isTop ? rotateY : 0,
        rotateX: isTop ? rotateX : 0,
        scale: isTop ? undefined : backScale,
        boxShadow: isTop ? shadow : undefined,
        transformPerspective: 900,
        zIndex: isTop ? 2 : 1,
      }}
      className="absolute inset-0 flex cursor-grab select-none flex-col overflow-hidden rounded-3xl bg-white p-6 shadow-[0_10px_40px_-12px_rgba(15,23,42,0.25)] ring-1 ring-neutral-200 active:cursor-grabbing"
    >
      {isTop && (
        <>
          <motion.div
            aria-hidden
            style={{ opacity: likeWash }}
            className="pointer-events-none absolute inset-0 bg-emerald-400"
          />
          <motion.div
            aria-hidden
            style={{ opacity: passWash }}
            className="pointer-events-none absolute inset-0 bg-neutral-400"
          />
          <motion.span
            aria-hidden
            style={{ opacity: likeMark }}
            className="pointer-events-none absolute left-5 top-5 flex size-12 items-center justify-center rounded-full bg-white/90 text-emerald-600 shadow-sm"
          >
            <svg viewBox="0 0 24 24" className="size-6" fill="currentColor">
              <path d="M12 21s-7.5-4.6-9.6-9.2C.9 8.4 2.8 5 6.2 5c2 0 3.2 1 3.8 2 .6-1 1.8-2 3.8-2 3.4 0 5.3 3.4 3.8 6.8C19.5 16.4 12 21 12 21z" />
            </svg>
          </motion.span>
          <motion.span
            aria-hidden
            style={{ opacity: passMark }}
            className="pointer-events-none absolute right-5 top-5 flex size-12 items-center justify-center rounded-full bg-white/90 text-neutral-600 shadow-sm"
          >
            <svg viewBox="0 0 24 24" className="size-6" fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round">
              <path d="M6 6l12 12M18 6L6 18" />
            </svg>
          </motion.span>
        </>
      )}

      <div className="mt-14 flex flex-col gap-3">
        <span className="w-fit rounded-full bg-neutral-100 px-3 py-1 text-xs font-semibold uppercase tracking-wide text-neutral-600">
          {card.gender}
        </span>
        <h2 className="break-words text-5xl font-bold leading-[1.05] tracking-tight text-neutral-900">
          {card.name}
          {last && <span className="block text-3xl font-medium text-neutral-600">{last}</span>}
        </h2>
        {card.origins.length > 0 && (
          <p className="text-sm font-medium text-indigo-700">{card.origins.join(' · ')}</p>
        )}
      </div>

      <div className="mt-6 flex min-h-0 flex-1 flex-col gap-4 overflow-hidden">
        {knownMeaning(card.meaning) && (
          <div>
            <p className="text-xs font-semibold uppercase tracking-wide text-neutral-600">Meaning</p>
            <p className="text-lg leading-snug text-neutral-800">{knownMeaning(card.meaning)}</p>
          </div>
        )}
        {card.blurb && <p className="text-base italic leading-snug text-neutral-500">{card.blurb}</p>}
      </div>

      {card.style_tags.length > 0 && (
        <ul className="mt-4 flex flex-wrap gap-2">
          {card.style_tags.slice(0, 4).map((t) => (
            <li key={t} className="rounded-full bg-indigo-50 px-3 py-1 text-xs font-medium text-indigo-700">
              {t}
            </li>
          ))}
        </ul>
      )}
    </motion.article>
  )
}
