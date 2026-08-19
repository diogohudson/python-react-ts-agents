# jbe-30yr examples — performance.md § code-splitting

### §1 — Split a large React app at the route level with `lazy(() => import('./RouteComponent'))` so the initial page ships only its own chunk; never ship one monolithic JavaScript bundle containing every route and third-party library on first page load.

**Simple — right**
```tsx
const AdminUsersPage = lazy(() => import("@/features/team/pages/list"));
```
**Simple — wrong** — violates: "never ship one monolithic JavaScript bundle containing every route and third-party library on first page load"
```tsx
import AdminUsersPage from "@/features/team/pages/list"; // static import → always in the entry chunk
```
Why it fails: a top-level static import is a bundler graph edge, so the whole page module (and everything it imports) is pulled into the entry chunk and parsed on every first load, even for a shipping company that never opens the admin section. `lazy(() => import(...))` instead pushes that module into its own async chunk fetched only when the route mounts.

**Complex — right**
```tsx
// ui/src/app/router/index.tsx:31-44 — codebase pattern
const DashboardPage = lazy(() => import("@/features/dashboard/pages/dashboard"));
const QuotesListPage = lazy(() => import("@/features/quotes/pages/quotes-list"));
const QuoteDetailPage = lazy(() => import("@/features/quotes/pages/quote-detail"));
const ClientDetailPage = lazy(() => import("@/features/clients/pages/detail"));
```
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx (hypothetical) — hoisting every page to a static import
import DashboardPage from "@/features/dashboard/pages/dashboard";
import QuotesListPage from "@/features/quotes/pages/quotes-list";
import QuoteDetailPage from "@/features/quotes/pages/quote-detail";
import ClientDetailPage from "@/features/clients/pages/detail";
```
Why it fails: the router module import is the entry point, so these four page modules become static dependencies of the entry chunk — every first page load parses/compiles the dashboard, quotes list, quote detail, and client detail code before the user has navigated anywhere. The codebase instead keeps only `lazy(() => import(...))` at `index.tsx:31-44` so the initial payload stays to the shell, and each page becomes its own chunk fetched on first navigation.

### §2 — Wrap each lazy component in a `<Suspense fallback>` that renders a useful loading state while the chunk fetches; never lazy-load a component with no Suspense fallback, leaving a blank or jarring gap during the fetch.

**Simple — right**
```tsx
<Route path="/login" element={<Suspense fallback={<Spinner />}><LoginPage /></Suspense>} />
```
**Simple — wrong** — violates: "never lazy-load a component with no Suspense fallback, leaving a blank or jarring gap during the fetch"
```tsx
const LoginPage = lazy(() => import("./login"));
<Route path="/login" element={<LoginPage />} />
```
Why it fails: with no `<Suspense>` ancestor, React throws a promise to the boundary during render when the lazy chunk is still pending, and with no boundary there is nothing to catch it — the router area renders nothing (blank screen) until the chunk resolves. A `<Suspense fallback>` renders a useful placeholder immediately so the user sees progress instead of a jarring blank gap.

**Complex — right**
```tsx
// ui/src/app/router/index.tsx:278 — every lazy route wrapped with Suspense + PageSkeleton
{ path: "/login", element: <Suspense fallback={<PageSkeleton />}><LoginPage /></Suspense> }
```
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx (hypothetical) — lazy route with no Suspense wrapper
const LoginPage = lazy(() => import("@/features/auth/pages/login"));
// ...
{ path: "/login", element: <LoginPage /> } // no <Suspense fallback> anywhere up the tree
```
Why it fails: the chunk for the auth pages (`login` + its i18n namespace + form deps) is fetched asynchronously; while it resolves the router outlet holds no boundary, so the login screen is blank and the sidebar/page shell jumps onto the screen the moment the fetch lands. The codebase wraps the route in `<Suspense fallback={<PageSkeleton />}>` at `index.tsx:278`, showing the shared `PageSkeleton` skeleton — matching the §2 rule's demand for a useful loading state during the fetch.

### §3 — Share one Suspense boundary across multiple lazy components so they load with a single loading state; never give each lazy component its own boundary, causing staggered loading indicators one after another.

**Simple — right**
```tsx
<Suspense fallback={<Spinner />}>
  <Route path="/a" element={<PageA />} />
  <Route path="/b" element={<PageB />} />
</Suspense>
```
**Simple — wrong** — violates: "never give each lazy component its own boundary, causing staggered loading indicators one after another"
```tsx
<Route path="/a" element={<Suspense fallback={<SpinnerA />}><PageA /></Suspense>} />
<Route path="/b" element={<Suspense fallback={<SpinnerB />}><PageB /></Suspense>} />
```
Why it fails: each lazy child gets its own boundary, so when two chunks resolve at different times the user sees SpinnerA, then SpinnerB, then the content assemble — a sequence of jars rather than one coherent loading state. A single shared boundary renders one fallback until all its lazy children resolve.

**Complex — right**
```tsx
// ui/src/app/router/index.tsx:387-392 — ONE boundary around the whole protected tree
{
  element: (
    <Suspense fallback={<PageSkeleton />}>
      <ProtectedShell />
    </Suspense>
  ),
  children: [
    { path: "/quotes", element: <QuotesListPage /> },
    { path: "/clients/:id", element: <ClientDetailPage /> },
    // ...
  ],
}
```
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx (hypothetical) — per-route boundary inside the shared shell
{
  element: <ProtectedShell />,
  children: [
    { path: "/quotes", element: <Suspense fallback={<PageSkeleton />}><QuotesListPage /></Suspense> },
    { path: "/clients/:id", element: <Suspense fallback={<PageSkeleton />}><ClientDetailPage /></Suspense> },
    // ...
  ],
}
```
Why it fails: every page under the shell gets its own `<Suspense fallback={<PageSkeleton />}>`, so navigating between quotes and clients flashes a fresh skeleton per route and lazy report pages that share one chunk render their skeletons staggered as sub-chunks resolve independently. The codebase hoists a single `<Suspense fallback={<PageSkeleton />}>` around `ProtectedShell` (`index.tsx:387-392`), so any lazy descendant suspends against the one shared boundary — a single loading state instead of a cascade.

### §4 — Wrap Suspense in an error boundary (`getDerivedStateFromError`/`componentDidCatch`) to render custom fallback UI when a lazy import fails; never let a failed lazy import (offline, stale versioned URL) crash the app with no recovery UI.

**Simple — right**
```tsx
class ErrBoundary extends Component {
  static getDerivedStateFromError() { return { hasError: true }; }
  render() { return this.state.hasError ? <ReloadButton /> : this.props.children; }
}
<ErrBoundary><Suspense fallback={<Spinner />}><LazyModule /></Suspense></ErrBoundary>
```
**Simple — wrong** — violates: "never let a failed lazy import … crash the app with no recovery UI"
```tsx
<Suspense fallback={<Spinner />}><LazyModule /></Suspense>
```
Why it fails: a failed `import()` rejects the dynamic-import promise, and with no error boundary that rejection is treated as an uncaught render error — React unmounts the whole tree and the user sees a white screen with no way to recover. An error boundary above Suspense catches the failure and renders custom fallback UI with a recovery path.

**Complex — right**
```tsx
// ui/src/shared/components/app-error-boundary.tsx:23-36
class AppErrorBoundary extends Component<Props, State> {
  state: State = { hasError: false };
  static getDerivedStateFromError(error: Error): State { return { hasError: true, error }; }
  render() {
    if (this.state.hasError) return this.props.fallback ?? <DefaultFallback />; // "Refresh page" button
    return this.props.children;
  }
}
// Router wraps the lazy tree:
{ path: "/quotes/:id", element: (
  <AppErrorBoundary>
    <Suspense fallback={<PageSkeleton />}><QuoteDetailPage /></Suspense>
  </AppErrorBoundary>
) }
```
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx (hypothetical) — lazy route with Suspense but no error boundary
{ path: "/quotes/:id", element: <Suspense fallback={<PageSkeleton />}><QuoteDetailPage /></Suspense> }
```
Why it fails: while a transient chunk fetch could fail (stale hashed asset, offline), the `<Suspense>` around `QuoteDetailPage` only handles the *pending* state — a *rejected* dynamic import propagates to nothing and unmounts the app with no recovery UI. `AppErrorBoundary` at `app-error-boundary.tsx:26` exists to catch exactly this and render the i18n "Something went wrong / Refresh page" fallback, but it is only useful if it actually wraps the Suspense-bound lazy routes as shown in the right example.

### §5 — Split large components that render only on a specific user interaction (button click, modal open); never eagerly ship feature code a user may never trigger.

**Simple — right**
```tsx
const BulkEditor = lazy(() => import("./bulk-editor"));
<Button onClick={() => setOpen(true)}>Open bulk editor</Button>
{open && <Suspense fallback={<Spinner />}><BulkEditor onClose={() => setOpen(false)} /></Suspense>}
```
**Simple — wrong** — violates: "never eagerly ship feature code a user may never trigger"
```tsx
import BulkEditor from "./bulk-editor"; // heavy grid+spreadsheet code in the entry chunk
<Button onClick={() => setOpen(true)}>Open</Button>
{open && <BulkEditor />}
```
Why it fails: the bulk editor's heavy code is imported statically at module scope, so its bundle ships in the initial chunk even for a user who never clicks the button. Making the click the only way the module is fetched means the cost is paid only by users who actually trigger the feature.

**Complex — right**
```tsx
// ui/src/app/router/index.tsx:344-361 — full-screen bulk editor, route-gated, user-triggered, lazy
const BulkEditorPage = lazy(() => import("@/features/products/pages/bulk-editor"));
{
  path: "/admin/products/bulk-editor",
  element: (
    <Suspense fallback={<PageSkeleton />}>
      <RequireAuth><RequireTenant><RequireTenantActive>
        <RequireCan perms={["products.manage"]}><BulkEditorPage /></RequireCan>
      </RequireTenantActive></RequireTenant></RequireAuth>
    </Suspense>
  ),
}
```
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx (hypothetical) — bulk editor statically imported, not interaction-gated
import BulkEditorPage from "@/features/products/pages/bulk-editor";
{ path: "/admin/products/bulk-editor", element: <BulkEditorPage /> }
```
Why it fails: `bulk-editor` is a heavy full-screen spreadsheet pulled statically, so its code (plus its grid dep) lands in the router module's chunk evaluated at every app start — a user whose tenant lacks `products.manage` can never reach the route yet still pays the parse/compile cost. Keeping it `lazy(() => import(...))` (`index.tsx:344`) defers delivery to the moment (and only the moment) a permitted user opens the feature, exactly what §5 requires.

### §6 — Use dynamic `import()` inline near the code path that needs it so the module is delivered on demand, not at startup; never statically import a heavy module at the top of a file and use it inside a function that runs rarely.

**Simple — right**
```tsx
async function handleExport() {
  const { buildExcel } = await import("./exporter");
  buildExcel(data);
}
```
**Simple — wrong** — violates: "never statically import a heavy module at the top of a file and use it inside a function that runs rarely"
```tsx
import { buildExcel } from "./exporter"; // parsed at startup
async function handleExport() { buildExcel(data); }
```
Why it fails: the static import pulls the exporter into the module's graph and it is parsed/compiled on startup even though it only ever runs when the user clicks Export. The inline `await import()` keeps it on demand — parsed only when the code path actually executes.

**Complex — right**
```tsx
// Representative: charts/exporter pulled only at the moment of the click
async function onExportCsv(rows: QuoteRow[]) {
  const { toCsv } = await import("@/shared/utils/csv");
  const csv = toCsv(rows);
  // triggerBytesDownload(csv, "quotes.csv")
}
```
**Complex — wrong**
```tsx
// Representative (anti-pattern): heavy module imported at file top, used rarely
import { toCsv } from "@/shared/utils/csv"; // csv utils in the module's static graph
function onExportCsv(rows: QuoteRow[]) { toCsv(rows); /* ... */ }
```
Why it fails: the CSV serializer is a module-scope static import evaluated when the containing page module loads, so its code is parsed/compiled on that page's first render even though exporting is a rare interaction far down the page. Hoisting the `await import("@/shared/utils/csv")` into `onExportCsv` (§6) moves the serializer to an on-demand chunk that the browser only fetches and parses when the user actually clicks Export.

### §7 — Split third-party dependencies into a separate vendor bundle so they can be cached (they change less often); never lazy-load third-party deps inside feature code, defeating caching because the supplier ships less stable boundaries.

**Simple — right**
```tsx
// build output group: stable third-party deps in one cached chunk
// e.g. react, react-dom, react-router → "vendor-react"
```
**Simple — wrong** — violates: "never lazy-load third-party deps inside feature code, defeating caching because the supplier ships less stable boundaries"
```tsx
const Chart = lazy(() => import("recharts").then(m => m.LineChart)); // recharts inside feature loading
```
Why it fails: when a vendor lib is lazy-loaded from a feature chunk, every time your own feature code changes, Vite emits a new chunk boundary and rehashes the URL — so the browser re-downloads the third-party bytes even though the library itself never changed. Splitting the vendor lib into its own stable chunk keeps its hash stable across your feature releases.

**Complex — right**
```tsx
// ui/vite.config.ts:20-83 — third-party deps bucketed into stable, separately-cached vendor chunks
build: {
  rolldownOptions: {
    output: {
      codeSplitting: {
        groups: [
          { name: "vendor-react", test: /node_modules[\\/](react|react-dom|react-router|scheduler)[\\/]/, priority: 50 },
          { name: "vendor-query", test: /node_modules[\\/]@tanstack[\\/]/, priority: 45 },
          { name: "vendor-charts", test: /node_modules[\\/](recharts|d3-|victory|@visx)[\\/]/, priority: 40 },
          { name: "vendor-ui", test: /node_modules[\\/](@radix-ui|lucide-react|framer-motion|cmdk|sonner)[\\/]/, priority: 35 },
        ],
      },
    },
  },
},
```
**Complex — wrong**
```tsx
// representative anti-pattern — vendor pulled into a random feature via inline import()
const LineChart = lazy(() => import("recharts"));
export function UsageChart() {
  return <Suspense fallback={<Spinner />}>{<LineChart />}</Suspense>;
}
```
Why it fails: pulling `recharts` (a heavy charting vendor, grouped as `vendor-charts` at `vite.config.ts:31-35`) through an inline lazy import from a feature module means the chart vendor is no longer grouped into its own stable chunk — it rides the feature's chunk and its URL is rehashed whenever the feature ships, so return visitors re-download charting bytes that never changed. The codebase keeps third-party radii in dedicated `vendor-*` groups (`vite.config.ts:20-45`) exactly so the supplier stability (§7) yields long-lived cache entries.

### §8 — Minimize the amount of script parsed and compiled at startup so the main thread is free to respond to input early; never deliver large startup payloads that keep the main thread busy parsing and raise interaction latency.

**Simple — right**
```tsx
// only the shell + first-route chunk are in the critical path;
// everything else is async and non-blocking
const Login = lazy(() => import("./login"));
const Reports = lazy(() => import("./reports"));
```
**Simple — wrong** — violates: "never deliver large startup payloads that keep the main thread busy parsing and raise interaction latency"
```tsx
import Login from "./login";
import Reports from "./reports"; // both parsed during startup
```
Why it fails: every static import is evaluated during the initial main-thread parse, so the more module bytes you load eagerly, the longer the main thread is busy before it can respond to the user's first click — raising interaction latency. Route-level lazy (`./login`, `./reports`) shrinks what must parse at startup, freeing the thread earlier.

**Complex — right**
```tsx
// ui/src/app/router/index.tsx:18-22 — public pages are all lazy; entry ships only the router + shell
const LoginPage = lazy(() => import("@/features/auth/pages/login"));
const SsoRequiredPage = lazy(() => import("@/features/auth/pages/sso-required"));
const InviteAcceptPage = lazy(() => import("@/features/auth/pages/invite-accept"));
const UnauthorizedPage = lazy(() => import("@/features/auth/pages/unauthorized"));
const NotFoundPage = lazy(() => import("@/features/auth/pages/not-found"));
```
**Complex — wrong**
```tsx
// ui/src/app/router/index.tsx (hypothetical) — every page statically imported at the router root
import LoginPage from "@/features/auth/pages/login";
import DashboardPage from "@/features/dashboard/pages/dashboard";
import ReportsPage from "@/features/reports/pages/reports";
import InvoiceListPage from "@/features/ar/pages/invoice-list";
import BillListPage from "@/features/ap/pages/bill-list";
```
Why it fails: the router module is the SPA entry, so hoisting login, dashboard, reports, AR, and AP pages to static imports means all of their code is parsed and compiled by the main thread before the first login screen paints — the browser is busy parsing dozens of K‥hundreds of KB of page code it does not yet need, during which time it cannot respond to the user's first interaction. Keeping every page as `lazy(() => import(...))` (`index.tsx:18-22`) puts only the shell and current route in the parse critical path and defers the rest, minimizing startup script work as §8 demands.
