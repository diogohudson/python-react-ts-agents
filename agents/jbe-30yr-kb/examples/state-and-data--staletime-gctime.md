# jbe-30yr examples — state-and-data.md § staleTime vs gcTime

### §1 — Know the defaults: staleTime is 0 (stale immediately after fetch) and gcTime is 5 minutes for inactive queries; never assume data stays fresh or is garbage-collected promptly without configuring any option.

**Simple — right**
```ts
// Explicitly opting into "fresh for a while" — do not assume it.
export function useProductQuery(id: string) {
  return useQuery({
    queryKey: ["products", id],
    queryFn: () => api.getProduct(id),
    staleTime: 60_000, // I know the defaults are 0 / 5min; I set what I want.
  })
}
```

**Simple — wrong** — violates: "never assume data stays fresh ... without configuring any option."
```ts
export function useProductQuery(id: string) {
  return useQuery({
    queryKey: ["products", id],
    queryFn: () => api.getProduct(id),
    // No staleTime. The default is 0 -> the entry is stale the instant
    // the fetch resolves, so every remount/focus refetches.
  })
}
```
Why it fails: With `staleTime` left at its 0 default nothing stays fresh — the data becomes stale immediately after fetch and the default refetch triggers (mount/focus/reconnect) fire again. The author assumed freshness came free; it does not. `gcTime` defaults to 5 min and `staleTime` defaults to 0 — both must be reasoned about explicitly.

**Complex — right**
```ts
// ui/src/app/providers/query-provider.tsx:57-82  (buildQueryClient)
const MINUTE = 60 * 1000

const client = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      gcTime: 5 * MINUTE,
      refetchOnWindowFocus: false,
      retry: (count, err) => {
        if (err instanceof AppError && err.httpStatus >= 400 && err.httpStatus < 500) return false
        return count < 1
      },
    },
  },
})

// Per-prefix overrides layered on top of the client default.
for (const prefix of REGISTERED_PREFIXES) {
  client.setQueryDefaults([prefix], {
    staleTime: staleTimeForKey([prefix]),
    gcTime: gcTimeForKey([prefix]),
  })
}
```
Why it fails (as wrong):
```ts
// WRONG — mount a client with no options and hope it is fast:
const client = new QueryClient()
```
Every query now uses the raw defaults (staleTime 0, gcTime 5 min): reference data refetches on every focus/remount and nothing is tuned. The real app (query-provider.tsx:61-62, 77-82) explicitly chooses a 30-second baseline `staleTime`, keeps the 5-minute `gcTime`, disables focus refetch, and adds per-prefix overrides for reference/dashboard keys via `setQueryDefaults`. The defaults are a floor to build on, not a substitute for deciding each domain's freshness budget.

---

### §2 — Set staleTime per query to the expected unchanged-duration of the data to avoid redundant background refetches; never leave staleTime at 0 globally and refetch identical data on every remount/focus.

**Simple — right**
```ts
// Units/locations change rarely — set a generous staleTime.
export function useUnitsQuery() {
  return useQuery({
    queryKey: ["units"],
    queryFn: () => api.getUnits(),
    staleTime: 5 * 60 * 1000, // unchanged for minutes; skip redundant refetches
  })
}
```

**Simple — wrong** — violates: "never leave staleTime at 0 globally and refetch identical data on every remount/focus."
```ts
export function useUnitsQuery() {
  return useQuery({
    queryKey: ["units"],
    queryFn: () => api.getUnits(),
    // staleTime omitted -> 0. Every remount of this component and every
    // window focus triggers a fresh network call for identical data.
  })
}
```
Why it fails: At `staleTime: 0` every `useQuery` observer remount and window-focus event sees the key as stale and schedules a background refetch of unchanged data. Units never change during a session, so each focus wastes a request. The fix — a per-query `staleTime` matching the expected unchanged-duration of the resource — eliminates redundant fetches while keeping data fresh.

**Complex — right**
```ts
// ui/src/features/insights/hooks.ts:48
useQuery({
  queryKey: ["insights", "stock-summary", since],
  queryFn: () => api.getStockSummary(since),
  staleTime: 5 * 60 * 1000,
  refetchOnWindowFocus: false,
})
```
Why it fails (as wrong):
```ts
useQuery({
  queryKey: ["insights", "stock-summary", since],
  queryFn: () => api.getStockSummary(since),
  // staleTime absent, refetch focus not disabled.
})
```
The real code (insights/hooks.ts:48) sets `staleTime: 5 * 60 * 1000` and `refetchOnWindowFocus: false` because the report's underlying warehouse data is slow to change and re-deriving it on every focus is pure waste. Dropping those options reverts to focus-sensitive refetching of a static report. `query-provider.tsx:80` shows the same idea centralized: reference prefixes get `staleTimeForKey([prefix])` (5 min) while dashboard keys get 2 min — duration-tiered, never one flat 0.

---

### §3 — Remember stale queries refetch in the background on mount, window focus, and network reconnect by default; never expect a fresh query to fire a single fetch and then stay quiet across focus/reconnect.

**Simple — right**
```ts
export function useUnreadCount() {
  return useQuery({
    queryKey: ["unread"],
    queryFn: () => api.getUnreadCount(),
    // Data changes server-side; a focus refetch is desired, so leave
    // refetchOnWindowFocus true (default) — we EXPECT the background refetch.
  })
}
```

**Simple — wrong** — violates: "never expect a fresh query to fire a single fetch and then stay quiet across focus/reconnect."
```ts
export function useUnreadCount() {
  return useQuery({
    queryKey: ["unread"],
    queryFn: () => api.getUnreadCount(),
    // Author assumed one fetch = done, and is surprised the count
    // refreshes when they return to the tab.
  })
}
```
Why it fails: The default behavior is that once FetchQuery resolves, the entry becomes stale (staleTime 0) and any **mount, window focus, or network reconnect** triggers a background refetch. The developer mis-modeled a "run once then stay quiet" expectation. That default is a feature — a stale-but-visible value refreshing in the background keeps the UI live without a loading flash — and must be planned for, not assumed away.

**Complex — right**
```ts
// ui/src/shared/hooks/use-unread-notifications.ts:44-45
useQuery({
  queryKey: ["unread-notifications"],
  queryFn: () => api.getUnreadNotifications(),
  refetchInterval: POLL_INTERVAL_MS,
  refetchIntervalInBackground: true, // keeps the badge current even when unfocused
})
```

**Complex — wrong** — violates: "never expect a fresh query to ... stay quiet across focus/reconnect."
```ts
// WRONG — treats the badge as fetch-once, then edits an unrelated flag
// hoping it stops re-fetching:
useQuery({
  queryKey: ["unread-notifications"],
  queryFn: () => api.getUnreadNotifications(),
  refetchOnWindowFocus: false, // silences focus... but mount/reconnect still refetch
})
```
Why it fails: Disabling `refetchOnWindowFocus` only kills the focus trigger; stale queries still background-refetch on mount and on network reconnect by default, so the "stay quiet" hope is only partially realized and the badge can go stale. The real app (use-unread-notifications.ts:44-45) embraces the background-refetch model: it drives freshness with an explicit `refetchInterval` (plus `refetchIntervalInBackground`) rather than fighting the defaults or assuming fetch-once semantics. The screen-saver hooks (use-screensaver-data.ts:39) do the inverse deliberately — `refetchInterval: active ? REFRESH_INTERVAL_MS : false` — turning refetching off by passing a literal `false`, the documented way to gate a poll, rather than relying on an assumption the data would stay quiet.

---

### §4 — Configure gcTime only for data that should be evicted sooner, since it governs how long inactive queries stay cached; never treat gcTime like freshness — gcTime controls memory eviction, not staleness.

**Simple — right**
```ts
// This data is huge and transient — evict it fast when inactive.
export function useSearchResultQuery(search: string) {
  return useQuery({
    queryKey: ["search", search],
    queryFn: () => api.search(search),
    gcTime: 60_000, // 60s of inactive-cache retention, then evicted
    staleTime: 30_000, // separate axis — how long until a refetch is allowed
  })
}
```

**Simple — wrong** — violates: "never treat gcTime like freshness — gcTime controls memory eviction, not staleness."
```ts
export function useSearchResultQuery(search: string) {
  return useQuery({
    queryKey: ["search", search],
    queryFn: () => api.search(search),
    gcTime: 60_000, // author set this "so data stays fresh for a minute"
    // no staleTime — the data is ALREADY stale at 0ms.
  })
}
```
Why it fails: The author slid a single knob intending "keep fresh for a minute," but `gcTime` only controls how long an **inactive** query sits in the cache before eviction; it has zero effect on staleness. With `staleTime` still 0, an active mount re-fetches immediately regardless of a 60 s `gcTime`. Freshness belongs to `staleTime`; `gcTime` is purely a memory-lifetime concern.

**Complex — right**
```ts
// ui/src/app/providers/query-provider.tsx:44-62 + query-defaults.ts:42
// Reference data is long-lived in the cache; volatile report data evicts sooner.
const DEFAULT_OPTIONS = {
  queries: {
    staleTime: 30_000,
    gcTime: 5 * MINUTE, // client-wide inactive-cache retention baseline
    refetchOnWindowFocus: false,
  },
}
// gcTimeForKey(["units"])          => 30 * 60 * 1000  (reference, keep long)
// gcTimeForKey(["quotes"])         => 5 * 60 * 1000   (query-defaults.ts:50)
// gcTimeForKey(["dashboard"])      => 5 * 60 * 1000   (volatile, evict faster)
```

**Complex — wrong** — violates: "never treat gcTime like freshness." 
```ts
// WRONG — a key that changes server-side is treated as if gcTime made it fresh:
useQuery({
  queryKey: ["product-usage", since ?? null],
  queryFn: () => api.getProductUsage(since),
  gcTime: 2 * 60 * 1000, // "2 min fresh" — actually just 2 min of cache retention
})
```
Why it fails: Setting only `gcTime` on a volatile report key expresses "keep the cached copy around for 2 minutes," not "show at-most-2-minute-old data." The report is stale immediately and refetches on the next mount/focus; the `gcTime` only decides whether the old entry is still around to even serve as a fallback. The real provider separates the two axes deliberately: `staleTime`/`gcTime` per prefix via `staleTimeForKey`/`gcTimeForKey` (query-provider.tsx:79-80), with reference keys getting a longer `gcTime` (30 min) and volatile dashboard keys a shorter one (5 min) — eviction tuning, evaluated independently from staleness.

---

### §5 — Use placeholderData: keepPreviousData to keep the old value visible (isPlaceholderData true) while a new key/refetch resolves; never manually cache the previous page slice instead of using Query's placeholderData for pagination/filter changes.

**Simple — right**
```ts
import { keepPreviousData, useQuery } from "@tanstack/react-query"

// Keep the last page's rows on screen while page 2 is fetching.
export function useOrdersQuery(page: number) {
  return useQuery({
    queryKey: ["orders", page],
    queryFn: () => api.listOrders(page),
    placeholderData: keepPreviousData,
  })
}
```

**Simple — wrong** — violates: "never manually cache the previous page slice instead of using Query's placeholderData."
```ts
const prevPage = useRef<Order[]>([])
export function useOrdersQuery(page: number) {
  const { data = [], isFetching } = useQuery({
    queryKey: ["orders", page],
    queryFn: () => api.listOrders(page),
  })
  if (isFetching && data.length === 0) {
    // Manually re-serving a personal copy of the old slice:
    return { data: prevPage.current, isPlaceholder: true }
  }
  prevPage.current = data
  return { data, isPlaceholder: false }
}
```
Why it fails: Hand-rolling previous-slice caching lives outside Query's cache and lifecycle — the ref is a second, desynchronized source of truth, has no invalidation/GC story, and cannot signal the placeholder state through the official `isPlaceholderData` axis. `placeholderData: keepPreviousData` gives all of that for free: keep the last page visible while the new key resolves, and expose `isPlaceholderData: true` on the old slice so the UI can style it accurately.

**Complex — right**
```ts
// ui/src/features/quotes/hooks.ts:27-32  (useQuotesQuery)
return useQuery({
  queryKey: [KEY, params ?? {}],
  queryFn: () => api.listQuotes(params),
  placeholderData: opts?.keepPrevious ? keepPreviousData : undefined,
  enabled: opts?.enabled !== false,
})
```
Why it fails (as wrong):
```ts
// WRONG (ui/src/features/quotes/hooks.ts:30 inverted) — an ad-hoc ref copy:
const prev = useRef<ListQuotesQuery>()   // second source of truth
```
The real quote-list hook keeps the current page of rows on screen during a filter/page change via `placeholderData: keepPreviousData` (quotes/hooks.ts:30). The warehouse stock page does the same (warehouse/layout/page.tsx:244-249) and calls a component's extra refs a "flash-of-skeleton" they specifically avoided. Replacing this with a hand-rolled `useRef` slice breaks the single-source-of-truth guarantee, bypasses cache invalidation when `[STOCK_KEY]`/`[KEY]` is busted after a save, and loses the official `isPlaceholderData` signal — so the old-previous-data cannot be visually distinguished from current data.

---

### §6 — Update to the v5 rename: keepPreviousData is now the placeholderData value, and cacheTime is now gcTime; never write keepPreviousData: true or cacheTime in v5 — both are invalid under the migration.

**Simple — right**
```ts
import { keepPreviousData, useQuery } from "@tanstack/react-query"

export function useProductsQuery(page: number) {
  return useQuery({
    queryKey: ["products", page],
    queryFn: () => api.listProducts(page),
    placeholderData: keepPreviousData, // v5: keepPreviousData is the placeholderData VALUE
    gcTime: 60_000,                     // v5 rename of cacheTime
  })
}
```

**Simple — wrong** — violates: "never write keepPreviousData: true or cacheTime in v5 — both are invalid."
```ts
export function useProductsQuery(page: number) {
  return useQuery({
    queryKey: ["products", page],
    queryFn: () => api.listProducts(page),
    keepPreviousData: true, // v4 boolean flag — an unknown property in v5, ignored
    cacheTime: 60_000,      // v4 name — in v5 this option no longer exists
  })
}
```
Why it fails: v5 changed both names. `keepPreviousData` was a boolean option; in v5 it is the **value you assign to `placeholderData`** (a boolean `keepPreviousData: true` is no longer a recognized option and is silently ignored). `cacheTime` was renamed to `gcTime`, so writing `cacheTime` in v5 sets an option that no longer exists. Under the v5 migration both are invalid and the intended behavior (previous-page placeholder / eviction timing) simply does not apply. TypeScript flags the author: here they are unknown props.

**Complex — right**
```ts
// ui/src/features/dashboard/hooks.ts:1,22 — real v5 usage, using the value form.
import { keepPreviousData, useQuery } from "@tanstack/react-query"

export function useDashboardQuery(
  window: api.DashboardWindow = "90d",
  topView: api.TopView = "closed",
  opts?: { enabled?: boolean },
) {
  return useQuery({
    queryKey: [DASHBOARD_KEY, window, topView],
    queryFn: () => api.getDashboard(window, topView),
    placeholderData: keepPreviousData, // v5 value form
    enabled: opts?.enabled,
  })
}
```

**Complex — wrong** — violates: "never write keepPreviousData: true or cacheTime in v5."
```ts
// WRONG — v4 boolean key on a v5 import (dashboard/hooks.ts:22 inverted):
import { keepPreviousData } from "@tanstack/react-query"
useQuery({
  queryKey: [DASHBOARD_KEY, window, topView],
  queryFn: () => api.getDashboard(window, topView),
  keepPreviousData: true, // TS error: not a valid QueryOptions property in v5
  cacheTime: 30 * 60 * 1000, // TS error: cacheTime was renamed to gcTime
})
```
Why it fails: The real dashboard hook (dashboard/hooks.ts:22) already ships the migrated form — `placeholderData: keepPreviousData` — and the whole codebase uses `gcTime` (query-provider.tsx:62, query-defaults.ts:42-64). Writing the v4 spellings (`keepPreviousData: true`, `cacheTime`) against the v5 `@tanstack/react-query` package is a type error the compiler rejects: `keepPreviousData` is a constant value typed for `placeholderData`, not a boolean option, and `cacheTime` no longer exists on `QueryOptions`. Migration rule of thumb: the only place the literal token `keepPreviousData` may appear in v5 is on the right-hand side of `placeholderData:`.
