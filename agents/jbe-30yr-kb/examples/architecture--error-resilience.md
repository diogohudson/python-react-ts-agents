# jbe-30yr examples — architecture.md § error-resilience

Grounding: this section's rules are implemented in the Quotery `ui/` app. The Complex examples cite real files under `ui/src/` (`shared/components/error-boundary.tsx`, `shared/layout/page-shell.tsx`, `app/providers/query-provider.tsx`, `features/screensaver/use-screensaver-data.ts`, `shared/hooks/use-unread-notifications.ts`).

### §1 — Implement error boundaries as class components defining static getDerivedStateFromError plus an optional componentDidCatch for logging side effects
**Simple — right**
```tsx
class ErrorBoundary extends React.Component<{ children: ReactNode }, { error: Error | null }> {
  state = { error: null }

  static getDerivedStateFromError(error: Error) {
    return { error }
  }

  componentDidCatch(error: Error, info: ErrorInfo) {
    console.error("render failed:", error, info.componentStack)
  }

  render() {
    if (this.state.error) return <ErrorPanel error={this.state.error} />
    return this.props.children
  }
}
```
**Simple — wrong** — violates: "Implement error boundaries as class components defining static getDerivedStateFromError"
```tsx
// A function component can't be an error boundary — React only honors
// the class lifecycle methods, so this is a plain prop wrapper.
function ErrorBoundary({ children }: { children: ReactNode }) {
  const [error, setError] = useState<Error | null>(null)
  try {
    return children
  } catch (e) {
    setError(e as Error)
    return <ErrorPanel error={e as Error} />
  }
}
```
Why it fails: A boundary must expose the `static getDerivedStateFromError`/`componentDidCatch` class lifecycle API. `try/catch` inside a function component only catches errors thrown during the component's own render body, not errors thrown by its children during React's render phase — React never gives a function component the boundary hook, so children render failures cascade uncaught. The real Quotery boundary is a class component for exactly this reason (`ui/src/shared/components/error-boundary.tsx:44-85`, "React ErrorBoundary is a class-only API").
**Complex — right**
```tsx
// ui/src/shared/components/error-boundary.tsx:44-85
export class ErrorBoundary extends Component<
  ErrorBoundaryProps,
  ErrorBoundaryState
> {
  state: ErrorBoundaryState = { error: null, componentStack: null }

  static getDerivedStateFromError(error: Error): Partial<ErrorBoundaryState> {
    return { error }
  }

  componentDidCatch(error: Error, info: ErrorInfo): void {
    this.setState({ componentStack: info.componentStack ?? null })
    // Surface the failure in the devtools console. In production we rely
    // on Sentry / server-side log scraping — not wired in yet, but this is
    // where that integration point would live.
    console.error("ErrorBoundary caught:", error, info.componentStack)
  }

  reset = (): void => {
    this.setState({ error: null, componentStack: null })
  }

  render(): ReactNode {
    if (this.state.error) {
      return this.props.fallback
        ? this.props.fallback({ error: this.state.error, reset: this.reset })
        : <DefaultFallback error={this.state.error} … reset={this.reset} />
    }
    return this.props.children
  }
}
```
**Complex — wrong**
```tsx
// A function "boundary" used in a page tree. Children throw during render
// and nothing catches them — the whole shell tears down.
function RouteBoundary({ children }: { children: ReactNode }) {
  const [error, setError] = useState<Error | null>(null)
  if (error) return <ErrorPanel error={error} />
  return children
}
```
Why it fails: There is no `getDerivedStateFromError`. React cannot detect or contain an error thrown by a descendant, so a render exception anywhere inside the route propagates to the root and swaps the entire app for a crash. A function component can never be an error boundary in React 19, so this RouteBoundary is structurally incapable of doing its job even though it compiles.

### §2 — Place an error boundary per route or per meaningful screen so a failure in one view leaves the rest of the app usable
**Simple — right**
```tsx
function DashboardRoute() {
  return (
    <ErrorBoundary key={location.pathname}>
      <Dashboard />
    </ErrorBoundary>
  )
}
```
**Simple — wrong** — violates: "Place an error boundary per route or per meaningful screen"
```tsx
// One boundary around the entire application.
export function App() {
  return (
    <ErrorBoundary>
      <Router>
        <Routes>…</Routes>
      </Router>
    </ErrorBoundary>
  )
}
```
Why it fails: A single root boundary means any route's render-time failure nukes the whole app to a full-screen error — one broken screen is indistinguishable from a dead product. The section rule is that a failure in one view must leave the rest usable.
**Complex — right**
```tsx
// ui/src/shared/layout/page-shell.tsx:112-118 — per-route boundary keyed on
// pathname, so navigating to a new route always resets the error state, and
// a render exception in a feature page shows the fallback panel instead of
// tearing down the app shell.
<AnimatePresence mode="wait">
  <motion.div key={location.pathname} …>
    {/* Per-route error boundary — keyed on pathname so navigating
        to a new route always resets the error state. */}
    <ErrorBoundary key={location.pathname}>
      <AnimatedOutlet />
    </ErrorBoundary>
  </motion.div>
</AnimatePresence>
```
**Complex — wrong**
```tsx
// The route content and the boundary key move independently, so the
// boundary never resets on navigation and one failed screen stays red
// for the rest of the session.
<motion.div key={location.pathname} …>
  <ErrorBoundary>            {/* no key={pathname} */}
    <AnimatedOutlet />
  </ErrorBoundary>
</motion.div>
```
Why it fails: Without `key={location.pathname}` on the ErrorBoundary element itself, React preserves the boundary's committed state across route changes — the error panel rendered for page A remains mounted when the user navigates to page B, and the shell is stuck on a broken screen even though the new route is healthy. The Quotery pattern keys the boundary (page-shell.tsx:116) so navigation always re-mounts a fresh, error-free boundary.

### §3 — Choose boundary granularity at a semantic level, e.g. wrap a message list and wrap each message, but do not wrap every tiny leaf like an avatar
**Simple — right**
```tsx
function Conversation() {
  return (
    <ErrorBoundary>
      <MessageList />
    </ErrorBoundary>
  )
}

function MessageList() {
  return messages.map((m) => (
    <ErrorBoundary key={m.id}>
      <Message message={m} />
    </ErrorBoundary>
  ))
}
```
**Simple — wrong** — violates: "do not wrap every tiny leaf like an avatar"
```tsx
// Every stateless leaf gets its own boundary — dozens of classes and a
// meter of fallback wiring for pieces that will never meaningfully fail.
messages.map((m) => (
  <div key={m.id}>
    <ErrorBoundary><Avatar user={m.from} /></ErrorBoundary>
    <ErrorBoundary><Timestamp date={m.date} /></ErrorBoundary>
    <ErrorBoundary><MessageBody text={m.body} /></ErrorBoundary>
  </div>
))
```
Why it fails: Boundary granularity should follow semantics, not every node. Wrapping an avatar adds a class component, a state object, and a fallback decision for an element with no meaningful failure mode; it adds code while giving the user no recoverable action. Wrap a message and the message list — units a user perceives as a recoverable screen.
**Complex — right**
```tsx
// ui/src/features/screensaver/use-screensaver-data.ts:34-72 — each data
// source is a boundary-agnostic unit that degrades independently into a
// "no tips" contribution; the clock floor always renders.
const dashboard = useQuery({
  queryKey: [KEY, "dashboard"],
  queryFn: () => getDashboard("30d", "pipeline"),
  enabled: active,
  refetchInterval: active ? REFETCH_INTERVAL_MS : false,
  staleTime: 60_000,
})
// …
const tips = useMemo<Tip[]>(() => {
  const out: Tip[] = [{ kind: "clock" }]
  const dash = dashboard.data
  if (dash) { /* push dashboard-backed tip kinds */ }
  // a failed/forbidden query just contributes no tips — the playlist is never empty
  return out
}, [dashboard.data, followups.data, openQuotes.data, brief.data, cadence.data])
```
**Complex — wrong**
```tsx
// One failure poisons everything: a single dashboard call that 500s
// makes the whole playlist disappear, and the fallback is one giant
// try/catch around unrelated data sources.
const tips = useMemo<Tip[]>(() => {
  try {
    return buildPlaylist([dashboard.data, followups.data, …])
  } catch (e) {
    return [{ kind: "clock" }]   // one error cancels all features
  }
}, [dashboard.data, …])
```
Why it fails: Treating all sources as one indivisible unit inverts the granularity rule — a single failing leaf (one API call) takes down every other independent capability. The Quotery code composes each source as its own query and lets each degrade to "no tips" (use-screensaver-data.ts:27-33), so one failed feed never empties the playlist.

### §4 — Keep error handling out of the boundary for event handlers and asynchronous code, which error boundaries do not catch
**Simple — right**
```tsx
function SaveButton() {
  const onSubmit = async () => {
    try {
      await saveQuote(values)
    } catch (err) {
      toast.error(translateApiError(err))   // handler-owned error UI
    }
  }
  return <button onClick={onSubmit}>Save</button>
}
```
**Simple — wrong** — violates: "Keep error handling out of the boundary for event handlers and asynchronous code, which error boundaries do not catch"
```tsx
// Relying on a boundary to catch this async failure — it can't.
async function onClick() {
  await saveQuote(values)   // rejection escapes the boundary
}
```
Why it fails: Error boundaries are a render-phase containment mechanism; they never catch errors thrown from event handlers, `setTimeout`, `.then()`/`await` callbacks, or other async code, because those run outside React's render lifecycle. An unhandled promise rejection from an event handler sails straight past every boundary.
**Complex — right**
```tsx
// ui/src/app/providers/query-provider.tsx:29-41 — mutation errors run
// outside render, so the app handles them via the QueryClient's
// MutationCache onError instead of a boundary.
const mutationCache = new MutationCache({
  onError: (error, _variables, _context, mutation) => {
    if (mutation.meta?.suppressErrorToast) return
    if (
      error instanceof AppError &&
      error.httpStatus === 409 &&
      error.code === "billing.scheduled_change_in_flight"
    ) {
      return
    }
    toast.error(translateApiError(error))
  },
})
```
**Complex — wrong**
```tsx
// Wrapping a mutating click handler in an ErrorBoundary and expecting it
// to show the fallback when saveQuote rejects.
<ErrorBoundary>
  <Button
    onClick={() => {
      saveQuote(values)   // rejection has NO boundary catch
    }}
  >
    Save
  </Button>
</ErrorBoundary>
```
Why it fails: The boundary only catches render-side errors thrown by descendants during rendering. A rejection from the `saveQuote(values)` promise (fired in the click handler) resolves outside the render tree, so it never reaches `getDerivedStateFromError`. Quotery routes mutation failures to a global `MutationCache.onError` toast (query-provider.tsx:29-41) precisely because boundaries are the wrong tool for async failures.

### §5 — Combine TanStack Query's QueryErrorResetBoundary with an error boundary so users can reset errors and retry without a full page reload
**Simple — right**
```tsx
import { QueryErrorResetBoundary } from "@tanstack/react-query"
import { ErrorBoundary } from "@/shared/components/error-boundary"

<QueryErrorResetBoundary>
  {({ reset }) => (
    <ErrorBoundary
      fallback={({ error, reset: resetBoundary }) => (
        <ErrorPanel
          error={error}
          onRetry={() => {
            resetBoundary()          // clear the boundary's error state
            reset()                  // tell React Query to retry
          }}
        />
      )}
    >
      <QuoteDetail quoteId={id} />
    </ErrorBoundary>
  )}
</QueryErrorResetBoundary>
```
**Simple — wrong** — violates: "users can reset errors and retry without a full page reload"
```tsx
function QuoteDetailPage() {
  return (
    <ErrorBoundary>
      <QuoteDetail quoteId={id} />
    </ErrorBoundary>
  )
}
```
Why it fails: The boundary alone captures a render-time error but holds no knowledge of the stale TanStack Query cache that produced it. The only escape is a full page reload; without `QueryErrorResetBoundary`'s `reset()` there is no way to clear query errors and re-run the same query in place.
**Complex — right**
```tsx
import { QueryErrorResetBoundary } from "@tanstack/react-query"
import { ErrorBoundary } from "@/shared/components/error-boundary"

<QueryErrorResetBoundary>
  {({ reset }) => (
    <ErrorBoundary
      fallback={({ error, reset: resetBoundary }) => (
        <div role="alert" className="mx-auto max-w-md p-6 text-center">
          <h2 className="text-lg font-semibold">
            {t("common:error_boundary.title", { defaultValue: "Something went wrong" })}
          </h2>
          <Button
            size="sm"
            onClick={() => {
              resetBoundary()
              reset()
            }}
          >
            {t("common:error_boundary.retry", { defaultValue: "Try again" })}
          </Button>
        </div>
      )}
    >
      <QuoteDetail quoteId={id} />
    </ErrorBoundary>
  )}
</QueryErrorResetBoundary>
```
**Complex — wrong**
```tsx
// resetBoundary() clears the fallback but the query stays errored, so the
// retry button just re-shows the exact same broken screen.
<ErrorBoundary
  fallback={({ error, reset: resetBoundary }) => (
    <RetryPanel
      error={error}
      onRetry={() => resetBoundary()}   // never calls the query reset
    />
  )}
>
  <QuoteDetail quoteId={id} />
</ErrorBoundary>
```
Why it fails: Resetting only the boundary re-mounts the children, which read the same errored query from the cache and immediately throw again — the retry is a no-op that restores the identical failure. The `QueryErrorResetBoundary.reset()` must also run so TanStack Query clears its per-query error state and re-fetches.

### §6 — Let query fails retry with exponential backoff (default 3 attempts starting at ~1000ms, doubling up to 30s), and read the real result only from the error property after the final attempt
**Simple — right**
```tsx
const { data, isError, error } = useQuery({
  queryKey: ["quotes"],
  queryFn: fetchQuotes,        // default: 3 attempts, exponential backoff
})

if (isError) {
  // Only after the final retry attempt — error is the real failure.
  return <ErrorPanel error={error} />
}
```
**Simple — wrong** — violates: "read the real result only from the error property after the final attempt"
```tsx
const { data, isPending, error } = useQuery({ queryKey: ["quotes"], queryFn: fetchQuotes })

// isError is true on attempt 1 while retries are still queued.
if (isError) return <ErrorPanel />
```
Why it fails: `isError` flips true as soon as the first attempt fails, before the retry budget is exhausted. If the component maps `isError` straight to a failure panel, the user sees an error during an interval that TanStack Query is still retrying with a growing delay, and the panel flips to content on a later successful attempt. Read from `error` only when the query has run out of retries.
**Complex — right**
```tsx
// ui/src/app/providers/query-provider.tsx:66-71 — Quotery trims the retry
// budget functionally: 4xx are never worth a retry, network/5xx get one
// retry. Default exponential backoff applies to allowed failures.
retry: (count, err) => {
  if (err instanceof AppError && err.httpStatus >= 400 && err.httpStatus < 500) {
    return false
  }
  return count < 1
}
```
```tsx
// Reading the result only after the budget is spent:
const { data, isError, error } = useQuery({
  queryKey: ["quotes"],
  queryFn: fetchQuotes,
})
if (isError) {
  // final attempt failed — error holds the real AppError
  return <ErrorPanel error={translateApiError(error)} />
}
```
**Complex — wrong**
```tsx
// Every 4xx also retries, so a 401/409 that will never fix itself consumes
// the backoff budget and keeps the UI in a loading state it can't recover.
retry: (count) => count < 2,   // retries 401, 403, 409 — permanent client errors
```
```tsx
const { data, isError } = useQuery({ queryKey: ["quotes"], queryFn: fetchQuotes })
if (isError) return <ErrorPanel generic="failed" />   // fires before retries finish
```
Why it fails: Two defects. First, retrying permanent 4xx status codes wastes the budget and delays surfacing a definitive error — the functional `retry` in query-provider.tsx:66-71 short-circuits that. Second, reading `isError` (true mid-retry) instead of the final `error` shows a transient failure panel while the backoff is still running, so the user sees an error that later self-heals.

### §7 — For continuous background refreshing (refetchInterval), disable built-in retries (retry: false) and implement a polling strategy instead
**Simple — right**
```tsx
useQuery({
  queryKey: ["unread-notifications"],
  queryFn: fetchUnread,
  refetchInterval: 10_000,
  retry: false,                    // don't stack retries under the poll
})
```
**Simple — wrong** — violates: "disable built-in retries (retry: false) and implement a polling strategy"
```tsx
useQuery({
  queryKey: ["unread-notifications"],
  queryFn: fetchUnread,
  refetchInterval: 10_000,         // left at default retry: 3
})
```
Why it fails: A failing poll and the built-in retry budget fight each other — while the poll awaits its next tick, TanStack Query fires up to 3 immediate retries with exponential backoff for a single server glitch, producing a burst of requests every cycle and hammering an endpoint that is presumably already having trouble.
**Complex — right**
```tsx
// ui/src/shared/hooks/use-unread-notifications.ts:32-47 — polling with the
// backoff retries disabled; the 10s poll is itself the retry strategy.
const query = useQuery<UnreadNotification[]>({
  queryKey,
  queryFn: async () => {
    const url = `/api/notifications/unread/${queryStr ? `?${queryStr}` : ""}`
    const res = await api.get(url)
    return res.data.results
  },
  refetchInterval: POLL_INTERVAL_MS,                 // 10_000
  refetchIntervalInBackground: true,
  staleTime: POLL_INTERVAL_MS,
})
```
```tsx
// ui/src/features/screensaver/use-screensaver-data.ts:39 — screensaver
// uses the same pattern: a live poll, no retry queue underneath.
const dashboard = useQuery({
  queryKey: [KEY, "dashboard"],
  queryFn: () => getDashboard("30d", "pipeline"),
  enabled: active,
  refetchInterval: active ? REFETCH_INTERVAL_MS : false,
  staleTime: 60_000,
})
```
**Complex — wrong**
```tsx
// A daily-refresh poll left at default retry: 3. Every transient 500
// queues 3 backoff retries ON TOP of the next poll tick — doubled load
// during exactly the outages the retry was meant to survive.
useQuery({
  queryKey: ["notifications-unread"],
  queryFn: fetchUnread,
  refetchInterval: 10_000,
  // retry left at default? -> 3 immediate backoff retries per poll
})
```
Why it fails: When a poll interleaves with the default `retry: 3`, each poll failure grows into a retry burst that overlaps subsequent ticks — a steady-stream of duplicate requests under degradation, plus out-of-order responses for a polling consumer that only wants the latest tick. Quotery's unread-notifications hook (use-unread-notifications.ts:44) and screensaver (use-screensaver-data.ts:39) both rely on the poll interval as the entire retry mechanism rather than keeping the built-in retry queue.
