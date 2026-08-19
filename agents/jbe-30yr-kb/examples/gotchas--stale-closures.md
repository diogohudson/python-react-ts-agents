# jbe-30yr examples — gotchas.md § Stale closures in React effects and handlers

## Context

These examples are written against the quotery.io UI stack (React 19.2, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next). The real-code anchors come from `ui/src/features/insights/components/ai-sidebar.tsx` (a `document.addEventListener` keydown handler with per-key dependency cleanup, plus `useRef` guards) and `ui/src/features/insights/api.ts` (TanStack Query hooks).

The single most common failure mode across the three rules is the same: a closure captures a value from the render epoch that created it, and later re-invocations (timer ticks, subscription callbacks, async continuations) read that frozen copy instead of the current state.

### §1 — Read fresh state inside effects/handlers via refs or React 19's useEffectEvent instead of cloning the value into the closure and expecting it to stay live.

**Simple — right**
```tsx
import { useEffect, useRef } from "react"

function PollingWidget() {
  const filterRef = useRef<string>("all")

  return (
    <input
      onChange={(e) => {
        filterRef.current = e.target.value
      }}
    />
  )
}

function Poller({ onTick }: { onTick: (filter: string) => void }) {
  const filterRef = useRef("all")
  useEffect(() => {
    const id = setInterval(() => {
      // Reads the CURRENT filter at tick time, not the one from mount.
      onTick(filterRef.current)
    }, 5000)
    return () => clearInterval(id)
  }, [onTick])
}
```
**Simple — wrong** — violates: "Read fresh state inside effects/handlers via refs or React 19's useEffectEvent instead of cloning the value into the closure and expecting it to stay live"
```tsx
function Poller({ onTick }: { onTick: (filter: string) => void }) {
  const filter = "all" // pretend this can change via some handler
  useEffect(() => {
    const id = setInterval(() => {
      // `filter` is frozen at mount time because the effect ran with `[]`.
      onTick(filter)
    }, 5000)
    return () => clearInterval(id)
  }, [])
}
```
Why it fails: The callback closes over `filter` as it was in the render that mounted the effect (`[]` deps ⇒ effect runs once). Every tick for the component's lifetime calls `onTick` with the original "all" even after the user switches the filter. The value was cloned into the closure, so it never "stays live."

**Complex — right**
```tsx
import { useEffect, useRef } from "react"
import { useBoardFilters } from "../api" // TanStack Query hook

// Mirrors the ai-sidebar.tsx pattern: a ref is the read-latest escape hatch.
export function AutoRefreshTotalsBoard() {
  const { data: filters } = useBoardFilters()
  const filtersRef = useRef(filters)
  filtersRef.current = filters // keep the ref in sync on every render

  useEffect(() => {
    const id = setInterval(() => {
      // At each tick we read filtersRef.current, i.e. the newest query result.
      invalidateQueries({ queryKey: ["board", filtersRef.current] })
    }, 10_000)
    return () => clearInterval(id)
  }, []) // intentionally [] — the ref is read, not the closure value
}
```
**Complex — wrong**
```tsx
import { useEffect } from "react"
import { useBoardFilters } from "../api"

export function AutoRefreshTotalsBoard() {
  const { data: filters } = useBoardFilters()

  useEffect(() => {
    const id = setInterval(() => {
      // `filters` here is the value from the mount render — stale after refetch.
      invalidateQueries({ queryKey: ["board", filters] })
    }, 10_000)
    return () => clearInterval(id)
  }, [])
}
```
Why it fails: `filters` was destructured in the body but the effect closes over the *first* render's copy because deps are `[]`. When the query refetches and `filters` changes, the interval still invaloves with the stale key, so boards that should refresh show old totals.

### §2 — Prefer removing the variable from the dependency array and reading it through a stable effect event, over re-running the effect to freshen the closure.

**Simple — right**
```tsx
import { useEffect, useEffectEvent } from "react"

function Editor({ doc }: { doc: string }) {
  // Stable across renders; readable from inside the effect without deps.
  const logDoc = useEffectEvent((msg: string) => console.log(msg, doc))

  useEffect(() => {
    const id = setInterval(() => logDoc("heartbeat"), 60_000)
    return () => clearInterval(id)
  }, [])
}
```
**Simple — wrong** — violates: "Prefer removing the variable from the dependency array and reading it through a stable effect event, over re-running the effect to freshen the closure"
```tsx
import { useEffect } from "react"

function Editor({ doc }: { doc: string }) {
  // Naive "just add it to deps" fix re-runs the whole effect on every keystroke:
  useEffect(() => {
    const id = setInterval(() => console.log("heartbeat", doc), 60_000)
    return () => clearInterval(id) // tears down + restarts each time — wasted work
  }, [doc])
}
```
Why it fails: Adding `doc` to the deps "freshens the closure" but re-runs (tear-down and re-setup) on every change. For a poller/subscription that is expensive or has to hold a stable id, this churn is the wrong trade. The stable effect event keeps the interval running once while still reading the latest `doc`.

**Complex — right**
```tsx
import { useEffect, useEffectEvent } from "react"
import { useWidgetSelection } from "../api"

// A live AI-proposal panel must refresh whenever the user changes the active
// widget WITHOUT tearing down the subscription each switch.
export function LiveProposalUpdater() {
  const { probe } = useWidgetSelection() // e.g. { widgetId, version } changing each switch
  const buildProbe = useEffectEvent((widgetId: string) => probe(widgetId))

  useEffect(() => {
    // Subscribe once; the event reads the latest selection at fire time.
    const unsub = streamRefreshes((widgetId) => buildProbe(widgetId))
    return () => unsub()
  }, [buildProbe])
}
```
**Complex — wrong**
```tsx
import { useEffect } from "react"
import { useWidgetSelection } from "../api"

export function LiveProposalUpdater() {
  const { probe } = useWidgetSelection()

  useEffect(() => {
    // Re-subscribe on every selection change to fresh-probe the closure.
    // Resubscribing drops in-flight deliveries and shifts event ordering.
    const unsub = streamRefreshes((widgetId) => probe(widgetId))
    return () => unsub()
  }, [probe])
}
```
Why it fails: Each `probe` identity change re-runs the effect → unsubscribe then resubscribe. Streaming callbacks fired between teardown and setup are silently lost, and the subscription identity is unstable. `useEffectEvent` (React 19.2) fixes this by giving a stable callback that reads the current `probe` without putting it in deps and without re-running the effect.

### §3 — Verify dependency arrays are complete and stable when a hook re-invokes so timers/pollers/subscriptions read the latest value.

**Simple — right**
```tsx
import { useEffect, useState } from "react"

function DebouncedInput({ value }: { value: string }) {
  const [local, setLocal] = useState(value)
  useEffect(() => {
    const id = setTimeout(() => setLocal(value), 300)
    return () => clearTimeout(id) // deps complete + stable primitives
  }, [value])
  return <input value={local} />
}
```
**Simple — wrong** — violates: "Verify dependency arrays are complete and stable when a hook re-invokes so timers/pollers/subscriptions read the latest value"
```tsx
import { useEffect, useState } from "react"

function DebouncedInput({ value }: { value: string }) {
  const [local, setLocal] = useState(value)
  useEffect(() => {
    // Missing `value` in deps: the effect runs once and never sees new prop.
    const id = setTimeout(() => setLocal(value), 300)
    return () => clearTimeout(id)
  }, []) // ← incomplete deps
  return <input value={local} />
}
```
Why it fails: The dependency array omits `value`, so the effect registers once and the timeout closes over the initial prop. Later prop changes never debounce into `local` — the input looks frozen. Rule 3 is the "verify" guardrail that catches this: the array must list every value the effect reads.

**Complex — right**
```tsx
import { useEffect } from "react"
import { useAuthStatus, useSocket } from "../api"

// ai-sidebar.tsx sets the identical per-dependency-subscribed/cleanup shape:
//   document.addEventListener("keydown", handleKeyDown)
//   return () => document.removeEventListener(...)
export function SessionWatchdog() {
  const { status } = useAuthStatus()
  const { connect } = useSocket()

  useEffect(() => {
    if (status !== "authenticated") return
    const socket = connect()
    // Re-read `status`-dependent config only when status actually changes.
    const onClosed = () => disconnectIfExpired(socket, status)
    socket.addListener("closed", onClosed)
    return () => socket.removeListener("closed", onClosed)
  }, [status, connect]) // complete + stable (connect is a stable Query hook ref)
}
```
**Complex — wrong**
```tsx
import { useEffect } from "react"
import { useAuthStatus, useSocket } from "../api"

export function SessionWatchdog() {
  const { status } = useAuthStatus()
  const { connect } = useSocket()

  useEffect(() => {
    if (status !== "authenticated") return
    const socket = connect()
    const onClosed = () => disconnectIfExpired(socket, status)
    socket.addListener("closed", onClosed)
    return () => socket.removeListener("closed", onClosed)
  }, []) // stale: status + connect read but absent from deps
}
```
Why it fails: The empty deps mean `status` inside `onClosed` is frozen at the initial (pre-auth) value, so the closed-event handler applies stale expiry logic; the subscription is also never cleaned up on status change, leaving a leak of the prior "closed" listener. Rule 3's "complete and stable" check would flag both the missing `status`/`connect` deps and the fact that `connect` should be a stable reference (a TanStack Query hook) rather than a fresh closure.
