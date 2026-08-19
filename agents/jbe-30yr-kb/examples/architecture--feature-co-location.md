# jbe-30yr examples — architecture.md § feature-co-location

Rules §1-6 of the "Feature Co-location (components/hooks/api/types per feature)" section. Complex examples use the real Quotery stack (React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5) and cite real files under `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui` or `/landing_page` where the rule maps to existing code.

### §1 — Group the files a feature needs (components, hooks, api, types, utils) inside a single feature folder so related code ships and reads together
**Simple — right**
```ts
// features/billing/
//   api.ts            — feature's server calls
//   hooks.ts          — feature's queries/mutations
//   types.ts          — feature's domain types
//   components/invoice-card.tsx
//   utils/format-invoice.ts
```
All the `billing` code ships under `features/billing`, so the feature reads as one unit and ships together.
**Simple — wrong**
```ts
// src/api/billing.ts          — billing requests scattered to a global api/
// src/hooks/use-billing.ts    — billing hooks scattered to a global hooks/
// src/components/InvoiceCard.tsx — billing UI in a global components/
// src/types/billing.ts        — billing types in a global types/
```
Why it fails: by §1, the files a feature needs must live inside a single feature folder. Flattening them into unrelated global `api/`, `hooks/`, `components/`, `types/` folders means a change to `billing` touches four scattered trees; the feature's related code neither ships together nor reads together. A reviewer cannot see what `billing` needs in one place, and the folder list can no longer answer "which features exist and what does each contain?" — the exact problem co-location exists to solve.
**Complex — right**
Real project code — the `insights` feature (`ui/src/features/insights/`) ships components, hooks, api and types all under one feature folder:
```txt
src/features/insights/
  components/                       # ai-sidebar, widget-card, canvas-grid, …
  utils/                            # metric-completions, filter-expression-completions
  api.ts                            # server calls (src/features/insights/api.ts)
  hooks.ts                          # queries/mutations (src/features/insights/hooks.ts)
  types.ts                          # domain types (src/features/insights/types.ts)
  use-insights-identity.ts          # feature-specific singleton hook
```
Each of these lives under `features/insights`, never in a global `src/hooks` or `src/api`. The feature's related code reads and ships together — the `api.ts`, `hooks.ts` and `types.ts` at the feature root are co-located beside their components.
**Complex — wrong**
Real project code at `ui/src/features/insights/components/ai-sidebar.tsx:11` imports only its own leaf hook (correct), but a cross-feature scatter throws the §1 grouping away — e.g. pulling billing data into insights as `import { useBillingSummary } from "@/features/billing"` (see §4). The scatter adds a second co-location home:
```tsx
// hypothetical break of §1 in ui/src/features/insights/
import { useBillingSummary } from "@/features/billing/hooks" // billing logic now consumed by a second feature
```
Why it fails: the moment one feature consumes another's internals, the receiver's file set is no longer self-contained under its own feature folder — `insights` now depends on `billing`'s hooks, so `insights` cannot be read or shipped independently. Per §1 the grouping is broken because the feature's true file set spans two feature folders. Shared behavior must be lifted to `src/shared/` (see §5), not imported across feature boundaries.

### §2 — Only create the subfolders a feature actually needs (api, components, hooks, stores, types, utils) rather than scaffolding all of them for every feature
**Simple — right**
```ts
// features/users/
//   api.ts            — one flat file, not a folder
//   hooks.ts
//   types.ts
//   components/user-table.tsx
```
`users` needs no `stores/`, no `utils/` and no per-type `types/` folder, so none are created.
**Simple — wrong**
```ts
// features/users/
//   api/ hooks/ stores/ types/ utils/ components/   ← all scaffolded up front
```
Why it fails: by §2, subfolders are created only when a feature actually needs them. Scaffolding `stores/`, `types/`, `utils/` folders that every feature must fill forces one-file-thick folders (a `types/` folder holding a single `index.ts`) and pushes teams to invent content to justify the structure. The empty-`types/`-folder pattern is precisely the "create the folders too eagerly" failure the rule bans; folders should appear organically as real, multi-file groupings.
**Complex — right**
Real project code — `ui/src/features/insights/` keeps `components/` and `utils/` as real folders but uses **flat files** where a folder would hold one file:
```txt
src/features/insights/
  components/   canvas-grid.tsx, ai-sidebar.tsx, widget-card.tsx, …   ← many files, folder justified
  utils/        metric-completions.ts, filter-expression-completions.ts   ← many files, folder justified
  api.ts        ← flat file — no api/ folder forced
  hooks.ts      ← flat file — no hooks/ folder forced
  types.ts      ← flat file — no types/ folder forced
```
`insights` avoided scaffolding `api/`, `hooks/` and `types/` subfolders because each would hold exactly one leaf; the flat file at the feature root is the leaner choice and matches §2.
**Complex — wrong**
Real project code at `ui/src/features/treasury/` — here `types/` and `api/` each became a one-file folder whose only member is a barrel, the scaffolding §2 warns against:
```txt
src/features/treasury/
  types/index.ts    ← folder holding exactly one barrel file
  api/index.ts      ← folder holding exactly one barrel file
```
(See §3 for the barrel problem.) Why it fails: `types/index.ts` and `api/index.ts` added two folder levels that each contain a single file, and that file is a re-export barrel. Per §2 the folders are premature scaffolding — `treasury/types.ts` and `treasury/api.ts` flat files would be simpler and match the `insights` convention. The extra directory layer adds nothing and actively conflicts with the §3 no-barrel rule.

### §3 — Import files inside a feature directly by path instead of re-exporting them through barrel/index files, which hinder Vite tree-shaking
**Simple — right**
```ts
// import the leaf directly by path — the bundler resolves one module
import { InvoiceStatusBadge } from "./components/invoice-status-badge"
```
**Simple — wrong**
```ts
// barrel import — components/index.ts re-exports every component
import { InvoiceStatusBadge } from "./components"
```
Why it fails: by §3, re-exporting through a barrel/index file hinders Vite tree-shaking. The bundler must resolve the whole `components/index.ts` to reach `InvoiceStatusBadge`, forcing it to evaluate every re-exported leaf module in the barrel (and pull their editable/graph side effects along). A direct path import tells Vite exactly one module to load, so siblings stay prunable. This is the section's core: barrels defeat the per-feature tree-shaking that direct imports preserve.
**Complex — right**
Real project code at `ui/src/features/insights/components/ai-sidebar.tsx:11` — the component imports its one hook straight from the leaf module by path, skipping any barrel:
```tsx
// ai-sidebar.tsx — React 19 / TS 6
import { useAIConversation, type EditTarget } from "../hooks/use-ai-conversation"
```
Only `use-ai-conversation` (plus the `EditTarget` type) becomes a dependency; Vite tree-shakes the sibling exports. The `insights` feature has no `components/index.ts` or `hooks/index.ts` barrel (verified: `src/features/insights/` has none), so these leaf-path imports are the norm.
**Complex — wrong**
Real project code at `ui/src/features/client-portal/components/index.ts` — an actual barrel re-exporting leaf components:
```ts
// client-portal/components/index.ts — barrel re-exporting ~10 components
export { PagePlaceholder } from "./page-placeholder"
export { BrandLogo } from "./brand-logo"
export { AuthCard } from "./auth-card"
export { NoPhoto } from "./no-photo"
export { ProductCard } from "./product-card"
export { PortalHeader } from "./page-header"
export { QuantityStepper } from "./quantity-stepper"
export { ProductActions } from "./product-actions"
export { QuoteLineItem } from "./quote-line-item"
export { QuoteSummary } from "./quote-summary"
```
Why it fails: any `import { QuoteLineItem } from "../components"` forces Vite to resolve the entire barrel — every line above becomes part of the resolution graph, so the single import drags all ten sibling component modules in (and blocks pruning the eight the consumer never uses). Per §3 the barrel must be dismantled in favor of `import { QuoteLineItem } from "../components/quote-line-item"`. The same barrel pattern exists at `ui/src/features/duck-duck-deal/index.ts`, `ui/src/features/search/index.ts`, `ui/src/features/treasury/api/index.ts` and `ui/src/features/treasury/types/index.ts` — each is a §3 violation pending direct-path imports.

### §4 — Keep cross-feature imports out by composing independent features at the application level rather than importing one feature's code from another
**Simple — right**
```ts
// app level composes two independent features through the router — no feature imports another
// app/router.tsx
<Route path="/billing" element={<Billing />} />
<Route path="/invoices" element={<Invoices />} />
```
**Simple — wrong**
```ts
// features/invoices imports from features/billing — a cross-feature edge
import { useBillingSummary } from "../billing"
```
Why it fails: by §4, features must not import one another's code; composition happens at the application level (router), not inside a feature. `invoices` reaching into `billing` makes the two features coupled — a billing change can break invoices, and neither stays independently shippable or testable. The section's rule is explicit: shared functionality is lifted to `shared/` or composed by the app, never imported feature-to-feature.
**Complex — right**
Real project code — Quotery composes features at the app level and shares cross-cutting code via `shared/`. The `insights` feature imports from `@/shared/...` only, never from another `@/features/...`:
```tsx
// src/features/insights/components/canvas-grid.tsx — React 19 / TS 6
import { Dialog } from "@/shared/ui/dialog"        // shared UI, importable anywhere
import { useDebouncedValue } from "@/shared/hooks" // shared hook, importable anywhere
```
Features (`insights`, `client-portal`, `billing`, …) are wired together in `src/app/router/` and `src/app/layout/`, not inside any feature. Composition at the application/route level is exactly the §4 rule in practice.
**Complex — wrong**
Real project state at `ui/eslint.config.js:95-117` — the `import-x/no-restricted-paths` zones document that **273 pre-existing cross-feature imports** exist as of 2026-07-27, so the violation is a live, measured problem:
```ts
// eslint.config.js — the boundary rule names the exact anti-pattern
// message: "features/<feature> must not import from other features. Move shared code to src/shared/**."
```
```tsx
// symptoms of §4 breach in the current tree
import { useBillingSummary } from "@/features/billing/hooks" // invoices → billing edge
```
Why it fails: each such `@/features/<other>` import is a §4 violation — the receiver's file set now depends on another feature's internals, so it can no longer be read, shipped, or tested independently. The 273-edge backlog is exactly what the `no-restricted-paths` zones were written to catch (at `warn` today), and the rule's prescribed fix is the same as the message: lift the shared behavior to `src/shared/**` or compose at the router level, and clear the cross-feature edge.

### §5 — Enforce a unidirectional flow (shared -> features -> app) where shared parts are importable anywhere but features may only import from shared code
**Simple — right**
```ts
// shared/ui/button.tsx        ← importable anywhere (shared -> features, shared -> app)
// features/billing/x.tsx      ← may import from shared, must not import from features/* or app
// app/routes/billing.tsx      ← may import shared and features, must not be imported by them
```
**Simple — wrong**
```ts
// features/billing imports from app level — flow goes features -> app (backwards)
import { AppShell } from "../../app/layout"
// shared imports from a feature — shared -> features edge is forbidden
import { useBillingQuery } from "../features/billing"
```
Why it fails: by §5 the dependency flow is strictly `shared -> features -> app`. `features/billing` importing `app/layout` inverts the arrow (features may not depend on app). And `shared` importing from a feature breaks the very meaning of shared — a "shared" module becomes coupled to one feature, so every other consumer of `shared` now drags in the feature. Only `shared` may be imported from anywhere; features import only shared (and their own code); app imports features and shared.
**Complex — right**
Real project code — the Quotery UI models exactly this split as `app/` + `features/` + `shared/`:
```txt
src/app/      App.tsx, router/, layout/, providers/   ← app layer: wires features
src/features/ insights/, clients/, billing/, quotes/…   ← feature layer: imports shared only
src/shared/   ui/, forms/, api/, hooks/, utils/, i18n/, validation/, … ← shared: importable anywhere
```
The flow is verifiable from the tree: `shared/` (ui, api, hooks, validation, i18n) holds no `features/` import; each `features/*` tree reaches `@/shared/...` and never `@/app/...` for runtime coupling. `src/app/` composes the features through the router. This is the `shared -> features -> app` unidirectional flow §5 mandates.
**Complex — wrong**
Real project state — the 273 cross-feature edges still present in the tree (`ui/eslint.config.js:100` comment), plus a `shared` module reaching into a feature:
```tsx
// shared/forms/InvoiceForm.tsx reaches into a feature — breaks the shared -> features boundary
import { useBillingQuery } from "@/features/billing/hooks"
```
```tsx
// features/insights reaches into another feature — features A -> features B edge
import { DeliveryStatusBadge } from "@/features/delivery/components/status-badge"
```
Why it fails: per §5, `shared` may be imported anywhere but must never *import* from a feature — `shared/forms/InvoiceForm.tsx` importing `@/features/billing` couples every `InvoiceForm` consumer to the billing feature and inverts the arrow. A features-to-features edge (`insights -> delivery`) likewise breaks unidirectionality: two features are now mutually coupled and neither is independently shippable. Both cases the boundary rule (see §6) flags; both are fixed by lifting the shared concern into `src/shared/` and clearing the downward-feature dependency.

### §6 — Enforce the co-location and import-boundary rules with ESLint import/no-restricted-paths rather than relying on convention
**Simple — right**
```js
// eslint.config.js — machine-enforced boundary, features/A may not import features/B
import-x/no-restricted-paths: [
  'error',
  { zones: [{ target: './src/features/billing', from: './src/features', except: ['./billing'] }] },
]
```
**Simple — wrong**
```js
// relying on review discipline and folder naming — nothing machines the boundary
// conventions/co-location.md: "please don't import across features"
```
Why it fails: by §6, the boundary must be enforced by `import/no-restricted-paths`, not by convention. A prose doc is unenforced — it cannot stop a 273-edge regression from creeping back, and reviewers miss cross-feature imports that a zone rule would fail (or warn on) deterministically. The section's point is that co-location and import boundaries are mechanical invariants: make the linter own them so drift is caught at edit time, not discovered later in a coupling audit.
**Complex — right**
Real project code at `ui/eslint.config.js:95-117` — the Quotery UI ships the exact `import-x/no-restricted-paths` zone rule, generated per-feature from a `featureNames` list:
```js
// eslint.config.js — React 19 / Vite 8 / TS 6
'import-x/no-restricted-paths': [
  'warn',                                // ships at warn; promote to error post-decoupling
  {
    zones: featureNames.map((feature) => ({
      target: `./src/features/${feature}`,
      from: './src/features',
      except: [`./${feature}`],
      message: `features/${feature} must not import from other features. Move shared code to src/shared/**.`,
    })),
  },
],
```
Every feature gets a zone: `target` pins the feature's folder, `from` forbids any sibling feature path, `except` allows the feature's own subtree. This is §6 in production — the boundary is a lint rule, automatically applied to all 40+ feature folders, with a human-readable remediation message.
**Complex — wrong**
Real project state at `ui/eslint.config.js:100-104` — the rule exists but ships at **`warn`**, so the 273 pre-existing cross-feature imports are logged, not blocked:
```js
// eslint.config.js — the honesty comment accompanying the zones
'warn',
// 273 pre-existing cross-feature imports exist today (measured 2026-07-27),
// so this ships at "warn"; promote to "error" after a dedicated decoupling round removes the backlog.
```
Why it fails: `warn` status makes the §4/§5 boundary advisory — new cross-feature imports and barrels continue to land undefeated, since a warning does not fail CI or block the edit, and the 273-edge backlog is served from memory rather than machine-blocked. Per §6 the rule both exists and must *enforce*: it should be `error` (or fail-CI at `warn`) so a developer cannot merge a new cross-feature import, and the action-item is the one the comment names — decouple the backlog, then promote the zone to `error`. Until then the boundary is convention-in-code, still short of the enforcement the rule demands.
