# jbe-30yr examples — typescript.md § type-vs-interface

Rules covered: §1–§6 of the **Type vs Interface** section of `typescript.md`.

---

### §1 — Declare object shapes you own or expose publicly with the `interface` keyword, because interfaces produce terser error messages than type aliases for structural mismatches.

**Simple — right**
```ts
// Public API contract — interface gives the tightest mismatch errors downstream.
export interface CreateUserPayload {
  id: string
  email: string
}

function register(payload: CreateUserPayload): void {
  // ...
}
```
**Simple — wrong** — violates: "Declare object shapes you own or expose publicly with the `interface` keyword, because interfaces produce terser error messages than type aliases for structural mismatches."
```ts
export type CreateUserPayload = {
  id: string
  email: string
}
```
Why it fails: `type` aliases and `interface` are structurally interchangeable, but when a consumer passes an object that misses one field, an `interface` reports the mismatch against the named declaration (`Property 'email' is missing in type … but required in type 'CreateUserPayload'`). A `type` alias instead spills a fully-expanded object literal into several error lines, so the message is noisier and harder to read for a shape that is your public surface.
**Complex — right**
```ts
// ui/src/features/insights/api.ts:146 — public query-contract built with interface.
export interface ExecuteBoardParams {
  sortBy?: string
  sortDir?: string
  page?: number
  pageSize?: number
}

export async function executeBoard(
  id: string,
  params?: ExecuteBoardParams,
): Promise<ExecuteResult> {
  const qs = new URLSearchParams()
  if (params?.page !== undefined) qs.set("page", String(params.page))
  // ...
  const { data } = await api.post<ExecuteResult>(url)
  return data
}
```
**Complex — wrong** — violates: "Declare object shapes you own or expose publicly with the `interface` keyword"
```ts
// Same shape expressed as a type alias — API surface error messages get verbose.
export type ExecuteBoardParams = {
  sortBy?: string
  sortDir?: string
  page?: number
  pageSize?: number
}
```
Why it fails: `ExecuteBoardParams` bounds a public `executeBoard(id, params)` endpoint that any caller in `ui/src/features/insights/` reaches. Once it is a `type` alias, a caller passing `{ sortBy: "date" }` with a missing `sortDir` yields a multi-line expanded-object diagnostic instead of one terse line tied to the named interface (`ExecuteBoardParams`), degrading exactly the DX §1 exists to preserve at the module boundary.

---

### §2 — Use `interface` whenever you need declaration merging — an open shape another file can augment — since interfaces are open and mergeable, while type aliases are closed.

**Simple — right**
```ts
// Third-party / cross-file augmentation needs an open, mergeable shape.
interface Window {
  __QUOTERY_ANALYTICS__?: { enabled: boolean }
}

// Elsewhere (another file) merges additional members:
interface Window {
  __QUOTERY_BOOT__?: boolean
}
```
**Simple — wrong** — violates: "Use `interface` whenever you need declaration merging — an open shape another file can augment — since interfaces are open and mergeable, while type aliases are closed."
```ts
type Window = { __QUOTERY_BOOT__?: boolean } // Cannot redeclare 'Window'.
```
Why it fails: a `type` alias cannot merge. The second block attempts to redeclare `Window` and the compiler rejects it with `Cannot redeclare block-scoped variable 'Window'` — exactly the open/closed distinction §2 draws: interfaces merge across files, type aliases are closed and shadow/conflict instead of augmenting.
**Complex — right**
```ts
// Real pattern: augmenting a context value or a global registry from another file.
// File A — ui/src/app/portal/PortalAuthProvider.tsx
interface PortalAuthContextValue {
  portal: PortalResolveResponse | null
  signOut: () => Promise<void>
}

// File B — feature slice needing to extend the same context surface.
declare module "react" {
  interface CSSProperties {
    WebkitLineClamp?: number
  }
}
```
**Complex — wrong** — violates: "Use `interface` whenever you need declaration merging"
```ts
// Trying to extend a shared surface with a closed type alias.
export type PortalAuthContextValue = {
  portal: PortalResolveResponse | null
  signOut: () => Promise<void>
}

export type PortalAuthContextValue = { extra: boolean } // Cannot redeclare 'PortalAuthContextValue'.
```
Why it fails: the second `type PortalAuthContextValue` is a redeclaration error, so a feature slice cannot augment an API context shape owned by another module. With `interface` (as `PortalAuthContextValue` is declared in `PortalAuthProvider.tsx`), unrelated files can merge additional members without touching the owner — the whole point of §2's open/closed rule.

---

### §3 — Use type aliases (not interfaces) for unions, intersections, primitives, tuples, and mapped types; interfaces cannot express non-object-shape types like `type Status = 'draft' | 'sent'`.

**Simple — right**
```ts
type Status = "draft" | "sent"
type Coordinates = [number, number]
type Id = string
type Lookup = Map<string, number>
```
**Simple — wrong** — violates: "Use type aliases (not interfaces) for unions, intersections, primitives, tuples, and mapped types; interfaces cannot express non-object-shape types like `type Status = 'draft' | 'sent'`."
```ts
interface Status extends Array<"draft" | "sent"> {}
```
Why it fails: an `interface` can only declare an object shape; it can never be a primitive or a union. `interface … extends Array<…>` produces the error "An interface can only extend an object type or intersection of object types with statically known members", which is exactly §3's justification: unions/tuples/primitives have no valid `interface` form.
**Complex — right**
```ts
// Real union literals — ui/src/features/clients/types.ts:65 and insights/types.ts:6.
export type ClientActivityKind = "quote" | "delivery_note" | "return_note"

export type VizType =
  | "bar_chart"
  | "line_chart"
  | "funnel"
  | "fluxogram"
  | "number_card"
  | "table"
  | "pivot_table"

// Real mapped/utility composition.
export type QueryKey = readonly unknown[]  // ui/src/app/providers/query-defaults.ts:14
```
**Complex — wrong** — violates: "Use type aliases (not interfaces) for unions, intersections, primitives, tuples, and mapped types"
```ts
// Attempting an interface for a literal union of chart kinds.
interface VizType extends "bar_chart" | "table" {}
```
Why it fails: `VizType` is a closed literal union that a `type` alias handles naturally and that `insights/types.ts:6` relies on for a switchable renderer. Re-writing it as `interface … extends …` is invalid syntax in both `VizType` and `ClientActivityKind`, because interfaces cannot be unions — the compiler reports the extends clause is not an object type. Only a `type` alias can model each variant, so §3 holds.

---

### §4 — Extend object types that cross alias/interface boundaries with `&` intersections on type aliases and `extends` on interfaces, matching the keyword to the kind you are extending.

**Simple — right**
```ts
// Extending an interface -> extends. Extending/wrapping shapes on a type -> &.
interface BaseDoc { id: string }
interface QuoteDoc extends BaseDoc { total: number }

type BaseDocT = { id: string }
type QuoteDocT = BaseDocT & { total: number }
```
**Simple — wrong** — violates: "Extend object types that cross alias/interface boundaries with `&` intersections on type aliases and `extends` on interfaces, matching the keyword to the kind you are extending."
```ts
interface QuoteDocT extends BaseDocT { total: number }
// Error: an interface can only extend an object type with statically known members.
```
Why it fails: when the base is a `type` alias, `interface X extends BaseT` is a "Cannot extend an interface with a type alias" compile error (`Target requires 0 element(s) but source may have fewer` arises for mapped/tuple bases too). §4's rule is: the extend keyword must match the base kind — `extends` only for an interface base, `&` for a type-alias base.
**Complex — right**
```ts
// Real boundary-crossing composition in the project stack.
// Base contract is an interface (server DTO); the UI adds computed members on top.
export interface PortalResponse { flow: "pending" | "accepted" | "expired" }
export type PortalResponseWithState = PortalResponse & { resolvedAt: string | null }
```
**Complex — wrong** — violates: "match the keyword to the kind you are extending"
```ts
// Wrapping an interface-typed DTO in another interface that is NOT a pure object shape.
export interface PortalResponseWithState extends PortalResponse {
  resolvedAt: string | null
}
export type Variant = { flow: string } | { id: string }
export interface Expanded extends Variant {} // interface cannot extend a union type.
```
Why it fails: the final `interface Expanded extends Variant` tries to extend a union (`Variant`), which interfaces cannot do — the compiler reports "An interface can only extend an object type or intersection of object types with statically known members." The `&` intersection on a `type` alias is the only legal way to compose with a union/alias base, matching §4's "match the keyword to the kind."

---

### §5 — Treat `type` and `interface` as structurally interchangeable, because TypeScript is structural and a value typed with one can be assigned to the other.

**Simple — right**
```ts
interface Person { name: string; age: number }
type Human = { name: string; age: number }

const p: Person = { name: "Ana", age: 30 }
const h: Human = p   // OK — structurally identical.
```
**Simple — wrong** — violates: "Treat `type` and `interface` as structurally interchangeable"
```ts
interface Person { name: string }
type Human = { name: string; age: number }

const p: Person = { name: "Ana" }
const h: Human = p   // Error: property 'age' is missing in type 'Person'.
```
Why it fails: interchangeability is structural — it only holds when the shapes actually match. Assigning a `Person` lacking `age` to a `Human` that requires it fails the structural check. This is not a "type vs interface" problem; §5 means they are interchangeable *given equal shape*, not that mismatched shapes coerce.
**Complex — right**
```ts
// Real interchangeability: same DTO declared two ways, assigned across the app.
// ui/src/features/insights/api.ts:212 — interface
export interface SqlResult {
  columns: string[]
  rows: unknown[][]
}

// Elsewhere the same shape arrives as a type alias derived from the schema.
export type SqlResultAlt = { columns: string[]; rows: unknown[][] }

function render(sql: SqlResult): void {
  // render columns + rows
}
declare const other: SqlResultAlt
render(other) // OK — structurally identical.
```
**Complex — wrong** — violates: "a value typed with one can be assigned to the other" (structural, not nominal)
```ts
export interface SqlResult { columns: string[]; rows: unknown[][] }

declare const bad: { columns: string[]; rows: unknown[][] | undefined }
function render(sql: SqlResult): void { /* ... */ }
render(bad)  // Error: 'rows' is optional/possibly undefined here.
```
Why it fails: `bad` widens `rows` to `unknown[][] | undefined`, so it is *not* structurally assignable to `SqlResult` whose `rows` is always present. §5's interchangeability is pure structural typing: introduce an optional/`| undefined` field and the assignment breaks regardless of which keyword declared the type. It is positional shape equality, not a free pass.

---

### §6 — Default to `interface` for object types you fully control and never merge, and reach for `type` only for constructs interfaces cannot express.

**Simple — right**
```ts
// Owned, non-mergeable object shape -> interface (the default).
interface Snackbar { message: string; tone: "success" | "error" }

// Non-object construct -> type (the exception).
type Breadcrumb = { label: string; href?: string }[]
```
**Simple — wrong** — violates: "Default to `interface` for object types you fully control and never merge, and reach for `type` only for constructs interfaces cannot express."
```ts
type Snackbar = { message: string; tone: "success" | "error" }
```
Why it fails: `Snackbar` is a plain, owned object shape that is never merged and needs no union/tuple/mapped feature — exactly the case §6 says should be an `interface` by default. Declaring it as a `type` alias needlessly gives up the terser error messages of §1 with no compensating capability, so it flouts the documented default.
**Complex — right**
```ts
// Owned DTO -> interface default; only truly non-object constructs take type.
export interface CalculatedMetric {
  name: string
  formula: string
  format: "integer" | "currency" | "percentage" | "decimal" | "days"
}  // ui/src/features/insights/types.ts:17

export type MetricFormats = Record<string, string>  // index-signature utility -> type.
```
**Complex — wrong** — violates: "Default to `interface` … reach for `type` only for constructs interfaces cannot express."
```ts
export type CalculatedMetric = {
  name: string
  formula: string
  format: "integer" | "currency" | "percentage" | "decimal" | "days"
}
```
Why it fails: `CalculatedMetric` is a fully-controlled, non-mergeable object shape (used across the Insights Studio to type a metric body). It has nothing a `type` alias uniquely provides, so converting it to a `type` loses the §1 terser-error benefit and inverts the §6 default without justification. `Record<string, string>` stays a `type` because mapped/index-signature constructs genuinely cannot be expressed as an interface.
