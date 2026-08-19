# jbe-30yr examples — gotchas.md § react-strictmode-double-invoke

### §1 — Write render functions, useState/useReducer initializers, and updaters as pure functions, because StrictMode invokes them twice to surface impurities
**Simple — right**
```tsx
import { useState } from "react"

const SEED = buildSeed() // hoisted: side effect runs once at module load

export function Panel({ items }: { items: string[] }) {
  const [selected, setSelected] = useState(() =>
    items.length > 0 ? items[0] : null,
  ) // pure initializer: reading props, no mutation, no side effect
  const [count, setCount] = useState(0)

  return (
    <button onClick={() => setCount((c) => c + 1)}>
      {selected ?? "none"} · {count}
    </button>
  )
}
```
**Simple — wrong** — violates: "Avoid side effects in the lazy initializer: an impure `useState(() => mutateX())` runs the mutation twice under StrictMode, so leave the effect for an Effect or commit phase instead"
```tsx
import { useState } from "react"

export function Panel({ items }: { items: string[] }) {
  const [count, setCount] = useState(() => {
    analytics.track("panel_seen") // side effect inside the initializer
    return 0
  })

  return <button onClick={() => setCount(count + 1)}>{count}</button>
}
```
Why it fails: StrictMode runs component render twice in development to surface impurities, and a lazy `useState` initializer participating in that render is invoked for each attempt. `analytics.track("panel_seen")` therefore fires twice on mount (double-counting an analytics event and other side effects like `localStorage.setItem` double-write). The initializer must be pure — read values, compute a default, no observable side effect — so the discarded second invocation is harmless; real analytics/tracking belongs in an Effect (which StrictMode deliberately mount/unmount/mounts to expose subscriptions, and which you guard with a ref).
**Complex — right**
Real code: project lazily builds the TanStack Query client via a pure initializer so the expensive factory is not re-run each render — and because it is pure, the StrictMode double-invocation of that initializer is harmless (`ui/src/app/providers/query-provider.tsx:101-102`):
```tsx
export function QueryProvider({ children }: { children: React.ReactNode }) {
  const [client] = useState(() => buildQueryClient())
  const [persister] = useState(() => createPersister())
  return (
    <PersistQueryClientProvider
      client={client}
      persistOptions={{
        persister,
        buster: BUSTER,
        maxAge: 24 * 60 * 60 * 1000,
        dehydrateOptions: {
          shouldDehydrateQuery: (q) => shouldPersistKey(q.queryKey),
        },
      }}
    >
      {children}
    </PersistQueryClientProvider>
  )
}
```
**Complex — wrong**
```tsx
export function QueryProvider({ children }: { children: React.ReactNode }) {
  const [client] = useState(() => {
    // impure lazy initializer: constructing the client is fine, but anything
    // that mutates shared/global state here is re-run on the discarded pass
    persistControl.bootstrapping = true // global flag flipped -- dirty under StrictMode
    const c = new QueryClient({
      defaultOptions: { queries: { staleTime: 60_000, retry: false } },
    })
    void c.prefetchQuery({ queryKey: ["settings"], queryFn: fetchSettings }) // a side effect
    return c
  })

  return <PersistQueryClientProvider client={client} persistOptions={/* ... */}>{children}</PersistQueryClientProvider>
}
```
Why it fails: `bootstrapping = true` and the `prefetchQuery` fire inside the lazy initializer, which StrictMode invokes twice — the global flag is set twice and the settings prefetch issues two network requests on a pure mount, before any user interaction. §1 demands a pure initializer: constructing the client only (as the real `buildQueryClient()` does) is pure and safe; anything with an observable side effect belongs in an Effect or `useEffect`, where the StrictMode remount cycle is the contract you are supposed to guard against, not to exploit.

### §2 — Expect and tolerate render functions being called twice in development; keep logic idempotent so the discarded second result is harmless
**Simple — right**
```tsx
export function Greeting({ name }: { name: string }) {
  const upper = name.toUpperCase() // pure; runs twice, result identical
  return <h1>Hello {upper}</h1>
}
```
**Simple — wrong** — violates: "A non-idempotent render body — mutating external state, pushing to an array, `Math.random()` used as identity — produces a different discarded result and leaks impurity; render must return the same tree every call"
```tsx
const seen: string[] = []
export function Greeting({ name }: { name: string }) {
  seen.push(name) // render body mutates module state
  return <h1>Hello {name}</h1>
}
```
Why it fails: StrictMode calls the render function twice in development. Each pass runs the body, so `seen` accumulates two entries for one logical render — and any other consumer reading `seen` sees a doubled count. Pure/idempotent render logic (same props → same tree, no external writes) makes the discarded second result a no-op. This is the §2 contract: tolerate being called twice by not *doing* anything on the extra call.
**Complex — right**
Real code: the UI's StrictMode render root means every `DisputeDetailPage` render is double-invoked in dev; the auto-draft effect stays idempotent via a synchronous ref guard so the discarded/remounted pass cannot re-fire the mutation (`ui/src/features/finance/pages/dispute-detail.tsx:36-46`):
```tsx
const autoFiredRef = useRef(false)
useEffect(() => {
  const d = query.data
  if (!d || autoFiredRef.current) return
  const respondable =
    d.status === "needs_response" || d.status === "warning_needs_response"
  if (respondable && d.evidence_ai_drafted_at === null) {
    autoFiredRef.current = true // set synchronously before mutate
    generate.mutate({ id: d.id })
  }
}, [query.data, generate])
```
**Complex — wrong**
```tsx
const autoFired = useRef(false)
useEffect(() => {
  const d = query.data
  if (!d) return
  const respondable =
    d.status === "needs_response" || d.status === "warning_needs_response"
  if (respondable && d.evidence_ai_drafted_at === null) {
    generate.mutate({ id: d.id }) // no ref guard: fires on first effect run
  }
  // eslint-disable-next-line react-hooks/exhaustive-deps
}, [query.data])
```
Why it fails: Without the `autoFiredRef` guard, the §2 double-invocation bites: the StrictMode mount-then-remount cycle replays the effect body, so `generate.mutate({ id: d.id })` fires twice and a single page open sends two AI-draft requests. The real code sets `autoFiredRef.current = true` synchronously *before* `generate.mutate`, so the StrictMode-replayed effect reads the already-set ref and skips the second run — the tolerated second pass is harmless, exactly §2's idempotency requirement.

### §3 — In tests using StrictMode, let effects mount/unmount/mount-then-remount once extra and write act/assertions that are robust to that extra cycle
**Simple — right**
```tsx
import { StrictMode } from "react"
import { render } from "@testing-library/react"
import { vi } from "vitest"

it("subscribes exactly once under StrictMode", () => {
  const onData = vi.fn()
  render(
    <StrictMode>
      <SensorStream onData={onData} />
    </StrictMode>,
  )
  // StrictMode mounts, unmounts, then remounts once extra in dev; a robust
  // assertion on idempotent behavior (not raw effect-run count) stays green.
  expect(sensorSubs.current).toBe(1) // the guard netted one active subscription
})
```
**Simple — wrong** — violates: "Asserting a raw integer side-effect count computed from an unguarded effect fails under StrictMode's extra mount/unmount/remount; assert observable, idempotent behavior instead"
```tsx
it("calls onData once", () => {
  const onData = vi.fn()
  render(<SensorStream onData={onData} />) // no StrictMode wrapper
  expect(onData).toHaveBeenCalledTimes(0) // brittle: only true in this no-StrictMode config
})
```
Why it fails: Under StrictMode the effect lifecycle runs one extra mount → unmount → remount cycle in dev. An assertion coupled to a hard "called N times" count is brittle either way: with StrictMode, an unguarded subscribe fires twice; without it, the test never exercises the double-invoke path and passes only by configuration, not by contract. §3 is: opt StrictMode into your test wrapper deliberately, and write assertions against idempotent behavior (one active subscription, one mutation, one network call) that tolerate the extra cycle — not against raw run counts of an unguarded effect.
**Complex — right**
Real code: `dispute-detail-autogen.test.tsx` wraps the providers in `<StrictMode>` so the double-mount really happens, and asserts the guarded mutation fires exactly once — robust *because* the production `autoFiredRef` guard makes the count stable across the extra cycle (`ui/src/features/finance/pages/__tests__/dispute-detail-autogen.test.tsx:124-135` and `181-190`):
```tsx
function _wrapStrict(ui: React.ReactNode) {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  return render(
    <StrictMode>
      <I18nextProvider i18n={i18n}>
        <QueryClientProvider client={qc}>{ui}</QueryClientProvider>
      </I18nextProvider>
    </StrictMode>,
  )
}

it("fires only once under StrictMode double-mount", () => {
  mockDispute = _makeDispute({
    status: "needs_response",
    evidence_ai_drafted_at: null,
  })
  _wrapStrict(<DisputeDetailPage />)
  expect(generateMutate).toHaveBeenCalledTimes(1) // the ref guard keeps this 1, not 2
})
```
**Complex — wrong**
```tsx
it("fires the auto-draft on open", () => {
  // A variant of the component that lacks the ref guard:
  // the assertion below passes only because this render path (without
  // <StrictMode>) never replays the effect.
  mockDispute = _makeDispute({ status: "needs_response", evidence_ai_drafted_at: null })
  _wrap(<DisputeDetailPage />) // provider wrapper, NO <StrictMode>
  expect(generateMutate).toHaveBeenCalledTimes(1)
})
```
Why it fails: This test omits the `<StrictMode>` wrapper, so it passes *only* because the dev double-invoke is not exercised. The moment the test (or a CI shard) wraps in StrictMode — or the guard is removed and the effect replays — `generateMutate` fires twice and `toHaveBeenCalledTimes(1)` reds. §3's point is that the test must wrap in StrictMode deliberately and assert outcome (exactly one mutation, sourced from an idempotent guard), matching how the real `_wrapStrict` + `toHaveBeenCalledTimes(1)` pair actually works: the assertion is robust to the extra mount/unmount/remount cycle rather than depending on its absence.

### §4 — Verify StrictMode is actually in effect by placing it at the render root, not inside the RTL wrapper option where React 19 may ignore it
**Simple — right**
```tsx
import { StrictMode } from "react"
import { createRoot } from "react-dom/client"

const root = createRoot(document.getElementById("root")!)
root.render(
  <StrictMode>
    <App />
  </StrictMode>,
)
```
**Simple — wrong** — violates: "Relying on Testing Library's wrapper-based strictMode option does not place StrictMode at the render root, so React 19 may not actually apply double-invoke; verify it sits above your root component call"
```tsx
// render(ui, { strictMode: true }) — Testing Library's global wrapper flag
render(<App />, { strictMode: true })
```
Why it fails: Testing Library's `strictMode: true` wrapper option only wraps *that* rendered subtree; it does not install Chromium's real `StrictMode` at the application render root, and under React 19 changes the double-invoke may not be applied at all. §4 says: place `<StrictMode>` physically above the root component in `main.tsx` (or `root.render()`), where React actually honors it, and verify the double-invoke is observable (e.g. the dev double-mount shows in your guarded effect) rather than trusting a wrapper option to have delivered it.
**Complex — right**
Real code: the project renders `<StrictMode>` as the outermost wrapper of the real application root, above both the portal and the OAuth-provided main app — so every branch double-invokes in dev and `DisputeDetailPage`'s ref guard is truly exercised (`ui/src/app/main.tsx:27-39`):
```tsx
const root = createRoot(document.getElementById("root")!)

root.render(
  <StrictMode>
    {isPortal ? (
      <PortalApp />
    ) : (
      <GoogleOAuthProvider clientId={clientId}>
        <App />
      </GoogleOAuthProvider>
    )}
  </StrictMode>,
)
```
**Complex — wrong**
```tsx
// Believing the RTL "strictMode" wrapper guarantees dev double-invoke:
// ui/src/features/finance/pages/__tests__/dispute-detail-autogen.test.tsx
// does NOT do this — it wraps <StrictMode> itself so the effect replay is real.
func renderDispute(ui: React.ReactNode) {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  return render(
    // Wrapping the tree here works, but only if <StrictMode> is INSIDE this
    // render call as a real element — not via the "{ strictMode: true }" option:
    <StrictMode>
      <QueryClientProvider client={qc}>{ui}</QueryClientProvider>
    </StrictMode>,
  )
}
```
Why it fails: The correct test approach is to render `<StrictMode>` as a real element inside the `render()` JSX (as `_wrapStrict` does at `dispute-detail-autogen.test.tsx:128-134`), never to hand the `{ strictMode: true }` option to Testing Library and assume React 19 applies the double-invoke. The real project opts into StrictMode explicitly as an element at the render root (`main.tsx:30`) and in tests (`_wrapStrict`), so the dev behavior §4 asks you to verify is genuinely in effect every time the guard-bearing component mounts.

### §5 — Do not rely on the second-invoked initializer result for counters or IDs used by assertions; restore double-invocation in StrictMode is intentional
**Simple — right**
```tsx
export function RequestList() {
  // The counter is derived from an Effect-managed cumulative state, not from a
  // StrictMode-replayed initializer, so its value does not depend on invocation count.
  const [requests, setRequests] = useState<Req[]>([])
  return <ul>{requests.map((r) => <li key={r.id}>{r.id}</li>)}</ul>
}
```
**Simple — wrong** — violates: "Keying IDs or counters off a `useState(() => seq++)` initializer makes the value depend on how many times StrictMode happens to invoke the initializer — an assertion on that value is inherently flaky"
```tsx
let seq = 0
export function RequestList() {
  const [id] = useState(() => ++seq) // initializer mutates a module counter
  return <p>Request #{id}</p>
}
```
Why it fails: StrictMode invokes the initializer twice in dev, so `seq` increments twice and `id` becomes `2` — yet in production (no double-invoke) the same component reports `1`. An assertion that expects `Request #1` passes in prod and fails under StrictMode dev/tests, purely because the re-invocation is intentional. §5 says: never source counters or IDs used by assertions from a `useState(() => …)` that bumps a mutable outside value; derive them from committed state or an effect-managed source so the value is identical regardless of how many StrictMode passes ran.
**Complex — right**
Real code: the dispute auto-draft uses a *synchronous ref* (`autoFiredRef`) rather than state-derived sequencing, precisely so the StrictMode-replayed effect and re-render read the already-set value and never drift a second invocation (`ui/src/features/finance/pages/dispute-detail.tsx:36-46`; asserted once in `.test.tsx:181-190`):
```tsx
const autoFiredRef = useRef(false)
useEffect(() => {
  const d = query.data
  if (!d || autoFiredRef.current) return
  const respondable =
    d.status === "needs_response" || d.status === "warning_needs_response"
  if (respondable && d.evidence_ai_drafted_at === null) {
    autoFiredRef.current = true // set before mutate: replay reads it and skips
    generate.mutate({ id: d.id })
  }
}, [query.data, generate])
```
**Complex — wrong**
```tsx
// Driving the auto-draft decision off a STATE-backed "already fired" flag would
// break under the §5 second invocation: the replayed effect closes over a stale
// `false` because setState is async, so it cannot see the update synchronously.
const [didAutoFire, setDidAutoFire] = useState(false)
useEffect(() => {
  const d = query.data
  if (!d || didAutoFire) return
  const respondable =
    d.status === "needs_response" || d.status === "warning_needs_response"
  if (respondable && d.evidence_ai_drafted_at === null) {
    setDidAutoFire(true)
    generate.mutate({ id: d.id })
  }
}, [query.data, didAutoFire, generate])
```
Why it fails: `<StrictMode>`'s replayed effect re-runs with a stale closure where `didAutoFire` is still `false` (the `setState` did not commit synchronously), so it calls `generate.mutate` a second time — the second-invoked result is exactly what the real `dispute-detail.test.tsx:192-217` rerender case warns about ("A useState guard would refire here because the replayed effect closes over a stale `false`"). A synchronous `ref` (`autoFiredRef`), mutated before the mutation is issued, survives both the StrictMode remount and the identity-changing `query.data` re-render: the value is read fresh on every invocation rather than depending on how many times an initializer or effect pass ran. The ref-not-state choice is §5's fix: never key your double-invoke-sensitive logic to a value that the re-invocation can skew.
