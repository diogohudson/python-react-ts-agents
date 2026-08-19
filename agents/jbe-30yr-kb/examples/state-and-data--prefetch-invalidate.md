# jbe-30yr examples — state-and-data.md § prefetch-invalidate

### §1 — Warm the cache before a component mounts with queryClient.prefetchQuery for the target queryKey; never let the first render hard-load instead of prefetching data users will likely need next.

**Simple — right**
```ts
import { queryClient } from "./query-client"

// Warm the cache for the dashboard's top widgets before the panel even mounts,
// so first paint reads instant data instead of flashing a hard loader.
queryClient.prefetchQuery({
  queryKey: ["activity-feed"],
  queryFn: () => api.fetchActivity({ limit: 20 }),
  staleTime: 30_000,
})
```
**Simple — wrong** — violates: "never let the first render hard-load instead of prefetching data users will likely need next."
```ts
function ActivityPanel() {
  // No prefetch anywhere — the first render is the moment the fetch starts,
  // so the panel always paints a hard loading state even though the user
  // navigated directly to a screen that will show this feed immediately.
  const { data, isPending } = useQuery({
    queryKey: ["activity-feed"],
    queryFn: () => api.fetchActivity({ limit: 20 }),
  })
  if (isPending) return <Loader />
  return <Feed items={data} />
}
```
Why it fails: The cache is cold at navigation time. Nothing warmed `["activity-feed"]` before mount, so the query's very first execution happens inside the render, forcing `isPending` to be true and a full-page loader on the very screen the user is about to look at. Prefetching ahead of the mount (e.g. in a parent loader/route transition or after a prior action) moves that latency out of first paint.

**Complex — right**
```tsx
import { useLoaderData } from "react-router"
import { queryClient } from "@/shared/query-client"
import { PRODUCTS_KEY } from "@/features/products/keys"

// PurchaseOrdersPage loader (React Router 7 data mode): prefetch the detail
// sheet data the row-level "view" button will almost certainly open next.
export async function loader() {
  void queryClient.prefetchQuery({
    queryKey: [PRODUCTS_KEY, "catalog"],
    queryFn: () => api.listProducts({ status: "active" }),
    staleTime: 60_000,
  })
  return null
}

export function Component() {
  const { data, isPending } = useQuery({
    queryKey: [PRODUCTS_KEY, "catalog"],
    queryFn: () => api.listProducts({ status: "active" }),
  })
  if (isPending) return <Loader />                          // warm: instant, no flash
  return <ProductTable rows={data} onOpen={(id) => setSheet(id)} />
}
```
(No `prefetchQuery` exists in this repo today; this is the stack-accurate pattern the codebase would adopt — Quotery invalidates by prefix explicitly, e.g. `ui/src/features/purchasing/hooks.ts`. Warming before Render keeps `isPending` at near-zero duration.)

**Complex — wrong**
```tsx
export function Component() {
  // No loader prefetch, no warm-up: the list fetch fires only when this
  // component mounts, inside the render cycle.
  const { data, isPending } = useQuery({
    queryKey: [PRODUCTS_KEY, "catalog"],
    queryFn: () => api.listProducts({ status: "active" }),
  })
  if (isPending) return <Loader />
  return <ProductTable rows={data} />
}
```
**Why it fails:** The user clicked from the dashboard to the PO page that embeds this catalog table. Because mount is the only trigger, the table hard-loads every navigation — the very flash prefetch exists to eliminate. Data "the user will likely need next" (the catalog the PO line editor depends on) was never warmed in the cache, so round-trip latency lands on first paint.

### §2 — After any mutation, call queryClient.invalidateQueries({ queryKey: ['entity'] }) so mounted matches refetch in the background; never force a full page reload or refetch the entire app when a single entity changed.

**Simple — right**
```ts
const qc = useQueryClient()
const updateTodo = useMutation({
  mutationFn: (id: string) => api.patchTodo(id),
  onSuccess: () => qc.invalidateQueries({ queryKey: ["todos"] }),
})
```
**Simple — wrong** — violates: "never force a full page reload or refetch the entire app when a single entity changed."
```ts
const updateTodo = useMutation({
  mutationFn: (id: string) => api.patchTodo(id),
  onSuccess: () => {
    location.reload()          // full page reload to refresh one list
  },
})
```
Why it fails: `location.reload()` tears down the SPA — React tree, router state, the query cache — and re-fetches literally the whole application, not just `["todos"]`. A single entity changed; only the mounted queries watching the `todos` resource need new data. `invalidateQueries({ queryKey: ["todos"] })` marks just those observers stale and refetches them in the background, keeping every other screen and cache entry intact.

**Complex — right**
```ts
// ui/src/features/products/hooks.ts — create/update invalidate by the
// `"products"` prefix, and the detail key, after the mutation succeeds.
export function useUpdateProductMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: ({ id, payload }: { id: string; payload: api.ProductWritePayload }) =>
      api.updateProduct(id, payload),
    onSuccess: (_, vars) => {
      qc.invalidateQueries({ queryKey: [KEY] })        // ["products"] prefix → list + rows
      qc.invalidateQueries({ queryKey: [KEY, vars.id] }) // detail tile just touched
    },
  })
}
```
Same targeted pattern throughout `ui/src/features/purchasing/hooks.ts` (`useUpdatePurchaseOrderMutation`, `useSendPurchaseOrderMutation`, `onSuccess` prefix-invalidates `[PO_KEY]` then `[PO_KEY, id]`).
**Complex — wrong**
```ts
export function useUpdateProductMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: ({ id, payload }: { id: string; payload: api.ProductWritePayload }) =>
      api.updateProduct(id, payload),
    onSuccess: () => {
      // A single product changed, yet the whole app is thrown away and reloaded.
      window.location.reload()
    },
  })
}
```
**Why it fails:** The mutation only touched one `["products", id]` row, but `window.location.reload()` nukes the router + query cache and re-hits every endpoint the page depends on — quotes, aliases, AI matches, everything, not just products. The real repo instead calls `qc.invalidateQueries({ queryKey: [KEY] })` then `[KEY, vars.id]` (products/hooks.ts:41-42), a background refetch of only the mounted products observers.

### §3 — Target invalidation by key prefix, exact match, or predicate; use active observers to control refetch eagerness — never use a bare invalidateQueries() with no predicate that marks everything in the cache stale.

**Simple — right**
```ts
// Prefix — refetch the whole entity family:
qc.invalidateQueries({ queryKey: ["products"] })
// Exact — refetch only one row:
qc.invalidateQueries({ queryKey: ["products", "pd_123"], exact: true })
// Predicate — refetch queries that match a custom test:
qc.invalidateQueries({ predicate: (q) => q.queryKey[0] === "products" && q.state.data?.tenant === session.tenant })
```
**Simple — wrong** — violates: "never use a bare invalidateQueries() with no predicate that marks everything in the cache stale."
```ts
qc.invalidateQueries()   // no queryKey, no exact, no predicate
```
Why it fails: A bare `invalidateQueries()` matches every query in the cache and marks all of them stale, and any mounted observer refetches — even resources untouched by the mutation (quotes, aliases, purchases, sessions). That is a mini full-refresh at the cache layer: wasted network and jank on unrelated screens. Targeting by prefix/exact/predicate pins the invalidation to exactly the affected resource.

**Complex — right**
```ts
// ui/src/features/purchasing/hooks.ts:53-62 — delete uses prefix + targeted
// exact removal; send/close/cancel/reopen each invalidate only the PO family.
export function useDeletePurchaseOrderMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (id: string) => api.deletePurchaseOrder(id),
    onSuccess: (_void, id) => {
      qc.removeQueries({ queryKey: [PO_KEY, id], exact: true }) // drop the dead row
      qc.invalidateQueries({ queryKey: [PO_KEY] })              // refresh the list
    },
  })
}
```
`PO_KEY = "purchase-orders"`, so `[PO_KEY]` prefix-invalidates list + detail matches while leaving unrelated keys untouched — the exact-match `exact: true` pin only evicts the entity that no longer exists (see §4).
**Complex — wrong**
```ts
export function useDeletePurchaseOrderMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (id: string) => api.deletePurchaseOrder(id),
    onSuccess: () => {
      // No queryKey, no exact, no predicate — every query in the cache goes stale.
      qc.invalidateQueries()
    },
  })
}
```
**Why it fails:** With no `queryKey`, `exact`, or `predicate` the call expires the entire cache, so every mounted hook (products, quotes, fulfillment receipts — all the other resources the PO screen embeds) refetches even though only `["purchase-orders"]` changed. The real pattern (purchasing/hooks.ts:58-59) combines an exact `removeQueries` on the dead row with a `[PO_KEY]`-prefix invalidate, keeping the blast radius to the order family.

### §4 — Remove the query when dropping data entirely via queryClient.removeQueries (the v5-replaced 'remove' method); never call the removed query.remove() method that no longer exists in v5.

**Simple — right**
```ts
// v5: drop the cache entry outright — no refetch, data is intentionally gone.
qc.removeQueries({ queryKey: ["products", "pd_123"], exact: true })
```
**Simple — wrong** — violates: "never call the removed query.remove() method that no longer exists in v5."
```ts
// The v4 per-query instance method — removed in v5, throws at runtime.
const q = queryClient.getQueryData(["products", "pd_123"])
q.remove()
```
Why it fails: In v4 the instance method `query.remove()` was callable on a Query object. The v5 migration removed it (and `queryClient.remove(...)` with it); only `queryClient.removeQueries(...)` remains. Calling `q.remove()` under v5 throws `q.remove is not a function` — the query is neither removed nor refetched, so the stale/deleted entry silently corrupts the next read of that key.

**Complex — right**
```ts
// ui/src/features/products/hooks/use-product-pieces.ts:48 and
// ui/src/features/fulfillment/hooks.ts:98 — after deleting the entity, the
// dead row is removed exactly; the list downstream refetches via prefix.
export function useDeletePurchaseOrderMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (id: string) => api.deletePurchaseOrder(id),
    onSuccess: (_void, id) => {
      qc.removeQueries({ queryKey: [PO_KEY, id], exact: true }) // v5 API
      qc.invalidateQueries({ queryKey: [PO_KEY] })
    },
  })
}
```
Same `removeQueries(... exact: true)` idiom in `use-product-pieces.ts:48`, `fulfillment/hooks.ts:98` and `:341`.
**Complex — wrong**
```ts
export function useDeletePurchaseOrderMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (id: string) => api.deletePurchaseOrder(id),
    onSuccess: (_void, id) => {
      // v4 removed method — reference error under TanStack Query v5.
      qc.removeQueries?.({ key: [PO_KEY, id] })   // wrong key shape AND:
      const q = qc.getQueryData([PO_KEY, id])
      q?.remove()                                 // query.remove() is gone in v5
    },
  })
}
```
**Why it fails:** Two v5 violations. (1) `removeQueries` never took an inline `.remove()` — and the instance `query.remove()` method was removed in the v5 migration, so `q?.remove()` throws `q.remove is not a function`. (2) `removeQueries` is keyed by `queryKey`, not `key`, so `{ key: [...] }` matches nothing and the orphaned PO row stays cached. The correct v5 form drops the dead row with `removeQueries({ queryKey: [PO_KEY, id], exact: true })` and lets the list refetch via the `[PO_KEY]` prefix (purchasing/hooks.ts:58-59).
