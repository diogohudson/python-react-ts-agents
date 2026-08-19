# jbe-30yr examples — forms-validation.md § error-per-field

## Field references

- `formState.errors.<fieldName>` — per-field messages (react-hook-form)
- `Form` + `FormField` shared wrappers — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/`
- `useZodForm` — pre-wires `zodResolver` + `shouldFocusError: true` — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/use-zod-form.ts`

---

### §1 — Read per-field errors instead of a single top-level "form invalid" message
Read per-field errors from `formState.errors.<fieldName>` and render or focus based on that exact path; do not show a single top-level "form invalid" message that hides which field actually failed.

**Simple — right**
```tsx
const { register, formState } = useForm<{ email: string; name: string }>({
  resolver: zodResolver(schema),
})
const emailError = formState.errors.email?.message
const nameError = formState.errors.name?.message
// render each error next to its own field
```
**Simple — wrong** — violates: "read per-field errors from formState.errors.<fieldName>"
```tsx
const { register, formState } = useForm({ resolver: zodResolver(schema) })
return (
  <>
    {!formState.isValid && <p role="alert">Please fix the invalid fields above.</p>}
    {/* no reference to which field failed, user has to hunt */}
  </>
)
```
Why it fails: A single `isValid ?`-driven banner hides WHICH field failed. `formState.isValid` is also computed only after the whole schema evaluates; it gives no path, so the user and any focus/scroll logic cannot tell where to fix. §1 requires reading the exact `errors.<fieldName>` path so the message, border, and focus target are per-field.

**Complex — right** — uses the real project shared wrapper
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/form-field.tsx:29
// reads formState.errors[name]?.message and renders it next to the field.
import { FormField } from "@/shared/forms/form-field"
import { Form } from "@/shared/forms/form"
import { useZodForm } from "@/shared/forms/use-zod-form"

const schema = z.object({ email: z.string().email(), name: z.string().min(2) })
type Values = z.infer<typeof schema>

export function ContactForm() {
  const form = useZodForm<Values>(schema)
  return (
    <Form form={form}>
      <FormField
        form={form}
        name="name"
        label="Name"
        render={(field, error) => (
          <Input {...field} aria-invalid={Boolean(error)} placeholder="Jane Smith" />
        )}
      />
      <FormField
        form={form}
        name="email"
        label="Email"
        render={(field, error) => (
          <Input {...field} type="email" aria-invalid={Boolean(error)} />
        )}
      />
    </Form>
  )
}
```
**Complex — wrong**
```tsx
const { register, handleSubmit, formState } = form
return (
  <form onSubmit={handleSubmit(onValid)}>
    {!formState.isValid && (
      <div role="alert" className="rounded bg-destructive/10 p-3">
        There are errors — please review the form.
      </div>
    )}
    <input {...register("name")} />
    <input {...register("email")} />
  </form>
)
```
Why it fails: Same defect at scale, and worse: `formState.isValid !== true` also fires before any submit while the user is mid-typing an empty form, so the banner is both unhelpful and noisy. `FormField` already wires the per-field `role="alert"` message (form-field.tsx:58) and `aria-invalid`/`aria-describedby` (form-field.tsx:35-47); collapsing to one banner throws that per-field a11y work away and gives keyboard/screen-reader users no target.

---

### §2 — Set the validation `mode` in `useForm` to choose when field errors appear
Set the validation `mode` in `useForm` (onChange/onBlur/onSubmit/onTouched/all, default onSubmit) to choose when field errors appear; do not ignore mode so errors only surface on submit even for inline fields that should validate on blur/change.

**Simple — right**
```tsx
// validate on blur + on re-render so errors clear as the user corrects
useForm({ resolver: zodResolver(schema), mode: "onTouched" })
```
**Simple — wrong** — violates: "do not ignore mode so errors only surface on submit"
```tsx
const { register, formState } = useForm({ resolver: zodResolver(schema) })
// mode defaults to "onSubmit" — an inline email field shows no error
// until the user clicks submit, even after they tab past a bad value.
```
Why it fails: `mode` defaults to `onSubmit`, so `formState.errors` stays empty during typing/blur for inline fields. §2 wants the mode chosen deliberately (e.g. `onBlur`/`onTouched`) for fields that should validate inline; leaving it at default hides every field error until a submit attempt.

**Complex — right** — contrasts with the project wrapper that relies on the default
```tsx
// The project shared wrapper explicitly preserves the caller's mode override:
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/use-zod-form.ts:20-22
const form = useZodForm<Values>(schema, { mode: "onTouched" })
// → useForm({ shouldFocusError: true, mode: "onTouched", resolver })
```
**Complex — wrong**
```tsx
const form = useZodForm<Values>(schema) // mode left at default "onSubmit"
return (
  <Form form={form}>
    <FormField form={form} name="email" label="Email"
      render={(field, error) => <Input {...field} />} />
  </Form>
)
```
Why it fails: With `mode: "onSubmit"`, tabbing out of a bad email shows no inline error — the `FormField` error paragraph (form-field.tsx:57-63) renders only after submit. For a high-visibility inline field this is too late and forces a submit round-trip to discover the mistake. §2 says pick the mode the field needs; only critical identifier fields that should pin to submit are exempt.

---

### §3 — Call `setError(name, { message })` in the catch of an async submit
Call `setError(name, { message })` in the catch of an async submit to place server-side failures onto the field and flip `formState.isSubmitSuccessful` back to false; do not let a rejected async onSubmit be silently swallowed.

**Simple — right**
```tsx
const onSubmit = async (values: Values) => {
  try {
    await api.create(values)
  } catch (err) {
    const msg = err instanceof AppError && err.field === "email"
      ? err.message
      : "Something went wrong"
    setError("email", { type: "server", message: msg })
  }
}
```
**Simple — wrong** — violates: "do not let a rejected async onSubmit be silently swallowed"
```tsx
const onSubmit = async () => {
  try {
    await api.create(values)
  } catch {
    // empty — rejection is dropped, field shows nothing, isSubmitSuccessful stays true
  }
}
```
Why it fails: An empty `catch` swallows the server rejection: the user sees no field error, and `formState.isSubmitSuccessful` flips to `true` so any success-style UI (clear/reset/toast) runs even though the call failed. §3 requires mapping that rejection to `setError(field, { message })`, which both surfaces the error on the right field and resets the submit-success flag.

**Complex — right** — the project maps server `AppError.fields` back to per-field
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/suppliers/components/finance-profile-form.tsx:72-86
onError: (err) => {
  if (err instanceof AppError && err.fields) {
    for (const [field, msgs] of Object.entries(err.fields)) {
      if (msgs && msgs.length > 0) {
        form.setError(field as keyof FinanceProfileFormValues, {
          type: "server",
          message: msgs[0],
        })
      }
    }
    return
  }
  showError(err)
}
```
**Complex — wrong**
```tsx
onError: (err) => {
  // swallows AppError.fields; only shows a generic toast, no per-field placement
  toast.error(t("finance_profile.save_failed"))
}
```
Why it fails: The mutation's `onError` returns a generic toast and ignores `err.fields`, so a server-side validation failure (e.g. a rejected tax_form_type) is never placed on `ap_notes`/`tax_form_type` fields via `setError`. The field looks clean while the user's save silently failed; §3's whole point is routing the structured server rejection to the exact `errors.<fieldName>` path.

---

### §4 — Handle error focus manually via the field ref when the spec requires
Handle error focus manually via the field ref (`register`'s ref / `Controller`'s `field.ref`) when focusing the first invalid input is required; do not assume RHF focuses invalid fields for you.

**Simple — right**
```tsx
const firstErrorName = Object.keys(formState.errors)[0]
const ref = register("email").ref
typeof ref === "function" && ref(form.elements.namedItem("email")) // coarse focus for controlled fields
```
**Simple — wrong** — violates: "do not assume RHF focuses invalid fields for you"
```tsx
const onSubmit = () => {
  // relies on default behavior with no shouldFocusError configuration
  // — if it was disabled, the user lands on an error with no focus target
}
```
Why it fails: react-hook-form only auto-focuses when `shouldFocusError` is on (the project wrapper sets it, `use-zod-form.ts:21`); if a caller disables it or a `Controller` field doesn't hold a real ref, nothing brings the first invalid input into view. §4 says own the focus jump explicitly via `field.ref` rather than trusting the default.

**Complex — right** — note the project default is `shouldFocusError: true`
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/use-zod-form.ts:8-12,21
// useZodForm already sets shouldFocusError: true, so RHF focuses the first
// invalid field on submit (a11y win). For a Controller field you must attach
// field.ref so the focus lands on the real input:
<Controller
  control={form.control}
  name="tax_form_type"
  render={({ field }) => (
    <Select
      value={field.value}
      onValueChange={field.onChange}
      ref={field.ref}   // focus target for the first-invalid jump
      onKeyDown={(e) => { if (e.key === "Enter") form.handleSubmit(onSubmit)() }}
    />
  )}
/>
```
**Complex — wrong**
```tsx
<Controller
  control={form.control}
  name="tax_form_type"
  render={({ field }) => (
    <Select value={field.value} onValueChange={field.onChange} /> // field.ref dropped
  )}
/>
```
Why it fails: Dropping `field.ref` on a `Controller` render means react-hook-form's `shouldFocusError` has no element to focus — the auto-focus jump silently becomes a no-op for that select, so the first invalid field never receives focus. §4 wants `field.ref` threaded onto the real input even when the project default helps, because default focus is only as good as the ref you hand it.
