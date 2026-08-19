# jbe-30yr examples — state-and-data.md § React Router 7 Data Mode Routing

Real project grounding: quotery.io `ui/` uses `react-router` v7. The app router is built with `createBrowserRouter` and mounted with `<RouterProvider>` — `ui/src/app/router/index.tsx:276` (`export const router = createBrowserRouter([...])`) rendered from `ui/src/app/App.tsx:25` (`<RouterProvider router={router} />`). However, every route is defined as a **data object with `path:` + `element:`** (not `path` + `loader` + `Component`), and page data is fetched at the component level with TanStack Query behind a `<Suspense fallback={<PageSkeleton />}>` (e.g. `/quotes/:id` → `<QuoteDetailPage />` at `ui/src/app/router/index.tsx:455-459`). There is **zero** `loader:`/`action:`/`useLoaderData` in the codebase. Rules §1–§5 teach Data Mode (loaders/actions) and when NOT to reach for it.

### §1 — Enable data APIs by creating a router object with createBrowserRouter and rendering it via RouterProvider; never expect loaders/actions to work under a plain declarative BrowserRouter, which has no data APIs.
**Simple — right**
```tsx
// main.tsx
import { createBrowserRouter, RouterProvider } from "react-router"

const router = createBrowserRouter([
  { path: "/products/:id", loader: productLoader, Component: ProductPage },
])

createRoot(document.getElementById("root")!).render(
  <StrictMode><RouterProvider router={router} /></StrictMode>,
)
```
**Simple — wrong** — violates: "never expect loaders/actions to work under a plain declarative BrowserRouter, which has no data APIs."
```tsx
import { BrowserRouter, Routes, Route } from "react-router"

function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route path="/products/:id" loader={productLoader} Component={ProductPage} />
      </Routes>
    </BrowserRouter>
  )
}
```
Why it fails: `BrowserRouter` is the declarative (non-data) router. It renders `<Routes>/<Route>` as history/navigation only; the `loader` prop on a JSX `<Route>` is silently ignored because the data router (which owns loaders/actions/errorElement) is never created. `productLoader` never runs and `ProductPage` has no loaded data — the rule's "no data APIs" condition is hit exactly.

**Complex — right**
```tsx
// src/app/router/index.tsx — quotery.io pattern: createBrowserRouter object, mounted via RouterProvider
import { createBrowserRouter } from "react-router"
import { quoteLoader } from "@/features/quotes/api"

export const router = createBrowserRouter([
  { path: "/login", element: <LoginPage /> },                       // no data here → plain element fine
  { path: "/quotes/:id", loader: quoteLoader, Component: QuoteDetailPage }, // data route: loader + data Component
  { path: "*", element: <NotFoundPage /> },
])

// src/app/App.tsx
import { RouterProvider } from "react-router"
// ...
return <RouterProvider router={router} />
```
**Complex — wrong**
```tsx
// RequireCan guards the element, but the loader was declared on a declarative route → never fires
import { BrowserRouter, Routes, Route } from "react-router"
import { RequireCan } from "@/shared/guards/RequireCan"
import { quoteLoader } from "@/features/quotes/api"
import { QuoteDetailPage } from "@/features/quotes"

export function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route
          path="/quotes/:id"
          loader={quoteLoader}
          element={<RequireCan perms={["quotes.view"]}><QuoteDetailPage /></RequireCan>}
        />
      </Routes>
    </BrowserRouter>
  )
}
```
Why it fails: With `BrowserRouter`, the route's `loader` prop is dead code — declarative `<Route>` does not run loaders. `quoteLoader` never executes, `useLoaderData()` would return `undefined`, and `QuoteDetailPage` falls back to fetching in the component (a §"Loaders, Actions & Route Data" violation). The quotery.io codebase correctly avoids this by keeping the Permission gate as a *wrapping* element and building the whole tree under `createBrowserRouter` (`ui/src/app/router/index.tsx`).

### §2 — Configure routes as data objects (path + loader + Component) rather than only JSX <Route> elements; never define routes purely as JSX then wonder why loader/action/errorElement have no effect.
**Simple — right**
```tsx
const router = createBrowserRouter([
  { path: "/quotes/:id", loader: quoteLoader, Component: QuoteDetailPage },
  { path: "/clients/:id", loader: clientLoader, Component: ClientDetailPage },
])
```
**Simple — wrong** — violates: "never define routes purely as JSX then wonder why loader/action/errorElement have no effect."
```tsx
const router = createBrowserRouter([
  // JSX tree instead of data objects — loader/errorElement written but ignored
  <Route path="/quotes/:id" loader={quoteLoader} errorElement={<ErrorPage />} Component={QuoteDetailPage} />,
])
```
Why it fails: Feeding raw JSX elements into `createBrowserRouter`'s array is a type error at build time AND semantically wrong — the data router expects plain route objects (`{ path, loader, Component, errorElement }`), not JSX `<Route>` instances. Even where it would coerce, the loader/errorElement attach to the JSX declaration, not to a data route node, so they produce no effects; you must convert to object form (or use `createRoutesFromElements`).

**Complex — right**
```tsx
// src/app/router/index.tsx — quotery.io route objects CAN be data-first, + loader per data route
export const router = createBrowserRouter([
  { path: "/quotes/:id", element: <RequireCan perms={["quotes.view"]}><QuoteDetailPage /></RequireCan> },
  // Adopt a loader + data Component once the page owns its read:
  { path: "/quotes/:id/audit", loader: quoteAuditLoader, Component: QuoteAuditPage },
])
```
**Complex — wrong**
```tsx
// Keeping loaders on JSX-only routes so they silently no-op
export const router = createBrowserRouter([
  // element form means loader/errorElement have no data-node to bind to
  { path: "/quotes/:id", element: <QuoteDetailPage />, loader: quoteLoader, errorElement: <ErrorPage /> },
  { path: "/quotes/:id/audit", element: <QuoteAuditPage />, loader: quoteAuditLoader },
])
```
Why it fails: These are data objects (good shape) but the *route variants are mixed with elements only* — the quoted quotery.io style uses `element:`. When you drop `loader`/`errorElement` back in expecting them to work, they only take effect if the route node is populated as a data route. Declaring `loader` while routing as a plain element route does not run it; errorElement stays inert. Convert the data-bearing routes to `Component` + `loader` and drop `element:` for them.

### §3 — Let RouterProvider bridge the data router to React history, navigation state, and hook context; never create the router object but omit mounting RouterProvider, so hooks return nothing.
**Simple — right**
```tsx
export default function Root() {
  const router = createBrowserRouter(routes)
  return <RouterProvider router={router} />
}
```
**Simple — wrong** — violates: "never create the router object but omit mounting RouterProvider, so hooks return nothing."
```tsx
export default function Root() {
  const router = createBrowserRouter(routes)
  return null // RouterProvider never rendered
}
```
Why it fails: `createBrowserRouter` only *builds* a stateful data router; nothing is connected to React until `<RouterProvider router={router} />` mounts because the router must receive `router` as a prop and bridge history/hooks. Mounting nothing leaves every routing hook (`useNavigate`, `useLoaderData`, `useLocation`) returning `undefined`/no-op state, and the app renders nothing. The quotery.io pairing — `router` exported from `ui/src/app/router/index.tsx` and consumed in `ui/src/app/App.tsx:25` (`<RouterProvider router={router} />`) — is exactly the mount step this rule demands.

**Complex — right**
```tsx
// src/app/App.tsx — quotery.io mounts the data router once
import { RouterProvider } from "react-router"
import { router } from "@/app/router"

export function App() {
  return (
    <Providers>
      <RouterProvider router={router} />
    </Providers>
  )
}
```
**Complex — wrong**
```tsx
// router created and exported, but never handed to RouterProvider
import { createBrowserRouter } from "react-router"
import { QuoteDetailPage } from "@/features/quotes"

export const router = createBrowserRouter([
  { path: "/quotes/:id", loader: quoteLoader, Component: QuoteDetailPage },
])
// App.tsx never renders <RouterProvider router={router} />
```
Why it fails: The quotery.io `router` object exists (data routes included) but if any consumer skipped `<RouterProvider>` mounting (e.g. testing the tree raw, or a partial render), the data router never connects — `useLoaderData` returns `undefined`, loaders don't run, navigation state is inert. Mounting `RouterProvider` is mandatory once you build with `createBrowserRouter`.

### §4 — Await loaders before rendering so the route renders only after its data is read into router state; never render the component immediately while loader data is still missing, forcing manual gating.
**Simple — right**
```tsx
const router = createBrowserRouter([
  { path: "/clients/:id", loader: () => api.getClient(params.id), Component: ClientDetailPage },
])
```
**Simple — wrong** — violates: "never render the component immediately while loader data is still missing, forcing manual gating."
```tsx
export async function clientLoader() {
  const data = await api.getClient(params.id) // data fetched but component renders first
  return data
}
function ClientDetailPage() {
  const data = useLoaderData<typeof clientLoader>()
  if (!data) return <Loading /> // manual gate — Data Mode already awaits
  return <ClientView client={data} />
}
```
Why it fails: Data Mode **awaits** the loader before rendering the route's component. The loader's promise is resolved into router state first; `useLoaderData` is populated before mount. Guarding a loader-backed component against `!data` is redundant manual gating — the router has already done it. If data were genuinely missing, the error boundary/hydrate fallback should own it, not an in-component `if`.

**Complex — right**
```tsx
// src/features/clients/api.ts
export async function clientDetailLoader({ params }: LoaderFunctionArgs) {
  const data = await fetchClient(Number(params.id))
  return data
}

// src/app/router/index.tsx — await is the router's job; PageSkeleton is hydration fallback
export const router = createBrowserRouter([
  { path: "/clients/:id",
    loader: clientDetailLoader,
    Component: wrapSuspense(() => <ClientDetailPage />), // Suspense only for code-split chunk, not for loader data
  },
])
```
**Complex — wrong**
```tsx
function ClientDetailPage() {
  const { id } = useParams()
  const { data, isLoading } = useQuery({            // duplicate read path
    queryKey: ["client", id],
    queryFn: () => fetchClient(Number(id)),
  })
  if (isLoading) return <PageSkeleton />             // manual gating for data the loader should already provide
  return <ClientView client={data} />
}
```
Why it fails: quotery.io fetches at the component level (real pattern today), but the moment the route declares a `loader`, the component must NOT re-fetch and gate on `isLoading`. `useLoaderData` is guaranteed populated by the awaited loader, so the `if (isLoading) return <PageSkeleton />` gate is manual duplication — the router already awaited `clientDetailLoader`. Keep the loader as the single source for the initial data; `useQuery`/TanStack Query belongs to later invalidation and mutations, not the initial read.

### §5 — Pick Data Mode for control over bundling/data while still getting loaders, actions and pending states; stay Declarative for simplest routing — never apply Data Mode patterns to a tiny app that needs nothing but URL matching.
**Simple — right**
```tsx
// Tiny marketing/index page — Declarative is correct: URL matching only, no loaders needed
import { BrowserRouter, Routes, Route } from "react-router"
export function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route path="/" element={<HomePage />} />
        <Route path="/about" element={<AboutPage />} />
      </Routes>
    </BrowserRouter>
  )
}
```
**Simple — wrong** — violates: "never apply Data Mode patterns to a tiny app that needs nothing but URL matching."
```tsx
import { createBrowserRouter, RouterProvider } from "react-router"
const router = createBrowserRouter([
  { path: "/", loader: () => ({}), Component: HomePage },  // loader returns nothing
  { path: "/about", loader: () => ({}), Component: AboutPage },
])
export function App() { return <RouterProvider router={router} /> }
```
Why it fails: For a two-static-page app with no data, no mutations, no bundling needs, `createBrowserRouter` + empty loaders adds a stateful data-router layer and a React context bridge for zero benefit — the rule says stay Declarative for "nothing but URL matching." Empty `loader`s cargo-cult Data Mode, forcing Suspense/await machinery where `<BrowserRouter>` would render instantly.

**Complex — right**
```tsx
// src/app/router/index.tsx — Data Mode for the app shell (per-protected routes), Declarative stays out of it
// Data Mode chosen where quotery.io wants route-level loading/pending + auth-gated reads:
export const router = createBrowserRouter([
  { path: "/login", element: <Suspense fallback={<PageSkeleton />}><LoginPage /></Suspense> },
  { path: "/", element: <RootRedirect /> },
  { path: "/quotes/:id", loader: quoteLoader, Component: QuoteDetailPage }, // data control belongs here
  { path: "/clients/:id", loader: clientLoader, Component: ClientDetailPage },
])
// Static public pages (login, redirect) stay declarative element routes — nothing to load.
```
**Complex — wrong**
```tsx
// Applying Data Mode uniformly to a mostly-URL project adds loader noise everywhere
export const router = createBrowserRouter([
  { path: "/login", loader: emptyLoginLoader, Component: LoginPage },           // no route data
  { path: "/", loader: emptyRootLoader, Component: RootRedirect },
  { path: "/quotes/:id", loader: quoteLoader, Component: QuoteDetailPage },
  { path: "/quotes/new", loader: () => ({}), Component: QuoteFormPage },        // form has no loader data
])
```
Why it fails: For `/login`, `/`, and `/quotes/new` there is no route data to read, no action to run, and no bundling concern — the rule's "no data, tiny app → Declarative" condition. Wrapping them in loaders forces the router to await a `() => ({})` promise before every render and complicates the tree for zero control. Reserve Data Mode for pages that actually load or submit data (the `:id` detail pages); keep URL-only routes as plain `element:` entries.

