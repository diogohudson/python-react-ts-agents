# jbe-30yr examples — architecture.md § feature-structure

### §1 — Model the source tree as app/ + features/ + shared/, with shared components, hooks, lib, types and utils reused across features (from bulletproof-react)

**Simple — right**
```
src/
├── app/        # app-level wiring: router, providers, layout
├── features/   # one folder per feature (quotes, clients, inventory…)
└── shared/     # reusable: components, hooks, lib, types, utils
```
**Simple — wrong** — violates: "Model the source tree as app/ + features/ + shared/"
```
src/
├── components/   # every leaf dumped flat here
├── hooks/
├── pages/        # "screens" divorced from the feature that owns them
└── services/     # nothing reusable is separated from feature-lite code
```
Why it fails: A flat pile conflates the three responsibilities the rule demands be separable. Reusable pieces (shared/) and feature-locked pieces (features/) are mixed together, so nothing can be confidently imported *across* features without dragging in feature-specific code, and there is no app/ layer that specifies how the pieces compose.

**Complex — right**
The quotery repo already models this. `ui/src/app/` holds the router + providers, `ui/src/features/` holds one folder per feature (`quotes`, `clients`, `products`…), and reusable cross-feature infrastructure lives under `ui/src/shared/` (`shared/api`, `shared/forms`, `shared/hooks`, `shared/ui`):
```
ui/src/app/router/index.tsx        # app-level route wiring
ui/src/app/providers/auth-provider.tsx
ui/src/features/quotes/pages, components, hooks, api.ts, types.ts
ui/src/features/clients/pages, components, hooks, api.ts, types.ts
ui/src/shared/api/client.ts        # axios instance reused by every feature
ui/src/shared/ui, shared/forms, shared/hooks, shared/lib, shared/validation
```
Real evidence: `ui/src/shared/api/client.ts` exports the axios `api` instance that `ui/src/features/quotes/api.ts` imports (`import { api } from "@/shared/api/client"`), and `ui/src/app/router/index.tsx` lazy-imports page components from `@/features/*/pages/*`.

**Complex — wrong**
```
ui/src/
├── views/QuotesView.tsx, ClientsView.tsx, ProductsView.tsx   # pages flat, no owning feature
├── components/QuoteTable.tsx, ClientForm.tsx                # session-tight UI dumped globally
├── hooks/useQuoteList.ts, useClientList.ts                 # equally global, no owner
└── api.ts                                                  # one giant API surface
```
Why it fails: There is no `features/` boundary, so "which code belongs to which feature" is unanswerable and nothing is reusable-by-construction. `components/QuoteTable.tsx` and `hooks/useQuoteList.ts` are global but only meaningful to the quotes feature, so cross-feature code (e.g. an invoice screen) can import them accidentally, entangling features. The single flat `api.ts` also forces every feature to share one namespace instead of keeping feature-locked calls local.

### §2 — Keep the bulk of feature logic inside the features folder so feature-specific code does not leak into the shared/global namespace

**Simple — right**
```
src/features/checkout/
├── components/CheckoutSummary.tsx
├── hooks/useCheckoutTotals.ts
├── api.ts          # ONLY checkout endpoints
├── types.ts        # ONLY checkout types
└── pages/CheckoutPage.tsx
```
**Simple — wrong** — violates: "Keep the bulk of feature logic inside the features folder so feature-specific code does not leak into the shared/global namespace"
```
src/features/checkout/
└── pages/CheckoutPage.tsx     # a thin shell
src/shared/hooks/useCheckoutTotals.ts   # checkout logic in shared/
src/shared/components/CheckoutSummary.tsx
src/global/checkout-api.ts
```
Why it fails: Checkout-specific hooks, components and API calls are hoisted into the shared/global namespace, so they look "reusable" and "generic" when they are not. Other features can reach them by accident, and the checkout feature is now impossible to reason about or delete as a unit because its logic is scattered outside the feature folder.

**Complex — right**
The quotery `quotes` feature keeps its feature-locked logic inside `ui/src/features/quotes/`: the API calls (`api.ts`), the types (`types.ts`), the hooks (`hooks.ts`), the pages (`pages/`) and the components (`components/`) all live inside the feature folder. Only the single axios client is pulled into shared:
```
ui/src/features/quotes/
├── api.ts              # getQuotes(), getQuote(id), createQuote… (feature-locked)
├── types.ts            # Quote, QuoteItem, QuoteSummary… (feature-locked)
├── hooks.ts            # useQuotesList, useQuoteDetail (feature-locked)
├── components/         # QuoteTable, QuoteItemRow…
└── pages/              # quotes-list, quote-detail, quote-new…
```
Real evidence: `ui/src/features/quotes/api.ts` imports the shared axios instance, but the endpoint calls themselves live there — the quotes feature's logic is inside the quotes folder, not in `shared/`.

**Complex — wrong**
```
ui/src/features/inventory/components/StockLevels.tsx
ui/src/shared/hooks/useWarehouseStock.ts    # inventory-only logic leaked to shared/
ui/src/shared/components/StockStatusBadge.tsx
ui/src/shared/global/inventory-api.ts       # inventory endpoints in a global module
```
Why it fails: Pure inventory logic (stock queries, warehouse endpoints, stock badges) is hoisted into `shared/`, so the "shared" module now genuinely means "everything, including feature-tight code." Any feature can import `useWarehouseStock` by mistake, the inventory feature's boundaries dissolve, and future refactors of the inventory flow require touching `shared/` — the exact leak the rule forbids. Feature logic belongs in `features/inventory/`.

### §3 — Pull out a top-level shared api/ module only when many features genuinely reuse the same API calls

**Simple — right**
```
// shared/api/client.ts — ONE shared instance, reused by every feature
export const api = axios.create({ baseURL: import.meta.env.VITE_API_BASE_URL, withCredentials: true });
```
Features import it and define their own endpoints locally:
```
// features/quotes/api.ts
import { api } from "@/shared/api/client";
export const getQuotes = () => api.get("/api/quotes/");
```
**Simple — wrong** — violates: "Pull out a top-level shared api/ module only when many features genuinely reuse the same API calls"
```
// shared/api/quotes.ts   <-- one shared module per feature
export const getQuotes = () => api.get("/api/quotes/");

// shared/api/clients.ts
export const getClients = () => api.get("/api/clients/");
```
Why it fails: A *shared api/ module* only earns its place when many features genuinely reuse the same calls. Here `shared/api/quotes.ts` is reused by exactly one feature — the quotes feature — so it belongs in `features/quotes/api.ts`. Hoisting it to shared/ moves feature-locked code into the global namespace and forces other features to import across the boundary for no reuse payoff.

**Complex — right**
The quotery repo follows this precisely. `ui/src/shared/api/` contains the one genuinely-multi-feature piece — the axios `client` (plus shared `errors.ts` and tests) — because every feature's calls ride the same instance. The feature-specific endpoints stay in each feature:
```
ui/src/shared/api/client.ts     # axios instance + interceptors (401 refresh, timezone) — reused by all features
ui/src/shared/api/errors.ts     # AppError — reused by all features
ui/src/features/quotes/api.ts   # getQuotes/getQuote/createQuote — feature-locked
ui/src/features/inventory/api.ts
```
Real evidence: `ui/src/features/quotes/api.ts` does `import { api } from "@/shared/api/client"` then defines quotes-only calls locally — only the shared transport lives in `shared/api`.

**Complex — wrong**
```
// ui/src/shared/api/quotes.ts  — the quotes calls hoisted into shared
export const getQuotes = () => api.get("/api/quotes/");
export const getQuote = (id: string) => api.get(`/api/quotes/${id}/`);

// features/quotes/api.ts  — now just re-exporting shared
export { getQuotes, getQuote } from "@/shared/api/quotes";
```
Why it fails: The quotes endpoints are used by exactly one feature — no genuine multi-feature reuse — so the shared api/ module is a premature generalization. Every new feature (clients, inventory) would repeat the same hoist-and-re-export dance, blowing up `shared/api/` into a mirror of all feature traffic, instead of keeping only the truly-cross-feature transport (`client.ts`) there and the feature-locked calls in `features/<name>/api.ts`.

### §4 — Compose distinct features at the application/route level through the router instead of wiring them together inside feature code

**Simple — right**
```
// app/router.tsx — the ONLY place two pages are linked
createBrowserRouter([
  { path: "/checkout", element: <CheckoutPage /> },
  { path: "/order/:id", element: <OrderDetailPage /> },
]);
// features never import each other's pages/apis
```
**Simple — wrong** — violates: "Compose distinct features at the application/route level through the router instead of wiring them together inside feature code"
```
// features/checkout/pages/CheckoutPage.tsx
import { OrderSummary } from "@/features/orders/components/OrderSummary";
import { useOrderTracker } from "@/features/orders/hooks/useOrderTracker";

export function CheckoutPage() {
  const { track } = useOrderTracker();   // checkout imports from the orders feature
  return <OrderSummary track={track} />;
}
```
Why it fails: One feature (checkout) imports another feature's (orders) internals directly. That couples their lifecycles — a refactor of orders breaks checkout, features can no longer be loaded, tested, or removed independently, and tree-shaking/splitting at the router level no longer works. The two screens should be linked only as routes, not by one feature importing the other's code.

**Complex — right**
The quotery router composes every feature at the application level, never from inside a feature. `ui/src/app/router/index.tsx` lazy-imports each page from its feature and mounts them on React Router paths — feature files are not imported by other features:
```
// ui/src/app/router/index.tsx (abridged)
const QuotesListPage = lazy(() => import("@/features/quotes/pages/quotes-list"));
const QuoteDetailPage = lazy(() => import("@/features/quotes/pages/quote-detail"));
const ClientsListPage = lazy(() => import("@/features/clients/pages/list"));

createBrowserRouter([
  { path: paths.quotes.list, element: <QuotesListPage /> },
  { path: paths.quotes.detail, element: <QuoteDetailPage /> },
  { path: paths.clients.list, element: <ClientsListPage /> },
  // … every feature composed here, at the route level
]);
```
Real evidence: `ui/src/app/router/index.tsx:18-24` lazy-imports `@/features/auth/pages/*`, `@/features/portal/pages/portal`, and `ui/src/app/router/index.tsx:33-37` lazy-imports `@/features/quotes/pages/*` — features are pulled together by the router, not by each other.

**Complex — wrong**
```
// ui/src/features/client-portal/pages/PortalDashboard.tsx
import { QuoteStatusBadge } from "@/features/quotes/components/QuoteStatusBadge";
import { useQuoteList } from "@/features/quotes/hooks/useQuoteList";
import { getClients } from "@/features/clients/api";

export function PortalDashboard() {
  const { data: quotes } = useQuoteList();              // cross-feature hook
  const clients = await getClients();                   // cross-feature api call
  return quotes.map((q) => <QuoteStatusBadge q={q} />); // cross-feature component
}
```
Why it fails: The portal feature reaches straight into `@/features/quotes/*` and `@/features/clients/*` for hooks, components and API calls that only the feature (and its router entry) should own. This wires distinct features together inside feature code: the portal route can no longer be mounted, code-split or unit-tested without also loading the quotes and clients feature graphs, and those features cannot evolve or be removed independently. Composition belongs in `app/router/index.tsx` (e.g. the portal route fetching from the shared transport and reusing only genuinely shared UI), not inside the portal feature importing other features.
