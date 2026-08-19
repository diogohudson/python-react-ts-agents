# jbe-30yr examples — react-hooks.md § stale-closures-and-race-guards

### §1 — Use the functional updater `setCount(c => c + 1)` instead of reading stale state inside setInterval or long-running callbacks
**Simple — right**
```tsx
import { useEffect, useState } from "react"

export function Counter() {
  const [count, setCount] = useState(0)

  useEffect(() => {
    const id = setInterval(() => setCount((c) => c + 1), 1000)
    return () => clearInterval(id)
  }, [])

  return <p>{count}</p>
}
```
**Simple — wrong** — violates: "Capturing an old state value in a closure (for example `count + 1`) inside an Effect with missing dependencies bakes a stale value into the callback and updates never accumulate"
```tsx
import { useEffect, useState } from "react"

export function Counter() {
  const [count, setCount] = useState(0)

  useEffect(() => {
    const id = setInterval(() => setCount(count + 1), 1000) // count captured once
    return () => clearInterval(id)
  }, [])

  return <p>{count}</p>
}
```
Why it fails: The callback closes over the `count = 0` from the render that ran the Effect. Every tick calls `setCount(0 + 1)` and the value is stuck at `1` forever. Adding `count` to the dep array would restart the interval every tick — the functional updater `setCount((c) => c + 1)` reads the committed value at update time, so the interval stays mounted once and accumulates correctly.
**Complex — right**
Real code: screencaver ticker rotates a stat, rotating via the functional updater instead of reading `index` (`ui/src/features/screensaver/tiles/ticker.tsx:38`):
```tsx
export function Ticker({ tips }: { tips: Tip[] }) {
  const [index, setIndex] = useState(0)
  const items = useMemo(/* build stat strings from tips */, [tips, t])

  useEffect(() => {
    if (items.length < 2) return
    const id = window.setInterval(
      () => setIndex((i) => (i + 1) % items.length),
      ROTATE_MS,
    )
    return () => window.clearInterval(id)
  }, [items.length])

  return <span>{items[index % items.length]}</span>
}
```
**Complex — wrong**
```tsx
export function Ticker({ tips }: { tips: Tip[] }) {
  const [index, setIndex] = useState(0)
  const items = useMemo(/* build stat strings from tips */, [tips, t])

  useEffect(() => {
    if (items.length < 2) return
    const id = window.setInterval(
      () => setIndex((index + 1) % items.length), // stale index in closure
      ROTATE_MS,
    )
    return () => window.clearInterval(id)
  }, [items.length])

  return <span>{items[index % items.length]}</span>
}
```
Why it fails: The interval callback closes over the `index` from the render that created it (0). Each 6s tick computes `(0 + 1) % items.length = 1`, so the ticker pins on the second stat and never advances — exactly the "updates never accumulate" failure of §1. The real code (`index + 1` -> `(i) => (i + 1)`) never does this; the functional updater is mandatory when an interval/module closure outlives a single render.

### §2 — Guard async Effects against race conditions with an ignore flag that is set in cleanup before the promise resolves
**Simple — right**
```tsx
import { useEffect, useState } from "react"

export function Profile({ userId }: { userId: string }) {
  const [user, setUser] = useState<User | null>(null)

  useEffect(() => {
    let ignore = false
    loadUser(userId).then((u) => {
      if (!ignore) setUser(u)
    })
    return () => {
      ignore = true
    }
  }, [userId])

  return <p>{user ? user.name : "Loading…"}</p>
}
```
**Simple — wrong** — violates: "Calling setState after an await for a response that has since been superseded by a newer request corrupts state; set `ignore = true` in cleanup and check it before each post-await setState"
```tsx
import { useEffect, useState } from "react"

export function Profile({ userId }: { userId: string }) {
  const [user, setUser] = useState<User | null>(null)

  useEffect(() => {
    loadUser(userId).then((u) => setUser(u)) // no ignore flag
  }, [userId])

  return <p>{user ? user.name : "Loading…"}</p>
}
```
Why it fails: Switching `userId` from A to B fires a new Effect, but the in-flight A request can still resolve afterward and call `setUser(A)` last — overwriting B's data with stale A's. The `ignore` flag set in cleanup flips to `true` when B's Effect supersedes A's, so A's `.then` skips the setState and the render always reflects the latest request. Without it the state is corrupted by out-of-order resolution.
**Complex — right**
Representative for the project stack (async fetch mounting a selected quote profile; TanStack Query is the default cache layer, but a hand-rolled Effect needs the guard):
```tsx
export function QuotePreview({ quoteId }: { quoteId: string }) {
  const [parsed, setParsed] = useState<QuoteDetails | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let ignore = false
    setParsed(null)
    parseQuoteDocument(quoteId)
      .then((doc) => {
        if (!ignore) setParsed(doc)
      })
      .catch((e) => {
        if (!ignore) setError((e as Error).message)
      })
    return () => {
      ignore = true
    }
  }, [quoteId])

  return parsed ? <pre>{parsed.number}</pre> : error ? <p>{error}</p> : <div className="animate-pulse" />
}
```
**Complex — wrong**
```tsx
export function QuotePreview({ quoteId }: { quoteId: string }) {
  const [parsed, setParsed] = useState<QuoteDetails | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    setParsed(null)
    parseQuoteDocument(quoteId)
      .then((doc) => setParsed(doc)) // no ignore -> out-of-order overwrite
      .catch((e) => setError((e as Error).message))
  }, [quoteId])

  return parsed ? <pre>{parsed.number}</pre> : error ? <p>{error}</p> : <div className="animate-pulse" />
}
```
Why it fails: Clicking quote 1 then quickly quote 2 leaves both promises in flight. If quote 1's parse resolves after quote 2's, `setParsed(doc1)` runs last and the preview shows the wrong document, and the stale-error path can flash an old failure. The `ignore` closure flag set in cleanup and checked before each post-await setState (both the success and error branches carry `if (!ignore)`) is the only way to guarantee the last-requested quote wins — the §2 requirement.

### §3 — Read the latest props/state inside an Effect without triggering restarts by using useEffectEvent for that logic
**Simple — right**
```tsx
import { useEffect, useEffectEvent, useState } from "react"

export function LogPosition({ sensorId }: { sensorId: string }) {
  const [reading, setReading] = useState(0)
  const onReading = useEffectEvent((value: number) => setReading(value))

  useEffect(() => {
    const sub = subscribeSensor(sensorId, onReading)
    return () => sub.unsubscribe()
  }, [sensorId])

  return <p>{reading.toFixed(2)}</p>
}
```
**Simple — wrong** — violates: "Adding a state value as a dependency only to end stale reads re-runs the Effect on every change; an Effect Event lets you read the freshest value while keeping the Effect dependency array stable"
```tsx
import { useEffect, useState } from "react"

export function LogPosition({ sensorId }: { sensorId: string }) {
  const [reading, setReading] = useState(0)

  useEffect(() => {
    const sub = subscribeSensor(sensorId, (v) => setReading(v))
    return () => sub.unsubscribe()
  }, [sensorId, setReading]) // setReading is stable, but reading via state dep would re-run

  return <p>{reading.toFixed(2)}</p>
}
```
Why it fails: The subscription callback must read the *latest* commit action without making the subscription re-bind on every change. If you tried to read a changing value by adding it to the dep array, the Effect would reset (unsubscribe/resubscribe) on every update — the dependency churn §3 forbids. `useEffectEvent` makes the callback a stable reference that reads the freshest value, so the subscription binds once per `sensorId` and never restarts.
**Complex — right**
Representative: a polling relay that must consult the latest tenant/quote scopes when a push arrives, without re-subscribing on each scope change:
```tsx
export function useRealtimeTickers({ scopes }: { scopes: string[] }) {
  const [lastTick, setLastTick] = useState<Tick | null>(null)

  const handleTick = useEffectEvent((tick: Tick) => {
    // reads the freshest `scopes` (reactive) without being a dependency
    if (scopes.some((s) => tick.scopes.includes(s))) setLastTick(tick)
  })

  useEffect(() => {
    const conn = connectRealtime("/market/tickers")
    conn.on("tick", handleTick)
    return () => conn.close()
  }, []) // stable: connection is bound once, not per scopes change
}
```
**Complex — wrong**
```tsx
export function useRealtimeTickers({ scopes }: { scopes: string[] }) {
  const [lastTick, setLastTick] = useState<Tick | null>(null)

  const handleTick = (tick: Tick) => {
    if (scopes.some((s) => tick.scopes.includes(s))) setLastTick(tick)
  }

  useEffect(() => {
    const conn = connectRealtime("/market/tickers")
    conn.on("tick", handleTick)
    return () => conn.close()
  }, [scopes, handleTick]) // stale scopes unless both churn every render
}
```
Why it fails: `handleTick` closes over the `scopes` from one render, so it is stale the moment `scopes` changes; to fix the stale read you add `scopes`/`handleTick` to the deps, which closes and reopens the websocket on every scope change — exactly the restart churn §3 exists to eliminate. An Effect Event keeps `scopes` freshly reachable from inside the stable callback while the connection stays bound once.

### §4 — Move values you want to read without reacting to outside the component so they become non-reactive
**Simple — right**
```tsx
import { useEffect, useState } from "react"

const DEFAULT_VISIBILITY = { opacity: 0.4, offset: 12 } // hoisted: non-reactive

export function FadeStrip() {
  const [visible, setVisible] = useState(false)
  useEffect(() => {
    const id = setTimeout(() => setVisible(true), DEFAULT_VISIBILITY.offset)
    return () => clearTimeout(id)
  }, []) // constant stays out of deps
  return <div style={{ opacity: visible ? 1 : DEFAULT_VISIBILITY.opacity }} />
}
```
**Simple — wrong** — violates: "Recreating a constant or config object inside the component and adding it to the dependency array forces needless Effect churn; hoist such values so they are stable and absent from the dependencies"
```tsx
import { useEffect, useState } from "react"

export function FadeStrip() {
  const [visible, setVisible] = useState(false)
  const config = { opacity: 0.4, offset: 12 } // new object every render
  useEffect(() => {
    const id = setTimeout(() => setVisible(true), config.offset)
    return () => clearTimeout(id)
  }, [config]) // recreated each render -> Effect re-runs every render
  return <div style={{ opacity: visible ? 1 : config.opacity }} />
}
```
Why it fails: A fresh `config` object literal is created on every render, so `config` is a new reference each time; listing it as a dependency makes the Effect tear down and re-run on every render — pointless churn since the values never change. Hoisting `config` outside the component makes it a stable constant that can be read inside the Effect (or anywhere) without appearing in the dependency array.
**Complex — right**
Real code: project hoists static maps/config out of the component so the Effect never depends on a recreated value, e.g. `daily-brief-card.tsx` hoists `COMMERCIAL_ICON_MAP`/`PRIORITY_BORDER` at module scope (`ui/src/features/dashboard/components/daily-brief-card.tsx:18-61`) and the card subscription Effect depends only on stable handles, not the maps:
```tsx
const PRIORITY_BORDER: Record<string, string> = {
  high: "border-l-amber-500",
  medium: "border-l-neutral-400",
  low: "border-l-neutral-300",
}

export function BriefCard({ card }: { card: DailyBriefCard }) {
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 500) // reads nothing reactive
    return () => clearInterval(t)
  }, []) // stable deps; the hoisted maps do not trigger restarts

  return <Card className={cn(card.border, PRIORITY_BORDER[card.priority])} />
}
```
**Complex — wrong**
```tsx
export function BriefCard({ card }: { card: DailyBriefCard }) {
  const borderMap = { high: "border-l-amber-500", medium: "border-l-neutral-400", low: "border-l-neutral-300" } // recreated each render

  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 500)
    return () => clearInterval(t)
  }, [borderMap]) // new reference every render -> resubscribes every render

  return <Card className={cn(card.border, borderMap[card.priority])} />
}
```
Why it fails: `borderMap` is a fresh object on every render, so the dependency `[borderMap]` changes identity each time and the Effect re-runs (clear + re-setInterval) on every render — the "needless Effect churn" §4 calls out. Because the map is a pure constant, it belongs at module scope (as the real `PRIORITY_BORDER` at `daily-brief-card.tsx:57` is), where it is stable, non-reactive, and correctly absent from the dependency array.
