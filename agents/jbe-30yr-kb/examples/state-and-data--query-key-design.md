# jbe-30yr examples — state-and-data.md § query-key-design

Real project stack: React 19, Vite 8, TS 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI. Real project key-idiom (ui/src/features/quotes/hooks.ts:28, ui/src/features/ap/hooks/use-bills.ts:19): a string `KEY = "quotes"` / `KEY = "ap-bills"` constant, then `queryKey: [KEY, "sub", id]`, and prefix invalidation via `qc.invalidateQueries({ queryKey: [KEY] })`.

### §1 — Make query keys globally unique because they uniquely describe the data they fetch and are used as the cache key; never reuse a short key like ['todos'] for two unrelated lists, causing cache collisions.

**Simple — right**
```ts
// One cache entry per distinct resource. The entity name is the namespace.
const KEY = "quotes"
export const quotesKeys = {
  all: [KEY] as const,
  list: (params?: ListQuotesParams) => [KEY, "list", params ?? {}] as const,
  detail: (id: string) => [KEY, "detail", id] as const,
}
```
**Simple — wrong** — violates: "never reuse a short key like ['todos'] for two unrelated lists, causing cache collisions"
```ts
// Two unrelated lists share the exact key ['quotes']. They collide in one cache slot.
useQuery({ queryKey: ["quotes"], queryFn: listQuotes })
useQuery({ queryKey: ["quotes"], queryFn: listArchivedQuotes }) // overwrites/races the first
```
Why it fails: the query key is the raw cache key — two hooks using `["quotes"]` write to and read from the same cache cell. Refetching one can return the other list's payload, and invalidating `["quotes"]` (or refetching on focus) affects both unrelated lists. Distinct data must live at distinct keys.

**Complex — right**
```ts
// ui/src/features/ap/hooks/use-bills.ts:16 — bill list vs bill detail live on separate keys.
const KEY = "ap-bills"

export function useBillsQuery(params?: ListBillsParams) {
  return useQuery<PaginatedBills>({
    queryKey: [KEY, "list", params ?? {}],   // collection entry
    queryFn: () => listBills(params),
    staleTime: 30_000,
  })
}

export function useBillQuery(id: string | undefined) {
  return useQuery<BillRow>({
    queryKey: [KEY, "detail", id],           // single-row entry, unique per id
    queryFn: () => getBill(id as string),
    enabled: Boolean(id),
  })
}
```
**Complex — wrong**
```ts
// Every bill and the bill-list cram into one key — collides across rows AND list-vs-detail.
export function useBillQuery(id: string | undefined) {
  return useQuery<BillRow>({
    queryKey: ["bill"],                       // same key for bill 1, bill 2, and the list
    queryFn: () => getBill(id as string),
    enabled: Boolean(id),
  })
}
export function useBillsQuery(params?: ListBillsParams) {
  return useQuery<PaginatedBills>({
    queryKey: ["bill"],                       // collides with the detail rows above
    queryFn: () => listBills(params),
  })
}
```
Why it fails: every row and the list share `["bill"]`. The row you render is whatever happened to land last in that one cache slot — switching bills shows stale or wrong data, and one subtle background refetch clobbers the page. The key must encode a unique identity (here the `"detail"` + id segments) so each dataset owns its slot.

### §2 — Order query keys entity-first then filters, e.g. ['todos', { type: 'done' }], so invalidation by prefix works reliably; never place volatile filter params before the stable entity segment of the key.

**Simple — right**
```ts
// Stable entity first, volatile filter second. Invalidate all "todo" variants by prefix.
const KEY = "todos"
useQuery({
  queryKey: [KEY, { type: "done" }],           // entity, then filter
  queryFn: () => listTodos({ type: "done" }),
})
```
**Simple — wrong** — violates: "never place volatile filter params before the stable entity segment of the key"
```ts
// Filter comes first, entity second — the prefix is the volatile param.
useQuery({
  queryKey: [{ status: "done" }, "todos"],     // prefix is not stable
  queryFn: () => listTodos({ status: "done" }),
})
```
Why it fails: `invalidateQueries({ queryKey: ["todos"] })` matches only keys whose leading segment is `"todos"`. With the filter object first, the prefix lookup "todos" finds nothing — invalidation after a create/edit silently misses the list, and it stays stale until a manual reload. Prefix invalidation depends on the stable entity segment leading the key.

**Complex — right**
```ts
// ui/src/features/clients/hooks.ts:21 — DA entities ordered as [stableEntity, id] with prefix invalidation.
export function useBusinessDashboardsQuery(clientId: string) {
  return useQuery({
    queryKey: [DA_KEY, clientId],              // entity, then id
    queryFn: () => listDashboards(clientId),
  })
}

export function useResetDashboardMutation(clientId: string) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: () => resetDashboard(clientId),
    onSuccess: () => qc.invalidateQueries({ queryKey: [DA_KEY, clientId] }),  // prefix hits this one entry
  })
}
```
**Complex — wrong**
```ts
export function useResetDashboardMutation(clientId: string) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: () => resetDashboard(clientId),
    onSuccess: () => qc.invalidateQueries({ queryKey: [clientId, DA_KEY] }),  // id leads → prefix misses
  })
}
```
Why it fails: with `[clientId, DA_KEY]`, every dashboard row has a different leading id, so no single prefix identifies "all dashboards of this client". The reset mutation and any list mutation cannot target the family by prefix — they must enumerate every exact key or invalidate the whole cache, which is the broader failure the rule bans.

### §3 — Include every variable your queryFn depends on in the key so cache entries stay independent and refetch on change; never leave a prop like todoId out of the key while the queryFn reads it, sharing stale cache entries across items.

**Simple — right**
```ts
// The fn reads todoId → todoId is in the key. Each todo owns its entry.
function useTodo(todoId: string) {
  return useQuery({
    queryKey: ["todos", "detail", todoId],     // fn dependency present
    queryFn: () => fetchTodo(todoId),
  })
}
```
**Simple — wrong** — violates: "never leave a prop like todoId out of the key while the queryFn reads it, sharing stale cache entries across items"
```ts
function useTodo(todoId: string) {
  return useQuery({
    queryKey: ["todos", "detail"],             // todoId read by fn is missing from the key
    queryFn: () => fetchTodo(todoId),
  })
}
```
Why it fails: the key `["todos","detail"]` is constant across every todo, so todos 1, 2 and 3 all share one cache entry even though the fn fetches different data. Switching todos keeps showing the previous todo's data (stale cache), and navigating back returns the last-fetched todo rather than the one requested.

**Complex — right**
```ts
// ui/src/features/ap/hooks/use-bills.ts:19 — the fn's id is duplicated in the key; unique per bill.
export function useBillQuery(id: string | undefined) {
  return useQuery<BillRow>({
    queryKey: [KEY, "detail", id],
    queryFn: () => getBill(id as string),     // fn reads `id` — id is in the key above
    enabled: Boolean(id),
  })
}
```
**Complex — wrong**
```ts
// The queryFn reads the URL row, but the key never mentions it.
export function useBillQuery(id: string | undefined) {
  return useQuery<BillRow>({
    queryKey: [KEY, "detail"],                 // `id` missing — every bill maps to one slot
    queryFn: () => getBill(id as string),
    enabled: Boolean(id),
  })
}
```
Why it fails: all bills collapse into a single `["ap-bills","detail"]` entry. Opening bill A, then bill B renders A's cached row because the key is identical and the fn never re-runs until the data goes stale; editing a bill whose data live in that slot poisons the view for every other bill. The key must carry every value the queryFn reads so each bill resolves to its own entry and changes id trigger a refetch.

### §4 — Rely on deterministic key hashing so object property order is ignored; only array item order changes identity — never assume ['todos',{a},{b}] differs from ['todos',{b},{a}], equal keys collide under hashing.

**Simple — right**
```ts
// Object-property order is semantically insignificant; { due: 1, done: true } ≡ { done: true, due: 1 }.
useQuery({
  queryKey: ["todos", { done: true, due: 1 }],
  queryFn: () => listTodos({ done: true, due: 1 }),
})
```
**Simple — wrong** — violates: "never assume ['todos',{a},{b}] differs from ['todos',{b},{a}], equal keys collide under hashing"
```ts
// Two hooks "hoping" reordered args make distinct keys — they collide.
useQuery({ queryKey: ["todos", { a: 1 }, { b: 2 }] })
useQuery({ queryKey: ["todos", { b: 2 }, { a: 1 }] }) // same hash → same cache slot
```
Why it fails: TanStack Query hashes keys deterministically, sorting object keys and ignoring object-key order. The two keys above hash to the same cache slot, so the second hook reads/overwrites the first's data; the ambiguity only shows up as mysteriously wrong results when the payloads differ. An array's *item order*, by contrast, is significant — so encode a real ordering difference with an array (e.g. distinct params), not by reordering object literals.

**Complex — right**
```ts
// Array item order is load-bearing: the params object shapes a distinct key.
export function useBillsQuery(params?: ListBillsParams) {
  return useQuery<PaginatedBills>({
    // one object arg holds all filters; reordering their keys changes nothing
    queryKey: [KEY, "list", params ?? {}],
    queryFn: () => listBills(params),
    staleTime: 30_000,
  })
}
```
**Complex — wrong**
```ts
// Two call sites build the "same" filter with differs property insertion order; one goal, two keys.
export function useBillsQuery(params?: ListBillsParams) {
  return useQuery<PaginatedBills>({
    queryKey: [KEY, "list", { status: params?.status }, { account: params?.account }],
    queryFn: () => listBills(params),
    staleTime: 30_000,
  })
}
// call site 1: useBillsQuery({ status: "open", account: "11" })
// call site 2: useBillsQuery({ account: "11", status: "open" })  → different hashed key for identical filters
```
Why it fails: splitting the filter across two object segments relies on the order of `{status}, {account}` vs `{account}, {status}` being distinct — but deterministic hashing normalizes object contents, so the two forms can collide, or worse, one call site silently reads the other's cache when shapes interleave. Represent the filter as a single object (order-agnostic by design) and let array order carry any real uniqueness.

### §5 — Change the key to create a new cache entry instead of forcing the same key to hold multiple datasets; never mutate a single key to store filtered vs unfiltered results, causing data races and cross-talk.

**Simple — right**
```ts
// A distinct key per filter → independent cache entries, per-filter caching.
useQuery({ queryKey: ["todos", "all"], queryFn: () => listTodos() })
useQuery({ queryKey: ["todos", "done"], queryFn: () => listTodos({ done: true }) })
```
**Simple — wrong** — violates: "never mutate a single key to store filtered vs unfiltered results, causing data races and cross-talk"
```ts
// One key stores whichever filter ran last — the two lists fight over one slot.
useQuery({ queryKey: ["todos"], queryFn: () => listTodos() })
useQuery({ queryKey: ["todos"], queryFn: () => listTodos({ done: true }) })
```
Why it fails: both queries mount observers on the same `["todos"]` key but run different queryFns. They share one cache slot, so a refetch resolves whichever fn finished last, whichever list is on screen can be overwritten by the other's data (data race), and each ignores the other's refetch timing. Distinct datasets demand distinct keys.

**Complex — right**
```ts
// ui/src/features/clients/hooks.ts:91 — per-client activity row gets its own key; distinct datasets stay separate.
export function useRecentClientActivity(clientId: string, limit: number) {
  return useQuery({
    queryKey: [KEY, id, "recent-activity", limit],
    queryFn: () => recentClientActivity({ clientId, limit }),
  })
}
```
**Complex — wrong**
```ts
// The paginated list and the detail row both write to one "ap-bills" slot based on current UI state.
export function useBillsQuery(params?: ListBillsParams) {
  return useQuery<PaginatedBills>({
    queryKey: [KEY],                           // one key for every page/filter combination
    queryFn: () => listBills(params),
  })
}
// Page 1 and page 2 reuse the same key; BOTH keep ListBillsParams-derived data in one entry.
```
Why it fails: every page and filter set resolves to the single `[KEY]` slot. Moving to page 2 sees page 1's data until a refetch lands, and rapid page-flipping produces races where out-of-order responses overwrite the current page. Each `params` value (page, filter) must be a distinct key segment so the cache holds independent datasets instead of the latest-writer winning.

### §6 — Prefetch catalog-level data and trigger invalidations by query-key prefix after mutations; never invalidate broadly with no prefix or refetch by reloading the page.

**Simple — right**
```ts
// Narrow, prefix-scoped invalidation when one entity changes.
const qc = useQueryClient()
qc.invalidateQueries({ queryKey: ["todos"] })   // only todos entries, not the whole cache
```
**Simple — wrong** — violates: "never invalidate broadly with no prefix or refetch by reloading the page"
```ts
qc.invalidateQueries()             // no prefix → every key in the cache marked stale
// or
window.location.reload()           // manual reload to "refetch" the list
```
Why it fails: a bare `invalidateQueries()` has no target, so it marks the *entire* cache stale and refetches every mounted query — an unrelated-queries refetch storm. `window.location.reload()` throws away all client state and Query's request dedup, refetching the whole app from scratch when a single entity changed. Mutations should touch only the keys their write affects, by prefix.

**Complex — right**
```ts
// ui/src/features/clients/hooks.ts:29 — mutation invalidates the affected prefix, not the whole cache.
export function useCreateClientMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: createClient,
    onSuccess: () => qc.invalidateQueries({ queryKey: [KEY] }),   // only clients entries refetch
  })
}
// Prefetch catalog data (payment terms) before the dropdown mounts:
await qc.prefetchQuery({
  queryKey: [KEY, "payment-terms"],
  queryFn: () => listPaymentTerms(),
})
```
**Complex — wrong**
```ts
export function useCreateClientMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: createClient,
    onSuccess: () => {
      window.location.reload()                    // full app reload to refresh the clients list
    },
  })
}
```
Why it fails: after creating a client, a full `reload()` drops every query's cache, resets navigation state, and refetches the dashboard, warehouse, and reporting queries too — an expensive, blocking refresh for a single-list change. Prefix invalidation `[KEY]` (and `[KEY, id]`) refetches only mounted client queries in the background, keeping the rest of the app warm and responsive.
