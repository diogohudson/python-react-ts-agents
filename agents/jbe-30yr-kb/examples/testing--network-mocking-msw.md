# jbe-30yr examples — testing.md § network-mocking-msw

### §1 — Intercept fetch/XHR in node-based Vitest tests with setupServer from 'msw/node' and spread shared request handlers into it, never stubbing at the wrapper/axios layer.
**Simple — right**
```ts
import { setupServer } from "msw/node"
import { http, HttpResponse } from "msw"
import { handlers } from "./handlers"

export const server = setupServer(...handlers)
```
**Simple — wrong** — violates: "never stubbing at the wrapper/axios layer"
```ts
// Stubbing the client wrapper so every caller silently succeeds
import { vi } from "vitest"
import { apiFetch } from "@/shared/api"

vi.spyOn(apiFetch, "get").mockResolvedValue({ data: [] })
```
Why it fails: The rule is that the transport — fetch/XHR — is mocked, so the full HTTP call path (URL routing, status codes, headers, serialization) runs for real against a fake server. Stubbing the wrapper/axios layer bypasses the actual network request entirely, so a code change that calls a wrong URL, a wrong method, or reads a differently-shaped response body still passes because the mock answers before any HTTP logic executes. The test then no longer proves the component can talk to the API — it proves the component can talk to a hand-made stub.
**Complex — right**
```ts
// ui/src/test/handlers.ts — shared, reused by both node server and browser worker
import { http, HttpResponse } from "msw"

export const handlers = [
  http.get("/api/suppliers", () =>
    HttpResponse.json([{ id: 1, name: "Acme Steel", response_time_days: 6 }]),
  ),
  http.post("/api/quotes", () =>
    HttpResponse.json({ id: 42, status: "draft" }, { status: 201 }),
  ),
]
```
```ts
// ui/src/test/server.ts — node-based Vitest server
import { setupServer } from "msw/node"
import { handlers } from "./handlers"

export const server = setupServer(...handlers)
```
```ts
// SupplierList.test.tsx — component exercises the real fetch path
import { render, screen, waitFor } from "@testing-library/react"
import { SupplierList } from "@/features/suppliers/SupplierList"

test("renders suppliers fetched over HTTP", async () => {
  render(<SupplierList />)
  expect(await screen.findByRole("listitem", { name: /Acme Steel/ })).toBeInTheDocument()
})
```
**Complex — wrong**
```ts
import { render, screen } from "@testing-library/react"
import { vi } from "vitest"
import { api } from "@/shared/api/axios"     // axios instance

vi.spyOn(api, "get").mockResolvedValue({ data: [{ id: 1, name: "Acme" }] })

test("renders suppliers", async () => {
  render(<SupplierList />)
  expect(await screen.findByText("Acme")).toBeInTheDocument()
})
```
Why it fails: Mocking the axios instance at `ui/src/shared/api/axios` short-circuits the real HTTP layer the rule requires mocking. If the component were refactored to call `/api/v2/suppliers` or to use `fetch`, the stub still answers with the same `{ data: [...] }` shape and the test stays green — even though the real request would 404 or differ. MSW's `setupServer` instead intercepts at the transport, so the component's actual `fetch`/XHR runs against the mocked handler and a wrong URL genuinely fails the test.

### §2 — Define handlers with http.get/http.post returning HttpResponse.json(), and reuse the same handlers array across server and worker setups.
**Simple — right**
```ts
import { http, HttpResponse } from "msw"

export const handlers = [
  http.get("/api/clients", () => HttpResponse.json([{ id: 1 }])),
  http.post("/api/clients", () => HttpResponse.json({ id: 2 }, { status: 201 })),
]
```
**Simple — wrong** — violates: "reuse the same handlers array across server and worker setups"
```ts
// handlers.ts (server only)
export const serverHandlers = [http.get("/api/clients", () => HttpResponse.json([...]))]

// handlers-worker.ts (duplicated, drifting slowly)
export const workerHandlers = [http.get("/api/clients", () => HttpResponse.json([...different shape]))]
```
Why it fails: The rule demands one source of truth for handlers so a browser-integration worker and the node test server agree on the API contract. Maintaining two copies invites drift — the worker is fixed while the test server stays stale, so interactive debugging passes against a different API shape than the CI node tests, and a request the worker handles correctly 500s in Vitest. A single exported `handlers` array spread into both `setupServer(...handlers)` and `setupWorker(...handlers)` removes that divergence.
**Complex — right**
```ts
// ui/src/test/handlers.ts — one array, consumed by node server AND browser worker
import { http, HttpResponse } from "msw"

export const handlers = [
  http.get("/api/invoices", () =>
    HttpResponse.json([
      { id: 7, number: "INV-2026-001", status: "open", amount: "1250.00" },
    ]),
  ),
  http.post("/api/invoices/7/pay", () =>
    HttpResponse.json({ status: "paid" }),
  ),
]
```
```ts
// ui/src/test/server.ts
import { setupServer } from "msw/node"
import { handlers } from "./handlers"
export const server = setupServer(...handlers)
```
```ts
// ui/src/mocks/browser.ts — reuses the SAME array for manual/interactive debugging
import { setupWorker } from "msw/browser"
import { handlers } from "@/test/handlers"
export const worker = setupWorker(...handlers)
```
**Complex — wrong**
```ts
// ui/src/test/server.ts
import { setupServer } from "msw/node"
import { http, HttpResponse } from "msw"

export const server = setupServer(
  http.get("/api/invoices", () =>
    HttpResponse.json([{ id: 7, number: "INV-2026-001", status: "open" }]),
  ),
)

// ui/src/mocks/browser.ts — separate, hand-rolled copy
import { setupWorker } from "msw/browser"
import { http, HttpResponse } from "msw"

export const worker = setupWorker(
  http.get("/api/invoices", () =>
    HttpResponse.json([{ id: 7, number: "INV-2026-002", status: "paid" }]),
  ),
)
```
Why it fails: The two handler arrays duplicated the `/api/invoices` contract but drifted — the worker returns `paid`/`INV-2026-002` while the node server returns `open`/`INV-2026-001`. A test asserting `status: "open"` passes under the node server yet the exact same flow behaves differently in the browser worker, so the CI node suite and interactive debugging disagree on what the API returns. Spreading the shared `handlers` array into both removes the drift by construction.

### §3 — Wire the server lifecycle in a setup file — beforeAll server.listen(), afterEach server.resetHandlers(), afterAll server.close() — so per-test handler overrides never leak into the next test.
**Simple — right**
```ts
import { beforeAll, afterEach, afterAll } from "vitest"
import { server } from "./server"

beforeAll(() => server.listen())
afterEach(() => server.resetHandlers())
afterAll(() => server.close())
```
**Simple — wrong** — violates: "per-test handler overrides never leak into the next test"
```ts
import { beforeAll } from "vitest"
import { server } from "./server"

beforeAll(() => server.listen())
// no resetHandlers after each test, no server.close()
```
Why it fails: Lifelong handlers added for one test (via `server.use(http.get("/api/x", () => ...))`) stay mounted for every later test in the file, so a test that expects a 404 or a different payload silently receives the earlier override. The lifecycle order also matters: `resetHandlers()` after `beforeEach`-style test pause would clear the overrides before the test that set them; the mandated sequence listens once, resets to the base `handlers` after each test, and closes the server so Vitest can exit cleanly without hanging sockets.
**Complex — right**
```ts
// ui/src/test/setup.ts — network section of the global Vitest setup file
import { beforeAll, afterEach, afterAll } from "vitest"
import { server } from "./server"

beforeAll(() => server.listen({ onUnhandledRequest: "error" }))
afterEach(() => server.resetHandlers())
afterAll(() => server.close())
```
```ts
// Invoices.test.tsx — a one-off 404 override confined to its own test
import { server } from "@/test/server"
import { http, HttpResponse } from "msw"

test("shows a message when invoice 404s", async () => {
  server.use(
    http.get("/api/invoices/999", () => HttpResponse.json({ error: "not found" }, { status: 404 })),
  )
  render(<InvoiceDetail invoiceId={999} />)
  expect(await screen.findByText(/not found/i)).toBeInTheDocument()
})
```
**Complex — wrong**
```ts
// ui/src/test/setup.ts
import { beforeAll } from "vitest"
import { server } from "./server"

beforeAll(() => server.listen())
// missing afterEach(server.resetHandlers) and afterAll(server.close)
```
```ts
// Invoices.test.tsx — override leaks to every test after this one
test("shows a message when invoice 404s", async () => {
  server.use(
    http.get("/api/invoices/999", () => HttpResponse.json({ error: "not found" }, { status: 404 })),
  )
  render(<InvoiceDetail invoiceId={999} />)
  expect(await screen.findByText(/not found/i)).toBeInTheDocument()
})

test("lists open invoices", async () => {
  render(<InvoiceList />)
  // FAILS (flaky): the /api/invoices/999 override is unrelated, but any
  // un-reset override from the prior test is still answering requests.
  expect(await screen.findByRole("listitem", { name: /INV-2026-002/ })).toBeInTheDocument()
})
```
Why it fails: Without `afterEach(() => server.resetHandlers())`, the `/api/invoices/999` override mounted with `server.use` in the first test is still active for the second test, so its requests resolve against a stale handler instead of the base `handlers`. Test ordering and unhandled-request noise then produce state-dependent, flaky results; the wrong variant also omits `server.close()`, leaving the mock server listening after the suite and risking hangs or an unclean Vitest exit.

### §4 — Mock GraphQL through the graphql namespace and WebSocket/SSE via the ws/sse namespaces rather than hand-rolling responses as HTTP JSON fixtures.
**Simple — right**
```ts
import { graphql, HttpResponse } from "msw"

export const handlers = [
  graphql.query("GetSupplier", () =>
    HttpResponse.json({
      data: { supplier: { id: 1, name: "Acme" } },
    }),
  ),
]
```
**Simple — wrong** — violates: "rather than hand-rolling responses as HTTP JSON fixtures"
```ts
// Faking GraphQL over plain HTTP, bypassing the graphql namespace
import { http, HttpResponse } from "msw"

export const handlers = [
  http.post("https://api.quotery.io/graphql", () =>
    HttpResponse.json({ data: { supplier: { id: 1, name: "Acme" } } }),
  ),
]
```
Why it fails: Hand-rolling GraphQL as a generic HTTP POST matches any query posted to that endpoint with the same canned body, so it cannot route by operation name or shape. The `graphql` namespace matches on the queried operation (`graphql.query("GetSupplier")`) and returns the correct `data`/`errors` envelope for that mutation or query, so a component that actually fires a different operation (or expects the standard GraphQL error shape) is tested faithfully. The HTTP-fake variant silently passes the wrong operation.
**Complex — right**
```ts
// ui/src/test/handlers.ts — GraphQL + WebSocket via the dedicated namespaces
import { graphql } from "msw"
import { ws } from "msw/lib/http"

export const handlers = [
  graphql.query("GetQuote", (_req, res, ctx) =>
    ctx.data({ quote: { id: 42, status: "draft" } }),
  ),
  graphql.mutation("ApproveQuote", (_req, res, ctx) =>
    ctx.data({ quote: { id: 42, status: "approved" } }),
  ),
]
```
```ts
// QuoteFeed.tsx — consumes a WebSocket stream for live quote status updates
useEffect(() => {
  const socket = new WebSocket("wss://api.quotery.io/quotes/live")
  socket.onmessage = (e) => setQuote(JSON.parse(e.data))
  return () => socket.close()
}, [])
```
```ts
// QuoteFeed.test.tsx — assert against the ws namespace, not a fake HTTP endpoint
import { screen } from "@testing-library/react"
import { ws } from "msw/lib/http"

test("updates the quote status from a WebSocket message", async () => {
  const client = await ws
    .connect("wss://api.quotery.io/quotes/live")
    .then(({ connection }) => connection)

  render(<QuoteFeed />)
  client.send(JSON.stringify({ id: 42, status: "paid" }))

  expect(await screen.findByText(/paid/i)).toBeInTheDocument()
})
```
**Complex — wrong**
```ts
// ui/src/test/handlers.ts — WebSocket faked as an HTTP POST fixture
import { http, HttpResponse } from "msw"

export const handlers = [
  http.post("/api/ws-proxy", () =>
    HttpResponse.json({ id: 42, status: "paid" }),
  ),
]
```
```ts
// QuoteFeed.tsx — component still opens a real WebSocket to a different endpoint
const socket = new WebSocket("wss://api.quotery.io/quotes/live")
```
Why it fails: The component opens a real `WebSocket` to `wss://api.quotery.io/quotes/live`, but the mock answered an HTTP POST to `/api/ws-proxy` that no code ever calls — so the component's `onmessage` handler never fires and the "paid" status never renders. The `ws` namespace intercepts the actual socket connection and lets the test drive real `send`/message events against the component. Faking WebSocket/SSE as HTTP JSON fixtures decouples the mock from the transport the component really uses, so live-path logic goes untested.
