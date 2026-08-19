# jbe-30yr examples — state-and-data.md § Dependent Queries via enabled

### §1 — Gate a query on a prerequisite value with `enabled: !!requiredValue` so it does not run until the dependency is set; never fetch with an undefined id because the parent query hasn't resolved, or conditionally call a hook.

**Simple — right**
```tsx
const clientQuery = useQuery({
  queryKey: ["client", clientId],
  queryFn: () => getClient(clientId),
})

// Dependent query is disabled until the parent result — and its id — exist.
const paymentsQuery = useQuery({
  queryKey: ["client-payments", clientQuery.data?.id],
  queryFn: () => listPayments(clientQuery.data.id),
  enabled: Boolean(clientQuery.data?.id),
})
```

**Simple — wrong** — violates: "never fetch with an undefined id because the parent query hasn't resolved"
```tsx
const clientQuery = useQuery({
  queryKey: ["client", clientId],
  queryFn: () => getClient(clientId),
})

// Fires on mount with id === undefined, before the parent resolves.
const paymentsQuery = useQuery({
  queryKey: ["client-payments", clientQuery.data?.id],
  queryFn: () => listPayments(clientQuery.data.id), // id === undefined here
})
```

Why it fails: With no `enabled` guard, the second query runs in the same render as mount. At that moment `clientQuery.data` is still `undefined` (the parent has not resolved), so `listPayments(clientQuery.data.id)` fires with `undefined`. Even if the backend returns a 400 rather than crashing, the launch is pointless — the parent's id is not available yet — and it wastes a request and pollutes React Query's cache with a query for an undefined cache key.

**Complex — right**
```tsx
// ui/src/features/clients/hooks/use-client-payments.ts:49 — useClientPaymentsSummary
import { useQuery } from "@tanstack/react-query"
import { fetchClientPaymentsSummary } from "@/features/clients/api"
import type { UseClientPaymentsOptions } from "./use-client-payments"

export function useClientPaymentsSummary(
  clientId: string,
  { enabled = true }: UseClientPaymentsOptions = {},
) {
  return useQuery({
    queryKey: ["client-payments-summary", clientId],
    queryFn: () => fetchClientPaymentsSummary(clientId),
    // Gate on the prerequisite being present: clientId must resolve (and the
    // caller may additionally hold the query until hydration completes).
    enabled: Boolean(clientId) && enabled,
  })
}
```

Why it satisfies the rule: `enabled: Boolean(clientId)` means the summary query cannot run until the caller actually has a resolved `clientId`. Before the parent (route param / auth) has hydrated, the query stays disabled and no request escapes. The extra `&& enabled` (opts into the caller) is the same gate extended: the load waits until BOTH the id exists AND the sticky-filter hydration flag is set, so the first fetch already carries the filter.

**Complex — wrong**
```tsx
const clientQuery = useQuery({
  queryKey: ["client-profile", clientId],
  queryFn: () => getClientProfile(clientId),
})

// The list query ignores the prerequisite: fires immediately, before
// clientQuery.data?.paymentMethods is populated.
const listQuery = useQuery({
  queryKey: ["payment-methods", clientQuery.data?.paymentMethods?.ids],
  queryFn: () => listPaymentMethods(clientQuery.data.paymentMethods.ids), // undefined.map -> TypeError
})
```

Why it fails: The `queryFn` executes on the first render with `clientQuery.data === undefined`, so `clientQuery.data.paymentMethods.ids` dereferences `undefined` and throws a TypeError. There is no `enabled` gate, so TanStack Query marks this query immediately failed instead of waiting for the parent — the dependent list never loads, and the error surfaces as the whole feature being broken with no clear cause. Combined endpoint aside (§4), the prerequisite must be guarded with `enabled`.

### §2 — Derive the dependent query key from the prior result (e.g. `['projects', userId]`) so changing it refetches cleanly; never hard-code the dependent key without the parent's id, reusing one cache entry for many parents.

**Simple — right**
```tsx
const projectsQuery = useQuery({
  queryKey: ["projects"],
  queryFn: () => getProjects(),
})

const project = projectsQuery.data?.find((p) => p.id === selectedId)
const detailsQuery = useQuery({
  // Key includes the parent's id: different parent -> different cache entry.
  queryKey: ["project", project?.id],
  queryFn: () => getProjectDetails(project.id!),
  enabled: Boolean(project?.id),
})
```

**Simple — wrong** — violates: "hard-code the dependent key without the parent's id, reusing one cache entry for many parents"
```tsx
const project = projectsQuery.data?.find((p) => p.id === selectedId)
const detailsQuery = useQuery({
  // Static key: every selected project overwrites the SAME cache entry.
  queryKey: ["project-details"],
  queryFn: () => getProjectDetails(project!.id),
  enabled: Boolean(project?.id),
})
```

Why it fails: `queryKey: ["project-details"]` is constant. When the user selects project A and then project B, the second query writes to the same cache slot. React Query's `staleTime`/`gcTime` now serve the stale entry for the previously selected project, so the UI can show A's details while the user is looking at B. Even with `enabled` set, the cache collision is undetected — the wrong data is cached, not missing data. The id must be part of the key so a new selection produces a new cache entry and a clean refetch.

**Complex — right**
```tsx
// ui/src/features/clients/hooks.ts:90 — useClientRecentActivity
export function useClientRecentActivity(
  id: string,
  limit = 5,
) {
  return useQuery({
    // Key derives from the parent id AND the query shape; changing id or
    // limit yields a distinct cache entry and a clean refetch.
    queryKey: [KEY, id, "recent-activity", limit],
    queryFn: () => fetchClientRecentActivity(id, limit),
    enabled: Boolean(id),
  })
}
```

Why it satisfies the rule: The cache key is `[KEY, id, "recent-activity", limit]` — the full dependency, not a bare literal. Tracking the `id` means navigating between clients refetches theirs and caches each separately; the extra `limit` is a second dimension of purity, so the same client fetched at different page sizes does not clobber a single cache entry.

**Complex — wrong**
```tsx
// Key omits the client id — one slot shared by every client.
export function useClientRecentActivity(
  id: string,
) {
  return useQuery({
    queryKey: [KEY, "recent-activity"],
    queryFn: () => fetchClientRecentActivity(id),
    enabled: Boolean(id),
  })
}
```

Why it fails: The key `[KEY, "recent-activity"]` has no `id`. The `enabled` guard correctly prevents an undefined launch, but once enabled it is identical for every client. Selecting client 7 fetches data, then selecting client 42 resolves to the same cache entry — RN the 7 data is served until `gcTime` evicts it (or is served forever if within `staleTime`), showing one customer's recent activity inside another customer's screen. This is both a data-integrity bug and a cache-pollution bug, and it is invisible to the eye: nothing crashes, the wrong rows just render.

### §3 — When disabled, expect status `'pending'` with fetchStatus `'idle'` — gate rendering on `fetchStatus` to avoid a spinner; never render 'loading' forever for a gated query and misread `isPending` as an active fetch.

**Simple — right**
```tsx
const detailsQuery = useQuery({
  queryKey: ["project", project?.id],
  queryFn: () => getProjectDetails(project!.id),
  enabled: Boolean(project?.id),
})

if (detailsQuery.fetchStatus === "idle") return null // waiting on parent, no spinner
if (detailsQuery.isPending && detailsQuery.fetchStatus === "fetching")
  return <Spinner /> // genuinely refetching
return <Details data={detailsQuery.data} />
```

**Simple — wrong** — violates: "never render 'loading' forever for a gated query and misread `isPending` as an active fetch"
```tsx
const detailsQuery = useQuery({
  queryKey: ["project", project?.id],
  queryFn: () => getProjectDetails(project!.id),
  enabled: Boolean(project?.id),
})

if (detailsQuery.isPending) return <Spinner /> // gated query is 'pending' with fetchStatus 'idle'
return <Details data={detailsQuery.data} />
```

Why it fails: A gated (disabled) query has `status === "pending"` and `fetchStatus === "idle"` — it is not actively fetching, it is simply not started. `isPending` is true for BOTH states, so `if (detailsQuery.isPending) return <Spinner />` branches on the idle case too and shows an infinite spinner while the parent loads. The correct discriminator is `fetchStatus`: spinner only when `fetchStatus === "fetching"`; render nothing (or a blocker) when `"idle"`.

**Complex — right**
```tsx
// gated summary query from use-client-payments.ts:49 (enabled: Boolean(clientId))
const client = useClientProfile(clientId) // parent, drives the gate

const summary = useQuery({
  queryKey: ["client-payments-summary", client.data?.id],
  queryFn: () => fetchClientPaymentsSummary(client.data!.id),
  enabled: Boolean(client.data?.id),
})

// Before the parent resolves, fetchStatus is 'idle' — show nothing, not a spinner.
if (summary.fetchStatus === "idle") return null
if (summary.isPending) return <div className="animate-pulse" aria-busy="true">Loading payments…</div>
return <PaymentsSummary data={summary.data!} />
```

Why it satisfies the rule: Rendering is driven by `fetchStatus`, not by `isPending` alone. While `client` has not loaded, the gated summary sits at `fetchStatus: "idle"` and the component returns null — no infinite pulse. Only once the gate opens does `fetchStatus` flip to `"fetching"`, and only then does the loading row appear; that row is bounded and disappears when data lands.

**Complex — wrong**
```tsx
const summary = useQuery({
  queryKey: ["client-payments-summary", client.data?.id],
  queryFn: () => fetchClientPaymentsSummary(client.data!.id),
  enabled: Boolean(client.data?.id),
})

// isPending covers both 'fetchStatus: idle' (not started) and
// 'fetchStatus: fetching' (active) — the gated query never leaves this branch.
if (summary.isPending) return <Spinner className="h-10 w-10 animate-spin text-brand-600" />
return <PaymentsSummary data={summary.data} />
```

Why it fails: `summary.isPending` is true while the query is disabled with `fetchStatus: "idle"` (waiting on the parent) AND while it is actively teleporting. The conditional collapses both into one spinner. So the moment `clientId` is not yet hydrating, the Payments tab renders `<Spinner>` indefinitely — the parent never loads fast enough to flip `status` to `"success"` before the user looks, and this gated query reads `isPending: true` with zero actual network activity. Reading `"fetching"` via `fetchStatus` is the only way to tell "not started" from "in flight".

### §4 — Prefer a combined endpoint to avoid request-waterfalling; reach for dependent queries only when the API cannot merge them — never chain N serial queries where a single parallel call (e.g. `getProjectsByUserEmail`) would suffice and is faster.

**Simple — right**
```tsx
// One call returns projects AND their details for the user.
const projectsQuery = useQuery({
  queryKey: ["projects-by-user", email],
  queryFn: () => getProjectsByUserEmail(email), // combined endpoint
})

return projectsQuery.data?.projects.map((p) => (
  <ProjectCard key={p.id} project={p} {...p.details} />
))
```

**Simple — wrong** — violates: "never chain N serial queries where a single parallel call would suffice and is faster"
```tsx
const userQuery = useQuery({
  queryKey: ["user", email],
  queryFn: () => getUserByEmail(email),
})

const projectsQuery = useQuery({
  queryKey: ["projects", userQuery.data?.id],
  queryFn: () => listProjectsByOwner(userQuery.data!.id),
  enabled: Boolean(userQuery.data?.id),
})
```

Why it fails: Fetching the user first and then the projects as a dependent query locks you into a 2-request waterfall — the second cannot start until the first resolves, so end-to-end latency is the sum of both round-trips plus the render in between. A single `getProjectsByUserEmail(email)` returns the same data in one round-trip and no `enabled` bookkeeping. The dependent-query pattern should only be used when the API genuinely cannot merge the two concerns; here it can, so the chained version is pure overhead.

**Complex — right**
```tsx
// Single combined fetch beats per-row dependent queries for a known list.
import { useQuery } from "@tanstack/react-query"
import { fetchClientsPage } from "@/features/clients/api"

// Backend returns clients AND their latest payment summaries in one payload
// (api/ endpoints deliver the summary as a serialized sub-object).
export const clientListQueryKey = ["clients", "page"]

export function useClientsPage(page: number, pageSize: number) {
  return useQuery({
    queryKey: [clientListQueryKey, page, pageSize],
    queryFn: () => fetchClientsPage(page, pageSize),
    placeholderData: keepPreviousData,
  })
}
```

Why it satisfies the rule: The list endpoint already embeds each client's summary, so the table renders from one `useQuery` — one network round-trip, one cache entry. There is no waterfall and no per-client dependent fetch. When the backend can merge the projection (client + summary + outstanding balance) into one serializer, dependent queries for the same data are unnecessary and slower.

**Complex — wrong**
```tsx
// N serial dependent queries per row — a waterfall per page render.
const clientsQuery = useQuery({
  queryKey: ["clients", "page", page],
  queryFn: () => fetchClientsPage(page, 10), // ids only
})

const rows = clientsQuery.data?.items.map((c) =>
  useQuery({ // illegal: hook inside map
    queryKey: ["client-summary", c.id],
    queryFn: () => fetchClientPaymentSummary(c.id),
    enabled: Boolean(c.id),
  }),
)
```

Why it fails: This builds a waterfall per page: 1 page query, then 10 dependent summary queries that cannot even start until the page resolves — `12+` round-trips minimum for one screen, each one's `enabled` gated on the previous batch. It also violates the Rules of Hooks ("hook inside map"), so React throws on render. If the backend exposes `fetchClientsPage` returning ids only and cannot merge the summary, the correct move is one combined endpoint (as the codebase does via the embedded summary serializer) — not a chain of dependent queries.

### §5 — Use `useQueries` with a mapped queries array for a dynamic set of dependent sub-queries; never write a fixed number of hand-rolled `useQuery` calls for a variable-length list of ids.

**Simple — right**
```tsx
const ids = projectsQuery.data?.memberProjectIds ?? [] // variable length

const memberQueries = useQueries({
  queries: ids.map((id) => ({
    queryKey: ["member", id],
    queryFn: () => fetchMember(id),
  })),
})

return (
  <ul>
    {memberQueries.map((q, i) => (
      <li key={ids[i]}>
        {q.isPending ? "…" : q.data?.name}
      </li>
    ))}
  </ul>
)
```

**Simple — wrong** — violates: "never write a fixed number of hand-rolled `useQuery` calls for a variable-length list of ids"
```tsx
const ids = projectsQuery.data?.memberProjectIds ?? []

// Hand-rolled per-member "queries" — breaks the moment ids.length > 3.
const m1 = useQuery({ queryKey: ["member", ids[0]], queryFn: () => fetchMember(ids[0]), enabled: Boolean(ids[0]) })
const m2 = useQuery({ queryKey: ["member", ids[1]], queryFn: () => fetchMember(ids[1]), enabled: Boolean(ids[1]) })
const m3 = useQuery({ queryKey: ["member", ids[2]], queryFn: () => fetchMember(ids[2]), enabled: Boolean(ids[2]) })
```

Why it fails: Three hand-rolled `useQuery` calls hard-code the assumption that the list is exactly length 3. If the project has 2 or 5 members, the extra slots fetch `undefined` (or worse, off-by-one ids) and any member beyond the third is simply never fetched. The fixed calls cannot scale with a variable-length `ids` array, and each needs its own `enabled` guard and its own result plumbing. `useQueries` maps the array to a query per id and returns a matching array of results, so it handles any length in one declaration.

**Complex — right**
```tsx
// Dynamic set — useQueries maps whatever ids arrive, no fixed count.
import { useQuery, useQueries } from "@tanstack/react-query"
import { listQuotePayments } from "@/features/finance/api"

export function useBulkPaymentStatuses(quoteIds: string[]) {
  return useQueries({
    queries: quoteIds.map((id) => ({
      queryKey: ["quote-payments", id],
      queryFn: () => listQuotePayments({ quote: id, page_size: 1 }),
      enabled: Boolean(id),
    })),
  })
}

// consumer: results array is parallel with quoteIds
const statuses = useBulkPaymentStatuses(dashboard.quoteIds ?? [])
statuses.forEach((q, i) => {
  if (q.data) { /* row i → dashboard.quoteIds[i] */ }
})
```

Why it satisfies the rule: the `useQueries` shape maps the (variable-length) `quoteIds` array into one query per id, returning a results array parallel to the input. Rendering or reducing over that array handles 1, 8, or 40 quotes with no structural change to the code, and each element carries its own `isPending`/`error`/`data`, so per-row spinners and error states are trivially correct.

**Complex — wrong**
```tsx
// Fixed hand-rolled calls for a dynamic dashboard list.
const q1 = useQuery({ queryKey: ["quote-payments", quoteIds[0]], queryFn: () => listQuotePayments({ quote: quoteIds[0] }), enabled: Boolean(quoteIds[0]) })
const q2 = useQuery({ queryKey: ["quote-payments", quoteIds[1]], queryFn: () => listQuotePayments({ quote: quoteIds[1] }), enabled: Boolean(quoteIds[1]) })
const q3 = useQuery({ queryKey: ["quote-payments", quoteIds[2]], queryFn: () => listQuotePayments({ quote: quoteIds[2] }), enabled: Boolean(quoteIds[2]) })
const q4 = useQuery({ queryKey: ["quote-payments", quoteIds[3]], queryFn: () => listQuotePayments({ quote: quoteIds[3] }), enabled: Boolean(quoteIds[3]) })

// dashboard has 9 quotes today; q5..q9 are simply never fetched.
```

Why it fails: The dashboard's `quoteIds` array is dynamic (rows added/removed by the user). Four `useQuery` calls freeze the budget at 4: the 5th+ quote is silently never fetched, its row renders no payment status, and any array shorter than 4 leaves `enabled: false` no-ops scattered with dead code. Every change to the list length requires editing the component. `useQueries` collapses this into a single mapped declaration that tracks the array automatically — no re-wiring per count.
