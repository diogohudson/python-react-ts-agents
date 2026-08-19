# jbe-30yr examples — react-core.md § error-boundaries

Grounded in the real Quotery `ui/` codebase. The live boundaries live at
`ui/src/shared/components/error-boundary.tsx` (the `ErrorBoundary` class),
`ui/src/shared/components/app-error-boundary.tsx` (the root `AppErrorBoundary`),
and their mount points at `ui/src/app/App.tsx` and
`ui/src/shared/layout/page-shell.tsx`.

### §1 — Guard a subtree with an error boundary implementing `static getDerivedStateFromError` (to set fallback state) and optional `componentDidCatch` (to log); without a boundary, a render exception unmounts the whole app.

**Simple — right**
```tsx
import { Component, type ErrorInfo, type ReactNode } from "react";

interface Props { children: ReactNode }
interface State { hasError: boolean }

export class MessageBoundary extends Component<Props, State> {
  state: State = { hasError: false };

  static getDerivedStateFromError(): State {
    return { hasError: true };
  }

  componentDidCatch(error: Error, info: ErrorInfo): void {
    console.error(error, info.componentStack);
  }

  render(): ReactNode {
    if (this.state.hasError) {
      return <p role="alert">This message failed to load.</p>;
    }
    return this.props.children;
  }
}
```
**Simple — wrong** — violates: "Guard a subtree with an error boundary implementing `static getDerivedStateFromError`... without a boundary, a render exception unmounts the whole app."
```tsx
function MessageList() {
  return (
    <ul>
      {messages.map((m) => <MessageItem message={m} />)}
    </ul>
  );
}
```
Why it fails: There is no boundary anywhere in the tree. If `MessageItem`'s render throws (missing `m.amount` shape, a bad prop), React has nothing with `getDerivedStateFromError` to catch it, so the entire app root unmounts and the user sees a blank screen instead of a message-level fallback.
**Complex — right**
```tsx
// ui/src/app/App.tsx — root boundary so any render crash in the shell is caught,
// not let it tear down to a white screen.
// ui/src/shared/components/app-error-boundary.tsx implements getDerivedStateFromError
// to flip hasError and render the fallback panel.
<AppErrorBoundary>
  <Providers>
    <GlobalStyles />
    <ToastProvider />
    <RouterProvider router={router} />
  </Providers>
</AppErrorBoundary>

// ui/src/shared/layout/page-shell.tsx — a second, per-route boundary that is keyed
// on the pathname so each navigation resets error state; a render exception in one
// feature page leaves the app shell (nav + footer) intact.
<main>
  <AnimatePresence mode="wait">
    <motion.div key={location.pathname}>
      <ErrorBoundary key={location.pathname}>
        <AnimatedOutlet />
      </ErrorBoundary>
    </motion.div>
  </AnimatePresence>
</main>
```
Source: `ui/src/shared/layout/page-shell.tsx:116` and `ui/src/app/App.tsx:17`. Two boundaries at different granularity: one at the app root, one per routed page.
**Complex — wrong**
```tsx
function InvoicePage() {
  const { data: invoice } = useGetInvoice(id);
  return <InvoiceLines lines={invoice.lines} />; // throws if invoice.lines is undefined
}
```
Why it fails: `InvoicePage` renders without an error boundary above it. When the query resolves to a shape where `invoice.lines` is `undefined` and `InvoiceLines` calls `.map` on it, the throw is uncaught by any `getDerivedStateFromError` boundary, so React unmounts the whole app shell — and because the boundary is not `key={location.pathname}`-reset, recovery requires a full reload rather than navigation.

### §2 — Use `static getDerivedStateFromError` — a pure function returning new state — to drive the fallback UI; do not call `setState` in `componentDidCatch` for that, which is deprecated.

**Simple — right**
```tsx
export class ChatBoundary extends Component<Props, State> {
  state: State = { error: null };

  // Pure: the framework calls this during render to derive the fallback state.
  static getDerivedStateFromError(error: Error): State {
    return { error };
  }

  render(): ReactNode {
    if (this.state.error) {
      return <p role="alert">{this.state.error.message}</p>;
    }
    return this.props.children;
  }
}
```
**Simple — wrong** — violates: "Use `static getDerivedStateFromError`... do not call `setState` in `componentDidCatch` for that, which is deprecated."
```tsx
export class ChatBoundary extends Component<Props, State> {
  state: State = { error: null };

  componentDidCatch(error: Error): void {
    this.setState({ error }); // drives the fallback from a lifecycle, not a state derivation
  }

  render(): ReactNode {
    if (this.state.error) {
      return <p role="alert">{this.state.error.message}</p>;
    }
    return this.props.children;
  }
}
```
Why it fails: React explicitly deprecates using `componentDidCatch` to drive fallback UI via `setState`. `componentDidCatch` runs after the render already failed, so the async `setState` (and in React 19 the warning) makes the fallback state update order and timing non-deterministic. The fallback must be declared synchronously by `getDerivedStateFromError` returning new state.
**Complex — right**
```tsx
// Mirrors ui/src/shared/components/error-boundary.tsx:50-60. getDerivedStateFromError
// returns the derived state ({ error }) and componentDidCatch only records the trace —
// it does NOT set the error that drives the fallback.
export class ErrorBoundary extends Component<ErrorBoundaryProps, ErrorBoundaryState> {
  state: ErrorBoundaryState = { error: null, componentStack: null };

  static getDerivedStateFromError(error: Error): Partial<ErrorBoundaryState> {
    return { error };
  }

  componentDidCatch(error: Error, info: ErrorInfo): void {
    this.setState({ componentStack: info.componentStack ?? null });
    console.error("ErrorBoundary caught:", error, info.componentStack);
  }

  reset = (): void => {
    this.setState({ error: null, componentStack: null });
  };

  render(): ReactNode {
    if (this.state.error) {
      return (
        <DefaultFallback
          error={this.state.error}
          componentStack={this.state.componentStack}
          reset={this.reset}
          ctaTarget={this.props.ctaTarget}
        />
      );
    }
    return this.props.children;
  }
}
```
Source: `ui/src/shared/components/error-boundary.tsx:44-85`. The error state that shows the fallback comes exclusively from `getDerivedStateFromError`; `componentDidCatch` only captures `componentStack`.
**Complex — wrong**
```tsx
componentDidCatch(error: Error, info: ErrorInfo): void {
  this.setState({ error });                 // deprecated: drives fallback UI here
  captureToSentry(error, info);             // side effect in the same call is fine
}

static getDerivedStateFromError(): Partial<State> {
  return {};                                // returns nothing — fallback never triggers from here
}
```
Why it fails: The fallback state is being set from `componentDidCatch` (deprecated for this purpose) while `getDerivedStateFromError` returns an empty object, so the boundary does not derive the error state during render. Whether the fallback appears depends on the timing of the lifecycle `setState` rather than the synchronous, pure state derivation React expects.

### §3 — Do error logging only in `componentDidCatch`, which receives the error and a `componentStack`, and keep `getDerivedStateFromError` side-effect-free (no analytics there).

**Simple — right**
```tsx
export class SectionBoundary extends Component<Props, State> {
  state: State = { hasError: false };

  static getDerivedStateFromError(): State {
    return { hasError: true };   // pure: no logging, no analytics, no setState
  }

  componentDidCatch(error: Error, info: ErrorInfo): void {
    sendToLog(error.message, info.componentStack); // logging belongs here
  }

  render(): ReactNode {
    return this.state.hasError ? <p role="alert">Section failed.</p> : this.props.children;
  }
}
```
**Simple — wrong** — violates: "Do error logging only in `componentDidCatch`... and keep `getDerivedStateFromError` side-effect-free (no analytics there)."
```tsx
static getDerivedStateFromError(error: Error): State {
  reportToAnalytics(error.name);   // side effect in a pure state function — wrong
  return { hasError: true };
}
```
Why it fails: `getDerivedStateFromError` is called during the render phase and must stay a pure function that only returns new state. Running analytics or any other side effect there is a StrictMode double-invocation hazard — React may call it twice in development, so the analytics event fires twice, and it can run at awkward points in the render pipeline. The error and the stack are what `componentDidCatch` is for.
**Complex — right**
```tsx
// ui/src/shared/components/error-boundary.tsx:50-60 — already the correct split.
static getDerivedStateFromError(error: Error): Partial<ErrorBoundaryState> {
  return { error };                            // pure derivation, nothing else
}

componentDidCatch(error: Error, info: ErrorInfo): void {
  this.setState({ componentStack: info.componentStack ?? null });
  // This is the single integration point for production error reporting
  // (Sentry / server-side scraping). It must stay here, not in
  // getDerivedStateFromError.
  console.error("ErrorBoundary caught:", error, info.componentStack);
}
```
Source: `ui/src/shared/components/error-boundary.tsx:50-60`. The comment at lines 55-58 explicitly designates `componentDidCatch` as the "where that integration point would live."
**Complex — wrong**
```tsx
static getDerivedStateFromError(error: Error): Partial<State> {
  posthog.capture("error_boundary_triggered", { message: error.message }); // analytics in render-phase fn
  return { error };
}
```
Why it fails: The `posthog.capture` side effect inside `getDerivedStateFromError` violates the purity rule. Under `<StrictMode>` the method runs twice in development, double-firing the analytics event; in production it runs at a point where a throw inside it would replace the very fallback it is meant to produce. `posthog.capture` belongs in `componentDidCatch`, alongside the `componentStack` handling.

### §4 — Place boundaries at a meaningful granularity — e.g. one around a message list and one around each message, not one around every trivial leaf or avatar.

**Simple — right**
```tsx
function Chat({ threads }) {
  return (
    <>
      <ThreadListBoundary>
        <ThreadList threads={threads} />
      </ThreadListBoundary>
      {/* coarse list boundary; if a thread render fails, at least the
          rest of the chat survives */}
      {threads.map((t) => (
        <ThreadBoundary key={t.id}>
          <Thread thread={t} />
        </ThreadBoundary>
      ))}
    </>
  );
}
```
**Simple — wrong** — violates: "Place boundaries at a meaningful granularity... not one around every trivial leaf or avatar."
```tsx
function Thread({ thread }) {
  return (
    <article>
      <AvatarBoundary><Avatar user={thread.author} /></AvatarBoundary>
      <DateBoundary><RelativeDate ts={thread.createdAt} /></DateBoundary>
      <NameBoundary><AuthorName user={thread.author} /></NameBoundary>
    </article>
  );
}
```
Why it fails: A boundary per trivial leaf (`Avatar`, `Date`, `Name`) adds a class component around each piece of pure presentational UI. `Avatar` and `RelativeDate` have no meaningful error state of their own — wrapping them individually just bloats the tree with class overhead and makes the failure mode impossible to reason about (which tiny thing broke, and does it even matter?). Boundaries belong around units that can be recovered or retried as a block, not around every leaf node.
**Complex — right**
```tsx
// ui/src/shared/layout/page-shell.tsx:116 — one per-route boundary (a meaningful,
// recoverable unit: the whole routed feature page), keyed on pathname so navigation
// always resets it. This is coarse enough to be useful and cheap enough to be pervasive.
<main>
  <ErrorBoundary key={location.pathname}>
    <AnimatedOutlet />
  </ErrorBoundary>
</main>
```
Source: `ui/src/shared/layout/page-shell.tsx:112-119`. One boundary at the route level plus the single root boundary at `App.tsx:17`; the app does not scatter boundaries down to component-leaf level.
**Complex — wrong**
```tsx
function Invoicing() {
  return (
    <>
      <Boundary><Label>Invoice #</Label></Boundary>
      <Boundary><Amount amount={inv.gross} /></Boundary>
      <Boundary><DateField value={inv.issuedAt} /></Boundary>
      <Boundary><StatusPill status={inv.status} /></Boundary>
    </>
  );
}
```
Why it fails: Every trivial leaf — a label, a formatted amount, a date, a status pill — is wrapped in its own boundary. These are pure presentational nodes with no recoverable error state, so each wrapper is dead class overhead. The meaningful granularity would be a single boundary around the whole `Invoicing` section (or the invoice), not per-leaf, keeping the tree shallow and the failure mode a single "this section failed" fallback.

### §5 — Catch event-handler, async (`setTimeout`/`requestAnimationFrame`), SSR, and boundary-own errors with `try/catch` or other means, because error boundaries cannot catch them — they catch only render/lifecycle/constructor errors of children.

**Simple — right**
```tsx
function SaveButton() {
  async function onSave() {
    try {
      await persistDraft();          // async — a rejection would bypass any boundary
    } catch (err) {
      setSaveError(String(err));     // handled here, where the async work runs
    }
  }
  return <button onClick={onSave}>Save</button>;
}
```
**Simple — wrong** — violates: "Catch event-handler, async... errors with `try/catch` or other means, because error boundaries cannot catch them."
```tsx
function SaveButton() {
  return (
    <ErrorBoundary>             {/* this will NOT catch the async rejection */}
      <button onClick={async () => { await persistDraft(); }}>
        Save
      </button>
    </ErrorBoundary>
  );
}
```
Why it fails: Error boundaries only catch errors thrown during render, lifecycle, or constructor of their children. They never catch errors thrown inside event handlers, timers, async callbacks, or promises. Here the `await persistDraft()` rejection fires in the click handler's microtask, outside the render/lifecycle path the boundary observes, so the error silently escapes (or becomes an unhandled rejection) no matter how many boundaries wrap the button.
**Complex — right**
```tsx
// Async server-state failures are handled by TanStack Query's onError + the
// ErrorState component inside QueryState — NOT by the render-phase error boundary,
// which cannot see them. This is the project's explicit split (see the comment in
// ui/src/shared/components/error-boundary.tsx:39-42).
const { data, error, retry } = useGetInvoice(id);

if (error) {
  return (
    <div role="alert" className="flex flex-col items-center gap-4 p-8 text-center">
      <p className="text-destructive">Could not load the invoice.</p>
      <Button variant="outline" onClick={() => retry()}>Try again</Button>
    </div>
  );
}
```
Source: comment at `ui/src/shared/components/error-boundary.tsx:39-42` — "Query / mutation errors are handled by the TanStack Query provider's `onError` + the `ErrorState` component inside `QueryState`; this boundary only catches pure render exceptions." Async/network errors are caught at the data layer, not by the class boundary.
**Complex — wrong**
```tsx
function InvoicePage({ id }) {
  useEffect(() => {
    // A setTimeout / promise rejection here will never reach the route's <ErrorBoundary>.
    setTimeout(() => { throw fetchInvoice(id); }, 1000);
  }, [id]);

  return (
    <ErrorBoundary>          {/* useless for the error above */}
      <InvoiceLines id={id} />
    </ErrorBoundary>
  );
}
```
Why it fails: The rejection is thrown from a `setTimeout` callback, i.e. an async error that executes on the task queue, completely outside the render/lifecycle/constructor path an error boundary can observe. The `<ErrorBoundary>` wraps render output only, so the timer's throw escapes uncaught and the boundary never fires — runtime error, and one more time an async path slips past the class-only boundary.

### §6 — Prefer the battle-tested `react-error-boundary` package over hand-writing the class, since there is no function-component form of an error boundary yet.

**Simple — right**
```tsx
import { ErrorBoundary } from "react-error-boundary";

function MessageList() {
  return (
    <ErrorBoundary
      FallbackComponent={MessageError}
      onReset={() => clearMessages()}
      resetKeys={[messagesEpoch]}
    >
      <Messages />
    </ErrorBoundary>
  );
}
```
**Simple — wrong** — violates: "Prefer the battle-tested `react-error-boundary` package over hand-writing the class."
```tsx
function MessageList() {
  // Hand-rolled when a maintained package exists:
  return <HandRolledBoundary><Messages /></HandRolledBoundary>;
}
```
Why it fails: There is no function-component form of an error boundary in React 19 yet — every boundary must be a class with lifecycle methods. Hand-writing it means you maintain the `getDerivedStateFromError`/`componentDidCatch`/reset contract yourself and re-implement the edge cases (reset-on-navigation, `resetKeys`, error logging hooks) that the maintained package already covers. The project prefers the package unless a boundary needs something it does not offer.
**Complex — right**
```tsx
// A future refactor of ui/src/shared/components/error-boundary.tsx toward the package
// keeps the same granular mount points (page-shell.tsx:116, App.tsx:17) while gaining
// resetKeys + onError wiring for free.
import { ErrorBoundary } from "react-error-boundary";

function RouteFallback({ error, resetErrorBoundary }: {
  error: Error;
  resetErrorBoundary: () => void;
}) {
  const { t } = useTranslation();
  return (
    <div role="alert" className="flex min-h-[60vh] items-center justify-center p-6">
      <div className="max-w-md space-y-4 rounded-xl border border-border bg-card p-6 text-center">
        <h2 className="text-lg font-semibold">
          {t("common:error_boundary.title", { defaultValue: "Something went wrong" })}
        </h2>
        <Button onClick={resetErrorBoundary}>{t("common:error_boundary.close", { defaultValue: "Close" })}</Button>
      </div>
    </div>
  );
}

// Per-route boundary that also resets on pathname change:
<ErrorBoundary key={location.pathname} FallbackComponent={RouteFallback}>
  <AnimatedOutlet />
</ErrorBoundary>
```
Source: mirrors the mount at `ui/src/shared/layout/page-shell.tsx:116` and the fallback UI at `ui/src/shared/components/error-boundary.tsx:87-143`, but using the package's `FallbackComponent` + `resetErrorBoundary` API. (Note: `react-error-boundary` is not yet a dependency of this repo — `ui/package.json` does not list it — so this is the recommended direction, not an existing import.)
**Complex — wrong**
```tsx
// Hand-rolled replication of what the package already provides — and it is already
// visibly incomplete: no resetKeys, no onError prop, no useErrorBoundary hook.
export class ErrorBoundary extends Component<Props, State> {
  state: State = { error: null, componentStack: null };
  static getDerivedStateFromError(error: Error) { return { error }; }
  componentDidCatch(error: Error, info: ErrorInfo) {
    this.setState({ componentStack: info.componentStack ?? null });
    console.error(error, info.componentStack);
  }
  // reset() exists but nothing ever calls it because a route change cannot clear it.
  render() {
    return this.state.error ? <DefaultFallback .../> : this.props.children;
  }
}
```
Why it fails: This re-implements, by hand and incompletely, exactly what `react-error-boundary` ships and battle-tests: reset semantics, `resetKeys` to clear on prop/pathname change, an `onError` logging hook, and the `useErrorBoundary`/`useErrorHandler` hooks for throwing to the nearest boundary from event handlers and async code — the one gap a hand-written class cannot close at all. Because the hand-rolled version lacks `resetKeys`, a route change (`page-shell.tsx` keys the boundary on `location.pathname`) cannot reset it unless it re-renders, which is precisely the edge the package handles for you.
