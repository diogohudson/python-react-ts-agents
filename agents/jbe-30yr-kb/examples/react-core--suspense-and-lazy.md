# jbe-30yr examples — react-core.md § suspense-and-lazy

### §1 — Wrap a lazy-imported component in `<Suspense>` with a `fallback` so a loading UI shows while its code chunk loads; without the boundary it suspends with no fallback.
**Simple — right**
```tsx
import { lazy, Suspense } from "react";

const Editor = lazy(() => import("./Editor"));

export default function App() {
  return (
    <Suspense fallback={<div>Loading editor…</div>}>
      <Editor />
    </Suspense>
  );
}
```
**Simple — wrong** — violates: "Wrap a lazy-imported component in `<Suspense>` with a `fallback`"
```tsx
import { lazy } from "react";

const Editor = lazy(() => import("./Editor"));

export default function App() {
  return <Editor />;
}
```
Why it fails: `Editor` is a lazy component, so during the chunk fetch it asks React to suspend. With no `<Suspense>` boundary above it, React has nowhere to draw fallback UI and the whole render is dropped — the app can blank out or never commit until the chunk resolves. The loading state each friend sees should come from a `fallback`.
**Complex — right**
```tsx
// ui/src/app/router/index.tsx (real project)
import { lazy, Suspense } from "react";

const QuotesListPage = lazy(() => import("@/features/quotes/pages/quotes-list"));
const QuoteDetailPage = lazy(() => import("@/features/quotes/pages/quote-detail"));

export const router = createBrowserRouter([
  {
    element: <RequireAuth><PageShell /></RequireAuth>,
    children: [
      { index: true, element: (
        <Suspense fallback={<PageSkeleton />}>
          <QuotesListPage />
        </Suspense>
      ) },
      { path: paths.quoteDetail(":quoteId"), element: (
        <Suspense fallback={<PageSkeleton />}>
          <QuoteDetailPage />
        </Suspense>
      ) },
    ],
  },
]);
```
Each lazy page is wrapped in `<Suspense fallback={<PageSkeleton />}>` (index.tsx:280-306) so a route transition shows the shared skeleton while the page chunk loads.
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx — lazy page with NO <Suspense> boundary
const QuotesListPage = lazy(() => import("@/features/quotes/pages/quotes-list"));

export const router = createBrowserRouter([
  { path: "/quotes", element: <QuotesListPage /> }, // no Suspense above it
]);
```
Why it fails: React Router will not insert a Suspense boundary for you — a bare `<QuotesListPage />` suspends during the chunk fetch and React cannot render the fallback. The route renders nothing (blank screen) until the chunk arrives; on a slow network this looks like a freeze. It fails §1 because there is no `<Suspense fallback={<PageSkeleton />}>` in scope around the lazy element.

### §2 — Call `lazy()` at module top level, never inside a component, so the eagerly-imported component definition is stable instead of being recreated and resetting state every render.
**Simple — right**
```tsx
// module top level
const HeavyChart = lazy(() => import("./HeavyChart"));

export default function Reports() {
  return <HeavyChart />;
}
```
**Simple — wrong** — violates: "Call `lazy()` at module top level, never inside a component"
```tsx
export default function Reports() {
  const HeavyChart = lazy(() => import("./HeavyChart")); // inside the component!
  return <HeavyChart />;
}
```
Why it fails: `lazy()` creates a *new* lazy component on every `Reports()` render. Each render mounts a different component type, so React treats it as a brand-new subtree — it unmounts and remounts, wiping any input or local state inside `HeavyChart` every single render. The stable-on–top-level definition is what lets React keep the mounted instance.
**Complex — right**
```tsx
// ui/src/app/router/index.tsx (real project)
import { lazy, Suspense } from "react";

// All lazy() calls sit at module top level — none inside a component body.
const DashboardPage = lazy(() => import("@/features/dashboard/pages/dashboard"));
const QuotesListPage = lazy(() => import("@/features/quotes/pages/quotes-list"));
const QuoteDetailPage = lazy(() => import("@/features/quotes/pages/quote-detail"));
```
The lazy page variables are declared once at file top (index.tsx:18-60), before the router is exported, so the component identity never changes between renders.
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx — lazy() hoisted inside a route element
function QuotesRoute() {
  const QuotesListPage = lazy(() => import("@/features/quotes/pages/quotes-list"));
  return <QuotesListPage />;
}
```
Why it fails: `QuotesRoute` runs on each render of the router branch, so a new lazy component is produced every time. Because the second render passes a different component type to React, React unmounts the previous subtree and remounts, resetting the list scroll position and any state inside the page. It violates §2's "never inside a component."

### §3 — Ensure the module loaded by `lazy()` uses a default export; React resolves the promise's `.default` to the component, so a named export fails.
**Simple — right**
```tsx
// components/Greeting.tsx
export default function Greeting() {
  return <h2>Hello</h2>;
}

// App.tsx
const Greeting = lazy(() => import("./components/Greeting"));
```
**Simple — wrong** — violates: "React resolves the promise's `.default` to the component, so a named export fails"
```tsx
// components/Greeting.tsx
export function Greeting() {   // named export only — no default
  return <h2>Hello</h2>;
}

// App.tsx
const Greeting = lazy(() => import("./components/Greeting")); // module.default is undefined
```
Why it fails: `lazy()` awaits the imported module and reads `module.default` as the component. When the file only named-exports `Greeting`, `module.default` is `undefined`, and rendering throws "Element type is invalid: expected a string or a class/function but got: undefined."
**Complex — right**
```tsx
// ui/src/app/router/index.tsx (real project)
const DesignSystemPage = lazy(() =>
  import("@/features/design-system/pages/DesignSystemPage").then(m => ({ default: m.DesignSystemPage }))
);
```
`DesignSystemPage` module exports only a named component, so the lazy importer adapts it into a default via `(m) => ({ default: m.DesignSystemPage })` (index.tsx:23, same for lines 26 and 29).
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx — named export consumed by lazy() with no .default mapping
const DesignSystemPage = lazy(() =>
  import("@/features/design-system/pages/DesignSystemPage")
); // module.default is undefined — the file has no default export
```
Why it fails: The page's source has no `export default` — only a named `DesignSystemPage`. `lazy()` resolves `module.default`, which is `undefined`, so rendering `DesignSystemPage` throws a React invalid-element-type error. The correct form must remap the named export to `.default`, exactly as the real router does.

### §4 — Expect the lazy-imported chunk to be fetched only once and cached — `load` runs a single time and later renders show no loading state; do not treat lazy components as loading on every render.
**Simple — right**
```tsx
const ProfileCard = lazy(() => import("./ProfileCard"));

export default function App({ userId }) {
  // First render suspends + fetches once; every later render reuses the cached chunk.
  return (
    <Suspense fallback={<span>Loading profile…</span>}>
      <ProfileCard userId={userId} />
    </Suspense>
  );
}
```
**Simple — wrong** — violates: "do not treat lazy components as loading on every render"
```tsx
// Wrong mental model: writing "loading" gating driven by the lazy component each render
const ProfileCard = lazy(() => import("./ProfileCard"));

export default function App({ userId }) {
  // expects a "loaded" flag the lazy component would flip — it does not exist
  const loaded = ???; // no such signal
  return loaded ? <ProfileCard userId={userId} /> : <span>Loading profile…</span>;
}
```
Why it fails: A lazy component has no "has loaded" prop or state the parent can read. `load()` fires once, the chunk is cached, and subsequent renders synchronously resolve — there is no per-render loading flag to gate on. Gating on a phantom flag either shows only the fallback forever or renders the component before it can, contradicting §4's "fetched only once and cached" model.
**Complex — right**
```tsx
// ui/src/app/router/index.tsx (real project)
const ReportsPage = lazy(() => import("@/features/reports/pages/reports"));

// Repeated navigation to "/reports" re-renders the element, but the chunk was
// fetched on the first visit and cached — later renders commit instantly.
{ path: paths.reports, element: (
  <Suspense fallback={<PageSkeleton />}>
    <ReportsPage />
  </Suspense>
) },
```
The `<Suspense>` fallback shows only while the first chunk fetch is in flight; revisiting the route shows no skeleton because `load()` already ran once and the module is cached.
**Complex — wrong**
```tsx
// Wrong: keying the Suspense element by something that changes each render, forcing a re-fetch
{ path: paths.reports, element: (
  <Suspense key={Date.now()} fallback={<PageSkeleton />}>
    <ReportsPage />
  </Suspense>
) },
```
Why it fails: remounting the route subtree with a changing `key` never lets the cached lazy resolve synchronously — React treats it as fresh each render and re-runs `load()`, re-suspending and re-showing the skeleton. It violates §4 because the lazy chunk is meant to be fetched once and cached, not reloaded on every navigation.

### §5 — Rely on the nearest error boundary to catch a rejected lazy import (a chunk-load failure), since the rejection throws to it; leaving one out crashes the app on a failed load.
**Simple — right**
```tsx
import { ErrorBoundary } from "react-error-boundary";

const HeavyWidget = lazy(() => import("./HeavyWidget"));

export default function Page() {
  return (
    <ErrorBoundary fallback={<p>This feature failed to load.</p>}>
      <Suspense fallback={<p>Loading widget…</p>}>
        <HeavyWidget />
      </Suspense>
    </ErrorBoundary>
  );
}
```
**Simple — wrong** — violates: "leaving one out crashes the app on a failed load"
```tsx
const HeavyWidget = lazy(() => import("./HeavyWidget"));

export default function Page() {
  // No error boundary — a chunk-load rejection propagates to the root and unmounts the app.
  return (
    <Suspense fallback={<p>Loading widget…</p>}>
      <HeavyWidget />
    </Suspense>
  );
}
```
Why it fails: if `fetch("./HeavyWidget")` 404s or the CDN drops, the lazy promise rejects and the rejection throws to the nearest error boundary. With none present, the error bubbles out of the root — React unmounts the entire tree and the user sees a blank white screen.
**Complex — right**
```tsx
// ui/src/app/App.tsx / ui/src/app/router/index.tsx (real project) — boundary wraps the router
const router = createBrowserRouter([
  { path: paths.reports, element: (
    <Suspense fallback={<PageSkeleton />}>
      <ReportsPage />
    </Suspense>
  ) },
]);

// App.tsx wraps <RouterProvider> in the shared ErrorBoundary so a failed
// lazy chunk (a network 404) throws to it instead of crashing the root.
<ErrorBoundary fallback={<RootFallback />}>
  <RouterProvider router={router} />
</ErrorBoundary>
```
The app's single `ErrorBoundary` (ui/src/shared/components/error-boundary.tsx, mounted in App.tsx) catches the chunk-load rejection thrown by any lazy page, so a failed import shows a recovery UI instead of unmounting the whole application.
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx — lazy route with Suspense but NO error boundary anywhere above
export const router = createBrowserRouter([
  { path: paths.reports, element: (
    <Suspense fallback={<PageSkeleton />}>
      <ReportsPage />       // rejects if the chunk 404s
    </Suspense>
  ) },
]);
// <RouterProvider> is NOT wrapped by an ErrorBoundary
```
Why it fails: a `Suspense` boundary only handles *pending* (loading), never *rejected*. When the lazy chunk fetch fails, the rejection throws past Suspense to the nearest error boundary — and here there is none wrapping the router, so the error propagates to the root and unmounts the app. It violates §5 because nothing catches the chunk-load failure.

### §6 — Use Suspense for code splitting today rather than raw Suspense for data fetching, which React does not yet target for bare data fetching.
**Simple — right**
```tsx
// Code splitting — Suspense's supported role
const Chart = lazy(() => import("./Chart"));
<Suspense fallback={<Spinner />}>
  <Chart data={data} />
</Suspense>
```
**Simple — wrong** — violates: "use Suspense for code splitting today rather than raw Suspense for data fetching"
```tsx
// Wrong: hand-rolling data fetching with a throwing promise + Suspense as the gate
function useFetch(url) {
  if (!USE_IN_FLIGHT[url]) {
    USE_IN_FLIGHT[url] = fetch(url).then(r => USE_DATA[url] = r.json());
    throw USE_IN_FLIGHT[url]; // ad-hoc suspend on a raw promise
  }
  return USE_DATA[url];
}
```
Why it fails: bare-promise Suspense is not the supported data-fetching story — React will not retain, cache, or replay your hand-rolled promise the way it does a lazy chunk; there is no built-in cache and the pattern is brittle. `lazy()` (code splitting) is the sanctioned Suspense use; real data fetching belongs in `useEffect` or a data library, not `throw {promise}`.
**Complex — right**
```tsx
// ui/src/features/reports/pages/commercial-reports.tsx (sanctioned split): page chunk-code-split,
// server data fetched via TanStack Query v5 inside the lazily-loaded page
const CommercialReportsPage = lazy(() =>
  import("@/features/reports/pages/commercial-reports")
);

const reportsRoute = (
  <Suspense fallback={<PageSkeleton />}>
    <CommercialReportsPage />
  </Suspense>
);

export function CommercialReportsInner() {
  const { data } = useQuery({ queryKey: ["reports", "commercial"], queryFn: fetchCommercialReports });
  return <ReportsTable rows={data ?? []} />; // data gate is the query, not a hand-rolled suspend
}
```
`lazy()` + `<Suspense>` code-splits the page chunk; the report rows then load through TanStack Query v5 (`useQuery`), which is the real data-fetching layer — Suspense never double-duties as a bespoke data fetcher.
**Complex — wrong**
```tsx
// Wrong: reaching for Suspense to block an entire reports screen on raw fetch
function CommercialReportsPage() {
  const reportsPromise = fetchReports();                  // raw fetch
  if (!reportsPromise) throw fetchReports();              // ad-hoc throw-to-suspend
  return (
    <Suspense fallback={<PageSkeleton />}>
      <ReportsTable rows={useWithoutCache(reportsPromise)} />
    </Suspense>
  );
}
```
Why it fails: this ropes Suspense into *data fetching* — a hand-rolled promise is thrown with no cache and no retry/refetch story, so a stale or failed network call blocks permanently and the UI cannot recover. It violates §6 because Suspense is being used where a data library (TanStack Query v5) belongs; for code splitting (§1) `lazy()` is the correct, React-targeted use.
