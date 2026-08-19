# jbe-30yr examples — state-and-data.md § mutations-and-optimistic

Rule anchor: the `## Mutations, Optimistic Updates & Rollback` section. Real-project references are to the quote module at `ui/src/features/quotes/hooks.ts` (TanStack Query v5, React 19, TS 6).

### §1 — Use useMutation for writes; never useQuery for POST/PUT/DELETE or skip pending/error handling
**Simple — right**
```ts
import { useMutation, useQueryClient } from "@tanstack/react-query"

export function useDeleteTodoMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (id: string) => api.deleteTodo(id),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["todos"] }),
  })
}

const { mutate, isPending } = useDeleteTodoMutation()
```
**Simple — wrong** — violates: "Trigger write side-effects through useMutation; never use useQuery for POST/PUT/DELETE"
```ts
// BAD: a POST driven through useQuery — a read hook is now mutating.
const mutationAsQuery = useQuery({
  queryKey: ["todos", "create"],
  queryFn: () => api.createTodo({ title: "x" }), // write in a read queryFn
  enabled: submitted, // re-runs on refetch/focus/reconnect, duplicating the write
})
```
Why it fails: `useQuery` is built to cache and *repeat* a fetch — its queryFn re-runs on window focus, reconnect, and `invalidateQueries`. Routing a POST through it can fire the creation multiple times and stores the result as "server state," which is a write masquerading as a read. §1 demands `useMutation`, which fires exactly once per `mutate`/`mutateAsync` call and exposes `isPending`/`isError` for the write lifecycle.

**Complex — right** — real code `ui/src/features/quotes/hooks.ts:43`
```ts
import { useMutation, useQueryClient } from "@tanstack/react-query"

const KEY = ["quotes"]

export function useCreateQuoteMutation() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (payload: api.QuoteCreatePayload) => api.createQuote(payload),
    onSuccess: () => qc.invalidateQueries({ queryKey: [KEY] }),
  })
}

// caller drives the write once and reacts to pending/error:
const { mutateAsync, isPending } = useCreateQuoteMutation()
await mutateAsync(payload)          // one HTTP call per invocation
```
**Complex — wrong**
```ts
// BAD: same network POST routed through useQuery, keyed like cache.
export function useCreateQuoteQuery(enabled: boolean) {
  return useQuery({
    queryKey: ["quotes", "create", draftId],
    queryFn: () => api.createQuote(payload),   // write under a read hook
    enabled,                                    // "run the write when X"
  })
}
```
Why it fails: `useQuery` treats the result as cacheable server state and re-executes its queryFn on remount/focus/reconnect (default `refetchOnMount`/`refetchOnWindowFocus`), so the quote can be created multiple times. The real file expresses the write as `useMutation` (`hooks.ts:43`), which runs the mutationFn exactly once per trigger and reports `isPending` — nothing here re-runs the POST by itself, and `mutateAsync` lets the caller handle rejection explicitly.

### §2 — On optimize, cancelQueries first so a refetch can't clobber the optimistic write
**Simple — right**
```ts
onMutate: async (newTodos) => {
  await qc.cancelQueries({ queryKey: ["todos"] })       // stop in-flight list reads
  const prev = qc.getQueryData(["todos"])
  qc.setQueryData(["todos"], [...newTodos, ...prev])    // optimistic write
  return { prev }
}
```
**Simple — wrong** — violates: "never write optimistically while an old response for the same key is still in flight, then be clobbered"
```ts
onMutate: async (newTodos) => {
  const prev = qc.getQueryData(["todos"])
  qc.setQueryData(["todos"], [...newTodos, ...prev])   // no cancelQueries first
  return { prev }
}
```
Why it fails: a list-refetch already in flight for `["todos"]` resolves *after* your optimistic write and overwrites it with the stale server array. Without `await qc.cancelQueries({ queryKey: ["todos"] })` first, whichever of the two races finishes last wins — and the network response wins, silently erasing the optimistic insert. §2 is the ordering guarantee: cancel the matching observers, then write.

**Complex — right** — real code `ui/src/features/quotes/hooks.ts:288`
```ts
onMutate: async (orderedIds) => {
  await qc.cancelQueries({ queryKey: [KEY, quoteId] })   // §2 cancel in-flight line reads
  const prev = qc.getQueryData<Quote>([KEY, quoteId])
  if (prev) {
    // reorder items in the cache before the network call settles
    qc.setQueryData<Quote>([KEY, quoteId], { ...prev, items: reordered })
  }
  return { prev }
}
```
**Complex — wrong**
```ts
onMutate: async (orderedIds) => {
  const prev = qc.getQueryData<Quote>([KEY, quoteId])     // BAD: no cancelQueries
  qc.setQueryData<Quote>([KEY, quoteId], { ...prev, items: reordered })
  return { prev }
}
```
Why it fails: the quote-detail query (`[KEY, quoteId]`) may have a fetch in flight (e.g. from a prior `invalidateQueries` or a focus refetch). That response lands after the optimistic `setQueryData` and overwrites `items` with the pre-reorder order, so the UI snaps back mid-drag. The real hook (`hooks.ts:289`) cancels those observers with `await qc.cancelQueries({ queryKey: [KEY, quoteId] })` first, so the cache keeps only the optimistic ordering until the mutation resolves.

### §3 — Snapshot previous cache data in onMutate and return it as rollback context
**Simple — right**
```ts
onMutate: async (patch) => {
  const prev = qc.getQueryData<User>(["user", patch.id])
  qc.setQueryData(["user", patch.id], { ...prev, ...patch })
  return { prev }                       // context for the rollback
}
```
**Simple — wrong** — violates: "never fail to capture the old state so an error leaves the cache permanently wrong"
```ts
onMutate: async (patch) => {
  qc.setQueryData(["user", patch.id], { ...qc.getQueryData(["user", patch.id]), ...patch })
  return undefined                      // old state never kept
}
```
Why it fails: nothing holds the pre-write value. When the request fails there is no snapshot to restore, so the fake optimistic value stays in the cache — the UI shows a change the server rejected, permanently. §3's contract is: read the previous data with `getQueryData`, return it from `onMutate` so `onError` can put it back.

**Complex — right** — real code `ui/src/features/quotes/hooks.ts:290,301`
```ts
onMutate: async (orderedIds) => {
  await qc.cancelQueries({ queryKey: [KEY, quoteId] })
  const prev = qc.getQueryData<Quote>([KEY, quoteId])   // §3 snapshot before write
  if (prev) {
    qc.setQueryData<Quote>([KEY, quoteId], { ...prev, items: reordered })
  }
  return { prev }                                        // §3 returned as context
}
```
**Complex — wrong**
```ts
onMutate: async (orderedIds) => {
  await qc.cancelQueries({ queryKey: [KEY, quoteId] })
  const merged = reorderInPlace(qc.getQueryData<Quote>([KEY, quoteId])) // mutates the cached object
  return undefined                              // no prior snapshot captured
}
```
Why it fails: two compounding defects. Mutating the cached `Quote` object in place (instead of spreading `{ ...prev, items: reordered }` as in `hooks.ts:292-299`) means no immutable snapshot survives, and returning `undefined` discards any context — so on failure there is nothing to roll back to. The real hook returns `{ prev }` (`hooks.ts:301`) precisely so `onError` can restore the exact pre-reorder array.

### §4 — Roll back the optimistic snapshot in onError via setQueryData with context
**Simple — right**
```ts
onError: (_err, _vars, ctx) => {
  if (ctx?.prev) qc.setQueryData(["user", ctx.prev.id], ctx.prev)
}
```
**Simple — wrong** — violates: "never leave the optimistic value in the cache after the mutation fails"
```ts
onError: () => {
  toast.error("failed")   // UX only — cache left holding the optimistic value
}
```
Why it fails: the optimistic write stays in the cache because `onError` only notifies the user. The UI keeps showing data the server rejected until a later refetch overwrites it — the stale value is "permanently wrong." §4 requires `qc.setQueryData` with the captured context to immediately restore the snapshot.

**Complex — right** — real code `ui/src/features/quotes/hooks.ts:303`
```ts
onError: (_err, _vars, ctx) => {
  if (ctx?.prev) qc.setQueryData([KEY, quoteId], ctx.prev)   // §4 restore snapshot
},
```
**Complex — wrong**
```ts
onError: (_err, _vars) => {
  // BAD: no startTransition, no setQueryData — nothing restores the old items
  toast.error(t("quotes.reorder.failed"))
}
```
Why it fails: the reorder that was optimistically written in `onMutate` remains in the cache even though the network call rejected, so the quote detail keeps the reordered (phantom) item order. The real hook (`hooks.ts:304`) reads the rollback context from the **third** `onError` argument (`ctx`) and calls `qc.setQueryData([KEY, quoteId], ctx.prev)`, guaranteeing the cache returns to the snapshot on failure.

### §5 — v5 signature: onMutate result is the 3rd arg; never read it from the old context position
**Simple — right**
```ts
useMutation({
  mutationFn,
  onMutate: () => ({ prev }),
  onError: (_error, _variables, context) => {   // v5: context is 3rd param
    if (context?.prev) qc.setQueryData(queryKey, context.prev)
  },
})
```
**Simple — wrong** — violates: "never read the onMutate return from the old 'context' parameter position after upgrading to v5"
```ts
useMutation({
  mutationFn,
  onMutate: () => ({ prev }),
  onError: (error, context) => {               // v4: context was the 2nd param
    qc.setQueryData(queryKey, context.prev)    // context is actually the variables object!
  },
})
```
Why it fails: under v4 `context` was the second argument to `onError`; under v5 the onMutate return moves to the **third** argument and the second is `variables`. Reading `context.prev` from position two pulls off the mutation `variables` object (no `.prev`), so the rollback silently no-ops — `undoable`-style restores break without a TS error. §5 is the ordering fix: `(_error, _variables, context)`.

**Complex — right** — real code `ui/src/features/quotes/hooks.ts:303`
```ts
onError: (_err, _vars, ctx) => {
  if (ctx?.prev) qc.setQueryData([KEY, quoteId], ctx.prev)
},
```
**Complex — wrong**
```ts
onError: (error, ctx) => {                      // BAD: v4 parameter position
  if (ctx?.prev) qc.setQueryData([KEY, quoteId], ctx.prev) // ctx is really variables
}
```
Why it fails: matching the shipped hook in all but the parameter list. Here `ctx` occupies the **second** slot, which v5 now assigns to the mutation `variables` (the `orderedIds` array), not the `{ prev }` returned by `onMutate`. `ctx?.prev` is `undefined`, so the revert is skipped and the phantom reorder persists — exactly the silent rollback failure §5 warns about. The correct v5 destructure is `(_err, _vars, ctx)` exactly as `hooks.ts:303` writes it.

### §6 — Invalidate related queries after success so derived lists refetch
**Simple — right**
```ts
useMutation({
  mutationFn: api.renameTodo,
  onSuccess: () => qc.invalidateQueries({ queryKey: ["todos"] }),
})
```
**Simple — wrong** — violates: "never only update local state and skip invalidateQueries, leaving lists out of sync"
```ts
useMutation({
  mutationFn: api.renameTodo,
  onSuccess: () => {
    setLocalTodo(todo)        // only a local slice updated
  },                          // no invalidateQueries — the todos list is stale
})
```
Why it fails: mutating the server source of truth changes more than the one row the component sees (list ordering, counts, derived totals). Updating only local state skips the cache invalidation, so mounted observers for `["todos"]` never refetch and render stale data. §6: after a successful write, call `invalidateQueries` for the affected prefixes.

**Complex — right** — real code `ui/src/features/quotes/hooks.ts:306`
```ts
onSettled: () => {
  qc.invalidateQueries({ queryKey: [KEY, quoteId] })   // §6 after success, refetch detail
},
```
The plain (non-optimistic) mutations in the same module mirror this with list + detail invalidation, e.g. `useCreateQuoteMutation`'s `qc.invalidateQueries({ queryKey: [KEY] })` (`hooks.ts:47`) and `useDeleteQuoteMutation`'s dual invalidation (`hooks.ts:67-70`).

**Complex — wrong**
```ts
onSettled: () => {
  location.reload()          // BAD: full page reload instead of targeted invalidation
}
```
Why it fails: a bare `location.reload()` throws away all Query client state and refetches the entire app, not just the affected `[KEY, quoteId]` cache — heavyweight and slow, and it bypasses Query's cache. The real hooks target invalidation by key prefix (`hooks.ts:307`, and `hooks.ts:47/67-70` following §6), so only the affected quote detail and list refetch in the background while Query keeps its cache.

---

Coverage: rules §1–§6 of `## Mutations, Optimistic Updates & Rollback`. Complex examples cite `ui/src/features/quotes/hooks.ts` lines 43, 47, 67, 284-310.
