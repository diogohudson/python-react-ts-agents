# jbe-30yr examples — styling-ux.md § ux-feedback-states

### §1 — Drive loading/error/success rendering off the query status and check in the canonical order: `isPending` first, then `isError`, then assume data is defined when `isSuccess`, rather than guarding on ad-hoc booleans or checking `isError` before `isPending`

**Simple — right**
```tsx
import { useQuery } from "@tanstack/react-query"

const { data, isPending, isError } = useQuery({
  queryKey: ["clients"],
  queryFn: () => fetchClients(),
})
let view = <Skeleton />
if (isPending) view = <ClientsSkeleton />
else if (isError) view = <ErrorPanel onRetry={refetch} />
else view = <ClientsTable rows={data} />   // isSuccess → data is defined
```
**Simple — wrong** — violates: "checking `isError` before `isPending`"
```tsx
const { data, isPending, isError } = useQuery({
  queryKey: ["clients"],
  queryFn: () => fetchClients(),
})
let view = <ClientsTable rows={data} />
if (isError) view = <ErrorPanel onRetry={refetch} />
else if (isPending) view = <ClientsSkeleton />
```
Why it fails: on the first load `isPending` is true AND `isError` is false, so evaluating `isError` first incorrectly lands on the success branch, rendering `data` (undefined) into a table before the query has resolved. The canonical order — `isPending`, then `isError`, then success — must be preserved; swapping it misroutes the initial pending state into a data render.

**Complex — right**
The quotery.io `QueryState` component centralizes exactly this four-state contract, checking `isPending`, then `isError`, and only after those two are cleared assumes data is usable — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/query-state.tsx:45-55`:
```tsx
export function QueryState<T>({ query, skeleton, isEmpty, emptyView, children }: QueryStateProps<T>) {
  if (query.isPending) return <>{skeleton}</>                       // 1. loading
  if (query.isError) {
    return <ErrorState error={query.error} onRetry={() => void query.refetch()} /> // 2. error
  }
  // isPending false + isError false → status is 'success', but data can still be
  // undefined on edge cases; treat undefined/empty as the empty state, not a crash.
  if (!query.data || isEmpty(query.data)) return <>{emptyView}</>    // 3. empty
  return <>{children(query.data)}</>                                  // 4. success
}
```
**Complex — wrong** — violates: "rather than guarding on ad-hoc booleans or checking `isError` before `isPending`"
```tsx
export function ClientsPage() {
  const clientsQuery = useClientsQuery()
  const [loadedOnce, setLoadedOnce] = useState(false)
  useEffect(() => { if (clientsQuery.data) setLoadedOnce(true) }, [clientsQuery.data])
  // ad-hoc boolean ordering + isError checked before isPending:
  if (clientsQuery.isError) return <ErrorState ... />
  if (!loadedOnce) return <ClientsListSkeleton />   // ignores isPending entirely
  return <ClientsTable rows={clientsQuery.data} />
}
```
Why it fails: it swaps `isError` before anything and replaces the `isPending` gate with a hand-rolled `loadedOnce` boolean. A background refetch that fails sets `isError` true while `loadedOnce` is still true, so an error panel flashes over stable data; conversely a fresh-ish mount where `isPending` is true but `loadedOnce` was set by a cached read renders `data` before the status says success. Guards driven off `status`/`isPending` (as `QueryState` does) never race with ad-hoc state.

### §2 — Render a skeleton/shimmer as a placeholder while `isPending` so layout dimensions are reserved and perceived load time is shorter than a spinner

**Simple — right**
```tsx
export function InvoiceList() {
  const { data, isPending } = useInvoicesQuery()
  if (isPending) {
    return (
      <div className="space-y-3" aria-busy="true">
        {/* skeleton mirrors the final row height so no layout shift on data arrival */}
        <div className="h-12 animate-pulse rounded-lg bg-muted" />
        <div className="h-12 animate-pulse rounded-lg bg-muted" />
        <div className="h-12 animate-pulse rounded-lg bg-muted" />
      </div>
    )
  }
  return <InvoiceTable rows={data} />
}
```
**Simple — wrong** — violates: "Render a skeleton/shimmer as a placeholder while `isPending` so layout dimensions are reserved"
```tsx
export function InvoiceList() {
  const { data, isPending } = useInvoicesQuery()
  // A centered spinner collapses the container to ~0 height, replacing reserved layout
  if (isPending) return <Spinner className="mx-auto my-8" />
  return <InvoiceTable rows={data} />
}
```
Why it fails: a spinner occupies a fraction of the height the table will eventually need, so the page reflows the instant `isPending` clears — content below jumps down by the reserved-height difference, causing CLS and a janky arrival. A skeleton that matches the final element dimensions reserves that space up front and reads as "about to be data," shortening the perceived load time.

**Complex — right**
The quotery.io clients list defines a dedicated `ClientsListSkeleton` that mirrors the exact table layout — the same `<td>` structure and per-cell widths as the loaded table — so there is zero layout shift when the query resolves; it is passed to `QueryState` which renders it only while `isPending` — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/clients/pages/list.tsx:72-102` and `:229`:
```tsx
// "Skeleton that mirrors the final table layout (headers + rows at matching column widths)"
function ClientsListSkeleton() {
  return (
    <div className="space-y-2">
      {[0, 1, 2, 3].map(i => (
        <div key={i} className="grid grid-cols-5 gap-4 px-4 py-3">
          <Skeleton className="h-3 w-20" />
          <Skeleton className="h-4 w-40" />
          <Skeleton className="mt-1.5 h-3 w-16" />
          <Skeleton className="h-4 w-32" />
          <Skeleton className="mt-1.5 h-3 w-40" />
        </div>
      ))}
    </div>
  )
}
// ...
<QueryState query={clientsQuery} skeleton={<ClientsListSkeleton />} isEmpty={...} >
```
**Complex — wrong** — violates: "Render a skeleton/shimmer as a placeholder while `isPending` so layout dimensions are reserved and perceived load time is shorter"
```tsx
export function ClientsPage() {
  const clientsQuery = useClientsQuery()
  if (clientsQuery.isPending) {
    return (
      <div className="flex h-full items-center justify-center">
        <Spinner />
      </div>
    )
  }
  return <ClientsListSkeleton /> // (imagine the table itself, not the skeleton)
}
```
Why it fails: two compounding mistakes. First, the premature-return spinner collapses to near-zero reserved height, so the `ResponsiveTableFrame` margins and the `results_count` line shift when data lands. Second, when a skeleton is used it must mirror the final layout column-for-column (as `ClientsListSkeleton` does); a spinner (or a mismatched 12-row plain grid) destroys the reserved-dimension contract the rule exists to guarantee.

### §3 — Show distinguishable loading vs refetching states by reading both `status` and `fetchStatus`, since a success query can still be fetching during a background refetch

**Simple — right**
```tsx
export function Dashboard() {
  const { data, status, fetchStatus } = useDashboardQuery()
  if (status === "pending") return <DashboardSkeleton />
  if (status === "error") return <ErrorState ... />
  const refetching = fetchStatus === "fetching"
  return (
    <main aria-busy={refetching}>
      {refetching && <div className="fixed top-2 right-2 text-xs text-muted-foreground">Refreshing…</div>}
      <DashboardGrid data={data} />
    </main>
  )
}
```
**Simple — wrong** — violates: "Show distinguishable loading vs refetching states by reading both `status` and `fetchStatus`"
```tsx
export function Dashboard() {
  const { data, isPending, isFetching } = useDashboardQuery()
  // `isFetching` is true for BOTH the initial load and a background refetch —
  // there is no way to tell loading from refetching here.
  if (isFetching) return <DashboardSkeleton />
  return <DashboardGrid data={data} />
}
```
Why it fails: `isFetching` (which is `status !== 'success' || fetchStatus === 'fetching'` widened) does not distinguish the first load from a background refetch after success. Every keystroke trim or window refocus that triggers a silent refetch would blank the whole dashboard back to a skeleton, destroying the already-rendered content. Only `status` tells "no success yet" (loading) and `fetchStatus` tells "actively re-fetching over success data" (refreshing), which is what lets you keep stale content visible.

**Complex — right**
The quotery.io insights drill-down panel derives its states from a single mutation result and keeps the previous `result` painted while `isPending` (the refetch analogue: load state shows, then the resolved result, never a blank) — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/components/drill-down-modal.tsx` (the `executeSql.isPending` + `result` trio below is representative of the status handling on the SQL editor):
```tsx
export function SqlEditor() {
  const executeSql = useExecuteSql()                       // mutation: status + fetchStatus
  const results = executeSql.data
  return (
    <div>
      <Button onClick={() => void executeSql.mutateAsync(sql)} disabled={executeSql.isPending}>
        {executeSql.isPending ? t("executing", { defaultValue: "…" }) : t("run", { defaultValue: "Run" })}
      </Button>
      {results && !executeSql.isPending && <ResultsTable rows={results} />}  // keep stale results while refetching
      {!results && !executeSql.isPending && <EmptyPrompt />}
    </div>
  )
}
```
**Complex — wrong** — violates: "Read both `status` and `fetchStatus` … a success query can still be fetching during a background refetch"
```tsx
export function BoardHeader({ boardId }: { boardId: string }) {
  const { data, isFetching } = useBoardQuery(boardId)
  // isFetching is also true on background refresh → the whole bar re-skeletons
  return isFetching ? (
    <div className="flex items-center gap-2"><Skeleton className="h-4 w-32" /><Skeleton className="h-4 w-48" /></div>
  ) : (
    <div className="flex items-center gap-2"><span>{data?.name}</span><Badge>executed</Badge></div>
  )
}
```
Why it fails: on a success query, `isFetching` flips true during any background refetch, so the fully-populated header collapses back to two skeleton bars mid-refetch — the exact scenario §3 forbids. Reading `fetchStatus === 'fetching'` alongside `status === 'success'` would let the header keep its real content and surface only a subtle "refreshing" affordance instead.

### §4 — Emit error and status messages through an ARIA live region or `role="alert"` so screen readers announce them without requiring focus

**Simple — right**
```tsx
export function SaveStatus() {
  const { isError, isSuccess } = useSaveProfile()
  return (
    <div>
      {isError && (
        <p role="alert">{t("save_failed", { defaultValue: "Could not save. Try again." })}</p>
      )}
      {isSuccess && (
        <p aria-live="polite">{t("saved", { defaultValue: "Profile saved" })}</p>
      )}
    </div>
  )
}
```
**Simple — wrong** — violates: "Emit … through an ARIA live region or `role="alert"` so screen readers announce them without requiring focus"
```tsx
export function SaveStatus() {
  const { isError } = useSaveProfile()
  return (
    <div>
      {/* error shown only as a color change; no role/aria-live → silent for SR users */}
      {isError && <div className="border-red-500 border-l-4 pl-2 text-red-600">Save failed</div>}
    </div>
  )
}
```
Why it fails: the error is conveyed by color alone with no `role` or live-region attribute. A sighted user sees the red border; a screen-reader user hears nothing unless they happen to tab to that element, and the failure message is never announced because it did not demand focus. Both §4 (status/error messages) and §6 depend on the explicit `role="alert"` / `aria-live` attribute to push the announcement into the accessibility tree.

**Complex — right**
The quotery.io `recollection-banner` marks its status banner as both an assertive alert and a polite live region so the content is announced as soon as it is inserted regardless of focus — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/recollection-banner.tsx` (see also `past-due-banner.tsx` for the identical pattern):
```tsx
// recollection-banner.tsx
export function RecollectionBanner() {
  return (
    <aside role="alert" aria-live="polite" className="...">
      {t("recollection.title", { defaultValue: "Payments due" })}
    </aside>
  )
}
```
**Complex — wrong** — violates: "Emit error and status messages through an ARIA live region or `role="alert"`"
```tsx
export function RecollectionBanner() {
  const { error } = useRecollectionsQuery()
  if (error) {
    // message rendered purely visually; no live-region semantics
    return (
      <aside className="bg-amber-50 text-amber-900">
        {error.message}
      </aside>
    )
  }
  return null
}
```
Why it fails: the query error appears (and later disappears when a refetch succeeds) with zero `role`/`aria-live`, so a screen-reader user never learns a banner arrived. Because the banner can be injected into the DOM long after page load — the exact case a live region exists to catch — the missing attribute means the announcement is silently dropped unless the user happens to be focused there.

### §5 — Identify input errors in text with a live region so users can discover what is wrong and correct it, meeting WCAG error-identification requirements

**Simple — right**
```tsx
import { Controller } from "react-hook-form"

export function NameField({ control, register, errors }: Props) {
  const msg = errors.name?.message
  return (
    <div>
      <Label htmlFor="name">Name</Label>
      <Input id="name" aria-invalid={Boolean(msg)} aria-describedby={msg ? "name-error" : undefined} {...register("name")} />
      {msg && <p id="name-error" role="alert">{msg}</p>}
    </div>
  )
}
```
**Simple — wrong** — violates: "Identify input errors in text with a live region"
```tsx
export function NameField({ register, errors }: Props) {
  const hasError = Boolean(errors.name)
  return (
    <div>
      <Label htmlFor="name">Name</Label>
      {/* only a red border + asterisk; message never announced, and it is not
          even linked to the input via aria-describedby */}
      <Input id="name" aria-invalid={hasError} className={hasError ? "border-red-500" : ""} {...register("name")} />
    </div>
  )
}
```
Why it fails: the error is expressed only as a border color and `aria-invalid`, with no textual error message and no live region. A screen-reader user is told "invalid" but not *what is wrong*, so they cannot correct it — this fails WCAG 3.3.1 Error Identification, which requires the error to be described in text. The fix must attach the message paragraph (`role="alert"`) and link it to the input with `aria-describedby`.

**Complex — right**
The quotery.io `FormField` wrapper does exactly this: it derives the error from `react-hook-form`, sets `aria-invalid`, links the input to the message via `aria-describedby`, and renders the message in a `role="alert"` live region so correction is announced — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/form-field.tsx:38-63`:
```tsx
const error = (touched || form.formState.isSubmitted) ? err : undefined
const registered = form.register(name)
const field = {
  ...registered,
  id: name as string,
  ...(error ? { "aria-invalid": true, "aria-describedby": `${name as string}-error` } : {}),
} as typeof registered
return (
  <div className={cn("space-y-1.5", className)}>
    <Label htmlFor={name as string} className={cn(labelClassName)}>
      {label}
      {required ? <span className="text-destructive ml-0.5">*</span> : null}
    </Label>
    {render(field, error)}
    {error ? (
      <p id={`${name as string}-error`} className="text-destructive text-xs" role="alert">
        {error}
      </p>
    ) : helperText ? (
      <p className="text-muted-foreground text-xs">{helperText}</p>
    ) : null}
  </div>
)
```
**Complex — wrong** — violates: "Identify input errors in text with a live region  … meeting WCAG error-identification"
```tsx
// month-picker.tsx style fallback, but used for a required-input error path
export function MonthField({ form }: { form: UseFormReturn<any> }) {
  const err = form.formState.errors.month?.message as string
  return (
    <div>
      <MonthPicker />
      {/* unlabeled invalid styling, plus a message lacking live-region semantics */}
      {err && <p className="mt-1 text-sm text-red-500">{err}</p>}
    </div>
  )
}
```
Why it fails: this shows a text message but with no `role="alert"` and no `aria-invalid`/`aria-describedby` link on the field itself. Because the wrapping `<Label htmlFor>` and the input-to-message association are missing, the error is not discoverable by assistive tech on the field; the unlinked red paragraph can be read only if the user moves focus to it. `FormField.tsx` is the correct pattern — it wires `aria-invalid` + `aria-describedby` on the control and a `role="alert"` message — whereas the bare red `<p>` fails WCAG error identification on the field.

### §6 — Render error messages with `role="alert"` for assertive announcements on user-initiated failures, and a politer live region for non-interactive status updates

**Simple — right**
```tsx
export function SubmitFeedback() {
  const submit = useSubmitOrder()
  return (
    <form onSubmit={submit.handleSubmit(f => submit.mutate(f))}>
      {submit.isError && (
        <p role="alert">{t("order.fail", { defaultValue: "Could not place order." })}</p> // assertive: user-initiated
      )}
      {submit.isSuccess && (
        <p aria-live="polite">{t("order.saved", { defaultValue: "Order saved" })}</p>      // polite: ambient status
      )}
    </form>
  )
}
```
**Simple — wrong** — violates: "Render error messages with `role="alert"` for assertive announcements on user-initiated failures, and a politer live region for non-interactive status updates"
```tsx
export function SubmitFeedback() {
  const submit = useSubmitOrder()
  return (
    <form onSubmit={submit.handleSubmit(f => submit.mutate(f))}>
      {/* both messages use the same polite live region — a user-triggered failure
          is announced in the same subtle queue as an ambient save sweep */}
      <p aria-live="polite">{submit.isError ? "Could not place order." : submit.isSuccess ? "Order saved" : ""}</p>
    </form>
  )
}
```
Why it fails: a user-initiated failure (form submit rejected) is declared `aria-live="polite"`, so the screen reader waits for the current queued speech and may skip it if more polite updates arrive — the user is left unsure whether their click registered. The rule's point is polarity: failures the user actively triggered get `role="alert"` (assertive, announced promptly); only ambient, non-interactive status (auto-refresh, in-progress pickups) should be gentle `aria-live="polite"`. Using the caller's `isError` vs `isSuccess` to pick `alert` vs `polite` keeps the announcement priority matched.

**Complex — right**
The quotery.io error boundary and action banners separate the two audiences: a fatal render failure is announced assertively via `role="alert"` in `error-boundary.tsx:102`, while non-interactive compliance banners use the politer `aria-live="polite"` (`compliance-banner.tsx`), each choosing the priority that matches whether the event is user-initiated — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/error-boundary.tsx:102` and `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/compliance-banner.tsx`:
```tsx
// error-boundary.tsx — a render crash is user-visible and worth interrupting → assertive
<div role="alert" data-testid="error-boundary">
  <h2>{t("error.title", { defaultValue: "Something went wrong" })}</h2>
</div>

// compliance-banner.tsx — an ambient legal status, not a user action → polite live region
<div aria-live="polite" role="status" className="...">
  {t("compliance.content", { defaultValue: "View our terms" })}
</div>
```
**Complex — wrong** — violates: "`role="alert"` for assertive announcements on user-initiated failures, and a politer live region for non-interactive status updates"
```tsx
export function SaveFailure() {
  const { isError } = useSaveQuote()
  // a hard, user-triggered failure downgraded to polite — and an ambient banner
  // promoted to assertive in reverse
  return (
    <div>
      {isError && <p aria-live="polite">Save failed — retry</p>}   {/* should be role="alert" */}
      <div role="alert">Version updated</div>                      {/* should be aria-live="polite" */}
    </div>
  )
}
```
Why it fails: both polarities are inverted. The save failure — a user-initiated action — is set `aria-live="polite"`, so it queues behind other polite speech and the user may not hear it promptly, while the purely ambient "version updated" notice is `role="alert"`, interrupting whatever the user is reading. Matching the announcement priority to whether the event is user-initiated (the boundary the real components honor) is what §6 codifies: `role="alert"` for failures you caused, polite live region for background status.
