# jbe-30yr examples — typescript.md § data-layer-typing

Topic section: **Data-Layer Typing & Type Inference from Runtime Schemas** (§1–§5). Project stack for complex examples: React 19, Vite 8, TS 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI (Quotery `ui/`).

---

### §1 — Define runtime data contracts with a Zod schema and derive their TypeScript types with `type T = z.infer<typeof schema>` so the schema is the single source of truth

**Simple — right**
```ts
import { z } from "zod"

export const UserSchema = z.object({
  email: z.string().email(),
  role: z.enum(["admin", "staff"]),
})

// Derived — never hand-written. The schema alone defines the shape.
export type User = z.infer<typeof UserSchema>
```

**Simple — wrong** — violates: "Define runtime data contracts with a Zod schema and derive their TypeScript types ... so the schema is the single source of truth"
```ts
import { z } from "zod"

const UserSchema = z.object({
  email: z.string().email(),
  role: z.enum(["admin", "staff"]),
})

// Hand-written, at risk of silently drifting from the schema above.
export interface User {
  email: string
  role: string // <-- wider than the union; schema changed, this didn't
}
```
Why it fails: Two sources of truth now exist. `UserSchema.role` is `"admin" | "staff"` but `User.role` is `string`. The moment the schema adds a value (say `"manager"`) or renames a field, the interface silently diverges and a valid parsed payload stops matching the type — the very drift the rule exists to prevent. Deriving via `z.infer<typeof UserSchema>` guarantees the interface cannot fall out of sync with the runtime validator.

**Complex — right**
Real code — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/tenant-settings/schemas.ts:8-20`:
```tsx
import { z } from "zod"
import type { TFunction } from "i18next"

export const ProfileSchema = z.object({
  name: z.string().min(1, "Name is required").max(255),
  email: z.string().email("A valid email is required"),
  ein: z.string().regex(/^\d{2}-\d{7}$/, "Must be format 12-3456789"),
  accent_color: z.string().regex(HEX_RE, "Must be a hex color like #1e40af"),
  // ... city, state, zip_code, address_1, address_2
})
// schema is the single source of truth; the form type is derived from it
export type ProfileValues = z.infer<typeof ProfileSchema>
```

When the schema needs translation keys and is built per-`useTranslation` instance, the same rule is applied to the returned schema via a factory — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/auth/pages/login.tsx:35-42`:
```tsx
function loginFormSchema(t: (key: string) => string) {
  return z.object({
    email: z.string().email(t("auth:login.validation.email_invalid")),
    password: z.string().min(1, t("auth:login.validation.password_required")),
  })
}

type LoginFormValues = z.infer<ReturnType<typeof loginFormSchema>>
```

The derived type feeds the form hook, keeping the runtime guard and the compile-time type identical even though the message strings live in i18next:
```tsx
const { register, handleSubmit } = useForm<LoginFormValues>({
  resolver: zodResolver(loginFormSchema(t)),
})
```

**Complex — wrong**
```tsx
const ProfileSchema = z.object({
  name: z.string().min(1).max(255),
  email: z.string().email(),
})

// Duplicated by hand; not z.infer-driven.
export interface ProfileFormValues {
  name: string
  email: string | null   // <-- field is impossible (schema has no .nullable());
}
```
Why it fails: `ProfileSchema.email` is `string`, so a printed `email: string | null` accepts a value the validator will always reject, and a real parsed `email: string` (valid) is not assignable to the null-branch type — a friction that appears the moment the form calls `zodResolver(ProfileSchema)` against a `useForm<ProfileFormValues>`. Because the interface was authored, not derived, nothing at compile time stops the two from disagreeing. Deriving `type ProfileFormValues = z.infer<typeof ProfileSchema>` removes the entire class of mismatch.

---

### §2 — Use `z.input<typeof s>` for the accepted input type and `z.output<typeof s>` for the validated output type, which differ when the schema uses `.transform()`

**Simple — right**
```ts
import { z } from "zod"

// Accepted: a string the user typed. Validated: a parsed number.
const PriceSchema = z.string().trim().transform((v, ctx) => {
  const n = Number(v.replace(",", "."))
  if (Number.isNaN(n)) {
    ctx.addIssue({ code: z.ZodIssueCode.custom, message: "Invalid price" })
    return z.NEVER
  }
  return n
})

export type PriceInput = z.input<typeof PriceSchema>   // string
export type PriceOutput = z.output<typeof PriceSchema> // number
```
The discriminator is declared once and both directions stay in sync when `.transform()` is added or removed.

**Simple — wrong** — violates: "Use `z.input<typeof s>` for the accepted input type and `z.output<typeof s>` for the validated output type"
```ts
// Ambiguous type — is it what the form sends or what it reads back?
type Price = string | number
```
Why it fails: A single union discards the direction. The form callback that submits `Price` (`string`) and the consumer that reads the parsed value (`number`) share one type, so the "how" of the `.transform()` is lost — swapping the transform below produces no type error anywhere. `PriceInput`/`PriceOutput` encode that the two shapes are separate contracts that differ only because of `.transform()`.

**Complex — right**
React Hook Form resolves against the *input* side while the parsed, transformed output flows to the mutation / server payload — here a comma-number the DB stores as `number`, with the input/prefill side expected as a formatted string:
```tsx
import { z } from "zod"
import { useForm } from "react-hook-form"
import { zodResolver } from "@hookform/resolvers/zod"

const taxRateSchema = z
  .string()
  .default("20")
  .transform((v, ctx) => {
    const n = Number(v.replace("%", ""))
    if (Number.isNaN(n)) {
      ctx.addIssue({ code: z.ZodIssueCode.custom, message: "Invalid rate" })
      return z.NEVER
    }
    return n
  })

type TaxRateInput = z.input<typeof taxRateSchema>   // string — what the field holds
type TaxRateOutput = z.output<typeof taxRateSchema> // number — what the API gets

const { register, handleSubmit } = useForm<{ tax: TaxRateInput }>({
  resolver: zodResolver(taxRateSchema),
})

const onSubmit = handleSubmit((raw) => {
  const parsed: TaxRateOutput = taxRateSchema.parse(raw.tax) // number
  mutation.mutate({ tax: parsed })                            // API expects number
})
```
The field `register`ts a `string`; the network payload is a `number`. `z.input`/`z.output` make both explicit against the same schema instance.

**Complex — wrong**
```tsx
const taxRateSchema = z.string().default("20").transform((v, ctx) => { /* ... */ })

// Only the output side is typed, so callers must lie about the input.
type TaxRate = z.output<typeof taxRateSchema> // number

const onSubmit = handleSubmit((raw) => {
  // raw.tax is a string at runtime, but TaxRate says number
  mutation.mutate({ tax: raw.tax as unknown as TaxRate })
})
```
Why it fails: Only half the contract is typed. `raw.tax` arrives as a `string` (the field value), yet `TaxRate` is `number`, so the cast `raw.tax as unknown as TaxRate` papers over a real runtime-type mismatch instead of surfacing it. Because the input side is not declared, the field's true type is never checked, and the double assertion is exactly the `expr as any as T` smell the section's sibling rules forbid. `z.input<typeof s>` on the resolver keeps the form honest and removes the need for the coercion.

---

### §3 — Derive response and request types from the schema instance by referring back to `typeof schema`, never the reverse

**Simple — right**
```ts
import { z } from "zod"

const QuoteBodySchema = z.object({ customer: z.string(), total: z.number() })

// Payload types are projections OF the schema, not schema sources.
type QuoteRequest = z.input<typeof QuoteBodySchema>
type QuoteResponse = z.output<typeof QuoteBodySchema>
```

**Simple — wrong** — violates: "Derive response and request types from the schema instance ... never the reverse"
```ts
// A hand-written interface DRIVES a schema that then wraps it.
interface QuoteRequest {
  customer: string
  total: number
}
// The schema is rebuilt off the interface — now TWO sources of truth.
import { z } from "zod"
const QuoteBodySchema: z.ZodType<QuoteRequest> = z.object({ ... })
```
Why it fails: The schema is no longer authoritative; it is re-implemented to satisfy an interface, so a field added to `QuoteRequest` won't exist on the validator and vice-versa. Validated output can be rejected or unexpectedly widened, and the drift is silent because the schema type-checks against the interface it was written to match. The rule's direction — schema → derived type — must never be inverted.

**Complex — right**
TanStack Query mutation where the server contract is `data` from an `useQuery` and the mutation `variables` from `useMutation` — both derived from one schema instance. Real reference shape: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/clients/components/delivery-address-form.tsx:55` (`export type DeliveryAddressFormValues = z.infer<ReturnType<typeof buildDeliveryAddressSchema>>`). Representative ApiQuery layer:
```tsx
import { z } from "zod"
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query"

const UpdateBankAccountSchema = z.object({
  bank_account_id: z.string().uuid(),
  account_name: z.string().min(1).max(255),
})

// Single source. Request + response both refer back to the schema instance.
type UpdateBankAccountRequest = z.input<typeof UpdateBankAccountSchema>
type UpdateBankAccountResponse = z.output<typeof UpdateBankAccountSchema>

function useUpdateBankAccount() {
  const qc = useQueryClient()
  return useMutation<UpdateBankAccountResponse, Error, UpdateBankAccountRequest>({
    mutationFn: (vars) => api.put("/bank-accounts", vars),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["bank-accounts"] }),
  })
}
```

**Complex — wrong**
```tsx
import { z } from "zod"

// Interface authored first...
interface UpdateBankAccount {
  bankAccountId: string
  accountName: string
}

// ...schema reverse-engineered to satisfy it.
const UpdateBankAccountSchema: z.ZodType<UpdateBankAccount> = z.object({
  bank_account_id: z.string().uuid(),
  account_name: z.string().min(1).max(255),
})
```
Why it fails: The wire keys are snake_case (`bank_account_id`) but the interface is camelCase (`bank_account_id` vs `account_name` — mismatched names `bankAccountId`), so the schema's `ZodType<UpdateBankAccount>` assertion is a lie the compiler tolerates only because the projection is hand-written. When the API renames a field the schema is updated but the interface is not, and every consumer of `UpdateBankAccount` keeps the stale shape while `useMutation<User, ...>` silently breaks on the wire. Referencing `typeof UpdateBankAccountSchema` (never a hand-built interface) makes the request/response types a mechanical projection that cannot desync.

---

### §4 — Extract a function's return shape with `ReturnType<typeof fn>` or `typeof` on an identifier to avoid duplicating the shape as a literal type

**Simple — right**
```ts
function createProductFormSchema() {
  return z.object({ sku: z.string().min(1), price: z.number().positive() })
}

// The shape is pulled from the function — it is never re-typed.
type ProductFormValues = z.infer<ReturnType<typeof createProductFormSchema>>
```

**Simple — wrong** — violates: "Extract a function's return shape with `ReturnType<typeof fn>` or `typeof` on an identifier to avoid duplicating the shape as a literal type"
```ts
function createProductFormSchema() {
  return z.object({ sku: z.string().min(1), price: z.number().positive() })
}

// Hand-listed literal duplicate of the shape above.
type ProductFormValues = {
  sku: string
  price: number
}
```
Why it fails: The literal re-states `sku`/`price` instead of reading them from `createProductFormSchema`. Add `.min(1000)` and `min`/`max` constraints flow into inference (e.g. output becomes stricter), but the literal doesn't reflect them; a future field added to the schema is invisible to every consumer typed by the literal. `ReturnType<typeof fn>` forwards the exact inferred shape, keeping one definition.

**Complex — right**
Real code — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/tenant-settings/components/bank-accounts-tab.tsx:35,53` and `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/products/pages/detail.tsx:105`:
```tsx
import { z } from "zod"
import { useForm } from "react-hook-form"
import { zodResolver } from "@hookform/resolvers/zod"
import { useTranslation } from "react-i18next"

function buildBankAccountSchema(t: ReturnType<typeof useTranslation>["t"]) {
  return z.object({
    label: z.string().min(1, t("bank_account.validation.label_required")),
    iban: z.string().min(8, t("bank_account.validation.iban_length")),
  })
}

// ReturnType<typeof fn> = the schema factory's exact return shape, one source of truth.
type BankAccountFormValues = z.infer<ReturnType<typeof buildBankAccountSchema>>

const BankAccountForm = () => {
  const { t } = useTranslation()
  const form = useForm<BankAccountFormValues>({
    resolver: zodResolver(buildBankAccountSchema(t)),
  })
  // ...
}
```

**Complex — wrong**
```tsx
function buildBankAccountSchema(t: Translation) {
  return z.object({
    label: z.string().min(1, t("bank_account.validation.label_required")),
    iban: z.string().min(8, t("bank_account.validation.iban_length")),
  })
}

// Duplicated shape — the form type and the schema can now diverge.
interface BankAccountFormValues {
  label: string
  iban: string
}

const form = useForm<BankAccountFormValues>({
  resolver: zodResolver(buildBankAccountSchema(t)), // schema adds a .max() later...
})
```
Why it fails: `useForm`'s generic and the resolver's schema come from two independent declarations. If the schema later adds `.max(34)` on `iban` or a new field like `bic`, the interface `BankAccountFormValues` never learns about it, so the form can submit a value the resolver rejects, and the parsed `BankAccount` output shape is wider than what the API expects. Because the factory's own return type was ignored (`ReturnType<typeof buildBankAccountSchema>`), the drift has no error until runtime.

---

### §5 — Apply `typeof` / `ReturnType` / `keyof` only to identifiers or type aliases, never to arbitrary expressions

**Simple — right**
```ts
// Identifier — legal.
const api = { get(path: string) { return { ok: true } } }
type ApiResult = ReturnType<typeof api.get>

// Type alias — legal.
type Schema = ReturnType<typeof buildFormSchema>
```

**Simple — wrong** — violates: "Apply `typeof` / `ReturnType` / `keyof` only to identifiers or type aliases, never to arbitrary expressions"
```ts
// TS can't resolve `typeof` on an arbitrary expression.
type Bad = ReturnType<typeof z.object({ id: z.string() }).parse>
//                                           ^^^^^^^^^^^^^^^^^^^^^^^ not an identifier
```
Why it fails: `typeof` and `ReturnType<...>` must reference a *named* identifier or alias; `z.object({...}).parse` is an inline expression with no vtable the compiler can query, so this is a compile error (and a leak of a validation concern into the type position). Either assign the schema to a name and use `ReturnType<typeof name>` — or, when the parsed *output* is wanted, use `z.output<typeof name>` from §2, which is the intended way to get a shape off a schema instance.

**Complex — right**
Real code — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/use-insights-identity.test.tsx:15` demonstrates `ReturnType<typeof hook>` applied to a named hook identifier for a fully typed mock:
```tsx
// named identifier — legal and the idiomatic way to mock a hook's return shape
vi.mocked(useAuth).mockReturnValue({
  me: null,
} as unknown as ReturnType<typeof useAuth>)

// The same identifier-based typeof is used on schema exports across the app:
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/tenant-settings/schemas.ts:20
const values = schema.parse({ name: "Quotery" })
```
And the build-side use of `keyof` on a named schema's inferred type:
```tsx
type ProfileKey = keyof z.infer<typeof ProfileSchema>
//                       ^^^^ named alias — legal
```

**Complex — wrong**
```tsx
import { useQuery } from "@tanstack/react-query"

function useCompanies() {
  // Named hook — fine to typeof.
  return useQuery({ queryKey: ["companies"], queryFn: listCompanies })
}

// Trying to extract the shape of the *call expression* instead of the identifier:
type Companies = ReturnType<typeof useCompanies().data>
//                                        ^^^^^^^^^^^^^ not an identifier -> error
```
Why it fails: `useCompanies()` is an observer *call*, not an identifier, so `typeof`/`ReturnType` have no stable type to reference — this is a parse/type error, not a subtle behavior difference. The same applies to `typeof (await fetch(...))` or `keyof (x.y())`. The fix is to bind the expression to a name first — `const companies = useCompanies()` then `ReturnType<typeof companies>` doesn't work either (instance, not type), so the correct route is `ReturnType<typeof useCompanies>` on the hook identifier (as the real mock does) plus `z.output<typeof schema>` for parsed data shapes. Rule: typeof/ReturnType/keyof must always sit on an identifier or a type alias, never inside a call expression.
