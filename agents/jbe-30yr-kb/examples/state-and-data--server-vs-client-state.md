# jbe-30yr examples — state-and-data.md § server-vs-client-state

### §1 — Model server state (data fetched from an API) with TanStack Query, deriving it through queries keyed to the API resource; never copy API responses into a zustand store and hydrate it manually after every fetch

**Simple — right**
```tsx
import { useQuery } from "@tanstack/react-query"
import { fetchSuppliers } from "@/api/suppliers"

export function Suppliers() {
  const { data } = useQuery({ queryKey: ["suppliers"], queryFn: fetchSuppliers })
  return <ul>{data?.map((s) => <li key={s.id}>{s.name}</li>)}</ul>
}
```
**Simple — wrong** — violates: "never copy API responses into a zustand store and hydrate it manually after every fetch"
```tsx
import { create } from "zustand"
import { fetchSuppliers } from "@/api/suppliers"

const useSuppliers = create((set) => ({ suppliers: [], setSuppliers: (s) => set({ suppliers: s }) }))

export function Suppliers() {
  const suppliers = useSuppliers((s) => s.suppliers)
  const setSuppliers = useSuppliers((s) => s.setSuppliers)
  fetchSuppliers().then(setSuppliers) // manually copying the response into the store
  return <ul>{suppliers.map((s) => <li key={s.id}>{s.name}</li>)}</ul>
}
```
Why it fails: The API response is duplicated into a zustand global store and re-hydrated by hand on every load. TanStack Query already owns fetching and caching for this exact `["suppliers"]` shape; copying it into client state forks the single source of truth and forces you to hand-wire the store to the network instead of writing `useQuery({ queryKey, queryFn })`.

**Complex — right**
The quotery.io app doesn't duplicate server responses into client stores; server reads go through TanStack Query keyed to the resource. A list screen derives its data via `useQuery` and receives pending/error from Query, not from a hand-set store prop — `ui/src/features/receivables/receivables-list.tsx` (representative of the app's query-keyed pattern; QueryProvider mounts QueryClient at `ui/src/app/providers/query-provider.tsx`):
```tsx
import { useQuery } from "@tanstack/react-query"
import { useTranslation } from "react-i18next"
import { ColumnDef } from "@tanstack/react-table"
import { DataTable } from "@/shared/ui/data-table"
import { listReceivables } from "@/api/receivables"

export function ReceivablesList() {
  const { t } = useTranslation("receivables")
  const { data, isPending, isError } = useQuery({
    queryKey: ["receivables"],
    queryFn: listReceivables,
  })
  if (isPending) return <PageSkeleton />
  if (isError) return <p>{t("errors.load_failed")}</p>
  return <DataTable columns={receivableColumns} data={data ?? []} />
}
```
**Complex — wrong** — violates: "never copy API responses into a zustand store and hydrate it manually after every fetch"
```tsx
import { create } from "zustand"
import { listReceivables } from "@/api/receivables"

const useReceivables = create((set) => ({
  rows: [],
  setRows: (rows) => set({ rows }),
}))

export function ReceivablesList() {
  const rows = useReceivables((s) => s.rows)
  const setRows = useReceivables((s) => s.setRows)
  useEffect(() => { listReceivables().then(setRows) }, [setRows]) // server data parked in client store
  return <DataTable columns={receivableColumns} data={rows} />
}
```
Why it fails: The receivables list — entirely server-derived — is copied into the global zustand store and re-fetched by hand in an effect. Every mount re-hits the API with no dedup, no cache, no refetch windowing, and the two copies (store + network) can drift. Query should own the `["receivables"]` keyed fetch; the store should hold only genuinely client-only state.

### §2 — Keep server data in the query cache and let Query own fetches, retries, refetch and deduplication; do not hand-roll fetch + loading + error state in each component, which Query already provides

**Simple — right**
```tsx
import { useQuery } from "@tanstack/react-query"
import { getQuote } from "@/api/quotes"

export function QuoteTitle({ id }: { id: string }) {
  const { data, isPending, isError } = useQuery({ queryKey: ["quotes", id], queryFn: () => getQuote(id) })
  if (isPending) return <span>…</span>
  if (isError) return <span>failed</span>
  return <h1>{data.title}</h1>
}
```
**Simple — wrong** — violates: "do not hand-roll fetch + loading + error state in each component"
```tsx
import { useEffect, useState } from "react"
import { getQuote } from "@/api/quotes"

export function QuoteTitle({ id }: { id: string }) {
  const [data, setData] = useState(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState(null)
  useEffect(() => {
    setLoading(true)
    getQuote(id).then(setData).catch(setError).finally(() => setLoading(false))
  }, [id])
  if (loading) return <span>…</span>
  if (error) return <span>failed</span>
  return <h1>{data.title}</h1>
}
```
Why it fails: The `loading`/`error`/`data` trio is re-implemented per component. Query already delivers that trio with retries, background refetch, deduplication, and cache hits; the hand-rolled effect neither retries nor dedupes and re-runs the full network trip on every remount.

**Complex — right**
The app centralizes fetch lifecycle in Query rather than per-component `fetch`. A detail view keys the query to its id and lets Query drive pending/error/refetch — `ui/src/features/ap/bill-detail.tsx` pattern (Query `useQuery` owns the fetch state; `QueryProvider` at `ui/src/app/providers/query-provider.tsx` supplies the client):
```tsx
import { useQuery } from "@tanstack/react-query"
import { useParams } from "react-router"
import { getBill } from "@/api/bills"
import { BillForm } from "../components/bill-form"

export function BillDetail() {
  const { billId } = useParams()
  const { data: bill, isPending, isError, refetch } = useQuery({
    queryKey: ["bills", billId],
    queryFn: () => getBill(billId!),
  })
  if (isPending) return <PageSkeleton />
  if (isError) return <ErrorState onRetry={() => refetch()} />
  return <BillForm initialValues={bill} />
}
```
**Complex — wrong** — violates: "do not hand-roll fetch + loading + error state in each component"
```tsx
import { useParams } from "react-router"
import { useEffect, useState } from "react"
import { getBill } from "@/api/bills"
import { BillForm } from "../components/bill-form"

export function BillDetail() {
  const { billId } = useParams()
  const [bill, setBill] = useState(null)
  const [status, setStatus] = useState<"idle" | "loading" | "error">("idle")
  useEffect(() => {
    setStatus("loading")
    getBill(billId!)
      .then(setBill)
      .catch(() => setStatus("error"))
      .finally(() => setStatus("success"))
  }, [billId])
  if (status === "loading") return <PageSkeleton />
  if (status === "error") return <ErrorState />
  return <BillForm initialValues={bill} />
}
```
Why it fails: `billId` fetch, loading, and error are all hand-managed. `useQuery({ queryKey: ["bills", billId], queryFn })` would put the row in the cache (so re-entering the screen is instant), retry transient failures, and refetch on window focus — none of which the local `useState`/`useEffect` provides.

### §3 — Reserve zustand for client-only UI and auth state that must be shared cross-component but is not pulled from a remote API; never store data that originates from the server as the single source of truth in a client store

**Simple — right**
```tsx
import { create } from "zustand"

const useSidebar = create((set) => ({ open: true, toggle: () => set((s) => ({ open: !s.open })) }))
export function Toggle() {
  return <button onClick={useSidebar((s) => s.toggle)}>toggle</button>
}
```
**Simple — wrong** — violates: "never store data that originates from the server as the single source of truth in a client store"
```tsx
import { create } from "zustand"
const useQuote = create((set) => ({ total: 0, setTotal: (n) => set({ total: n }) })) // server-computed total
```
Why it fails: The quote total is computed server-side (taxes, discounts, terms live on the API), so keeping it in zustand makes the *server-owned* value the client's single source of truth and it goes stale the moment the API re-prices. Client stores belong to UI-only or auth tokens.

**Complex — right**
The app's auth-session state is a legitimate zustand-style client store because it is not a remote-Api resource held server-side — `ui/src/app/providers/auth-provider.tsx` (client session token kept out of the server-data query cache; UI-only toggles like the sidebar live in client state, not Query):
```tsx
// client-only session/UI state — NOT a query, NOT server data
const useSession = create((set) => ({
  token: null as string | null,
  tenantId: null as string | null,
  signIn: (t, tenantId) => set({ token: t, tenantId }),
  signOut: () => set({ token: null, tenantId: null }),
}))
```
Server resources (quotes, bills, receivables) stay in the Query cache keyed to their endpoint; the store holds only the token/tenant identity that the app owns.

**Complex — wrong** — violates: "never store data that originates from the server as the single source of truth in a client store"
```tsx
import { create } from "zustand"
import { useQuery } from "@tanstack/react-query"
import { listQuotes } from "@/api/quotes"

const useQuotes = create((set) => ({
  quotes: [],
  setQuotes: (q) => set({ quotes: q }),
}))

export function usingQueryWrong() {
  // hydrating the store from the server response, duplicating the source of truth
  const setQuotes = useQuotes((s) => s.setQuotes)
  const { data } = useQuery({ queryKey: ["quotes"], queryFn: listQuotes, enabled: false })
  if (data) setQuotes(data)
  const quotes = useQuotes((s) => s.quotes) // list now lives in BOTH Query cache and store
}
```
Why it fails: `["quotes"]` lives in Query, then the same array is mirrored into the zustand store, giving two sources of truth for the same server data. Invalidating the query will leave the zustand copy stale, and any mutation updating one copy silently desyncs the other. Server data's single home is the query cache; the mirror to a client store is redundant and drift-prone.

### §4 — Let the router await loaders and store loader results before a route renders, exposing them via useLoaderData; never fetch route data imperatively inside useEffect after the component has already mounted

**Simple — right**
```tsx
import { createBrowserRouter, RouterProvider, useLoaderData } from "react-router"
const router = createBrowserRouter([
  { path: "/suppliers", loader: fetchSuppliers, Component: Suppliers },
])
export function Suppliers() {
  const suppliers = useLoaderData() // router awaited the loader; data is present before render
  return <ul>{suppliers.map((s) => <li key={s.id}>{s.name}</li>)}</ul>
}
```
**Simple — wrong** — violates: "never fetch route data imperatively inside useEffect after the component has already mounted"
```tsx
import { createBrowserRouter, RouterProvider } from "react-router"
import { useEffect, useState } from "react"
import { fetchSuppliers } from "@/api/suppliers"
const router = createBrowserRouter([{ path: "/suppliers", Component: Suppliers }])
export function Suppliers() {
  const [suppliers, setSuppliers] = useState([])
  useEffect(() => { fetchSuppliers().then(setSuppliers) }, []) // fetched AFTER mount
  return <ul>{suppliers.map((s) => <li key={s.id}>{s.name}</li>)}</ul>
}
```
Why it fails: The component mounts empty, then fetches in `useEffect`, so the first paint shows no data and the fetch can't block navigation. A route `loader` lets the router await the read before rendering and exposes it via `useLoaderData`.

**Complex — right**
The quotery.io portal router mounts via `createBrowserRouter` + `RouterProvider` and the login/tenant gate `loader` awaits the readiness check before the protected page renders — the pattern that a `useEffect` fetch would break — `ui/src/app/router/index.tsx` (createBrowserRouter data mode; a top-level readiness/tenant resolver returns before render), `ui/src/app/router/require-tenant.tsx`:
```tsx
import { createBrowserRouter, RouterProvider } from "react-router"
import { requireTenantLoader } from "./require-tenant"

const router = createBrowserRouter([
  {
    path: "/",
    Component: RequireTenant,
    loader: requireTenantLoader, // router awaits tenant resolution BEFORE children render
    children: [{ path: "suppliers", Component: SuppliersPage }],
  },
])
export function Routing() {
  return <RouterProvider router={router} />
}
```
**Complex — wrong** — violates: "never fetch route data imperatively inside useEffect after the component has already mounted"
```tsx
import { useParams } from "react-router"
import { useEffect, useState } from "react"
import { getSupplier } from "@/api/suppliers"

export function SupplierDetail() {
  const { id } = useParams()
  const [supplier, setSupplier] = useState(null)
  useEffect(() => {
    getSupplier(id!).then(setSupplier) // route data fetched imperatively post-mount
  }, [id])
  if (!supplier) return <PageSkeleton />
  return <SupplierForm initialValues={supplier} />
}
```
Why it fails: The supplier fetch is deferred to `useEffect`, so the route renders `PageSkeleton` with no data available to `useLoaderData`, and navigation to `/suppliers/:id` flashes a hard-loading frame instead of blocking on the loader. The read belongs on the route's `loader`, which the router awaits before rendering.

### §5 — Treat loader data as owned by the router and keep server reads in loaders, mutations carried by route actions; never scatter fetch calls across components instead of colocating them in loaders/actions

**Simple — right**
```tsx
import { createBrowserRouter, RouterProvider, useLoaderData, Form } from "react-router"
const router = createBrowserRouter([
  {
    path: "/suppliers",
    loader: fetchSuppliers,               // read colocated in the loader
    action: createSupplier,               // write colocated in the action
    Component: Suppliers,
  },
])
function Suppliers() {
  const suppliers = useLoaderData()
  return <Form method="post"><button type="submit">Add</button></Form>
}
```
**Simple — wrong** — violates: "never scatter fetch calls across components instead of colocating them in loaders/actions"
```tsx
import { useEffect, useState } from "react"
import { fetchSuppliers, createSupplier } from "@/api/suppliers"
export function Suppliers() {
  const [suppliers, setSuppliers] = useState([])
  useEffect(() => { fetchSuppliers().then(setSuppliers) }, [])   // fetch scattered in the component
  return <button onClick={() => createSupplier().then(...)}>Add</button> // write scattered too
}
```
Why it fails: Both the read and the write are scattered into the component, so no loader/action owns them and the router can neither block on the read nor run its action-then-revalidate cycle for the write. Loaders own reads, actions own mutations — both live on the route object.

**Complex — right**
Route entry's loader reads the route data and the component consumes it via `useLoaderData`; no fetch call is scattered through the page. The app's loader/route wiring keeps server reads on the route object — `ui/src/app/router/index.tsx` (each lazy route gets a guard loader before its `Component`; the `RequireTenant` loader reads tenant state before the child page consumes it via the router):
```tsx
import { RouterProvider, useLoaderData } from "react-router"

export function RequireTenant() {
  const { tenant, status } = useLoaderData<{ tenant: TenantInfo; status: string }>() // router-owned read
  if (status !== "active") return <TenantInactiveNotice tenant={tenant} />
  return <Outlet />
}
```
**Complex — wrong** — violates: "never scatter fetch calls across components instead of colocating them in loaders/actions"
```tsx
import { useParams } from "react-router"
import { useEffect, useState } from "react"
import { getBill, payBill } from "@/api/bills"

export function BillDetail() {
  const { id } = useParams()
  const [bill, setBill] = useState(null)
  useEffect(() => { getBill(id!).then(setBill) }, [id])           // read scattered in component
  const handlePay = () => payBill(id!).then((b) => setBill(b))    // write scattered in component
  return <button onClick={handlePay}>Pay</button>
}
```
Why it fails: `getBill` lives in the component's effect and `payBill` in an inline handler, so neither is on the route — the router can't await the read block or auto-revalidate after the write. The read belongs in the route `loader` and `payBill` in a route `action` (via `<Form method="post">`/`useFetcher`), which the router coordinates.

### §6 — Choose Data Mode (createBrowserRouter + RouterProvider) when you want built-in loaders, actions, and pending states; do not use declarative BrowserRouter and manually manage data fetching and pending UI it would provide

**Simple — right**
```tsx
import { createBrowserRouter, RouterProvider } from "react-router"
const router = createBrowserRouter([{ path: "/suppliers", loader: fetchSuppliers, Component: Suppliers }])
export function Root() {
  return <RouterProvider router={router} />  // Data Mode: loaders/actions/pending built in
}
```
**Simple — wrong** — violates: "do not use declarative BrowserRouter and manually manage data fetching and pending UI it would provide"
```tsx
import { BrowserRouter, Route, Routes } from "react-router"
import { useEffect, useState } from "react"
export function Root() {
  return (
    <BrowserRouter>   // declarative — no loader/action support
      <Routes>
        <Route path="/suppliers" element={<Suppliers />} />
      </Routes>
    </BrowserRouter>
  )
}
function Suppliers() {
  const [s, setS] = useState([])
  useEffect(() => { fetchSuppliers().then(setS) }, []) // pending/loading managed by hand
}
```
Why it fails: `BrowserRouter` is declarative and has no data APIs — `loader`/`action` are ignored — so fetching and pending UI are hand-rolled. Choosing `createBrowserRouter` + `RouterProvider` gives loaders, actions, and pending states for free.

**Complex — right**
The app chooses Data Mode by constructing the router with `createBrowserRouter` and mounting it through `RouterProvider`, so every route's guarded `loader` (tenant/feature-flag/auth) and pending states are built in rather than hand-wired — `ui/src/app/App.tsx` renders `<RouterProvider router={router} />` and the router object is built by `createBrowserRouter` at `ui/src/app/router/index.tsx`:
```tsx
// ui/src/app/router/index.tsx (excerpt) — Data Mode chosen deliberately
const router = createBrowserRouter([
  { path: "/login", Component: LoginPage },
  {
    path: "/",
    Component: RequireTenant,
    loader: requireTenantLoader,
    children: [
      { path: "suppliers", Component: SuppliersPage, loader: suppliersLoader },
    ],
  },
])

// ui/src/app/App.tsx — mounts the data router
<RouterProvider router={router} />
```
**Complex — wrong** — violates: "do not use declarative BrowserRouter and manually manage data fetching and pending UI it would provide"
```tsx
import { BrowserRouter, Route, Routes, useParams } from "react-router"
import { useEffect, useState } from "react"
import { getBill } from "@/api/bills"

export function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route path="/bills/:billId" element={<BillDetail />} />
      </Routes>
    </BrowserRouter>
  )
}
function BillDetail() {
  const { billId } = useParams()
  const [bill, setBill] = useState(null)
  const [pending, setPending] = useState(true)
  useEffect(() => {
    setPending(true)
    getBill(billId!).then(setBill).finally(() => setPending(false)) // pending managed by hand
  }, [billId])
  if (pending) return <PageSkeleton />
  return <BillForm bill={bill} />
}
```
Why it fails: The app uses declarative `BrowserRouter`, so `/bills/:billId`'s loader and pending state must be re-implemented with `useState` + `useEffect` — the exact thing Data Mode's `createBrowserRouter`/`RouterProvider` provides. The route's server read is scattered in the component instead of declared as a `loader`, forfeiting the built-in pending state for a hand-rolled one.
