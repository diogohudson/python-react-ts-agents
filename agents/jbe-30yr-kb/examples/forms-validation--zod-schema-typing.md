# jbe-30yr examples — forms-validation.md § zod-schema-typing

Section: "Schema-driven typing with zod 4 (z.infer)" — Examples: `examples/forms-validation--zod-schema-typing.md`
Stack used in the Complex examples (matches `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui`): React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI.

---

### §1 — Derive form TypeScript types straight from the zod schema with `z.infer<typeof Schema>` so the schema is the single source of truth; do not hand-declare form types that can drift out of sync with validation.

**Simple — right**
```ts
import { z } from "zod"

const LoginSchema = z.object({
  email: z.string().email(),
  password: z.string().min(8),
})

type LoginValues = z.infer<typeof LoginSchema>
// LoginValues = { email: string; password: string }   -- derived, not hand-written
```

**Simple — wrong** — violates: "do not hand-declare form types that can drift out of sync with validation"
```ts
import { z } from "zod"

const LoginSchema = z.object({
  email: z.string().email(),
  password: z.string().min(8),
})

interface LoginValues {
  email: string
  password_again: string   // <- hand-written nickname; schema says `password`
}
```

Why it fails: The hand-written `LoginValues` is a duplicate source of truth. It references a field (`password_again`) that does not exist in `LoginSchema`, so the object you type with it will never validate, and the drift is invisible to TypeScript — the schema and the type both compile yet describe different shapes. In the Quotery codebase the types are derived at the schema (`ProfileValues`, `OperationsValues`, `NotificationsValues`) so a schema edit automatically retypes every consumer.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/schemas.ts:8-20  (excerpt)
import { z } from "zod"

export const ProfileSchema = z.object({
  name: z.string().min(1, "Name is required").max(255),
  email: z.string().email("A valid email is required"),
  ein: z.string().regex(/^\d{2}-\d{7}$/, "Must be format 12-3456789"),
  accent_color: z.string().regex(/^#[0-9A-Fa-f]{6}$/, "Must be a hex color like #1e40af"),
})
export type ProfileValues = z.infer<typeof ProfileSchema>
```

**Complex — wrong**
```tsx
import { z } from "zod"

export const ProfileSchema = z.object({
  name: z.string().min(1, "Name is required").max(255),
  email: z.string().email("A valid email is required"),
  accent_color: z.string().regex(/^#[0-9A-Fa-f]{6}$/, "Must be a hex color like #1e40af"),
})

export interface ProfileValues {
  name: string
  email: string
  accent_color: string
  ein?: string              // <- manual addition, no .min/.max/.regex backing
}
```

Why it fails: The interface hand-declares `ein?: string`, but the schema above has no `ein` field (or, if it did, no `.regex`). Consumers that read `values.ein` believe it is validated; the schema rejects it on `parse`. Source-of-truth drift means the type lies while validation tells the truth, and `useForm<ProfileValues>` then silently types fields the resolver will never accept.

---

### §2 — When a schema transforms input, use `z.input<typeof Schema>` for the raw form values and `z.infer<typeof Schema>` (the output) after `parse`, because inference differs across `.transform()`.

**Simple — right**
```ts
import { z } from "zod"

const AmountSchema = z.coerce.number().transform((n) => Math.round(n * 100))
type AmountForm = z.input<typeof AmountSchema>  // string  -- what the input holds
type AmountStored = z.infer<typeof AmountSchema> // number -- after parse
```

**Simple — wrong** — violates: "inference differs across .transform()"
```ts
import { z } from "zod"

const AmountSchema = z.coerce.number().transform((n) => Math.round(n * 100))
type AmountForm = z.infer<typeof AmountSchema> // number, but the input is actually string
```

Why it fails: The wrong declaration uses `z.infer` for the *pre-parse* state. `z.coerce.number()` yields a `string` input shape, and `z.infer` gives the transformed `number` output — so `AmountForm` claims the input is a `number` when react-hook-form's field actually holds a `string`. That mis-types `register("amount")` and `.parse()` call sites, and silently re-introduces the very drift §1 forbids.

**Complex — right**
```tsx
// ui/ example modeled on tenant numeric fields (cf. ops template using z.coerce.number)
import { z } from "zod"

export function buildOperationsSchema() {
  return z.object({
    tax_pct: z.coerce.number().min(0).max(100),
    max_discount_pct: z.coerce.number().min(0).max(100),
    quote_item_code_field: z.enum(["sku", "internal_code", "export_code", "import_code"]).default("sku"),
  })
}

// raw form values (inputs are strings for the coerce.number fields)
type OpsFormValues = z.input<ReturnType<typeof buildOperationsSchema>>
// parsed output (numbers after .coerce supersede the string input)
type OpsPersisted = z.infer<ReturnType<typeof buildOperationsSchema>>
```

**Complex — wrong**
```tsx
import { z } from "zod"

export function buildOperationsSchema() {
  return z.object({
    tax_pct: z.coerce.number().min(0).max(100),
    max_discount_pct: z.coerce.number().min(0).max(100),
  })
}

// BUG: .coerce inputs are strings; using z.infer types them as number pre-parse
type OpsFormValues = z.infer<ReturnType<typeof buildOperationsSchema>>
```

Why it fails: `z.coerce.number()` in zod 4 validates against the *parsed* number but the *input* that react-hook-form hands to the field is a string (empty input coerces to `0`, "12.5" coerces to `12.5`). Typing the form with `z.infer` labels every numeric input as `number`, so null/empty state is typed as `0` instead of `""`, `defaultValues` no longer matches the schema's input shape, and type-checking passes while `form.getValues().tax_pct` disagrees with what the input actually holds. Use `z.input` for the raw form and `z.infer` only after `parse`.

---

### §3 — Wire zod into the form with the zodResolver in `useForm({ resolver: zodResolver(schema) })` so validation and types stay driven by one schema; do not duplicate inline register rules alongside a zod schema.

**Simple — right**
```tsx
import { useForm } from "react-hook-form"
import { zodResolver } from "@hookform/resolvers/zod"
import { z } from "zod"

const S = z.object({ email: z.string().email(), password: z.string().min(8) })
type V = z.infer<typeof S>

const form = useForm<V>({ resolver: zodResolver(S) })
```

**Simple — wrong** — violates: "do not duplicate inline register rules alongside a zod schema"
```tsx
import { useForm } from "react-hook-form"
import { z } from "zod"

const S = z.object({ email: z.string().email(), password: z.string().min(8) })

// Two validation systems describing the same shape
const form = useForm({
  rules: {
    email: { required: true, pattern: /^[^@\s]+@[^@\s]+\.\S+$/ },
    password: { required: true, minLength: { value: 8, message: "Min 8" } },
  },
})
```

Why it fails: There are now two sources of truth — the zod schema and the RHF `rules`. Change `min(8)` to `min(10)` in the schema and the inline `minLength: 8` still enforces the old rule, so the UI accepts passwords the schema rejects (or vice-versa). The resolver pattern exists precisely to keep this single-sourced, which is the Quotery pattern (`useZodForm<BankAccountFormValues>(schema, …)`).

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/bank-accounts-tab.tsx:73-76  (real wiring)
const schema = useMemo(() => buildBankAccountSchema(t), [t])
const form = useZodForm<BankAccountFormValues>(schema, {
  defaultValues: EMPTY_BANK_ACCOUNT,
})
```

**Complex — wrong**
```tsx
// Same component, but hand-spread inline rules beside a zod schema
const schema = useMemo(() => buildBankAccountSchema(t), [t])
const form = useForm({
  resolver: zodResolver(schema),
  defaultValues: EMPTY_BANK_ACCOUNT,
  rules: {
    name: { required: "Name is required" },          // duplicate of schema .min(1)
    account_number: { pattern: /^\d+$/, message: "Digits" }, // duplicate of schema regex
  },
})
```

Why it fails: Setting `resolver` *and* `rules` for the same fields splits authority. react-hook-form applies both, ordering them inconsistently, so the `rules` message can win over the schema's i18n message, and two edits are required whenever a rule changes. The real form passes only the schema (through `useZodForm`) and relies on the resolver so the schema is the one place validation and its user-facing messages live.

---

### §4 — Match the zod primitive to the field's stored type (`z.string` for text, `z.number`/`z.coerce.number` for numeric inputs) rather than using coercion loosely where the input differs from the output.

**Simple — right**
```ts
import { z } from "zod"

const S = z.object({
  qty: z.coerce.number().int().min(1),   // numeric input -> number result
  note: z.string().max(255),             // text input  -> string result
})
```

**Simple — wrong** — violates: "using coercion loosely where the input differs from the output"
```ts
import { z } from "zod"

const S = z.object({
  qty: z.string().min(1),   // input is string, output stays string
})
```

Why it fails: A quantity should be stored as a number, but `z.string().min(1)` keeps it a string end to end — nothing tells the DB layer it is numeric, and downstream `> 0` comparisons behave string-wise. Loosely coercing at the wrong layer (string where a number is meant) hides the type mismatch instead of matching the primitive to the stored type.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/schemas.ts:23-31  (numeric ops fields coerce then clamp)
const OperationsSchema = z.object({
  tax_pct: z.coerce.number().min(0).max(100),
  max_discount_pct: z.coerce.number().min(0).max(100),
  min_margin_pct: z.coerce.number().min(0).max(100).nullable().default(null),
  margin_health_green_min: z.coerce.number().min(0).max(100).default(30),
})
```

**Complex — wrong**
```tsx
// Percentages typed as free strings — no clamp, no numeric output
const OperationsSchema = z.object({
  tax_pct: z.string().min(1).max(3),              // "abc" passes; 150 is accepted
  max_discount_pct: z.string().min(1).max(3),
  min_margin_pct: z.string().nullable().default(null),
})
```

Why it fails: `z.string()` gives an unclamped free-text field: percentages like `150` or garbage like `"abc"` pass validation and are stored as strings, so `0..100` bounds are never enforced and arithmetic consumers break. The real code instead uses `z.coerce.number()` with `.min(0).max(100)` — the primitive matches the numeric stored type and the coercion is intentional because an input control produces a string you want converted to a number.

---

### §5 — Use `getDefault()` (or schema defaults) as the `useForm` defaultValues source so defaults are defined once in the schema, not duplicated in the component.

**Simple — right**
```ts
import { z } from "zod"

const S = z.object({
  role: z.enum(["admin", "staff"]).default("staff"),
  notify: z.boolean().default(true),
})
// useForm<S>({ defaultValues: S.getDefault() })
```

**Simple — wrong** — violates: "defaults are defined once in the schema, not duplicated in the component"
```ts
import { z } from "zod"

const S = z.object({
  role: z.enum(["admin", "staff"]).default("staff"),
  notify: z.boolean().default(true),
})
// In the component...
const DEFAULT = { role: "admin", notify: true }  // hand-copied, says "admin" not "staff"
const form = useForm<S>({ defaultValues: DEFAULT })
```

Why it fails: The default `"staff"` lives in the schema but the component hard-codes `"admin"`. The two disagree — users always open the form as admin while the schema's own `parse` against no-provided-value yields staff. Duplicating defaults across schema and component means one of them is always stale; `getDefault()` funnels the schema's single definition into `defaultValues`.

**Complex — right**
```tsx
// cf. OperationsSchema in ui/src/features/tenant-settings/schemas.ts — schema carries .default() values
const schema = useMemo(() => buildOperationsSchema(), [])
// single definition: schema.getDefault() feeds useForm, editing resets to the same source
const form = useZodForm<z.input<typeof schema>>(schema, {
  defaultValues: schema.getDefault(),
})

function resetToDefault() {
  form.reset(schema.getDefault())
}
```

**Complex — wrong**
```tsx
const schema = useMemo(() => buildOperationsSchema(), [])

// Defaults re-declared in the component, drifting from the schema's .default(...)
const DEFAULT_OPS = {
  tax_pct: 7,
  max_discount_pct: 10,
  min_margin_pct: null,
  cost_mode: "fixed",
} as z.input<typeof schema>
const form = useForm({ resolver: zodResolver(schema), defaultValues: DEFAULT_OPS })
```

Why it fails: Every default is stated twice — once in the schema's `.default(...)` chain and again in `DEFAULT_OPS` in the component. Editing `tax_pct`'s default in the schema leaves the component constant stale, so a fresh form opens with the old value while `parse()` of an empty submit yields the new one. `schema.getDefault()` removes the second definition so a schema-side change propagates to both initial render and `reset()` without a parallel edit.

---

### §6 — Let TypeScript infer the `useForm` generic from the resolver; annotate `type FormValues = z.infer<typeof schema>` and pass it explicitly when the resolver does not flow the type through a wrapper. Never hardcode form values as `any` or a loose object.

**Simple — right**
```tsx
const S = z.object({ email: z.string().email() })
type V = z.infer<typeof S>

// Explicit generic so values and errors are typed
const form = useForm<V>({ resolver: zodResolver(S) })
form.register("email") // types check
```

**Simple — wrong** — violates: "Never hardcode form values as `any` or a loose object"
```tsx
const S = z.object({ email: z.string().email() })

const form = useForm<any>({ resolver: zodResolver(S) }) // any erases the schema type
```

Why it fails: `useForm<any>` erases every field binding to `any`, so `form.register("typoed_field")` and `form.setError("nope", ...)` compile without error — the same drift §1 forbids is reintroduced by the generic. TypeScript can no longer catch a misspelled field name or a mismatched `setError` argument, and `errors.email` is untyped.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/bank-accounts-tab.tsx:53,74  (real pattern)
type BankAccountFormValues = z.infer<ReturnType<typeof buildBankAccountSchema>>

const schema = useMemo(() => buildBankAccountSchema(t), [t])
const form = useZodForm<BankAccountFormValues>(schema, {
  defaultValues: EMPTY_BANK_ACCOUNT,
})
```

**Complex — wrong**
```tsx
// useZodForm narrowed to any — no infer, no generic
const form = useZodForm<Record<string, unknown>>(schema, {
  defaultValues: EMPTY_BANK_ACCOUNT as Record<string, unknown>,
})
```

Why it fails: `Record<string, unknown>` is a loose object — every field access is `unknown`, so `form.setValue("account_number", 42)` compiles, `errors.account_number` is `unknown`, and the zod schema's literal union (`"checking" | "savings"` for `account_type`) provides no narrowing at the call site. Because the wrapper (`useZodForm`) does not always flow the schema type through, the rule is to annotate the generic explicitly as `z.infer<ReturnType<typeof buildBankAccountSchema>>` — as the real file does — instead of falling back to an untyped map.
