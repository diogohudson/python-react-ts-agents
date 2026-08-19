# jbe-30yr examples — architecture.md § api-layer

Source section: "API Layer (typed fetch, zod validation at boundary)" (5 rules). Real project stack: React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI. Complex examples are grounded in the quotery.io `ui/` codebase.

### §1 — Define every API response as a zod schema and validate data with .parse() or .safeParse() at the boundary where it enters the app.

**Simple — right**
```ts
// The response is validated the moment it leaves the wire, before any component sees it
const response = await fetch("/api/settings")
const data = await response.json()
const parsed = ProfileSchema.parse(data) // throws if the payload drifts from the schema
return parsed
```

**Simple — wrong** — violates: "validate data with .parse() or .safeParse() at the boundary"
```ts
// A bare cast lies to TypeScript: the compiler now believes `data` is a Profile,
// but a field renamed/deleted by the server goes straight through unchecked
const response = await fetch("/api/settings")
const data = (await response.json()) as Profile // no runtime check whatsoever
return data
```

Why it fails: `as Profile` is a compile-time-only assertion. The moment the API returns `{ name: 5 }` or drops `zip_code`, TypeScript still believes `data` is a valid `Profile` and the app consumes garbage — the schema's guard rails never run. §1 demands the parse/safeParse happen at the boundary, catching drift before it propagates.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/schemas.ts:8 defines the schema;
// the build-derivation boundary that parses it lives in use-zod-form so callers
// never receive anything that has not already passed runtime validation.
import { z } from "zod"

const response = await fetch(`/api/tenants/${tenantId}/settings`)
const data = await response.json()
const parsed = OperationsSchema.safeParse(data) // ui/src/shared/forms/use-zod-form.ts feeds this boundary
if (!parsed.success) throw new Error("operations payload rejected at boundary")
return parsed.data // only validated, typed values escape this module
```

**Complex — wrong**
```tsx
// ui/src/features/reports/api/ar.ts:78 — raw cast to the report type, no schema
export interface ARReportData {
  rows: Array<{ client: string; amount_cents: number; status: string }>
}
export async function getARReport(): Promise<ARReportData> {
  const res = await fetch("/api/reports/ar")
  const data = await res.json()
  return data as ARReportData // <-- boundary hole: nothing validates `data`
}
```

Why it fails: `return data as ARReportData` (ar.ts:78) assigns the payload to the return type without ever running a validation pass. A server-side field rename like `amount_cents → total_cents` sails through, and `rows[0].amount_cents` is `undefined` at runtime while the compiler still promises a number. §1 exists precisely to close this — the schema must gate the data as it enters the app.

---

### §2 — Derive API TypeScript types from the zod schema with z.infer (output) and z.input (input) so the schema is the single source of truth for the type.

**Simple — right**
```ts
// The schema is the only place the shape is written — the type follows it
const ProfileSchema = z.object({ name: z.string(), ein: z.string() })
export type Profile = z.infer<typeof ProfileSchema>   // { name: string; ein: string }
export type ProfileInput = z.input<typeof ProfileSchema>
```

**Simple — wrong** — violates: "derive API TypeScript types from the zod schema with z.infer"
```ts
// A hand-written interface duplicates (and will drift from) the schema
const ProfileSchema = z.object({ name: z.string(), ein: z.string() })

export interface Profile {
  name: string
  ein: string
  zip_code?: string // added here but never on the schema -- two sources of truth
}
```

Why it fails: the schema and the interface can now disagree. Delete `zip_code` from one or add it to the other and any consumer reading `Profile` gets a type the parser never produced — the "single source of truth" §2 demands is split in two.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/schemas.ts:20 — the type is derived, not hand-declared
export const ProfileSchema = z.object({
  name: z.string().min(1, "Name is required").max(255),
  email: z.string().email("A valid email is required"),
  ein: z.string().regex(/^\d{2}-\d{7}$/, "Must be format 12-3456789"),
  city: z.string().min(1, "City is required").max(120),
})

export type ProfileValues = z.infer<typeof ProfileSchema> // single source of truth
//                              ^^^^^^^^^^^^^^^^^^^^^^^^^^ schema drives the type
```

**Complex — wrong**
```tsx
// A feature api module declares a parallel interface instead of z.infer'ing an
// existing schema -- the drift-vector §2 rules against
import { OperationsSchema } from "../schemas"

export interface OperationsValues { // hand-duplicated, not z.infer<typeof OperationsSchema>
  tax_pct: number
  allow_over_delivery: boolean
  // ... 20 more fields hand-typed here, racing the schema at schema line 22-46
}

export async function getOperations() {
  const res = await fetch("/api/operations")
  const data = await res.json()
  return data as OperationsValues
}
```

Why it fails: `OperationsValues` is a second, manual copy of the shape that `OperationsSchema` already describes. Add a field to the zod schema and forget the interface (or vice-versa) and callers compile against a stale type while runtime validation checks the new shape — exactly the drift §2's `z.infer`/`z.input` eliminates by making the schema the only author of the type.

---

### §3 — Use zod's dual role as both runtime validator and compile-time type so the parsed, validated result is guaranteed type-safe before it is consumed.

**Simple — right**
```ts
// One schema plays both roles: it enforces shape at runtime and types the value at compile time
const parsed = ProfileSchema.safeParse(await res.json())
if (!parsed.success) throw new Error(parsed.error.issues[0]?.message)
return parsed.data        // typed as z.infer<typeof ProfileSchema> AND provably valid
```

**Simple — wrong** — violates: "use zod's dual role as both runtime validator and compile-time type"
```ts
// The type is imported from a schema but the value bypasses it -- the type is a bare lie
const res = await fetch("/api/profile")
const data = (await res.json()) as z.infer<typeof ProfileSchema> // cast, never parsed
```

Why it fails: importing the *type* while casting the *value* keeps the two roles apart — the compiler trusts `data` is a `Profile` long before `ProfileSchema` ever sees it. A malformed payload reaches callers as "validated," so the guaranteed safety §3 promises never actually materializes.

**Complex — right**
```tsx
// ui/src/shared/forms/use-zod-form.ts — the parser output is typed by the schema it ran,
// so the resolved value is valid at compile time and was checked at runtime.
import { z } from "zod"
import type { OperationsValues } from "../../features/tenant-settings/schemas"

export interface ZodFormState<T extends z.ZodType> {
  values: T extends z.ZodType ? z.infer<T> : never
  errors: Record<string, string>
}

export async function resolveWithSchema<T extends z.ZodType>(
  schema: T,
  raw: unknown,
): Promise<z.infer<T>> {
  const res = schema.safeParse(raw) // runtime validation and compile-time typing, together
  if (!res.success) throw new Error("schema rejected input")
  return res.data // typed AND validated -- dual role honored
}
```

**Complex — wrong**
```tsx
// Runtime shape and compile-time type are pulled apart: parse runs a schema,
// but the function signature re-asserts a cast on top
export async function getTenantSettings(tenantId: string) {
  const res = await fetch(`/api/tenants/${tenantId}/settings`)
  const raw = await res.json()
  // schema ran here...
  const validated = someSchema.validate(raw) // hypothetical, no zod typing
  return validated as OperationsValues // ...then an as-cast re-brands the output anyway
}
```

Why it fails: after a non-zod `validate()` that returns `unknown`, the `as OperationsValues` cast re-asserts the type by hand — the schema's inference is discarded and reloaded as a raw assertion. The compiler now labels the value "typed" for a shape the validation pass never proved, splitting §3's dual role into a blind cast.

---

### §4 — Keep .safeParse() as the default for boundary handling because it returns a discriminated union (success/data vs error) you can handle without try/catch.

**Simple — right**
```ts
// safeParse returns a discriminant you branch on -- no exceptions in the happy path
const res = ProfileSchema.safeParse(await res.json())
if (!res.success) {
  return { ok: false as const, error: res.error.issues[0]?.message }
}
return { ok: true as const, data: res.data }
```

**Simple — wrong** — violates: "keep .safeParse() as the default for boundary handling"
```ts
// .parse() throws on bad data, forcing a try/catch around the boundary --
// and a malformed payload becomes an untyped exception instead of data
try {
  const data = ProfileSchema.parse(await res.json())
  return { ok: true, data }
} catch (err) {
  return { ok: false, error: String(err) } // lose the precise issues, reach for exceptions
}
```

Why it fails: `parse()` throws, so the boundary degenerates into try/catch and the error surfaces as an opaque `Error` you then stringify — the structured `{ issues: [...] }` zod produces is thrown away. §4 prefers `safeParse` precisely so a rejected payload is a first-class value (`{ success: false, error }`) you handle in normal control flow, not an exception.

**Complex — right**
```tsx
// A boundary handler written to safeParse's discriminated union -- branch, don't catch
import { z } from "zod"

const InvoiceSchema = z.object({
  id: z.string().uuid(),
  client_id: z.string().uuid(),
  total_cents: z.number().int().nonnegative(),
  status: z.enum(["draft", "pending", "paid", "void"]),
})

type ApiResult<T> =
  | { ok: true; data: T }
  | { ok: false; status: number; message: string }

export async function fetchInvoice(id: string): Promise<ApiResult<z.infer<typeof InvoiceSchema>>> {
  const res = await fetch(`/api/invoices/${id}`)
  if (!res.ok) return { ok: false, status: res.status, message: `HTTP ${res.status}` }
  const parsed = InvoiceSchema.safeParse(await res.json()) // union, no try/catch needed
  if (!parsed.success) return { ok: false, status: 0, message: "payload rejected at boundary" }
  return { ok: true, data: parsed.data }
}
```

**Complex — wrong**
```tsx
// Throwing .parse() inside the fetch boundary; the discriminated union is never used
export async function fetchInvoice(id: string) {
  const res = await fetch(`/api/invoices/${id}`)
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  // parse throws on malformed body -- no success/data discriminant to branch on
  return InvoiceSchema.parse(await res.json())
}
```

Why it fails: callers of `fetchInvoice` now have to wrap every read in try/catch and can no longer discriminate `ok:false` from `ok:true` at the boundary — the precise zod issue list is lost inside a generic thrown `Error`. §4 keeps `safeParse` the default so the boundary returns a union callers branch on without throwing out into component land.

---

### §5 — Validate and parse every response at the fetch boundary so components above only ever receive already-validated, typed data.

**Simple — right**
```ts
// The boundary is the only schema gate -- callers get validated data or a typed error
export async function loadProfile(): Promise<ProfileValues> {
  const res = await fetch("/api/profile")
  const data = await res.json()
  const parsed = ProfileSchema.safeParse(data)
  if (!parsed.success) throw new Error("invalid profile payload")
  return parsed.data // every caller above sees already-validated data
}
```

**Simple — wrong** — violates: "validate and parse every response at the fetch boundary"
```ts
// The boundary returns raw JSON and pushes the "trust me" cast up the tree
export async function loadProfile() {
  const res = await fetch("/api/profile")
  return res.json() as Promise<ProfileValues> // cast at the boundary, no validation
}
```

Why it fails: `res.json() as Promise<ProfileValues>` lets a raw, unvalidated object escape the API module. Every component above now either trusts the cast blindly or revalidates the same payload itself — the validation §5 wants centralized at the boundary is scattered (or missing), so malformed data reaches components unchecked.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/schemas.ts:22 consumes the parsed data through the
// shared form boundary -- components hold valid values, never unparsed JSON.
import { useQuery } from "@tanstack/react-query"

const OperationsSchema = z.object({
  tax_pct: z.coerce.number().min(0).max(100),
  allow_over_delivery: z.boolean().default(false),
  // ...
})
export type OperationsValues = z.infer<typeof OperationsSchema>

async function fetchOperations(tenantId: string): Promise<OperationsValues> {
  const res = await fetch(`/api/tenants/${tenantId}/operations`)
  const data = await res.json()
  const parsed = OperationsSchema.safeParse(data) // single boundary parse
  if (!parsed.success) throw new Error("operations rejected at boundary")
  return parsed.data // components receive typed, pre-validated values only
}

export function useOperations(tenantId: string) {
  return useQuery({
    queryKey: ["operations", tenantId],
    queryFn: () => fetchOperations(tenantId), // everything above is already validated
  })
}
```

**Complex — wrong**
```tsx
// ui/src/features/reports/api/finance.ts:106 -- the response leaks as an unvalidated cast
export interface FinanceReportData {
  rows: Array<{ description: string; amount_cents: number }>
}
export async function getFinanceReport(): Promise<FinanceReportData> {
  const res = await fetch("/api/reports/finance")
  const data = await res.json()
  return data as FinanceReportData // cast the whole payload up, never parse the boundary
}

// The consumer then re-validates ad hoc, because nothing upstream already did it
export function useFinanceReport() {
  return useQuery({
    queryKey: ["reports", "finance"],
    queryFn: async () => {
      const data = await getFinanceReport()
      if (!Array.isArray(data.rows)) throw new Error("rows missing") // boundary already failed us
      return data // components still must defend against a structurally-unknown value
    },
  })
}
```

Why it fails: `return data as FinanceReportData` (finance.ts:106) ships unvalidated JSON out of the API module, so the consumer is forced to defensively re-check `data.rows` itself — validation that §5 says must live at the fetch boundary is duplicated one layer up, and a server drift that the re-check misses still reaches components as a trusted build. Parsing once, at the boundary, would have made the whole claim moot.
