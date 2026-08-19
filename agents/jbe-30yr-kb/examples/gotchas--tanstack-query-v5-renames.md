# jbe-30yr examples — gotchas.md § tanstack-query-v5-renames

### §1 — Rename cacheTime to gcTime in query/queryClient options, meaning garbage-collection time, in TanStack Query v5.

**Simple — right**
```ts
import { QueryClient } from "@tanstack/react-query"

const client = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      gcTime: 5 * 60 * 1000,
    },
  },
})
```

**Simple — wrong** — violates: "Rename cacheTime to gcTime in query/queryClient options"
```ts
const client = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      cacheTime: 5 * 60 * 1000, // ❌ cacheTime removed in v5
    },
  },
})
```
Why it fails: TanStack Query v5 removed the `cacheTime` option; the property is now `gcTime` (garbage-collection time). In v5 the option is a hard `Object.keys`-checked / typed field, so `cacheTime` either fails the type-check or is silently ignored, meaning in-memory cache entries are garbage-collected at the 5-minute default instead of the intended lifetime. `type ~/.claude/agents/...` and the editor would flag `cacheTime` as not assignable to `QueriesOptions`.

**Complex — right**
```ts
// ui/src/app/providers/query-defaults.ts (real code, gcTimeForKey:61-66)
export function gcTimeForKey(key: QueryKey): number {
  const head = typeof key[0] === "string" ? key[0] : ""
  if (REFERENCE_PREFIXES.has(head)) return 30 * MINUTE
  if (AUTH_PREFIXES.has(head)) return 30 * MINUTE
  return 5 * MINUTE
}

// ui/src/app/providers/query-provider.tsx:56-85 (real code)
export function buildQueryClient(): QueryClient {
  const client = new QueryClient({
    defaultOptions: { queries: { staleTime: 30_000, gcTime: 5 * MINUTE } },
  })
  for (const prefix of REGISTERED_PREFIXES) {
    client.setQueryDefaults([prefix], {
      staleTime: staleTimeForKey([prefix]),
      gcTime: gcTimeForKey([prefix]), // not cacheTime
    })
  }
  return client
}
```

**Complex — wrong**
```ts
export function buildQueryClient(): QueryClient {
  const client = new QueryClient({
    defaultOptions: { queries: { staleTime: 30_000, cacheTime: 5 * MINUTE } },
  })
  for (const prefix of REGISTERED_PREFIXES) {
    client.setQueryDefaults([prefix], { cacheTime: gcTimeForKey([prefix]) })
  }
  return client
}
```
Why it fails: Porting the app's per-prefix caching to a `cacheTime` key is the exact §1 rename violation mirrored at the provider layer. The reference-data prefixes (units, locations, groups — 30-minute hold for back/forward navigation, query-defaults.ts:61-66) would silently fall back to the v5 default because `setQueryDefaults` ignores the unknown key, so navigating away and back re-fetches a catalog that was supposed to stay cached. TypeScript 6 + `@tanstack/react-query`'s v5 types reject `cacheTime` at compile time.

---

### §2 — Match on the renamed loading-state field (now pending/status:'pending') instead of the removed isLoading-by-query variant in v5.

**Simple — right**
```ts
const { data, isPending, isError, isRefetching } = useQuery({
  queryKey: ["quotes"],
  queryFn: fetchQuotes,
})
if (isPending) return <Spinner label="Loading quotes…" />
if (isError) return <ErrorPanel />
```

**Simple — wrong** — violates: "Match on the renamed loading-state field (now pending/status:'pending') instead of the removed isLoading-by-query variant"
```ts
const { data, isLoading, isError } = useQuery({
  queryKey: ["quotes"],
  queryFn: fetchQuotes,
})
if (isLoading) return <Spinner /> // ❌ isLoading no longer exists in v5
```
Why it fails: v5 removed the per-query `isLoading` boolean that conflated "no data yet" with "refetching". It was replaced by `isPending` (true when nothing has been fetched) plus the `status: 'pending' | 'error' | 'success'` field. Destructuring `isLoading` yields `undefined` in v5, so the condition is always falsy: the spinner never renders and the component renders the empty-data branch during the first fetch.

**Complex — right**
```ts
// Representative react-hook-form + v5 gated list inside a Quotery tab component
const { data: clients, isPending, isError, isRefetching, refetch } =
  useQuery({
    queryKey: ["clients"],
    queryFn: fetchClients,
  })

if (isPending) return <Skeleton rows={3} />
if (isError) return <ErrorBanner onRetry={() => refetch()} />

return (
  <Table>
    {clients?.map(c => (
      <ClientRow key={c.id} client={c} isRefetching={isRefetching} />
    ))}
  </Table>
)
```

**Complex — wrong**
```ts
const { data: clients, isLoading, isError, refetch } = useQuery({
  queryKey: ["clients"],
  queryFn: fetchClients,
})

if (isLoading) return <Skeleton rows={3} /> // ❌ undefined in v5 — never gated
if (isError) return <ErrorBanner onRetry={() => refetch()} />
```
Why it fails: `isLoading` is destructured but v5 doesn't return it, so it is `undefined` and the skeleton branch is dead code. The body renders while `data` is still `undefined` on the very first load, producing a blank table (or a `.map` over `undefined` crash unless the `?.` is there) and a flash of empty state on every navigation. Flipping to `isPending` restores the correct first-load gate without conflating background refetches.

---

### §3 — Merge keepPreviousData behavior into placeholderData (placeholderData: keepPreviousData) rather than the removed keepPreviousData option.

**Simple — right**
```ts
import { keepPreviousData, useQuery } from "@tanstack/react-query"

const { data, isPlaceholderData } = useQuery({
  queryKey: ["quote-reports", page],
  queryFn: () => fetchReportPage(page),
  placeholderData: keepPreviousData,
})
```

**Simple — wrong** — violates: "Merge keepPreviousData behavior into placeholderData"
```ts
const { data } = useQuery({
  queryKey: ["quote-reports", page],
  queryFn: () => fetchReportPage(page),
  keepPreviousData: true, // ❌ option removed in v5
})
```
Why it fails: v5 removed the top-level `keepPreviousData: true` option. Passing it is effectively a no-op, so when `page` changes the query unmounts its data and renders `undefined` with a spinner on every pagination, instead of keeping the previous page visible while the next one loads.

**Complex — right**
```ts
// Representative paginated payments list (mirrors use-client-payments.ts:84-89)
const PAGE = QUOTES_PER_PAGE

const { data, isPlaceholderData, isFetching } = useQuery({
  queryKey: ["client-payments-list", clientId, page],
  queryFn: () => listQuotePayments({ client: clientId, page, page_size: PAGE }),
  placeholderData: keepPreviousData,
})

return (
  <Pagination
    page={page}
    onPageChange={setPage}
    disabled={isPlaceholderData} // prev page still shown while next loads
    loading={isFetching}
  />
)
```

**Complex — wrong**
```ts
const { data, isFetching } = useQuery({
  queryKey: ["client-payments-list", clientId, page],
  queryFn: () => listQuotePayments({ client: clientId, page, page_size: PAGE }),
  keepPreviousData: true, // ❌ ignored — placeholderData: keepPreviousData is required
})

return (
  <Pagination page={page} onPageChange={setPage} disabled={isFetching} />
)
```
Why it fails: Because v5 drops `keepPreviousData`, flipping a page discards the in-memory row set and enters a full loading state; the `disabled={isFetching}` also blocks clicking rapidly. With `placeholderData: keepPreviousData` the previous page stays mounted and only `isPlaceholderData` flips on — so the correct pattern both keeps data visible and lets the Pagination distinguish "stale placeholder" from a real error/refetch.

---

### §4 — Always call useQuery/useInfiniteQuery with a single object argument — the positional/overload forms were removed in v5.

**Simple — right**
```ts
const { data } = useQuery({
  queryKey: ["me"],
  queryFn: fetchCurrentUser,
  staleTime: 5 * 60 * 1000,
})
```

**Simple — wrong** — violates: "call useQuery/useInfiniteQuery with a single object argument"
```ts
const { data } = useQuery(["me"], fetchCurrentUser, {
  staleTime: 5 * 60 * 1000, // ❌ positional/overload form removed in v5
})
```
Why it fails: v5 removed the `useQuery(key, queryFn, options)` overload that v4 allowed. Only the single-object form exists now, so passing the old signature either fails to compile or (if `any` is forced) silently ignores the key/options and never fetches, since nothing supplies a `queryKey` or `queryFn` in the shape v5 expects.

**Complex — right**
```ts
// Following the app's single-object hook pattern — use-client-payments.ts:55-64
export function useClientPaymentsSummary(
  clientId: string,
  { enabled = true }: UseClientPaymentsOptions = {},
) {
  const [params] = useSearchParams()
  const picked = pickSortedAllowedParams(params, ALLOWED_SUMMARY_PARAMS)
  return useQuery({
    queryKey: ["client-payments-summary", clientId, picked],
    queryFn: () =>
      fetchClientPaymentsSummary(clientId, {
        paid_via: picked.paid_via,
        since: picked.since,
        until: picked.until,
      }),
    enabled: Boolean(clientId) && enabled,
  })
}
```

**Complex — wrong**
```ts
export function useClientPaymentsSummary(clientId: string, { enabled = true }: UseClientPaymentsOptions = {}) {
  const [params] = useSearchParams()
  const picked = pickSortedAllowedParams(params, ALLOWED_SUMMARY_PARAMS)
  // ❌ positional signature — key, queryFn, then options
  return useQuery(
    ["client-payments-summary", clientId, picked],
    () => fetchClientPaymentsSummary(clientId, picked),
    { enabled: Boolean(clientId) && enabled },
  )
}
```
Why it fails: This legacy call shape was removed in v5. Under React 19 + TS 6 with `@tanstack/react-query:^5`, the call fails type-check ("Expected 1 arguments, but got 3"); if the error is papered over, the query still misbehaves because the arguments land where v5 doesn't read them — the URL-driven summary query would silently stop honoring `enabled`, firing requests even before `clientId` hydrates. It must be the single-object `{ queryKey, queryFn, enabled }` form used throughout the app.

---

### §5 — Move side-effect logic out of onSuccess/onError/onSettled (removed from useQuery) into mutations or effect-based subscriptions, and use queryClient.setQueryDefaults when you need attached defaults.

**Simple — right**
```ts
const queryClient = useQueryClient()

useEffect(() => {
  if (data?.status === "approved") {
    // run any side effect when data changes, not in the query definition
  }
}, [data])

const { mutate } = useMutation({
  mutationFn: approveQuote,
  onSuccess: () => queryClient.invalidateQueries({ queryKey: ["quotes"] }),
})
```

**Simple — wrong** — violates: "Move side-effect logic out of onSuccess/onError/onSettled (removed from useQuery)"
```ts
const { data } = useQuery({
  queryKey: ["quotes"],
  queryFn: fetchQuotes,
  onSuccess: () => toast.success(t("quotes.loaded")), // ❌ removed in v5
  onError: () => toast.error(t("quotes.load_failed")), // ❌ removed in v5
})
```
Why it fails: v5 deleted `onSuccess`/`onError`/`onSettled` from `useQuery` (they only exist on `useMutation`). Supplying them per-query has no effect — no toast fires and any logic there silently never runs — which is worse than a compile error because the failure is invisible.

**Complex — right**
```ts
// setQueryDefaults for attached defaults, provider-layered (query-provider.tsx:77-82)
for (const prefix of REGISTERED_PREFIXES) {
  client.setQueryDefaults([prefix], {
    staleTime: staleTimeForKey([prefix]),
    gcTime: gcTimeForKey([prefix]),
  })
}

// side effect moved out of the query into an effect subscription
const { data } = useQuery({ queryKey: ["quotes"], queryFn: fetchQuotes })
useEffect(() => {
  if (data === undefined) return
  toast.info(t("quotes.loaded", { count: data.length }))
}, [data])
```

**Complex — wrong**
```ts
const { data } = useQuery({
  queryKey: ["quotes"],
  queryFn: fetchQuotes,
  onError: error => toast.error(translateApiError(error)), // ❌ never fires in v5
})
```
Why it fails: The global mutation-error toast in `query-provider.tsx:29-41` lives on `MutationCache.onError`, not on `useQuery`. Duplicating error handling as a per-query `onError` means load failures render without any user feedback — the dedicated error handling the team relies on (AppError gating, `suppressErrorToast`, 4xx-no-retry in `buildQueryClient()`) never runs. Move the error UI to an `isError` branch or an effect keyed on the query's error state.

---

### §6 — Use queryOptions to share a single type-safe query definition between useQuery and queryClient.prefetchQuery/guarantees.

**Simple — right**
```ts
import { queryOptions } from "@tanstack/react-query"

export const quoteOptions = (id: string) =>
  queryOptions({
    queryKey: ["quotes", id],
    queryFn: () => fetchQuote(id),
  })

// consumer
const { data } = useQuery(quoteOptions(routeId))
```

**Simple — wrong** — violates: "Use queryOptions to share a single type-safe query definition between useQuery and queryClient.prefetchQuery"
```ts
// one hand-written key/queryFn for the hook...
const { data } = useQuery({
  queryKey: ["quotes", id],
  queryFn: () => fetchQuote(id),
})
// ...and a second, hand-only-prefetch copy that can drift
await queryClient.prefetchQuery({
  queryKey: ["quotes", id],
  queryFn: () => fetchQuote(id), // risk: divergent impl
})
```
Why it fails: Without `queryOptions`, the prefetch and the hook each define their own key + queryFn. They drift easily (a renamed param, a changed key hash), and v5's type narrowing — `data` typed from `queryFn` return — is lost. Sharing one `queryOptions` definition guarantees key identity so `invalidateQueries`/prefetched cache actually line up.

**Complex — right**
```ts
// Single type-safe definition shared by hook + prefetch (real app pattern)
export const clientPaymentsListOptions = (
  clientId: string,
  params: ListPaymentsParams,
) =>
  queryOptions({
    queryKey: ["client-payments-list", clientId, params],
    queryFn: () => listQuotePayments(params),
  })

// router-level prefetch before the tab mounts
await queryClient.prefetchQuery(clientPaymentsListOptions(clientId, params))
// component consumes the same options → same queryKey, no drift
const { data } = useQuery(clientPaymentsListOptions(clientId, params))
```

**Complex — wrong**
```ts
// Hook and prefetch defined independently — keys can diverge on the `params`
// shape (sorted? coerced page?) and one silently stops hitting the cache.
const hookQ = useQuery({
  queryKey: ["client-payments-list", clientId, params],
  queryFn: () => listQuotePayments(params),
})

await queryClient.prefetchQuery({
  queryKey: ["client-payments-list", clientId, params], // ❌ hand-copied
  queryFn: () => listQuotePayments(params),             // ❌ hand-copied
})
```
Why it fails: Copying the key and queryFn into a separate `prefetchQuery` call reintroduces the duplicate-definition drift §6 warns about. In this app the `page`/`paid_via` params are coerced and sorted before they hit the key (use-client-payments.ts:78-88); if the prefetch copy uses the raw `params` while the hook uses the coerced one, the two keys hash differently — the prefetch populates a cache entry nothing reads, and the tab still shows a spinner. `queryOptions` keeps the transformed params in exactly one place.
