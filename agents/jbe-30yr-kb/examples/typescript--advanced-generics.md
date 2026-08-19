# jbe-30yr examples — typescript.md § advanced-generics

Rules covered: §1–§8 of the **Advanced Generics: Constraints, infer, Mapped & Conditional Types** section of `typescript.md`.

---

### §1 — Constrain generic type parameters with `function f<T extends { length: number }>(a: T, b: T)` so you keep the concrete inferred type instead of widening to `any[]`.

**Simple — right**
```ts
// Constrain by shape, not by widening to any[].
function longest<T extends { length: number }>(a: T, b: T): T {
  return a.length >= b.length ? a : b
}

const longer = longest("abc", "abcdef") // const longer: "abc" | "abcdef" (kept)
const widest = longest([1, 2], [3, 4, 5]) // number[] kept as the array literal
```
**Simple — wrong** — violates: "Constrain generic type parameters with `function f<T extends { length: number }>(a: T, b: T)` so you keep the concrete inferred type instead of widening to `any[]`."
```ts
function longest(a: any[], b: any[]): any[] {
  return a.length >= b.length ? a : b
}

const longer = longest("abc", "abcdef") // string[] accepted — but "abc" is not an array
```
Why it fails: `a: any[]` discards the whole point of the type parameter. `longest("abc", "abcdef")` type-checks yet the return is `any[]` even though neither argument is an array, so the caller of `longest` loses all concrete typing (`string`, tuple shape, element types) and the function silently accepts inputs it does not actually handle. The `<T extends { length: number }>` constraint keeps inference concrete — the caller's exact type flows through — while `any[]` widens and breaks it.
**Complex — right**
```ts
// ui/src/features/quotes/components/FinanceTab.tsx:180 — real project: constraint by
// shape keeps the row type, only the sort field is generic-agnostic.
function sortRows<T extends Record<string, unknown>>(
  rows: T[],
  field: string,
  dir: "asc" | "desc",
  numericFields: Set<string>,
): T[] {
  return [...rows].sort((a, b) => {
    const av = a[field]
    const bv = b[field]
    if (av == null && bv == null) return 0
    if (av == null) return 1
    if (bv == null) return -1
    let cmp: number
    if (numericFields.has(field)) {
      cmp = (Number(av) || 0) - (Number(bv) || 0)
    } else {
      cmp = String(av).toLowerCase().localeCompare(String(bv).toLowerCase())
    }
    return dir === "asc" ? cmp : -cmp
  })
}
```
**Complex — wrong** — violates: "Constrain generic type parameters with `function f<T extends { length: number }>(a: T, b: T)` so you keep the concrete inferred type instead of widening to `any[]`."
```ts
// Same sort, but the row element type is erased to any — the AR/DP tables
// that pass their typed row array now get any[] back.
function sortRows(rows: any[], field: string, dir: "asc" | "desc", numericFields: Set<string>): any[] {
  return [...rows].sort((a, b) => {
    // a, b : any — no field-access checking at compile time
    const av = a[field]
    return Number(av) || 0
  })
}
```
Why it fails: FinanceTab passes the typed AR ledger rows into `sortRows`; callers keep whatever `T` they gave it. With `rows: any[]`, a typo like `numericFields.has("ammount_num")` or `a[taskAmount]` compiles silently, and the table renders rows whose `amount_num` is mis-sorted — a runtime-only defect the generic `<T extends Record<string, unknown>>` version would have caught at compile time because `a[field]` stays checked on the concrete row shape.

---

### §2 — Let TypeScript infer type arguments automatically for generic function calls rather than spelling them explicitly, since inference from arguments usually produces the correct result.

**Simple — right**
```ts
function identity<T>(value: T): T {
  return value
}

const n = identity(42) // inferred: 42 — no explicit <number>
const s = identity("quote") // inferred: "quote"
```
**Simple — wrong** — violates: "Let TypeScript infer type arguments automatically for generic function calls rather than spelling them explicitly, since inference from arguments usually produces the correct result."
```ts
function identity<T>(value: T): T {
  return value
}

const n = identity<number>(42) // explicit — noise, adds nothing
const s = identity<string>("quote")
```
Why it fails: The explicit type arguments are pure noise here. `identity(42)` already infers `42` (the narrow literal), whereas `identity<number>(42)` throws away the literal and widens to `number`, a strictly weaker type. Writing arguments by hand invites the literal-to-`number` widening and forces a reviewer to re-check what the compiler would have gotten right from the argument.
**Complex — right**
```ts
// ui/src/features/clients/hooks/use-client-payments.ts:25 — real project:
// T is inferred from the `Tuple` argument; the function body never names it.
const ALLOWED_LIST_PARAMS = ["paid_via", "since", "until", "page", "page_size"] as const

function pickSortedAllowedParams<T extends readonly string[]>(
  params: URLSearchParams,
  allow: T,
): Record<T[number], string> {
  const sorted = [...allow].sort()
  const out: Record<string, string> = {}
  for (const key of sorted) {
    const v = params.get(key)
    if (v != null) out[key] = v
  }
  return out as Record<T[number], string>
}

const params = useSearchParams()[0]
pickSortedAllowedParams(params, ALLOWED_LIST_PARAMS) // T inferred from the const tuple
```
**Complex — wrong** — violates: "Let TypeScript infer type arguments automatically for generic function calls rather than spelling them explicitly"
```ts
// Explicitly spelling T hard-codes the allowlist and the exact tuple order,
// so the cache-key invariant ("order is fixed") is duplicated by hand.
pickSortedAllowedParams<"page" | "page_size">(params, ALLOWED_LIST_PARAMS)
```
Why it fails: `pickSortedAllowedParams` exists so the React Query cache key stays invariant to URL-param insertion order — the return `Record<T[number], string>` is keyed and driven entirely by the passed tuple. Spelling `T` explicitly lets the written type diverge from the actual `ALLOWED_LIST_PARAMS` value (drop a param here and the key silently changes); leaving `T` inferred forces the type and the runtime tuple to agree, which is the whole guarantee §2's automatic inference buys.

---

### §3 — Declare only the type parameters that relate two or more input values; a type parameter used in only one position adds noise without tying inputs to outputs.

**Simple — right**
```ts
function pair<A, B>(a: A, b: B): [A, B] {
  return [a, b]
}

const p = pair(1, "active") // typed [number, string]
```
**Simple — wrong** — violates: "Declare only the type parameters that relate two or more input values; a type parameter used in only one position adds noise without tying inputs to outputs."
```ts
function toLabel<Useless>(status: "draft" | "sent"): string {
  return status === "draft" ? "Draft" : "Sent"
}
```
Why it fails: `<Useless>` appears in zero input positions and is never used to tie inputs to the output — the return is hard-coded `string`. It adds nothing to the signature: inference has no argument to draw `Useless` from, so callers get no benefit and TypeScript just reports `Useless` as unresolved. The parameter should simply be deleted (it is a plain, non-generic function).
**Complex — right**
```ts
// ui/src/features/finance/pages/disputes-list.tsx:475 — real project: both
// T-uses relate the option value to its translation and toggle handler.
interface BadgeFilterGroupProps<T extends string> {
  label: string
  options: readonly T[]
  selected: readonly T[]
  translate: (value: T) => string // T ties option -> label
  onToggle: (value: T) => void // T ties option -> handler
}

function BadgeFilterGroup<T extends string>(props: BadgeFilterGroupProps<T>) {
  const { label, options, selected, translate, onToggle } = props
  const selectedSet = new Set<string>(selected)
  return (
    <div className="flex flex-wrap items-center gap-2">
      {options.map((opt) => (
        <Button key={opt} variant="ghost" size="sm" onClick={() => onToggle(opt)} className="p-0 h-auto">
          <Badge variant={selectedSet.has(opt) ? "default" : "outline"}>{translate(opt)}</Badge>
        </Button>
      ))}
    </div>
  )
}
```
**Complex — wrong** — violates: "Declare only the type parameters that relate two or more input values; a type parameter used in only one position adds noise without tying inputs to outputs."
```ts
// Same component, but a stray W is used in exactly one spot.
function BadgeFilterGroup<W>(props: { options: readonly string[]; onPick: (v: W) => void }) {
  return (
    <div>
      {props.options.map((opt) => (
        <Button key={opt} onClick={() => props.onPick(opt)}>...</Button>
      ))}
    </div>
  )
}
```
Why it fails: `<W>` only appears in `onPick`, which itself is the only place it shows up — it never relates two values and never constrains `options`. Passing a `Badge` value into `onPick(opt)` still type-checks because `W` is unconstrained, so the generic is pure noise: it does not enforce that the option list and the pick handler agree, which is precisely the coupling the real `BadgeFilterGroupProps<T>` buys (there `T` chains `options`, `selected`, `translate`, and `onToggle` together). The stray `W` should be dropped.

---

### §4 — Extract nested types with `infer` in a conditional type — `type Flatten<T> = T extends Array<infer Item> ? Item : T` — instead of hand-indexing with long conditional chains.

**Simple — right**
```ts
type Flatten<T> = T extends Array<infer Item> ? Item : T

type A = Flatten<number[]> // number
type B = Flatten<string[][]> // string[] — one level, per the definition
type C = Flatten<"quote"> // "quote" — non-array passes through untouched
```
**Simple — wrong** — violates: "Extract nested types with `infer` in a conditional type — `type Flatten<T> = T extends Array<infer Item> ? Item : T` — instead of hand-indexing with long conditional chains."
```ts
type Flatten<T> = T extends any[] ? T[number] : T
```
Why it fails: `T[number]` only works on array types, so the conditional must be split to handle `T[]` vs unknown — and it silently broadens: `Flatten<"quote">` → `"quote"` is fine, but a generic `T extends any[]` loses the element relationship, and deeper shapes (`string[][])`) require re-indexing (`T[number][number]`), which is exactly the hand-indexing chain §4 exists to remove. `infer Item` structurally captures the element in one step, so `Flatten<string[][]>` cleanly yields `string[]` without a nested `[number][number]` guess.
**Complex — right**
```ts
// ui/src/features/engagement/components/recent-activity-feed.test.tsx:102 —
// real project: infer pulls the data type OFF the hook's declared return
// instead of duplicating it.
const data = { data: { results: [] } } as unknown as
  typeof engagementHooks.usePortalActivity extends { data: infer D } ? D : never
```
**Complex — wrong** — violates: "Extract nested types with `infer` in a conditional type — `type Flatten<T> = T extends Array<infer Item> ? Item : T` — instead of hand-indexing with long conditional chains."
```ts
// Hand-indexing the hook type — breaks the moment the hook's shape changes.
type ActivityData = typeof engagementHooks.usePortalActivity extends { data: Array<{ results: infer R }> } ? R : never
```
Why it fails: That hand-written nested conditional hard-codes `Array<{ results: infer R }>` as the container shape. When `usePortalActivity` gains a wrapping layer or flattens `results`, the hand-indexed branch stops matching and silently collapses to `never` — the same failure mode §4's one-level `Flatten` removes. The intended pattern is to infer the deepest element (`infer R`) in one conditional and only flatten one level of `Array`, not to reproduce the hook's entire return three levels deep by hand where any drift produces a denormalized `never`.

---

### §5 — Use `infer` to pull the return type of a function type — `type GetReturn<T> = T extends (...args: never[]) => infer R ? R : never` — rather than hard-coding the extracted type.

**Simple — right**
```ts
type GetReturn<T> = T extends (...args: never[]) => infer R ? R : never

type R = GetReturn<(a: number, b: number) => string> // string
```
**Simple — wrong** — violates: "Use `infer` to pull the return type of a function type — `type GetReturn<T> = T extends (...args: never[]) => infer R ? R : never` — rather than hard-coding the extracted type."
```ts
type R = string // hand-copied return — drifts when the function changes
```
Why it fails: Hard-coding `string` as the return duplicates the function's real signature. The moment `(a: number, b: number) => boolean`, the written `string` is stale and the compiler cannot flag it — the lie only surfaces as a downstream type error far from the wrong line. `<T extends (...args: never[]) => infer R>` derives the return from the source function itself, so the two can never diverge.
**Complex — right**
```ts
// ui/src/features/tenant-settings/components/bank-accounts-tab.tsx:53 — real
// project: ReturnType of the schema builder keeps the form values auto-synced.
function buildBankAccountSchema(t: TFunction) {
  // ... z.object({ name: z.string().refine(...), account_type: z.enum([...]), ... })
  return z.object({
    name: z.string(),
    account_type: z.enum(["checking", "savings"]),
    is_active: z.boolean(),
  })
}

type BankAccountFormValues = z.infer<ReturnType<typeof buildBankAccountSchema>>
```
**Complex — wrong** — violates: "Use `infer` to pull the return type of a function type — `type GetReturn<T> = T extends (...args: never[]) => infer R ? R : never` — rather than hard-coding the extracted type."
```ts
// Hand-written form-values shape — desyncs from buildBankAccountSchema.
interface BankAccountFormValues {
  name: string
  bank_name: string
  account_type: "checking" | "savings"
  is_active: boolean
}
```
Why it fails: The hand-written `interface` is the schema's copy. When `buildBankAccountSchema` adds a `routing_number` refine, a `currency` enum, or renames `account_type`, the manual shape goes stale while `ReturnType<typeof buildBankAccountSchema>` (the §5 pattern) tracks every edit automatically because it derives the return off the schema-builder function itself. In the real file the form values are built as `z.infer<ReturnType<typeof buildBankAccountSchema>>` precisely so the t-function-parameterized schema stays the single source of truth.

---

### §6 — Build mapped types with `{ [K in keyof T]: T[K] }` to transform every property of an existing type (e.g. readonly or partial) instead of hand-writing a parallel shape that drifts.

**Simple — right**
```ts
type MakeReadonly<T> = { readonly [K in keyof T]: T[K] }

interface Quote { id: string; amount: number }
type ImmutableQuote = MakeReadonly<Quote> // readonly id & amount
```
**Simple — wrong** — violates: "Build mapped types with `{ [K in keyof T]: T[K] }` to transform every property of an existing type (e.g. readonly or partial) instead of hand-writing a parallel shape that drifts."
```ts
interface ImmutableQuote {
  readonly id: string
  readonly amount: number
}
```
Why it fails: `ImmutableQuote` is a hand-copied parallel of `Quote`. Adding a `status` field to `Quote` leaves it off `ImmutableQuote`; the readonly mirror silently drifts. A mapped type `{ readonly [K in keyof Quote]: Quote[K] }` is structural — it re-derives over `keyof Quote` every time, so a field added to the source automatically becomes readonly on the mirror with no hand-sync.
**Complex — right**
```ts
// ui/src/features/insights/types.ts:284 — real project: Partial over a Record
// keyed by WizardStep, so only the steps the user has touched are present.
const RESET_CASCADE: Partial<Record<WizardStep, number>> = {
  steps_1: 0,
  steps_2: 0,
}

// and the mapped helper that powers it:
type MappedPartial<T> = { [K in keyof T]?: T[K] }
type WizardProgress = MappedPartial<Record<WizardStep, number>>
```
**Complex — wrong** — violates: "Build mapped types with `{ [K in keyof T]: T[K] }` to transform every property of an existing type (e.g. readonly or partial) instead of hand-writing a parallel shape that drifts."
```ts
// Hand-written partial record — hard-codes the set of steps.
type WizardProgress = {
  steps_1?: number
  steps_2?: number
  steps_3?: number
}
```
Why it fails: The hand-written object enumerates the wizard steps. When the wizard gains a `steps_4` (or drops `steps_2`), this parallel shape does not update and `RESET_CASCADE` can reference a stale key past the literal set, unchecked. `Partial<Record<WizardStep, number>>` — the mapped `{ [K in keyof Record<WizardStep, number>]?: number }` — keys off the `WizardStep` union itself, so adding a step to the union automatically widens the map and `RESET_CASCADE` gets the right scalar position with zero hand-sync.

---

### §7 — Compose conditional types rather than writing overloads, and keep union distribution active unless you deliberately suppress it with `[T] extends [U]`.

**Simple — right**
```ts
type IsArray<T> = T extends unknown[] ? "array" : "other"

type A = IsArray<string[] | number[]> // "array" | "array" → "array" (distributes)
type B = IsArray<string | number> // "other" (distributes over the union)
```
**Simple — wrong** — violates: "Compose conditional types rather than writing overloads, and keep union distribution active unless you deliberately suppress it with `[T] extends [U]`."
```ts
type IsArray<T> = T extends [unknown] ? "array" : "other"
```
Why it fails: `T extends [unknown]` matches a *tuple of one*, not an array — so `IsArray<string[]>` wrongly returns `"other"`. Intending distribution over the union `string[] | number[]` also failed: this is not a union-distributive conditional (the naked `T extends …` form is what distributes), so the union would collapse to `(string[] | number[]) extends [unknown] ? …`. The correct composition keeps the naked `T extends unknown[]` with `[T]` only where distribution is deliberately unwanted.
**Complex — right**
```ts
// ui/src/features/tenant-settings/errors.ts:5 — real project: the "conditionally
// accept a known type OR fall back to the union" is the composing conditional,
// and overloads would triple the surface.
import { type FieldPath, type UseFormReturn, type FieldValues } from "react-hook-form"

export function handleFormError<T extends FieldValues>(
  err: unknown,
  form: UseFormReturn<T>,
  fallback = "Couldn't save settings.",
) {
  // AppError carries per-field server messages; anything else is a toast.
  if (err instanceof AppError && err.fields) {
    for (const [field, msgs] of Object.entries(err.fields)) {
      form.setError(field as FieldPath<T>, { type: "server", message: msgs[0] })
    }
    return
  }
  toast.error(err instanceof AppError ? err.detail : fallback)
}
```
**Complex — wrong** — violates: "Compose conditional types rather than writing overloads, and keep union distribution active unless you deliberately suppress it with `[T] extends [U]`."
```ts
// Same handler split into overloads — redundant surface that a conditional
// field-message type expresses once. And naively distributing T here broadens.
export function handleFormError<T extends FieldValues>(err: unknown, form: UseFormReturn<T>): void
export function handleFormError<T extends FieldValues>(err: unknown, form: UseFormReturn<T>, fallback: string): void
export function handleFormError(...) {
  // ...
}
```
Why it fails: The two overloads differ only by an optional `fallback` — a conditional type (`T extends "server" ? …`) would encode the decision once instead of reproducing it as two signatures that must stay in sync as fields change. Uncontrolled distribution (`T extends FieldValues ? …` without `[T]`) would also expand the union of every form shape into a broadened set, exactly the case where `[T] extends [U]` (used deliberately here on the *value* left-hand side) is required to keep the handler generic rather than widen per member.

---

### §8 — Prefer built-in utility types (ReturnType, Awaited, Partial, Required, Exclude) over hand-rolling equivalent conditional types.

**Simple — right**
```ts
function load(): Promise<{ id: string; label: string }> {
  return Promise.resolve({ id: "q1", label: "Draft" })
}

type Loaded = Awaited<ReturnType<typeof load>> // { id: string; label: string }
```
**Simple — wrong** — violates: "Prefer built-in utility types (ReturnType, Awaited, Partial, Required, Exclude) over hand-rolling equivalent conditional types."
```ts
type Loaded = TCustomReturn<typeof load> & { id: string; label: string }
```
Why it fails: Hand-rolling `TCustomReturn` (a `T extends (...args) => infer R ? R : never`) for a shape that `Awaited<ReturnType<typeof load>>` already produces reconstructs the exact conditional §5/§8 say the built-in already covers. It duplicates the unwrap logic and leaves a private custom type to maintain; the built-in is recursive, handles `Promise<T>`/`T` uniformly, and is immediately recognizable to every reviewer.
**Complex — right**
```ts
// ui/src/features/tenant-settings/schemas.ts:20 — real project: Awaited/ReturnType
// and z.infer keep response/values types in sync with their source of truth.
export const ProfileSchema = z.object({
  name: z.string(),
  email: z.email().optional(), // note: zod-composed runtime schema
})
export type ProfileValues = z.infer<typeof ProfileSchema>

// Function-return plumbing reused with the built-ins (§8 + data-layer rule §4):
type BankAccountFormValues = z.infer<ReturnType<typeof buildBankAccountSchema>>
```
**Complex — wrong** — violates: "Prefer built-in utility types (ReturnType, Awaited, Partial, Required, Exclude) over hand-rolling equivalent conditional types."
```ts
// Hand-rolled Awaited + ReturnType replacements for the same plumbing.
type MyAwaited<T> = T extends Promise<infer U> ? MyAwaited<U> : T
type MyReturn<T> = T extends (...a: never[]) => infer R ? R : never

type BankAccountFormValuesRaw = MyAwaited<MyReturn<typeof buildBankAccountSchema>>
```
Why it fails: `MyAwaited` and `MyReturn` reimplement, by hand, the exact semantics the stdlib `Awaited<T>` and `ReturnType<T>` already provide recursively. The hand-rolled versions must replicate the unwrap, handle `undefined`/never edges, and be kept bug-in-sync with the built-ins — pure `any`. `Awaited<ReturnType<typeof buildBankAccountSchema>>` expresses the same shape in one line and type-checks against @types without maintaining a private conditional, which is the whole §8 intent: use the utility, don't re-derive it.

---
