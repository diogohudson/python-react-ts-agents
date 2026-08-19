# jbe-30yr examples — state-and-data.md § query-status-flags

The section heading in the KB is **"## isPending, isFetching and status Axes"** (§1..§5). The section owns the TanStack Query v5 status/flags axes for the Quotery UI. Example file grounded in real code at `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui` (the flag axes are used across `src/features/clients`, `src/features/insights`, `src/features/dashboard`); cited file:line references the real sources.

---

### §1 — Distinguish status (about data: pending/error/success) from fetchStatus (about the queryFn: idle/fetching/paused); never treat a success query doing a background refetch as 'loading' — status and fetchStatus are orthogonal axes.

**Simple — right**
```ts
// status describes the *data slot*: no data yet (pending), failed (error), or populated (success).
// fetchStatus describes the *queryFn*: currently running (fetching) or not (idle).
// A query that already has data and is refetching in the background is:
//   status === 'success'  (has data)   AND   fetchStatus === 'fetching'  (queryFn running)
// It is NEVER 'loading'. Read the two axes separately, never collapse them.
const { status, fetchStatus } = useQuery({ queryKey: ['clients', 'list'], queryFn: fetchClients })
// status: 'pending' | 'error' | 'success'
// fetchStatus: 'fetching' | 'paused' | 'idle'
```

**Simple — wrong** — violates: "never treat a success query doing a background refetch as 'loading'"
```ts
const { status } = useQuery({ queryKey: ['clients', 'list'], queryFn: fetchClients })
const loading = status === 'loading' // WRONG: v5 has no 'loading' status; a 'success' query that is refetching is not 'loading'
if (loading) return <SkeletonPage /> // on window-focus refetch this tears down to a blank skeleton even though data is on screen
```
Why it fails: `status` only has `pending|error|success` in v5 — `'loading'` is the v4 status and never matches, so `loading` is permanently false and the branch is dead (rule §4 keeps this grep-detectable). Even if it read `fetchStatus === 'fetching'`, gating a full-page loader on the fetch axis (not the data axis) would blank a populated view during a refocus refetch — the §1 error of conflating the two axes. The data axis says *have data or not*; the fetch axis says *is the queryFn running right now*.

**Complex — right**
```ts
// Real Quotery pattern (src/features/insights/components/sql-editor.tsx:285) — an imperative mutating
// query distinguishes the *data axis* (result present) from the *fetch axis* (transient spinner).
const executeSql = useMutation({
  mutationFn: (sql: string) => api.runSql(sql),
})
return (
  <div>
    {executeSql.isPending && <Spinner />}                 {/* fetch axis: queryFn running, no result yet (no data) */}
    {result && !executeSql.isPending && <ResultTable rows={result} />}  {/* data axis: result populated */}
    {!result && !executeSql.isPending && <EmptySqlState />}            {/* data axis: nothing yet, fetch idle */}
  </div>
)
```
`executeSql.isPending` (mutation analog of the data-slot pending) governs the hard spinner; the render branches on whether `result` (the data slot) exists. This renders the spinner only while there is genuinely no data — it never hides a populated table during a background refetch, because the refetch does not flip `isPending`.

**Complex — wrong**
```ts
// Real gap to avoid: gating a refresh spinner on the whole query being 'loading' would
// show the block-spinner over the already-rendered table on every focus/refetch.
const { data, isLoading } = useQuery({ queryKey: ['warehouse', 'layout'], queryFn: fetchLayout })
// `isLoading` is the v4 name and false for a populated query mid-refetch, so the intended
// "refreshing" indicator never appears OR (miswired to isFetching) it replaces content.
if (isLoading) return <LayoutSkeleton />   // wrong: refreshes hide underneath nothing
return <WarehouseLayout data={data!} />
```
Why it fails: `isLoading` is a v4 flag (rule §4 removes it in v5); for a cached query doing a background refetch it is false, so the spinner is dead — yet the intent (the §1 distinction) was to show a *fetch* signal while keeping the *data* on screen. Basing the loader on the data axis and never reading the fetch axis loses the "refreshing in the background" cue entirely; alternatively gating the loader on `isFetching` (fetch axis) blanks real content. The two axes must be read as what they are — orthogonal.

---

### §2 — Use isPending (no data yet) for hard-loading UI and isFetching (any active fetch, including refetch) for subtle spinners; never show a full-page loader whenever isFetching is true even though cached data is on screen.

**Simple — right**
```ts
const { data, isPending, isFetching } = useQuery({ queryKey: ['clients', 'list'], queryFn: fetchClients })
if (isPending) return <SkeletonPage />              // NO data yet -> hard-loading UI is correct
<main>{isFetching && <RefreshIndicator />}          // data present but a refetch is running -> SUBTLE spinner
  <ClientTable data={data} />
</main>
```
Two different flags for two different magnitudes: `isPending` (empty data slot) earns the full-page skeleton; `isFetching` (background refetch) earns only a small "refreshing" indicator set beside the already-shown table.

**Simple — wrong** — violates: "never show a full-page loader whenever isFetching is true"
```ts
const { data, isFetching } = useQuery({ queryKey: ['clients', 'list'], queryFn: fetchClients })
if (isFetching) return <SkeletonPage />  // WRONG: on window focus / cache invalidation the whole table blanks out
return <ClientTable data={data} />
```
Why it fails: `isFetching` is true for *any* active fetch including background refetches that already have cached data. Returning the full-page skeleton whenever `isFetching` is true blanks a populated screen on every focus/refetch/normalized invalidation — hiding 100% of the view to signal a background event. `isPrefix`/`isPending` is the data-slot test; only that warrants replacing the page.

**Complex — right**
```ts
// Real Quotery pattern (src/features/products/components/link-product-dialog.tsx:109): the SEARCH
// query drives a subtle loading cue, while the dialog stays intact.
const searchQuery = useQuery({
  queryKey: ['products', 'search', searchTerm],
  queryFn: () => api.searchProducts(searchTerm),
  enabled: searchTerm.trim().length > 0,
})
return (
  <Dialog open={open} onOpenChange={onOpenChange}>
    <DialogContent>
      <SearchBar value={searchTerm} onChange={setSearchTerm} />
      {searchQuery.isPending && searchTerm.trim() && <SearchSpinner />}   {/* hard cue: no results yet */}
      {searchQuery.isSuccess && searchQuery.data.length === 0 && searchTerm.trim() && (
        <p className="text-sm text-muted-foreground">{t('search.noResults')}</p>
      )}
      {/* while typing / refetching with a prior term, isFetching is true but we KEEP the dialog + results */}
      {searchQuery.isSuccess && (
        <ul>{searchQuery.data.map((p) => <ProductRow key={p.id} p={p} />)}</ul>
      )}
    </DialogContent>
  </Dialog>
)
```
`isPending` produces the hard spinner only while a term is actually submitted with no results yet; once results populated, refetching (e.g. to re-validate) leaves the dialog and list intact — `isFetching` rising does not collapse the content. This is the §2 split: hard vs subtle.

**Complex — wrong**
```ts
// Wrong: a single isFetching gate around the whole results area nukes the dialog +
// previous term's results on every refetch.
const searchQuery = useQuery({ queryKey: ['products', 'search', searchTerm], queryFn: () => api.searchProducts(searchTerm), enabled: searchTerm.trim().length > 0 })

return (
  <DialogContent>
    <SearchBar value={searchTerm} onChange={setSearchTerm} />
    {searchQuery.isFetching && <SearchSpinner />}      // WRONG: fires during refetch too, replacing list
    {!searchQuery.isFetching && searchQuery.data &&
      <ul>{searchQuery.data.map((p) => <ProductRow key={p.id} p={p} />)}</ul>}
  </DialogContent>
)
```
Why it fails: gating the result list on `!isFetching` means any background refetch (focus, invalidation, data re-validation) hides the previously searched products and shows only the spinner — the §2 failure of using the fetch axis to drive a view that should persist on the data axis. Since a searched dialog is the archetype of "data already on screen," `isFetching` must signal subtly, not blank the list (`link-product-dialog.tsx:109` keeps the dialog intact for exactly this reason).

---

### §3 — Use isRefetching when the fetch is happening with existing data, and isPlaceholderData to signal placeholder-age data; never conflate isFetching and isRefetching, or mislabel keepPreviousData as current data.

**Simple — right**
```ts
// isRefetching === isFetching && !isPending: a refetch over EXISTING data.
// isFetching is the superset (any active fetch); only use isRefetching when you specifically
// want "background refresh while data is already present."
const { data, isRefetching, isPlaceholderData } = useQuery({
  queryKey: ['clients', 'page', page],
  queryFn: () => fetchClientsPage(page),
  placeholderData: keepPreviousData,
})
if (isRefetching) console.log('background refresh on current page, data stays visible', data)
```
`isRefetching` says "queryFn running but the data slot is already populated" — a subtle note; `isPlaceholderData` says "the current data is the *previous* key's value, not the requested key's real result yet."

**Simple — wrong** — violates: "never conflate isFetching and isRefetching, or mislabel keepPreviousData as current data"
```ts
const { data, isFetching } = useQuery({ queryKey: ['clients', 'page', page], queryFn: () => fetchClientsPage(page), placeholderData: keepPreviousData })
// WRONG: conflates "any fetch" with "refetch over data"; and when a NEW page is requested the
// data shown is the OLD page (placeholderData) labelled as current.
return <ClientTable data={data} />   // during the page flip data is stale-but-placeholder, painted as fresh
```
Why it fails: `isFetching` includes the *initial* load and every placeholder swap, not just true refetches, so code that needs the "refetch-with-data" signal cannot correctly key off it — it fires on page flips too (§3 conflation). Worse, with `keepPreviousData`, the `data` under a new key is the OLD key's value; treating it as the current page (§3 "mislabel") both shows stale rows and (TypeScript-wise) does not indicate placeholder status, so callers cannot tint them.

**Complex — right**
```ts
// Real Quotery pagination pattern (src/features/dashboard/hooks.ts:22 + src/features/warehouse/layout/page.tsx:248):
// placeholderData: keepPreviousData keeps the old value visible; the render signals that age.
export function useClientPages(query?: { page: number }) {
  return useQuery({
    queryKey: ['clients', 'page', query?.page ?? 1],
    queryFn: () => api.getClientsPage(query?.page ?? 1),
    placeholderData: keepPreviousData,
  })
}

// Read side — use isPlaceholderData to tint the stale, previous-page rows while the new page pipes in.
function ClientPageView() {
  const [page, setPage] = useState(1)
  const { data, isPending, isError, isPlaceholderData, isRefetching } = useClientPages({ page })
  if (isPending) return <SkeletonPage />
  if (isError) return <ErrorState />
  return (
    <div>
      <table className="w-full">
        {data.items.map((c) => <tr key={c.id} className={isPlaceholderData ? 'opacity-60' : ''}>{c.name}</tr>)}
      </table>
      {isRefetching && <span className="text-xs text-muted-foreground">{t('paging.refreshing')}</span>}
      <Pagination page={page} onPage={setPage} total={data.total} />
    </div>
  )
}
```
`isPlaceholderData` (true while the new page's fetch resolves, showing the previous page) drives a translucency cue so users know rows are placeholder-age, not fresh — rule §3's "mislabel" fix. `isRefetching` drives a distinct subtle "refreshing" note for same-page background refetch, never conflated with the page-flip placeholder signal.

**Complex — wrong**
```ts
// Wrong: conflation + mislabeling — a single isFetching gate blanks the page on every flip,
// and the placeholder row is painted at full opacity as if it were the requested page.
function ClientPageView() {
  const [page, setPage] = useState(1)
  const { data, isFetching, isPlaceholderData } = useClientPages({ page })

  if (isFetching) return <SkeletonPage />            // WRONG: page-flip + refetch both blank a cached screen
  return (
    <table className="w-full">
      {data.items.map((c) => <tr key={c.id}>{c.name}</tr>)}  {/* placeholder rows rendered at full opacity */}
      <Pagination page={page} onPage={setPage} total={data.total} />
    </table>
  )
}
```
Why it fails: `isFetching` is the superset — it is true on the initial load *and* every background refetch *and* every placeholder swap — so a loader keyed on it blanks already-rendered content on any refresh (§3 conflating isFetching/isRefetching). At the same time the previous page's rows are rendered at full opacity with no `isPlaceholderData` cue, so a user on page 2 flipping to page 3 reads page-2 data as if it were page 3 — §3's mislabeling, the exact bug the Quotery `keepPreviousData` + opacity-60 pattern exists to prevent.

---

### §4 — Write the v5 renames: status 'loading' → 'pending', useQuery isLoading → isPending; mutation isLoading → isPending; never continue to branch on status === 'loading' or isLoading after upgrading to v5.

**Simple — right**
```ts
// v5 names:
//  - useQuery status:  'pending' | 'error' | 'success'   (was 'loading' in v4)
//  - useQuery flag:    isPending                           (was isLoading in v4)
//  - useMutation flag: isPending                           (was isLoading in v4)
const { data, isPending, isError } = useQuery({ queryKey: ['clients'], queryFn: fetchClients })
if (isPending) return null
if (isError) return <ErrorState />
return <ClientTable data={data} />
```

**Simple — wrong** — violates: "never continue to branch on status === 'loading' or isLoading"
```ts
const { data, isLoading } = useQuery({ queryKey: ['clients'], queryFn: fetchClients }) // WRONG: isLoading is v4, gone in v5
if (status === 'loading') return <SkeletonPage />   // WRONG: 'loading' status no longer exists
```
Why it fails: v5 removed `isLoading` from the query result and replaced the `'loading'` status with `'pending'`. Under v5 `isLoading` is `undefined` and `status === 'loading'` never matches, so the loading branch is dead code — the page renders with `data` still `undefined`, and TypeScript flags the data access. Rule §4 is grep-confirmable: the §4 detection regex (`isLoading|status === 'loading'`) still fires on any such branch after a v5 upgrade (see `recent-activity.tsx:35`, which still reads `query.isLoading` outside Quotery's v5 convention).

**Complex — right**
```ts
// Real Quotery v5 shape across clients + insights: hard-load via isPending; errors via isError.
// (src/features/clients/components/recent-activity.tsx:35-39 uses the same pair — replace the v4 isLoading
// with isPending to keep a single-flag hard-loader under v5.)
function RecentActivity({ clientId }: { clientId: string }) {
  const { t } = useTranslation('clients')
  const query = useQuery({
    queryKey: ['clients', 'activity', clientId],
    queryFn: () => api.getClientActivity(clientId),
  })
  return (
    <div className="space-y-3">
      {query.isPending && (                                   // v5 name — no data yet -> hard skeleton
        <div className="p-4 space-y-2" aria-hidden>
          {Array.from({ length: 3 }).map((_, i) => <Skeleton key={i} className="h-8 w-full" />)}
        </div>
      )}
      {query.isError && (
        <div className="py-8 text-center text-sm text-muted-foreground">
          {t('detail.activity.error', { defaultValue: "Couldn't load activity." })}
        </div>
      )}
      {query.isSuccess && query.data.map((e) => <ActivityRow key={`${e.kind}:${e.id}`} entry={e} />)}
    </div>
  )
}
```
Mirrors the real `/User.../ui/src/features/clients/components/recent-activity.tsx` skeleton block but with the v5 flag: `query.isPending` drives the hard-loading skeleton (no data yet), `isError` the error view, `isSuccess` the rows — single-flag hard loader exactly as v5 intends.

**Complex — wrong**
```ts
// Wrong: still on the v4 flag after the v5 upgrade (the exact dead-branch §4 warns about).
function RecentActivity({ clientId }: { clientId: string }) {
  const query = useQuery({
    queryKey: ['clients', 'activity', clientId],
    queryFn: () => api.getClientActivity(clientId),
  })
  // isLoading no longer exists in v5 — this never renders, so the skeleton silently disappears
  // on first load and the component jumps straight from undefined data to the rows branch.
  if (query.isLoading) return (
    <div className="p-4 space-y-2"><Skeleton className="h-8 w-full" /></div>
  )
  return query.data.map((e) => <ActivityRow key={`${e.kind}:${e.id}`} entry={e} />)
}
```
Why it fails: under v5 `query.isLoading` does not exist (returns `undefined`), so the hard-load branch never runs — the component initially reads `query.data` as `undefined` and either crashes or silently skips the skeleton, dropping the loading UI the product expects (`recent-activity.tsx:35` still has this v4 flag). Rule §4 requires the rename to `isPending`; branch on the v5 statuses/named flags or the dead-branch + `undefined` data is guaranteed under TypeScript.

---

### §5 — Narrow data via TypeScript by checking isPending/isError before using the data value; never access data while status is pending without a guard, leaving it potentially undefined.

**Simple — right**
```ts
const { data, isPending, isError } = useQuery({ queryKey: ['clients', 'list'], queryFn: fetchClients })
if (isPending) return null        // `data` is undefined on the pending path — guard FIRST
if (isError) return <ErrorState />   // narrows `data` out of the error path too
// here `data` is narrowed to the populated type by TS
return <ClientTable data={data} />
```
TS narrows `data` to its concrete type only after the `isPending` and `isError` guards; only then is `data` safe to pass as the required type.

**Simple — wrong** — violates: "never access data while status is pending without a guard"
```ts
const { data } = useQuery({ queryKey: ['clients', 'list'], queryFn: fetchClients })
return <ClientTable data={data} />   // WRONG: `data` is Client[] | undefined at this point
```
Why it fails: on first render the query is pending and `data` is `undefined`; `ClientTable` typed as taking `Client[]` rejects `undefined`, and at runtime the component may DDoS `data.map` → TypeError. The §5 detection regex (`\.data\.` without a `isPending|isError|isLoading|isSuccess` guard) flags exactly this line. Narrow `data` by guarding on `isPending`/`isError` first.

**Complex — right**
```ts
// Real Quotery overview (src/features/insights/pages/board-list.tsx uses createBoard.isPending; here the
// request-list read mirrors src/features/clients/components/recent-activity.tsx / dashboard hooks.ts:22)
function MetricsOverview({ tenantId }: { tenantId: string }) {
  const { t } = useTranslation('dashboard')
  const { data, isPending, isError, error } = useQuery({
    queryKey: ['dashboard', tenantId],
    queryFn: () => api.getDashboardFor(tenantId),
  })
  if (isPending) return <DashboardSkeleton />
  if (isError) return <ErrorState message={error instanceof AppError ? error.detail : t('generic.error')} />
  // data is now narrowed: MetricsSummary, so props are statically safe
  return (
    <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
      <MetricCard label={t('m.invoiced')} value={formatCurrency(data.totalInvoiced, data.currency)} />
      <MetricCard label={t('m.due')} value={formatCurrency(data.totalDue, data.currency)} />
    </div>
  )
}
```
Guards run in order — `isPending` (undefined slot), then `isError` (failed slot) — and only the narrowed `data: MetricsSummary` reaches the cards. That is the §5 narrowing contract, matching Quotery's own guard-then-render layout (e.g. `drill-down-modal.tsx:119`, `recent-activity.tsx:35-39`).

**Complex — wrong**
```ts
// Wrong: the guard is missing, so `data` stays `MetricsSummary | undefined` and the page uses it unsafely.
function MetricsOverview({ tenantId }: { tenantId: string }) {
  const { t } = useTranslation('dashboard')
  const { data } = useQuery({
    queryKey: ['dashboard', tenantId],
    queryFn: () => api.getDashboardFor(tenantId),
  })
  return (
    <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
      <MetricCard label={t('m.totalInvoiced')} value={formatCurrency(data.totalInvoiced, data.currency)} />
    </div>
  )
}
```
Why it fails: with no `isPending`/`isError` guard before the access, TypeScript reports `data` is `possibly undefined` (`data.totalInvoiced`, `data.currency`), and on first render the dashboard fires a `TypeError` reading `totalInvoiced` of `undefined` while the query is pending. Rule §5 is the guard-first contract — check `isPending`/`isError` before touching `data`, exactly as the detection regex in the section enumerates.
