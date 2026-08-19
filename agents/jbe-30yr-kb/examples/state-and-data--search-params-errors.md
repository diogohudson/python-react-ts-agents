# jbe-30yr examples — state-and-data.md § Search Params, Error Boundaries & Lazy

### §1 — Read/write the query string with useSearchParams, backed by the URL like a URL-shaped useState; never mirror filter/sort state in a component or store instead of the URL where it belongs and stays shareable.

**Simple — right**
```tsx
import { useSearchParams } from "react-router"

function ProductList() {
  // The URL query string IS the filter state — one source of truth.
  const [searchParams, setSearchParams] = useSearchParams()
  const q = searchParams.get("q") ?? ""

  function clearFilters() {
    setSearchParams({}) // resets the URL query string
  }

  return (
    <input
      value={q}
      onChange={(e) => setSearchParams({ q: e.target.value })}
    />
  )
}
```

**Simple — wrong** — violates: "never mirror filter/sort state in a component or store instead of the URL"
```tsx
function ProductList() {
  const [q, setQ] = useState("")          // mirrored in component state
  const [sort, setSort] = useState("name")// and again — duplicate sources

  return (
    <>
      <input value={q} onChange={(e) => setQ(e.target.value)} />
      <select value={sort} onChange={(e) => setSort(e.target.value)}>
        {/* ... */}
      </select>
    </>
  )
  // A link to ?sort=price or a Back button or a shareable URL restores
  // NOTHING: the component state is gone on remount.
}
```
Why it fails: filters and sort live only in ephemeral `useState`; they die on every unmount, are invisible to the address bar, and cannot be deep-linked or shared. `useSearchParams` makes the URL the single shareable source of truth for exactly this filter/sort-shaped state.

**Complex — right**
```tsx
// ui/src/features/products/pages/list.tsx:193-194, 211, 260, 335-343
import { useSearchParams } from "react-router"

const NON_FILTER_PARAMS = ["sort", "dir", "page", "page_size", "pending_page"]

function pickPersistedListParams(params: URLSearchParams): URLSearchParams {
  const out = new URLSearchParams()
  for (const key of NON_FILTER_PARAMS) {
    const v = params.get(key)
    if (v) out.set(key, v)
  }
  return out
}

export default function ProductList() {
  const [searchParams, setSearchParams] = useSearchParams()
  const qInUrl = searchParams.get("q") ?? ""
  const debouncedSearch = useDebouncedValue(qInUrl, 300)

  // Writes go BACK into the URL (replace: true so the filter keystrokes
  // don't each push a history entry), and reset page params so a filter
  // change always restarts at paged results.
  useEffect(() => {
    const trimmed = debouncedSearch.trim()
    const nextValue = trimmed.length >= 3 ? trimmed : ""
    if (nextValue === qInUrl) return
    setSearchParams(
      (prev) => {
        const next = pickPersistedListParams(prev)
        if (nextValue) next.set("q", nextValue)
        else next.delete("q")
        return next
      },
      { replace: true },
    )
  }, [debouncedSearch, qInUrl, setSearchParams])
}
```
This is how the real catalog paginates/sorts/filters: every `q`, `sort`, `dir`, `page` lives in the URL, so Back, browser history, and shares all restore the exact filtered view.

**Complex — wrong**
```tsx
export default function ProductList() {
  // filter/sort mirrored in a zustand store instead of the URL:
  const q = useProductFilters((s) => s.q)
  const setQ = useProductFilters((s) => s.setQ)
  const sort = useProductFilters((s) => s.sort)

  useEffect(() => {
    // manually seeding the store from the URL on mount — and it still
    // can't stay in sync with Back/forward without more sync code
    const params = new URLSearchParams(window.location.search)
    setQ(params.get("q") ?? "")
    // ...plus effects to write the store back into the URL...
  }, [])

  return <input value={q} onChange={(e) => setQ(e.target.value)} />
}
```
Why it fails: the store is a second mirror of filter state that must be manually seeded from and written back to the URL. Every Back/forward navigation, deep link, and share can desync it. `useSearchParams` removes that whole class of sync bugs because the URL itself is the state — which is why `products/pages/list.tsx` drives filters straight off `useSearchParams` instead.

### §2 — Set errorElement on a route so loader/action/render errors render a scoped error UI via useRouteError; never let a loader/action throw crash the tree with no route-level errorElement to catch it.

**Simple — right**
```tsx
import { useRouteError, Route } from "react-router"

function ListError() {
  const error = useRouteError()
  return <div>Could not load: {error.message}</div>
}

const route = {
  path: "/products",
  element: <ProductList />,
  loader: () => fetchProducts(),      // may throw
  errorElement: <ListError />,        // catches loader/action/render throws
}
```

**Simple — wrong** — violates: "never let a loader/action throw crash the tree with no route-level errorElement"
```tsx
const route = {
  path: "/products",
  element: <ProductList />,
  loader: () => fetchProducts(),  // throws on 500
  // NO errorElement
}
```
Why it fails: when the loader throws, React Router has no scoped error UI for this route — the throw propagates to the nearest boundary, or the whole tree crashes with a blank screen instead of a recoverable message near the failing route.

**Complex — right**
```tsx
// Representative route module for a React Router + TanStack Query data router
import { useRouteError } from "react-router"
import { useQueryErrorResetBoundary } from "@tanstack/react-query"

export function ListErrorBoundary() {
  const error = useRouteError()
  const { reset } = useQueryErrorResetBoundary()

  return (
    <div role="alert" className="rounded-lg border border-red-200 bg-red-50 p-4">
      <h2 className="text-red-700">{t("errors.list_title")}</h2>
      <p className="text-sm text-red-600">
        {error instanceof Error ? error.message : "Unexpected error"}
      </p>
      <button onClick={reset} className="rounded bg-red-600 px-3 py-1 text-white">
        {t("errors.retry")}
      </button>
    </div>
  )
}

export const productRoutes = {
  index: true,
  element: <ProductList />,
  loader: () => preloadProducts(),
  errorElement: <ListErrorBoundary />,
}
```
Here the loader throw is caught by the route-local `errorElement`, which renders a scoped retry UI and resets the query boundary.

**Complex — wrong**
```tsx
export const productRoutes = {
  index: true,
  element: <ProductList />,
  loader: () => preloadProducts(), // this is THE route doing the fetching
  // errorElement omitted — the throw escapes upward
}
```
Why it fails: the route performing the network load has no `errorElement`, so a 500/404 thrown by the loader bubbles to the root boundary — if there is none, the entire tree crashes with no recovery UI; if there is one at the root, a single product failure wipes the whole layout instead of only the list region.

### §3 — Use route.lazy to defer loading a route's loader/Component/errorElement/action until that route is matched; never import every route statically at startup, bloating the initial bundle.

**Simple — right**
```tsx
const route = {
  path: "/insights",
  lazy: () => import("@/features/insights/route") // bundles loader+element together
}
```
```tsx
// @/features/insights/route.tsx — only imported when /insights is matched
export const Component = InsightsPage
export const loader = () => loadInsights()
```

**Simple — wrong** — violates: "never import every route statically at startup"
```tsx
import InsightsPage from "@/features/insights/pages/insights" // pulled into every
import ReportsPage from "@/features/reports/pages/reports"    // initial bundle even if
import AdminPage from "@/features/admin/pages/admin"          // user never visits them

const route = {
  path: "/insights",
  element: <InsightsPage />, // static element — import already ran at startup
}
```
Why it fails: the heavy insights/reports/admin modules are evaluated at app startup and shipped in the initial JS bundle regardless of which routes the user actually visits. `route.lazy` defers the import until that route matches, shrinking the first paint.

**Complex — right**
```tsx
// Code-split every route module so only the matched route loads
export const dashboardRoutes = {
  path: "dashboard",
  lazy: () => import("@/features/dashboard/route"),
}

// @/features/dashboard/route.tsx
export const Component = DashboardPage
export const loader = async () => getDashboardSummary()
export const errorElement = <DashboardError />
export const action = async ({ request }: { request: Request }) => {
  const fd = await request.formData()
  return updatePreference(fd)
}
```

**Complex — wrong**
```tsx
import { DashboardPage } from "@/features/dashboard/pages/dashboard" // top-level static
import { loadDashboardSummary } from "@/features/dashboard/api"      // import pulls all
import { DashboardError } from "@/features/dashboard/errors"

export const dashboardRoutes = {
  path: "dashboard",
  element: <DashboardPage />, // element referenced → import already ran at startup
  loader: loadDashboardSummary,
}
```
Why it fails: the dashboard page, its loader, and its error UI are all referenced by `element`/`loader`, which forces the static top-level imports to execute at startup — the dashboard is the biggest route in the app, yet every user pays for its JS before visiting it. Routing the module through `route.lazy` defers that cost to match time.

### §4 — Track navigation pending state with useNavigation rather than rendering around Suspense for loader loading; never use React.lazy/Suspense for route-definition loading, which route.lazy manages internally outside the render step.

**Simple — right**
```tsx
import { useNavigation } from "react-router"

function AppShell() {
  const navigation = useNavigation()
  const isNavigating = navigation.state === "loading"

  return (
    <div>
      {isNavigating && <div className="top-progress-bar" />}
      <Outlet />
    </div>
  )
}
```

**Simple — wrong** — violates: "never use React.lazy/Suspense for route-definition loading"
```tsx
import { lazy, Suspense } from "react"

const ProductList = lazy(() => import("./ProductList"))

export default function App() {
  return (
    <Suspense fallback={<Spinner />}>
      <ProductList />  {/* React.lazy for what is route-module loading */}
    </Suspense>
  )
}
```
Why it fails: React Router's `route.lazy` already manages route-module loading internally; sprinkling `React.lazy`/`Suspense` around it is redundant and fights the router. Loader pending state (in-flight navigation) is not a render concern — `useNavigation` tracks it for you.

**Complex — right**
```tsx
import { useNavigation } from "react-router"

export function GlobalProgress() {
  const navigation = useNavigation()
  // The router's own pending state — no Suspense/React.lazy involved.
  const busy = navigation.state !== "idle"
  const label =
    navigation.state === "submitting" ? t("nav.submitting") : t("nav.loading")

  return (
    <div
      aria-hidden={!busy}
      className={cn("h-0.5 transition-all", busy ? "bg-indigo-500" : "bg-transparent")}
    />
  )
}
```

**Complex — wrong**
```tsx
import { Suspense, lazy } from "react"

// Components that are route definitions, wrapped in React.lazy
const Dashboard = lazy(() => import("@/features/dashboard/pages/dashboard"))
const Admin = lazy(() => import("@/features/admin/pages/admin"))

export function App() {
  return (
    <Suspense fallback={<FullPageSpinner />}>
      <Routes>
        <Route path="dashboard" element={<Dashboard />} />
        <Route path="admin" element={<Admin />} />
      </Routes>
    </Suspense>
  )
}
```
Why it fails: route-definition splitting is exactly `route.lazy`'s job, done outside the render step; hand-wrappping route elements in `React.lazy`/`Suspense` duplicates that mechanism in the wrong layer, and a Suspense fallback cannot tell you about a loader still in flight the way `useNavigation().state` does.

### §5 — Scope errorElements per route so a child failure renders near the failure instead of wiping the whole layout; never give errors only at the root, replacing the entire page on any child failure.

**Simple — right**
```tsx
const routes = {
  path: "/",
  element: <AppLayout />,           // stays mounted
  errorElement: <RootError />,      // only for the layout itself
  children: [
    {
      path: "products",
      element: <ProductList />,
      loader: () => fetchProducts(),
      errorElement: <ProductListError />, // child failure renders here
    },
  ],
}
```

**Simple — wrong** — violates: "never give errors only at the root, replacing the entire page on any child failure"
```tsx
const routes = {
  path: "/",
  element: <AppLayout />,
  errorElement: <RootError />,      // the ONLY error UI in the app
  children: [
    {
      path: "products",
      element: <ProductList />,
      loader: () => fetchProducts(), // no child errorElement
    },
  ],
}
```
Why it fails: every child-thrown loader/action error bubbles to `RootError`, so a single product-list fetch failure replaces the entire page — losing the sidebar, header state, and navigation — instead of just the list region failing in place.

**Complex — right**
```tsx
export const appRoutes = {
  path: "/",
  element: <AppLayout />,
  errorElement: <RootError />,          // layout-level failures only
  children: [
    {
      path: "products",
      errorElement: <ProductListError />,        // list keeps its own scoped boundary
      children: [
        {
          path: ":id",
          element: <ProductDetail />,
          loader: async ({ params }) => fetchProduct(params.id!),
          errorElement: <ProductDetailError />,  // a 404 on one product only
        },                                        // wipes the detail card, not the app
      ],
    },
  ],
}
```

**Complex — wrong**
```tsx
export const appRoutes = {
  path: "/",
  element: <AppLayout />,
  errorElement: <RootError />,   // the sole boundary for the whole app
  children: [
    {
      path: "products",
      element: <ProductList />,
      loader: () => fetchProducts(),
      children: [
        {
          path: ":id",
          element: <ProductDetail />,
          loader: ({ params }) => fetchProduct(params.id!),
        },
      ],
    },
  ],
}
```
Why it fails: none of the nested routes declare their own `errorElement`, so a network failure on the list loader or a 404 on a single product detail both invoke `RootError` — the entire layout is swapped out for the closest boundary's UI on any descendant failure, when each child should keep a scoped boundary so the error renders near the failing route.
