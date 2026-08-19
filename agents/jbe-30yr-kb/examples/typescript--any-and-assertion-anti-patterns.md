# jbe-30yr examples — typescript.md § any-and-assertion-anti-patterns

### §1 — Enable `noImplicitAny` so the compiler flags any place it would silently infer `any`, and treat it as an error so `any` cannot propagate.

**Simple — right**
```ts
// tsconfig.json `compilerOptions`:
{
  "noImplicitAny": true,
  "strict": true
}

// A forgotten parameter type is now a compile error, not silent `any`:
function formatPrice(amount: number): string {
  return `$${amount.toFixed(2)}`
}
```

**Simple — wrong** — violates: "Enable `noImplicitAny` ... and treat it as an error so `any` cannot propagate."
```ts
function formatPrice(amount) {
  return `$${amount.toFixed(2)}`
}
// With noImplicitAny off, `amount` is silently inferred as `any`.
// A typo like amount.toFixedd(2) is never caught.
```
Why it fails: With `noImplicitAny` disabled (TS's historical default), `amount` gets an implicit `any` type and the compiler emits zero diagnostics. Type checking on that parameter is switched off, so a call `formatPrice("abc")` or a bogus method is accepted at compile time and only explodes at runtime. The rule is precisely that this silence becomes a hard error.

**Complex — right**
```tsx
// TanStack Query v5 — the generic data type flows from the query key/queryFn,
// never as an implicit `any`.
import { useQuery } from "@tanstack/react-query"

type ProductRow = {
  id: number
  sku: string
  name: string
  price: number | null
}

export function useProducts(supplierId?: number) {
  return useQuery<ProductRow[], Error>({
    queryKey: ["products", supplierId],
    queryFn: () =>
      api
        .get("/api/products/all/")
        .then((r) => r.data.products as ProductRow[]), // shape known at compile time
  })
}
```
Why it works: `useQuery<ProductRow[], Error>` fixes the data type at the call site, so `data?.map((p) => p.sku)` is fully checked. `noImplicitAny` has nothing to hide — every parameter and return is annotated or inferred concretely.

**Complex — wrong**
```tsx
export function useProducts(supplierId?: number) {
  return useQuery({
    queryKey: ["products", supplierId],
    queryFn: () => api.get("/api/products/all/").then((r) => r.data.products),
    //                                                     ^^^^^^^^^^^^^^^^
    // The fetch already returns `unknown`/`any`; queryFn infers `any`,
    // so `data` in the component is `any` and propagates unchecked.
  })
}
```
Why it fails: `r.data.products` is structurally `any` (the axios response isn't typed), and with no annotation `useQuery` infers `PrismaClient`-style generic `TData = unknown` — but because the queryFn returns `any`, `data` becomes `any` and every downstream `.map`, `.filter`, or field-name typo is silently unchecked. This is exactly the §1 failure in the real `bulk-editor.tsx:31-46`, where `prods.data.products.map((p: any) => ...)` leaks unchecked access throughout.

### §2 — Replace casual `any` with `unknown` (or a concrete type) and narrow to it before use, keeping type checking on the value.

**Simple — right**
```ts
// `unknown` forces a narrow before use; `any` skips the check entirely.
const parseId = (v: unknown): number | null => {
  if (typeof v === "string" && v.trim() !== "") return Number(v) || null
  if (typeof v === "number") return v
  return null
}
```

**Simple — wrong** — violates: "Replace casual `any` with `unknown` (or a concrete type) and narrow to it before use."
```ts
const parseId = (v: any): number | null => (v ? Number(v) : null)
// No warning when the caller passes an object, an array, or null.
// A later refactor that starts carrying richer objects slips through.
```
Why it fails: `any` accepts every input type and turns off narrowing obligations, so `parseId({ sku: "X" })` type-checks even though it is clearly wrong at runtime. The rule wants `unknown` (or a concrete union) precisely so the `typeof`/narrowing branch is *required*, keeping TypeScript's checking engaged on the value.

**Complex — right**
```tsx
import { useEffect } from "react"
import { useTranslation } from "react-i18next"

// Event listener callback carries an untyped event; narrow `unknown` to the
// shape we actually read instead of reaching through `any`.
export function useKeyboardEscape(onClose: () => void) {
  const { t } = useTranslation("common")
  useEffect(() => {
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === "Escape") onClose()
    }
    window.addEventListener("keydown", onKey)
    return () => window.removeEventListener("keydown", onKey)
  }, [onClose, t])
}
```

**Complex — wrong**
```tsx
// Deeply untyped row your app never reads safely:
api.get("/api/products/all/").then((r) =>
  setData(
    r.data.products.map((p: any) => [
      p.id, p.sku, p.name,          // any.any.any — no check
      Number(p.price) || 0,
      p.unit?.code ?? "",           // any.optional-chain — silent
    ]),
  ),
)
```
Why it fails: The `(p: any)` callback (real code in `bulk-editor.tsx:31`) strips every field access of checking — `p.price`, `p.unit`, `p.category` can be misspelled, mis-typed, or renamed by the backend and no compile error is raised. `unknown`/`ProductRow` typing would force narrowing and surface `unit` possibly being `undefined`. This is the §2 violation: the value's checking is discarded, not replaced.

### §3 — Use the non-null assertion `!` only when you have proof the value cannot be null or undefined at runtime.

**Simple — right**
```ts
// `cookie.get("theme")` is nullable by contract; guard instead of asserting.
const raw = cookies.get("theme")
const theme: Theme = raw === "dark" ? "dark" : "light"
```

**Simple — wrong** — violates: "Use the non-null assertion `!` only when you have proof the value cannot be null or undefined at runtime."
```ts
const theme = cookies.get("theme")!
if (theme === "dark") { /* theme was already read non-null */ }
// There is no proof the cookie exists; one absent cookie → TypeError.
```
Why it fails: `cookies.get("theme")` can semantically return `undefined` when the cookie is missing, and no control-flow branch proves otherwise — the `!` is a lie to the compiler. At runtime the very next read throws, exactly the class of bug the rule says to reserve `!` for only when the value is *provably* non-null (e.g. immediately after a `const x = el!; guard` where a branch guarantees it).

**Complex — right**
```tsx
import { useRef, useState } from "react"

export function CopyButton({ value }: { value: string }) {
  const ref = useRef<HTMLTextAreaElement>(null)
  const [copied, setCopied] = useState(false)

  const copy = () => {
    const el = ref.current          // allocated in JSX below — provably present now
    if (!el) return                 // explicit guard before any `.select()`
    el.select()
    navigator.clipboard.writeText(value)
    setCopied(true)
  }

  return (
    <>
      <textarea ref={ref} readOnly className="sr-only" value={value} />
      <button onClick={copy} className="btn btn-sm">{copied ? "Copied" : "Copy"}</button>
    </>
  )
}
```
Why it works: `ref.current` is only assigned after the mount-render of the `<textarea>` that owns the ref, so by the time `copy()` runs the element is attached; the explicit `if (!el) return` narrows to non-null with real proof. No `!` assertion is needed.

**Complex — wrong**
```tsx
// Guessing a dialog sate is populated before reading it:
function useWorkspace() {
  const { data: ws } = useWorkspaceQuery()
  return { ownerName: ws!.owner?.name! /* ws may still be undefined on first render */ }
}
```
Why it fails: `ws!` asserts the TanStack query has already resolved, but on the initial render `ws` is `undefined` (query still pending). `owner?.name!` then asserts `name` is non-null even though it came from an optional chain. Both assertions are unproved, so the first frame or an absent `owner` throws. The rule forbids `!` here because nothing guarantees the value — the fix is `ws?.owner?.name ?? ""` (real guard pattern used across `apply-memo-dialog.tsx:45-48`).

### §4 — Prefer control-flow narrowing or `satisfies` to a type assertion `as` whenever the value's shape is known, since asserts add no runtime check.

**Simple — right**
```ts
const raw = JSON.parse(input) as unknown            // shape unknown upstream
const cfg = (typeof raw === "object" && raw && "debug" in raw ? raw : {}) satisfies {
  debug?: boolean
}
if (cfg.debug) { /* narrowing, not asserting */ }
```

**Simple — wrong** — violates: "Prefer control-flow narrowing or `satisfies` to a type assertion `as` whenever the value's shape is known."
```ts
const cfg = JSON.parse(input) as { debug: boolean }
// `as` adds no runtime check; a payload missing `debug` passes silently.
```
Why it fails: `as { debug: boolean }` only tells the compiler the shape; it does not validate it at runtime. If `JSON.parse(input)` yields `{}`, `.debug` is still `undefined` at runtime even though the static type claims `boolean`. Control-flow narrowing or a runtime `typeof "object" && "debug" in raw` check is what actually guards — the assertion only silences the compiler.

**Complex — right**
```tsx
// TanStack Query v5 `useQuery` returns a rich object; read the fields you need
// with a discriminated-union guard instead of re-casting the whole object.
const { data: billDetail } = useBillQuery(billDetailId)

const billRemaining = useMemo(() => {
  if (!billDetail) return 0
  const totalDue = Number(billDetail.amount) + Number(billDetail.tax_amount ?? 0)
  const paid = Number(billDetail.total_paid ?? 0)
  const credited = Number(billDetail.total_credited ?? 0)
  return Math.max(0, totalDue - paid - credited)
}, [billDetail])
```
Why it works: `if (!billDetail) return 0` narrows `billDetail` from `BillDetail | undefined` to `BillDetail` via control flow — no `as` is required, `amount`/`tax_amount` are checked as real fields, and the `?? 0` fallbacks handle genuinely-optional columns. This mirrors the correct computation in `apply-memo-dialog.tsx:43-48`.

**Complex — wrong**
```tsx
const { data: billDetail, isPending: billDetailPending } =
  useBillQuery(billDetailId) as { data: any; isPending: boolean }
//                                                      ^^^^^^^^^^^^^^^^^^^^^
// The whole return is re-cast, replacing the real QueryResult shape.
```
Why it fails: This real code (`apply-memo-dialog.tsx:41`) casts the entire `useQuery` return to `{ data: any; isPending: boolean }`, discarding the actual generic values the hook derived. It adds no runtime check, so a wrong field name on the query result (e.g. `billDetail.tota_due`) is silently `any`. The §4 rule: because the shape is known today, use the query's own generics + narrowing; asserting only hides drift when the query schema changes.

### §5 — Only assert to a more specific or less specific version of a type; impossible coercions like `'hello' as number` or `expr as any as T` are a design smell.

**Simple — right**
```ts
// Broad → narrow is legal because Cat is a refinement of Pet.
type Pet = { name: string }
type Cat = Pet & { whiskers: number }
const pet: Pet = { name: "miso" }
const cat = pet as Cat                       // still a Pet — allowed
```

**Simple — wrong** — violates: "impossible coercions like `'hello' as number` or `expr as any as T` are a design smell."
```ts
const n = "hello" as number                       // impossible coercion
type Card = { number: string; exp: string }
const body = getRawBody() as any as Card          // `as any as` — bypasses checking
```
Why it fails: `"hello" as number` and `expr as any as T` both tell the compiler to believe something it knows is false. The first converts a string literal to a number it never was; the second erases `any` and re-labels it `Card`, so `body.number` is checked as a string with zero proof from the runtime payload. These are design smells because the real type of the value is not known to the compiler at all — a genuine `unknown` plus validation would be honest.

**Complex — right**
```tsx
// zod v4 is the honest narrow: validate the unknown server payload, then
// the resulting typed object is proved by runtime parsing (no `as`).
import { z } from "zod"

const PaymentSchema = z.object({
  id: z.number(),
  ref_no: z.string(),
  amount_cents: z.number(),
  status: z.enum(["pending", "paid", "failed"]),
})
export type Payment = z.infer<typeof PaymentSchema>

export async function loadPayment(id: number): Promise<Payment> {
  const res = await api.get(`/api/payments/${id}/`)
  return PaymentSchema.parse(res.data)   // narrowing with proof, not an `as`
}
```
Why it works: `PaymentSchema.parse` runs zod's runtime schema check and returns the correctly-typed object. Without any assertion, `amount_cents` is guaranteed to be a number and `status` a valid enum by construction, so downstream checks are meaningful.

**Complex — wrong**
```tsx
const res = await api.get(`/api/payments/${id}/`)
return res.data as Payment          // unproved: shape could have changed
// vs worse: something as any as Payment
```
Why it fails: `res.data as Payment` relies only on the programmer's belief that the backend contract still matches; two `as` hops (`expr as any as Payment`) make it doubly unchecked. The §5 rule flags these as smells because they assert a more/less specific relationship that the runtime does not guarantee — the real fix is a zod schema (used elsewhere in the app for typed API payloads) so the narrowing carries evidence.
