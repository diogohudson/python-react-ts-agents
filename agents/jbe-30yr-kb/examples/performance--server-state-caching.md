# jbe-30yr examples — performance.md § Server-state caching (staleTime)
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.
Real-stack: React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5 on the Quotery `ui/` app. The project's own cache policy lives in `ui/src/app/providers/query-defaults.ts` (per-prefix `staleTimeForKey`/`gcTimeForKey`) and `ui/src/app/providers/query-provider.tsx` (`buildQueryClient`, 30 s baseline staleTime, 5 min gcTime, per-prefix `setQueryDefaults` overrides).

### §1 — Set a staleTime per query that matches data volatility; never leave it at default 0 (background refetch + loading flash)
**Simple — right**
```tsx
import { useQuery } from "@tanstack/react-query"

const { data, isPending } = useQuery({
  queryKey: ["units"],
  queryFn: fetchUnits,
  staleTime: 5 * 60 * 1000,
})
```
**Simple — wrong** — violates: "Set a staleTime per query that matches how volatile the underlying data is … never leave staleTime at the default 0 so every new query mount triggers a background refetch and loading flash."
```tsx
import { useQuery } from "@tanstack/react-query"

const { data, isPending } = useQuery({
  queryKey: ["units"],
  queryFn: fetchUnits,
  // staleTime left at Query's default 0
})
```
Why it fails: with `staleTime: 0` (the Query default), every fresh mount of the observer treats the cached `["units"]` result as immediately stale and fires a background refetch; because the component keyed off `isPending` while data is re-fetching, the UI flashes a loading state on every visit even though the units catalog server-side hardly changed. Fix: pick a `staleTime` that matches the data's true volatility (e.g. 5 minutes) so a fresh cache hit is served with no refetch.

**Complex — right**
Real code: `ui/src/app/providers/query-defaults.ts:42-48` derives the staleTime from the query-key prefix — 5 min for reference catalogs, 2 min for dashboard reports, 30 s baseline for everything else.
```ts
// ui/src/app/providers/query-defaults.ts — snippet
const REFERENCE_PREFIXES = new Set(["units", "locations", "product-categories", "groups", "permissions-catalog", "audit-event-actions"])
const REPORT_PREFIXES = new Set(["dashboard", "product-usage", "dashboard-quotes-map"])
const MINUTE = 60 * 1000

export function staleTimeForKey(key: readonly unknown[]): number {
  const head = typeof key[0] === "string" ? key[0] : ""
  if (REFERENCE_PREFIXES.has(head)) return 5 * MINUTE
  if (REPORT_PREFIXES.has(head)) return 2 * MINUTE
  if (AUTH_PREFIXES.has(head)) return 5 * MINUTE
  return 30_000
}
```
**Complex — wrong**
```ts
// same app, but a single flat staleTime for every query
export function staleTimeForKey(_key: readonly unknown[]): number {
  return 60 * 1000 // one minute for everything
}
```
Why it fails: a single staleTime mis-ranks volatility — the units/locations catalog (server-side near-static) gets refetched every minute and the dashboard aggregate (which the user re-reads live) is served a stale minute-old number with no refetch. The real project instead keys the choice to the query prefix (`query-defaults.ts:42-48`) so each resource class gets the staleTime that matches how often it actually changes server-side. Fix: derive staleTime from the query key (reference slow → 5 min, hot entity lists fast → 30 s) instead of one blanket constant.

### §2 — Return cached data immediately on new mounts; refetch in background only once stale; never block on a network fetch on every mount
**Simple — right**
```tsx
import { useQuery } from "@tanstack/react-query"

const { data, isPending } = useQuery({ queryKey: ["me"], queryFn: fetchCurrentUser })
// fresh cache returns data synchronously; isPending stays false
```
**Simple — wrong** — violates: "Return cached data immediately on new mounts and only refetch in the background once data is actually stale; never block on a network fetch on every mount even when fresh cached data is available."
```tsx
import { useQuery } from "@tanstack/react-query"

const { data, isPending, dataUpdatedAt } = useQuery({
  queryKey: ["me"],
  queryFn: fetchCurrentUser,
  staleTime: 0,
})
// render gate that always awaits a refetch before showing cached data
if (isPending || Date.now() - dataUpdatedAt > 0) return <Skeleton />
```
Why it fails: gating the render on `isPending || Date.now() - dataUpdatedAt > 0` means every mount — even with fresh cached data sitting in memory — renders the skeleton and waits on a background refetch before showing anything. Caching exists to make re-mounts cheap; the code throws that away by blocking the paint until the network answers. Fix: render the cached `data` immediately and let TanStack Query's staleness logic decide when a background refetch runs.

**Complex — right**
Real code: `ui/src/app/providers/query-provider.tsx:59-63` builds the client with a 30 s baseline staleTime and `refetchOnWindowFocus: false`, so a returning tab re-renders from cache instead of halting on a refetch; per-prefix overrides in `query-provider.tsx:77-82` lengthen it for reference data.
```tsx
// ui/src/app/providers/query-provider.tsx — snippet
const client = new QueryClient({
  mutationCache,
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      gcTime: 5 * MINUTE,
      refetchOnWindowFocus: false, // switching back to the tab doesn't block on network
      retry: (count, err) => (err instanceof AppError && err.httpStatus >= 400 && err.httpStatus < 500 ? false : count < 1),
    },
    mutations: {},
  },
})
for (const prefix of REGISTERED_PREFIXES) {
  client.setQueryDefaults([prefix], {
    staleTime: staleTimeForKey([prefix]),
    gcTime: gcTimeForKey([prefix]),
  })
}
```
**Complex — wrong**
```tsx
// forcing a synchronous refetch on every focus so the tab "feels live"
const client = new QueryClient({
  defaultOptions: {
    queries: { staleTime: 0, refetchOnWindowFocus: true, refetchOnMount: "always" },
  },
})
```
Why it fails: `staleTime: 0 + refetchOnWindowFocus: true + refetchOnMount: "always"` makes every mount and every tab-focus issue a synchronous network refetch, so navigation and window-switches always block on the round trip and the cache is never actually used on re-visits. The real project does the opposite (`query-provider.tsx:59-63`) — `refetchOnWindowFocus: false` and a non-zero `staleTime` so fresh cache is served immediately and refetches are backgrounded. Fix: keep `refetchOnMount`/`refetchOnWindowFocus` off (or default) and rely on a per-key `staleTime` to trigger background refreshes only when genuinely stale.

### §3 — Set gcTime (cache retention) to control eviction; never assume the cache keeps unused results indefinitely (memory leak / stale-forever)
**Simple — right**
```tsx
const { data } = useQuery({ queryKey: ["groups"], queryFn: fetchGroups, gcTime: 30 * 60 * 1000 })
```
**Simple — wrong** — violates: "Set gcTime (cache retention) to control how long inactive queries stay in the cache before being evicted (default 5 minutes); never assume the cache retains unused query results indefinitely, leaking memory or serving stale data forever."
```tsx
const { data } = useQuery({ queryKey: ["groups"], queryFn: fetchGroups })
// gcTime left at Query default 5 min
```
Why it fails: leaving `gcTime` at the React Query default of 5 minutes means a query retired from the screen (e.g. a report you left) is garbage-collected after 5 minutes even if the underlying data is stable and you'd like back/forward navigation to re-serve it without a refetch. The example drops the setting it needs so it can neither bound memory nor prolong retention. Fix: choose a `gcTime` that matches how long the data stays relevant after the query is unmounted — short for throwaway lists, 30 min for stable reference catalogs.

**Complex — right**
Real code: `ui/src/app/providers/query-defaults.ts:61-66` — `gcTimeForKey` holds reference and auth data in memory 30 minutes (so back/forward navigation re-serves a catalog that hasn't changed) and lets everything else fall back to the 5-minute default.
```ts
// ui/src/app/providers/query-defaults.ts — snippet
export function gcTimeForKey(key: readonly unknown[]): number {
  const head = typeof key[0] === "string" ? key[0] : ""
  if (REFERENCE_PREFIXES.has(head)) return 30 * MINUTE
  if (AUTH_PREFIXES.has(head)) return 30 * MINUTE
  return 5 * MINUTE
}
```
**Complex — wrong**
```ts
// setting gcTime app-wide to 24h hoping to "keep the cache warm"
const client = new QueryClient({
  defaultOptions: { queries: { gcTime: 24 * 60 * 60 * 1000 } },
})
// …but opting every resource into the same 24h retention
```
Why it fails: a single 24-hour `gcTime` for every query keeps stale entity lists in memory for a full day, so a hot list that the server changed hours ago is served from a cache TanStack Query still considers "inactive but retained" — and the app leaks memory proportional to the volume of retired keys. The real project scopes retention per prefix (`query-defaults.ts:61-66`): reference/auth data held 30 minutes, everything else evicted at the 5-minute default, exactly the 'control eviction / don't retain forever' the rule demands. Fix: set `gcTime` per key class and keep the default for data that goes stale quickly.

### §4 — Choose stale/invalidation relative to how often server state changes per resource; never apply one global staleTime to queries with very different change rates
**Simple — right**
```tsx
useQuery({ queryKey: ["units"], queryFn: fetchUnits, staleTime: 5 * 60 * 1000 })      // near-static catalog
useQuery({ queryKey: ["dashboard", "orders"], queryFn: fetchDashboard, staleTime: 30_000 }) // live aggregate
```
**Simple — wrong** — violates: "Choose stales/invalidations relative to how often the server state genuinely changes for that specific resource; never apply one global staleTime to queries whose data changes at very different rates."
```tsx
const staleTime = ONE_MINUTE // one global constant reused everywhere
useQuery({ queryKey: ["units"], queryFn: fetchUnits, staleTime })            // refetches a static catalog every minute
useQuery({ queryKey: ["dashboard"], queryFn: fetchDashboard, staleTime })    // serves a minute-stale live number
```
Why it fails: one `staleTime` applied to every query forces the same cadence on resources with wildly different change rates — the near-static units catalog refetches wastefully every minute, while the live dashboard indicator is always a minute behind the server. The rule insists the staleness window match each resource's real mutation frequency. Fix: give each query (or query-key class) a `staleTime` proportional to how often that particular server state changes.

**Complex — right**
Real code: `ui/src/app/providers/query-defaults.ts:16-48` classifies prefixes into reference (5 min), report (2 min), and auth (5 min) and registers them (`REGISTERED_PREFIXES`, `query-defaults.ts:70-74`) so `buildQueryClient` layers the right staleTime per key via `setQueryDefaults` (`query-provider.tsx:77-82`).
```ts
// ui/src/app/providers/query-defaults.ts — snippet
const REFERENCE_PREFIXES = new Set(["units", "locations", "product-categories", "groups", "permissions-catalog", "audit-event-actions"])
const REPORT_PREFIXES = new Set(["dashboard", "product-usage", "dashboard-quotes-map"])

const REGISTERED_PREFIXES: readonly string[] = [...REFERENCE_PREFIXES, ...REPORT_PREFIXES, ...AUTH_PREFIXES]

export function staleTimeForKey(key): number {
  if (REFERENCE_PREFIXES.has(head)) return 5 * MINUTE
  if (REPORT_PREFIXES.has(head)) return 2 * MINUTE
  return 30_000
}
```
**Complex — wrong**
```ts
// a single app-wide default and no per-key classification or invalidation
const client = new QueryClient({
  defaultOptions: { queries: { staleTime: 60_000 } },
})
// …and every useQuery calls fetch without invalidateQueries on mutation
```
Why it fails: one global `staleTime: 60_000` treats every resource as equally volatile and, with no mutation-side `invalidateQueries`, a user-triggered change doesn't short-circuit the stale window — so a just-edited `groups` list keeps showing the stale cached copy until the blanket minute elapses. The real project classifies keys into reference/report/auth buckets with distinct stale times (`query-defaults.ts`) and relies on mutation-side invalidation to bust them early (noted in the file header, `query-defaults.ts:4-8`). Fix: per-resource staleTime plus mutation invalidation, not one global constant.
