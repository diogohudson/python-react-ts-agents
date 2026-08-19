# jbe-30yr examples — architecture.md § data-flow

### §1 — Treat the server as the source of truth and invalidate affected query keys after a mutation so TanStack Query refetches fresh data in the background.

**Simple — right**
```ts
const qc = useQueryClient()
const updateTodo = useMutation({
  mutationFn: (id: string) => api.patchTodo(id),
  // After the write lands, mark the affected resource stale; TanStack Query
  // refetches the mounted observers in the background.
  onSuccess: () => qc.invalidateQueries({ queryKey: ["todos"] }),
})
```
**Simple — wrong** — violates: "Treat the server as the source of truth and invalidate affected query keys after a mutation"
```ts
const updateTodo = useMutation({
  mutationFn: (id: string) => api.patchTodo(id),
  onSuccess: () => {
    // Trusting the local mutation result and never telling the cache it is stale.
    setTodos((prev) => prev.map((t) => (t.id === id ? {...t, done: true} : t)))
  },
})
```
Why it fails: The mutation succeeded on the server but no query key was invalidated, so the cache still holds whatever the last fetch returned. The component trusts its hand-patched `setTodos` copy, which freezes a partial view of the server's real state — another tab's change, a derived total, or a normalized relation is never reconciled. Because the server is the source of truth, the mutation must call `invalidateQueries` so the cache refetches and the UI converges with the server.

**Complex — right**
```ts
// ui/src/features/purchasing/hooks.ts:36-50 — the real update mutation
// invalidates by the PO prefix AND the exact detail row touched.
export function useUpdatePurchaseOrderMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: ({
      id,
      payload,
    }: {
      id: string
      payload: api.PurchaseOrderUpdatePayload
    }) => api.updatePurchaseOrder(id, payload),
    onSuccess: (_, vars) => {
      qc.invalidateQueries({ queryKey: [PO_KEY] })        // list + rows
      qc.invalidateQueries({ queryKey: [PO_KEY, vars.id] }) // the detail just edited
    },
  })
}
```
Same shape as `ui/src/features/quotes/hooks.ts:51-60` (`useUpdateQuoteMutation`): write to the server, then invalidate `[KEY]` and `[KEY, id]` so background refetch replaces the stale cached row. `ui/src/features/purchasing/hooks.ts:64-72` (`useSendPurchaseOrderMutation`) repeats the prefix + exact pattern for send.

**Complex — wrong**
```ts
export function useUpdatePurchaseOrderMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: ({
      id,
      payload,
    }: {
      id: string
      payload: api.PurchaseOrderUpdatePayload
    }) => api.updatePurchaseOrder(id, payload),
    onSuccess: (_data) => {
      // No invalidate — the caller patches its own copy of the list in state.
      setPurchaseOrders((prev) =>
        prev.map((po) => (po.id === ?? "line" ? { ...po, ...vars.payload } : po)),
      )
    },
  })
}
```
**Why it fails:** The server write succeeded but nothing was invalidated, so the cache row `["purchase-orders", id]` still holds the pre-mutation snapshot. The local `setPurchaseOrders` patch derivable only from the in-flight payload leaves the total, the supplier balance, and any list embedded elsewhere permanently wrong until a manual reload. The repo instead invalidates `[PO_KEY]` then `[PO_KEY, vars.id]` (purchasing/hooks.ts:46-49) so background refetch keeps every observer server-fresh.

### §2 — Match queries to invalidate by prefix (queryKey: ['todos']), exact key (exact: true), or a predicate — never a bare invalidateQueries() with no queryKey.

**Simple — right**
```ts
qc.invalidateQueries({ queryKey: ["todos"] })                       // prefix — whole family
qc.invalidateQueries({ queryKey: ["todos", "td_1"], exact: true })  // exact — one row
qc.invalidateQueries({
  predicate: (q) => q.queryKey[0] === "todos" && q.state.data?.owner === me,
})
```
**Simple — wrong** — violates: "Match queries to invalidate by prefix, exact key, or a predicate"
```ts
qc.invalidateQueries()   // no queryKey, no exact, no predicate
```
Why it fails: A bare `invalidateQueries()` matches every query in the cache, marks them all stale, and every mounted observer refetches — products, quotes, sessions, notifications, everything, not just todos. One row changed but the whole cache pays for it. Matching by prefix/exact/predicate pins the invalidation to exactly the affected resource, so unrelated screens never refire.

**Complex — right**
```ts
// ui/src/features/purchasing/hooks.ts:53-62 — delete uses a targeted exact
// removal plus a prefix invalidate to refresh only the PO family.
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
`PO_KEY = "purchase-orders"` (purchasing/hooks.ts:6), so `[PO_KEY]` prefix-invalidates list + detail matches while `exact: true` pin only evicts the entity that no longer exists. Same targeted idiom in `ui/src/features/quotes/hooks.ts:63-72` (`useDeleteQuoteMutation`) and `ui/src/features/products/hooks.ts`.

**Complex — wrong**
```ts
export function useDeletePurchaseOrderMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (id: string) => api.deletePurchaseOrder(id),
    onSuccess: () => {
      qc.invalidateQueries()   // no queryKey — the whole cache goes stale
    },
  })
}
```
**Why it fails:** No `queryKey`, `exact`, or `predicate` means every mounted hook — the fulfillment receipts, the product tiles, the supplier balances embedded on the PO screen — refetches even though only `["purchase-orders"]` changed. The real pattern (purchasing/hooks.ts:58-59) combines an exact `removeQueries` on the dead row with the `[PO_KEY]`-prefix invalidate, keeping the blast radius to the order family.

### §3 — Keep server state in the TanStack Query cache and leave client stores for genuinely synchronous UI state like themeMode or sidebarStatus.

**Simple — right**
```ts
// Server data lives in the cache; only pure-UI toggle state is client state.
const { data: todos } = useQuery({ queryKey: ["todos"], queryFn: () => api.listTodos() })
const [expandAll, setExpandAll] = useState(false)   // sync UI, not server data
const themeMode = useTheme()                        // themeMode belongs in a client store
```
**Simple — wrong** — violates: "leave client stores for genuinely synchronous UI state like themeMode or sidebarStatus"
```ts
const [todos, setTodos] = useState<Todo[]>([])      // server data copied into client state

useEffect(() => {
  api.listTodos().then(setTodos)                    // fetch handler, not the cache
}, [])
```
Why it fails: `todos` is server state forced into a `useState` pile that has no notion of caching, staleness, retries, or background refetch. Any other component needing the same list either fetches again or shares a bespoke subscription; a mutation elsewhere never invalidates it. Server state must live in the TanStack Query cache; client stores are only for synchronous UI state like `themeMode` or `sidebarStatus`. The treasury `setStates` map is legitimate only because it tracks in-flight per-row review feedback (`ui/src/features/treasury/components/match-review-panel.tsx:72-81`) — synchronous UI overlay, not a copy of query rows.

**Complex — right**
```ts
// Server state stays in the cache; a client atom persists only pure UI
// preferences like the collapsed sidebar or theme mode.
const { data: purchaseOrders } = usePurchaseOrdersQuery(params)  // reads the cache
const sidebarOpen = useSidebarStore((s) => s.open)               // sync UI in a store
```
`themeMode`/`sidebarOpen` are genuinely synchronous UI state, so a client store is correct for them. `purchaseOrders` is server state and must be read through `usePurchaseOrdersQuery` (`ui/src/features/purchasing/hooks.ts:10-15`), never copied into local state — the whole finance screen re-renders from the cache and stays coherent with the products/quotes observers that share the same invalidated keys.

**Complex — wrong**
```ts
export function MatchReviewPanel({ runId }: { runId: string }) {
  // Server rows are replicated into local state instead of read from the cache.
  const [lines, setLines] = useState<ReconLine[]>([])
  const { data } = useReconciliationQuery(runId)                 // the real fetch
  useEffect(() => setLines(data?.lines ?? []), [data])           // copies cache → state
  // ... manualMatch patches setLines by hand, drifting from the server query
}
```
**Why it fails:** `setLines` re-serializes the query result into a second source of truth. When `useReconciliationQuery` refetches-invalidation fires a background update, `data` changes and the effect overwrites `lines`; but any hand patch the user made (an optimistic `accepted`) is either clobbered by the effect or, worse, masks the server truth. The correction is to read `data.lines` directly off the query (as the actual panel does with `lines` derived from `txnsQuery.data` at match-review-panel.tsx:64) and keep only the transient per-line review voltage in `setStates` — server data lives in the cache, never duplicated into client state.

### §4 — Poll the query cache (useQuery) as the single reading path for server data instead of copying query results into local useState/reducers.

**Simple — right**
```ts
export function TodoList() {
  // The single reading path for server data is the query.
  const { data, isPending } = useQuery({
    queryKey: ["todos"],
    queryFn: () => api.listTodos(),
  })
  if (isPending) return <Loader />
  return <ul>{data.map((t) => <li key={t.id}>{t.title}</li>)}</ul>
}
```
**Simple — wrong** — violates: "Poll the query cache (useQuery) as the single reading path for server data"
```ts
export function TodoList() {
  const [todos, setTodos] = useState<Todo[]>([])
  const { data } = useQuery({ queryKey: ["todos"], queryFn: () => api.listTodos() })

  useEffect(() => {
    // Copying the query result into local state creates a second reading path.
    if (data) setTodos(data)
  }, [data])

  return <ul>{todos.map((t) => <li key={t.id}>{t.title}</li>)}</ul>
}
```
Why it fails: The component reads server data through both `useQuery` and a shadow copy in `useState`, so they can drift the moment a mutation invalidates the key. The state copy renders stale during the background refetch that the cache gets immediately, and any local mutation that touches `todos` no longer drives the cache — the "single reading path" principle guarantees coherence. Drop `useState`, render from `data` directly.

**Complex — right**
```ts
// ui/src/features/quotes/hooks.ts:23-33 — the query IS the reading path for
// the quotes table; params are part of the key so paging/filter changes
// refetch without any local data duplication.
export function useQuotesQuery(params?: api.ListQuotesParams) {
  return useQuery({
    queryKey: ["quotes", params ?? {}],
    queryFn: () => api.listQuotes(params),
    placeholderData: keepPreviousData,
  })
}
```
The table renders from `useQuotesQuery(params).data` and re-queries when the key changes — no `setQuotes` anywhere. This is the single reading path; paging keeps previous data while the new page loads so the table does not blank.

**Complex — wrong**
```ts
export function QuotesTable() {
  const [rows, setRows] = useState<Quote[]>([])
  const { data } = useQuotesQuery({ page, status })

  useEffect(() => {
    setRows(data ?? [])                 // copy the cache into local state
  }, [data, page, status])

  function onApprove(id: string) {
    approveMutation.mutate(
      { id },
      { onSuccess: () => setRows((r) => r.filter((q) => q.id !== id)) }, // hand patch
    )
  }
  // ...
}
```
**Why it fails:** `setRows` is a second source of truth beside the cache. When `approveMutation` invalidates `["quotes", ...]`, the cache updates in the background but `rows` only changes if the effect reruns — and the `onSuccess` hand-patch races that effect, dropping a row that refetch may still show or double-applying an update. Reading solely through `useQuotesQuery(...).data` keeps the table and the invalidated cache in lockstep; the real repo renders straight from the hook (quotes/hooks.ts:23-33) with no local copy.

### §5 — Render loading UI via a Suspense boundary and rejection/errors via the nearest error boundary when reading async values, rather than try/catch.

**Simple — right**
```tsx
function App() {
  return (
    <Suspense fallback={<Loader />}>        {/* loading while async values resolve */}
      <ErrorBoundary>                       {/* rejection lands here, not in the child */}
        <Profile userId="u_1" />
      </ErrorBoundary>
    </Suspense>
  )
}
```
**Simple — wrong** — violates: "Render loading UI via a Suspense boundary and rejection/errors via the nearest error boundary, rather than try/catch"
```ts
function Profile({ userId }: { userId: string }) {
  try {
    const profile = use(fetchProfile(userId))   // throws on pending AND rejection
    return <Name name={profile.name} />
  } catch (e) {
    // try/catch around a suspendible read does NOT work — the thrown Promise
    // passes straight through and this catches the error, never the retry.
    return <ErrFallback error={e} />
  }
}
```
Why it fails: A suspendible read using `use` throws a Promise while pending (which try/catch cannot intercept correctly — it only catches the eventual rejection value at the wrong layer) and throws the error on rejection. try/catch around an async read is the wrong mechanism: loading belongs to a `<Suspense>` boundary, rejection to the nearest `<ErrorBoundary>`, and neither is a JS try/catch. React resolves the thrown promise and keeps rendering the child under Suspense once ready.

**Complex — right**
```tsx
// QueryErrorResetBoundary + an error boundary give a retry affordance that a
// bare Suspense+truncated try/catch cannot: users reset and refetch inline.
import { QueryErrorResetBoundary } from "@tanstack/react-query"

function PurchaseOrderRoute() {
  return (
    <QueryErrorResetBoundary>
      {({ reset }) => (
        <ErrorBoundary onReset={reset} fallback={({ reset }) => (
          <div className="p-4 text-destructive">
            Failed to load order.
            <Button onClick={reset}>Retry</Button>
          </div>
        )}>
          <Suspense fallback={<OrderSkeleton />}>
            <OrderDetail id={id} />
          </Suspense>
        </ErrorBoundary>
      )}
    </QueryErrorResetBoundary>
  )
}
```
This is the reading pattern (architecture §Error Resilience): loading from `<Suspense orderSkeleton>`, rejection from the nearest `<ErrorBoundary>`, retry via `QueryErrorResetBoundary`, no try/catch. The real PO screen reads `usePurchaseOrderQuery(id)` (`ui/src/features/purchasing/hooks.ts:17-23`) through the query path; a Suspense/error-boundary wrapper owns the loading/error frames instead of the component catching them.

**Complex — wrong**
```tsx
export function OrderDetail({ id }: { id: string }) {
  const [error, setError] = useState<unknown>(null)

  use(() => {
    try {
      return fetchOrder(id)          // a promise, not data
    } catch (e) {
      setError(e)                    // never fires for a rejected async read
      return null
    }
  })

  if (error) return <ErrFrame error={error} />
  // no Suspense fallback — loading is unhandled
  return <OrderRows promise={use(fetchOrder(id))} />
}
```
**Why it fails:** The async rejection is invisible to the try/catch because the read is a thrown Promise; `setError` never runs, so there is no error frame. There is also no `<Suspense>` boundary, so the pending promise has no fallback and the route hangs blank while loading. The correct structure owns loading (`Suspense`) and rejection (`ErrorBoundary`/`QueryErrorResetBoundary`) at the boundary, exactly as the architecture requires (architecture §5), never inside the async-read component via try/catch.

### §6 — Cache and reuse the same promise instance when loading data with the use hook so re-renders do not re-suspend.

**Simple — right**
```ts
import { use } from "react"

let todosPromise: Promise<Todo[]> | null = null
function loadTodos() {
  if (!todosPromise) todosPromise = api.listTodos()   // reuse the SAME promise
  return todosPromise
}

function TodoList() {
  const todos = use(loadTodos())                       // stable across re-renders
  return <ul>{todos.map((t) => <li key={t.id}>{t.title}</li>)}</ul>
}
```
**Simple — wrong** — violates: "Cache and reuse the same promise instance when loading data with the use hook"
```ts
function TodoList() {
  // New promise on every render → the component re-suspends each render.
  const todos = use(api.listTodos())
  return <ul>{todos.map((t) => <li key={t.id}>{t.title}</li>)}</ul>
}
```
Why it fails: `use` suspends while its input promise is pending. A fresh `api.listTodos()` on every render is a new pending promise each time, so the component re-suspends on every re-render and the fallback keeps flashing. Reusing the same cached promise (module-scope or `useMemo`-free pattern) lets `use` await once and resolve, exactly as React's `use` guide prescribes, so re-renders do not re-suspend.

**Complex — right**
```ts
// Cache the promise once per identity, not per render, so re-renders never
// re-suspend. This is the React 19 `use` pattern for reading async values.
import { use } from "react"

const quoteCache = new Map<string, Promise<api.Quote>>()
function loadQuote(id: string) {
  let p = quoteCache.get(id)
  if (!p) {
    p = api.getQuote(id)              // one promise per quote
    quoteCache.set(id, p)
  }
  return p
}

export function QuoteTitle({ id }: { id: string }) {
  const quote = use(loadQuote(id))    // stable promise → no re-suspend on re-render
  return <h1 className="text-lg font-semibold">{quote.number}</h1>
}
```
The promise is keyed by `id` and reused, so typing in a sibling control that re-renders this component does not re-short-circuit to the Suspense fallback. This mirrors how the repo reads server state through memoized query keys (`ui/src/features/quotes/hooks.ts:35-41`, `useQuoteQuery(id)`), where the cache hoists the pending read instead of the component.

**Complex — wrong**
```ts
export function QuoteTitle({ id }: { id: string }) {
  // A brand-new promise each render bombs the suspension loop.
  const quote = use(api.getQuote(id))
  return <h1 className="text-lg font-semibold">{quote.number}</h1>
}
```
**Why it fails:** Every render allocates a new `api.getQuote(id)` promise. `use` sees a pending promise it has never resolved, suspends, the Suspense fallback paints, the promise resolves, the component re-renders — and immediately suspends again on the fresh promise. The screen flickers between fallback and content forever. Caching the promise (once per `id`, reused across renders) is the required fix; the repo's identical read is `useQuoteQuery(id)` which hoists the pending work into the query cache precisely so re-renders do not re-suspend.
