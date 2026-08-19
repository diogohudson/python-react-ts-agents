# jbe-30yr examples — react-hooks.md § useLayoutEffect & useSyncExternalStore

### §1 — Use useLayoutEffect only when you must read layout, such as getBoundingClientRect, and commit state before the browser paints. Measuring and updating the DOM in useEffect happens after paint, causing a visible flicker from the wrong position.

**Simple — right**
```tsx
function WideThumb() {
  const barRef = useRef<HTMLDivElement>(null)
  const [width, setWidth] = useState(0)

  useLayoutEffect(() => {
    const el = barRef.current
    if (!el) return
    // Measure before paint so the commit and the box never disagree.
    setWidth(el.getBoundingClientRect().width)
  }, [])

  return <div ref={barRef} style={{ width }} className="rounded bg-slate-200" />
}
```
**Simple — wrong** — violates: "Measuring and updating the DOM in useEffect happens after paint, causing a visible flicker from the wrong position."
```tsx
function WideThumb() {
  const barRef = useRef<HTMLDivElement>(null)
  const [width, setWidth] = useState(0)

  useEffect(() => {
    const el = barRef.current
    if (!el) return
    setWidth(el.getBoundingClientRect().width) // runs after paint
  }, [])

  return <div ref={barRef} style={{ width }} className="rounded bg-slate-200" />
}
```
Why it fails: The browser paints once with the placeholder width (0), and only afterwards does `useEffect` run and call `setWidth`. The commit of the corrected value lands in a second, post-paint render, so the thumb is visibly the wrong width for at least one frame — a flicker. `useLayoutEffect` would run synchronously after the DOM mutation and before paint, so the measured value is committed in the very first paint.

**Complex — right**
```tsx
// ui/src/shared/components/responsive-table-frame.tsx:867
// Column widths are measured from live <th> boxes and committed as defaults.
if (storedWidthsRef.current === null) {
  storedWidthsRef.current = new Map() // sentinel: not yet attempted
}
useLayoutEffect(() => {
  if (hasMeasuredRef.current) return
  const table = scrollRef.current?.querySelector("table")
  if (!table) return
  const defaults = new Map<number, number>()
  table.querySelectorAll("thead th").forEach((th, i) => {
    defaults.set(i, Math.round(th.getBoundingClientRect().width))
  })
  setDefaultWidths(defaults)
}, [])
```
**Complex — wrong**
```tsx
// Measure the same column widths in useEffect.
useEffect(() => {
  const table = scrollRef.current?.querySelector("table")
  if (!table) return
  const defaults = new Map<number, number>()
  table.querySelectorAll("thead th").forEach((th, i) => {
    defaults.set(i, Math.round(th.getBoundingClientRect().width))
  })
  setDefaultWidths(defaults) // commits after the first paint
}, [])
```
Why it fails: The table frame's column widths are read from `getBoundingClientRect` and fed straight back into the grid's `width` state. Done in `useEffect`, the browser paints the no-width layout, then posts a corrected-width render — every column visibly snaps from a default to its measured size on load. `useLayoutEffect` (as in `responsive-table-frame.tsx:867`) measures and sets the defaults synchronously before the first paint, so the grid renders at its true width immediately with no spring.

### §2 — Prefer useEffect over useLayoutEffect for default side effects, since useLayoutEffect blocks the browser paint. Reaching for useLayoutEffect for ordinary side effects slows the app by blocking repaint; reserve it for layout-critical pre-paint work only.

**Simple — right**
```tsx
function QuoteDashboard() {
  // Ordinary side effect — logging/view events. useEffect is correct.
  useEffect(() => {
    trackView("quote-dashboard")
  }, [])

  return <div>Dashboard</div>
}
```
**Simple — wrong** — violates: "useLayoutEffect blocks the browser paint. Reaching for useLayoutEffect for ordinary side effects slows the app by blocking repaint."
```tsx
function QuoteDashboard() {
  useLayoutEffect(() => {
    trackView("quote-dashboard") // blocks paint for a side effect
  }, [])
  return <div>Dashboard</div>
}
```
Why it fails: `useLayoutEffect` runs synchronously before the browser can paint, so every commit of `QuoteDashboard` is held hostage to whatever `trackView` does — localStorage writes, a request, a small loop — before the first frame is drawn. Nothing here reads layout or needs pre-paint commit, so the default `useEffect` is the correct tool; `useLayoutEffect` should have stayed reserved for the `getBoundingClientRect`-style measurement case of §1.

**Complex — right**
```tsx
// ui/src/features/warehouse/components/multi-draft-recovery-modal.tsx:91
// Measurement uses useLayoutEffect so sizing is settled before the modal shows;
// the rest of the modal's effects are ordinary useEffect.
useLayoutEffect(() => {
  const list = listRef.current
  if (!list) return
  const h = list.scrollHeight
  setScrollHeight(h)          // layout-critical: pre-paint
}, [rowCount])

useEffect(() => {
  // Not layout-critical — subcription to presence, runs after paint.
  const unsub = presence.on("changed", () => setPresent((p) => !p))
  return unsub
}, [])
```
**Complex — wrong**
```tsx
// The warehouse modal mislabels an ordinary subscription as layout work.
useLayoutEffect(() => {
  const unsub = presence.on("changed", () => setPresent((p) => !p))
  return () => unsub()
}, [])

useEffect(() => {
  const list = listRef.current
  if (!list) return
  setScrollHeight(list.scrollHeight) // layout read pushed AFTER paint → flicker
}, [rowCount])
```
Why it fails: Two mistakes compound. The subscription is ordinary side-effect work, yet running it in `useLayoutEffect` blocks every paint for a task that needs nothing pre-paint — adding latency to the first frame. Meanwhile the truly layout-critical `setScrollHeight(list.scrollHeight)` was moved into `useEffect`, so the scroll area renders at the stale height for a frame before snapping to the measured value. The correct split, as in `multi-draft-recovery-modal.tsx:91`, is `useLayoutEffect` for the measurement and `useEffect` for the subscription.

### §3 — Read external stores such as Redux or Zustand during render with useSyncExternalStore, passing a subscribe and getSnapshot function. Reading an external store from an inline effect and copying it to state can flicker or skip updates; useSyncExternalStore reads synchronously during render to keep the view consistent.

**Simple — right**
```tsx
import { useSyncExternalStore } from "react"
import { useAuthStore } from "./auth-store"

export const shop = {
  getSnapshot: () => useAuthStore.getState().user,
  subscribe: (cb: () => void) => useAuthStore.subscribe(cb),
}

function Avatar() {
  const user = useSyncExternalStore(shop.subscribe, shop.getSnapshot)
  return <img src={user.avatarUrl} alt={user.name} />
}
```
**Simple — wrong** — violates: "Reading an external store from an inline effect and copying it to state can flicker or skip updates."
```tsx
import { useEffect, useState } from "react"
import { useAuthStore } from "./auth-store"

function Avatar() {
  const [user, setUser] = useState(useAuthStore.getState().user)
  useEffect(() => {
    useAuthStore.subscribe((next) => setUser(next.user))
  }, [])
  return <img src={user.avatarUrl} alt={user.name} />
}
```
Why it fails: The store read is split into a one-shot `getState` at init plus a `setState`-driven copy in an effect. Between mount and the effect triggering, or in the gap where the store mutates between render and the update landing, the view holds a stale snapshot — it can render one frame behind (flicker) or coalesce several store writes into a single state bump (skip updates). `useSyncExternalStore` reads the store synchronously during render, so every render and every store change yields a consistent local snapshot the view never drifts from.

**Complex — right**
```tsx
// ui/ — hook a TanStack Query cache as an observable external store with a
// stable subscribe + getSnapshot pair; useSyncExternalStore keeps the read sync.
function useQuerySnapshot<T>(queryKey: QueryKey) {
  const client = useQueryClient()
  return useSyncExternalStore(
    (onStoreChange: () => void) =>
      client.getQueryCache().subscribe(onStoreChange),
    () => client.getQueryData<T>(queryKey),
  )
}

function ActiveTenantCard() {
  const tenant = useQuerySnapshot<{ name: string }>(["tenant", "active"])
  return <div className="font-mono text-sm">{tenant?.name ?? "—"}</div>
}
```
**Complex — wrong**
```tsx
// Reading the cache in an effect and copying it into state.
function ActiveTenantCard() {
  const client = useQueryClient()
  const [tenant, setTenant] = useState(client.getQueryData(["tenant", "active"]))
  useEffect(() => {
    const unsubscribe = client.getQueryCache().subscribe(() =>
      setTenant(client.getQueryData(["tenant", "active"])),
    )
    return unsubscribe
  }, [client])
  return <div className="font-mono text-sm">{tenant?.name ?? "—"}</div>
}
```
Why it fails: The initial `useState(client.getQueryData(...))` captures whatever is cached at mount; if the `["tenant","active"]` query resolves a moment later, the card shows `—` until the cache subscription happens to fire a `setState`. Because the read is decoupled from render, the tenant value can be a frame stale (template briefly empty) or, if several cache writes coalesce, an intermediate tenant is never shown. Calling `getQueryData` through `useSyncExternalStore` during render — as in the right example — makes the card render from the freshest cache value every time without a manual copy.

### §4 — Return an unsubscribe function from subscribe so useSyncExternalStore tears down the subscription cleanly. Subscribing to an external store without ever unsubscribing leaks listeners on unmount; the subscribe function must hand back the unsubscribe so the hook can detach.

**Simple — right**
```tsx
import { useSyncExternalStore } from "react"

const cartStore = {
  subscribe(cb: () => void) {
    const off = window.cartFeed.listen(cb)
    return off // must return the unsubscribe to tear down
  },
  getSnapshot: () => window.cartFeed.count,
}

function CartBadge() {
  const count = useSyncExternalStore(cartStore.subscribe, cartStore.getSnapshot)
  return <span aria-label={`${count} items`}>{count}</span>
}
```
**Simple — wrong** — violates: "the subscribe function must hand back the unsubscribe so the hook can detach."
```tsx
import { useSyncExternalStore } from "react"

const cartStore = {
  subscribe(cb: () => void) {
    window.cartFeed.listen(cb) // listener added, but nothing returned
  },
  getSnapshot: () => window.cartFeed.count,
}

function CartBadge() {
  const count = useSyncExternalStore(cartStore.subscribe, cartStore.getSnapshot)
  return <span aria-label={`${count} items`}>{count}</span>
}
```
Why it fails: `subscribe` returns `undefined`, so `useSyncExternalStore` has no cleanup handle to call when `CartBadge` unmounts. Every mount of the badge adds another permanent listener on `window.cartFeed`; after many mounts the feed is buried under stale listeners that keep firing into a dead component, a classic listener leak. Returning the `off` handle from `subscribe` lets the hook detach it on unmount and on every re-subscribe.

**Complex — right**
```tsx
// ui/src/shared/components/floating-scrollbar.tsx:50 (same teardown contract,
// applied to a store subscription through useSyncExternalStore).
function usePresence() {
  return useSyncExternalStore(
    (onStoreChange) => room.on("state", onStoreChange), // returns off()
    () => room.getState().online,
  )
}

function CollaboratorStack() {
  const online = usePresence()
  return (
    <ul className="flex -space-x-2">
      {online.map((id) => (
        <li key={id} className="size-7 rounded-full bg-emerald-500" />
      ))}
    </ul>
  )
}
```
**Complex — wrong**
```tsx
// The subscribe callback never returns the off() handle, so the presence
// hook leaks a listener every time CollaboratorStack unmounts.
function usePresence() {
  return useSyncExternalStore(
    (onStoreChange) => {
      room.on("state", onStoreChange) // no return — leaks on unmount
    },
    () => room.getState().online,
  )
}
```
Why it fails: `room.on("state", ...)` attaches a listener, but the arrow body returns nothing, so `unsubscribe` is `undefined`. `useSyncExternalStore` stores that and, on unmount of `CollaboratorStack`, calls `undefined` — the listener on `room` is never detached. Navigating away from the collaborators pane (its unmount) leaves each visit's listener alive on the shared `room`, so presence events keep firing into detached components and the listener set grows without bound. Returning `room.off("state", onStoreChange)` — via `room.on(...)` returning `off`, as the right example does — satisfies the contract and cleans up on every unmount and re-subscribe.
