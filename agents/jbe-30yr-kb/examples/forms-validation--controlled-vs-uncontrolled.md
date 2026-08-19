# jbe-30yr examples — forms-validation.md § controlled-vs-uncontrolled

> Section source: `forms-validation.md` → "Controlled vs uncontrolled inputs (register vs Controller)" (5 rules).
> Project stack used in the Complex examples: React 19, Vite 8, TS 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI. The Quotery codebase shapes these through `useZodForm` (`ui/src/shared/forms/use-zod-form.ts`), `Form`/`FormField` (`ui/src/shared/forms/`), and `Controller` reserved for external controlled inputs like `PhoneInput` (`ui/src/features/clients/components/delivery-address-form.tsx:382-393`).

---

### §1 — Use `register()` with native inputs and let React Hook Form manage them uncontrolled unless the input is an external controlled component (React-Select, AntD, MUI); the library "embraces uncontrolled components and native inputs". Do not wrap every input in a Controller when a native input's ref and native behavior suffice.

**Simple — right**
```jsx
const { register, handleSubmit } = useForm()
<form onSubmit={handleSubmit(submit)}>
  <input {...register("email")} />
  <input type="password" {...register("password")} />
</form>
```
Native inputs stay controlled by React Hook Form via their `ref` and value registration — no re-render per keystroke, no wrapper.

**Simple — wrong** — violates: "Do not wrap every input in a Controller when a native input's ref and native behavior suffice."
```jsx
const { control, handleSubmit } = useForm()
<form onSubmit={handleSubmit(submit)}>
  <Controller
    control={control}
    name="email"
    render={({ field }) => <input {...field} />}
  />
  <Controller
    control={control}
    name="password"
    render={({ field }) => <input type="password" {...field} />}
  />
</form>
```
Why it fails: an external controlled component was not needed. Native `<input>` already exposes a `ref` and native value/change behavior that `register()` consumes directly. Wrapping every native input in `Controller` adds a render-prop component per field, forces a re-render of that subtree on every keystroke, and adds noise — exactly what the rule forbids.

**Complex — right**
```tsx
// ui/src/features/clients/components/delivery-address-form.tsx:247-261
import { FormField } from "@/shared/forms/form-field"
import { Input } from "@/shared/ui/input"

// Native <Input> stays uncontrolled; FormField registers it via register(),
// letting RHF hold the value through its ref. No Controller needed.
<FormField
  form={form}
  name="label"
  label={t("detail.addresses.form.label", { defaultValue: "Label" })}
  required
  render={(field, error) => (
    <Input
      {...field}
      placeholder={t("detail.addresses.form.label_placeholder", { defaultValue: "Headquarters" })}
      className={error ? "border-destructive focus-visible:ring-destructive" : ""}
    />
  )}
/>
```
This is the Quotery idiom: native Radix/`Input` parts are registered uncontrolled via the project `Form`/`FormField` glue. The wrapper only renders the field's error state — it does not make the input controlled.

**Complex — wrong**
```tsx
import { Controller, useForm } from "react-hook-form"
import { Input } from "@/shared/ui/input"

// Every native input wrapped in Controller — the anti-pattern.
<Controller
  control={form.control}
  name="label"
  render={({ field }) => (
    <Input {...field} placeholder="Headquarters" />
  )}
/>
<Controller
  control={form.control}
  name="address_1"
  render={({ field }) => <Input {...field} />}
/>
```
Why it fails: `label` and `address_1` are ordinary text inputs — the same `<Input>` registered uncontrolled everywhere else in the form. Reading `formState.errors.label` still works either way, but the `Controller` version re-renders each `Input` subtree on every change and breaks the file's own consistency (native inputs go through `FormField`, only genuinely external widgets go through `Controller`).

---

### §2 — Wrap only external controlled components in `Controller` and pass the render-prop form `({ field }) => <MySelect {...field} />` that spreads `field` onto the input.

**Simple — right**
```jsx
<Controller
  control={control}
  name="country"
  render={({ field }) => <ReactSelect {...field} state="default" />}
/>
```
The external, ref-less control (React-Select here) is the ONE case where you need `Controller`: RHF cannot drive it with a plain ref, so the render-prop hands it `field` wrapped in `{...field}` (value, onChange, onBlur, ref, name).

**Simple — wrong** — violates: "Wrap only external controlled components in Controller"
```jsx
const { register } = useForm()
<ReactSelect state="default" {...register("country")} /> // React-Select has no ref
```
Why it fails: dropping `register()` onto an external controlled component is a silent no-op — React-Select (AntD, MUI, etc.) does not forward a native ref the way a DOM input does, so RHF never registers the field. The value never lands in form state and validation on `country` always runs against an empty value.

**Complex — right**
```tsx
// ui/src/features/clients/components/delivery-address-form.tsx:382-393
<Controller
  control={form.control}
  name="contact_phone"
  render={({ field }) => (
    <PhoneInput
      id={field.name}
      value={(field.value as string) ?? ""}
      onChange={field.onChange}
      onBlur={field.onBlur}
    />
  )}
/>
```
`PhoneInput` is an external mask-controlled widget that takes `value`/`onChange` props, not a forwarded ref — so it is wrapped in `Controller` and fed `field` directly. Every other native `<Input>` in the same dialog uses `FormField` uncontrolled; only this genuinely external widget gets a `Controller`.

**Complex — wrong**
```tsx
import { Controller } from "react-hook-form"
import { PhoneInput } from "@/shared/components/phone-input"

// PhoneInput wrapped in Controller but field is NOT fed through —
// value/onChange silently dropped, field never reaches the widget.
<Controller
  control={form.control}
  name="contact_phone"
  render={() => (
    <PhoneInput id="contact_phone" />
  )}
/>
```
Why it fails: the render-prop ignores `field`, so the controlled `PhoneInput` renders with no `value` and never calls `field.onChange`. The masked widget stays visually empty and every keystroke is lost — the value in `form.control` is never updated, and submit sends an empty `contact_phone`. The point of `Controller` is passing `field` onto the external component; omitting it makes the wrapper pointless.

---

### §3 — Give `Controller` a concrete `defaultValue` via `useForm` defaultValues or the field-level prop; never pass `undefined` — a `field.value` that is `undefined` on first render makes the input start uncontrolled and triggers React's "changing uncontrolled to controlled" warning.

**Simple — right**
```jsx
const { control } = useForm({ defaultValues: { country: "US" } })
<Controller control={control} name="country" render={({ field }) => <ReactSelect {...field} />} />
```
`country` gets a real initial string, so `field.value` is defined on first render and the external widget is controlled from the start.

**Simple — wrong** — violates: "never pass `undefined`"
```jsx
const { control } = useForm() // no defaultValues for country
<Controller control={control} name="country" render={({ field }) => <ReactSelect {...field} />} />
```
Why it fails: with no `defaultValues`, `field.value` is `undefined` on first render, so the widget mounts uncontrolled. The moment the user picks a country and RHF flips it to a string, React logs "`Input`... A component is changing an uncontrolled input to be controlled" — a state-transition bug that also produces a flash of empty UI.

**Complex — right**
```tsx
// The form seeds ALL fields with concrete defaults — ui/src/features/ar/hooks/use-invoice-form.ts:94-106
const form = useZodForm<InvoiceFormValues>(schema, {
  defaultValues: {
    client_id: "",
    payment_term_id: "",
    issue_date: new Date().toISOString().slice(0, 10),
    due_date: "",
    discount_pct: "",
    tax_amount: "",
    notes_customer: "",
    notes_internal: "",
    items: [{ ...EMPTY_LINE_ITEM }],
  },
})

// The external client/payment-term selects are wired via Controller whose
// field.value is ALWAYS defined because the form was given concrete defaults.
<Controller
  control={form.control}
  name="client_id"
  render={({ field }) => (
    <ComboboxTrigger value={String(field.value ?? "")} onChange={(v) => field.onChange(v)} />
  )}
/>
```
Giving `useForm` (here `useZodForm`) a full `defaultValues` object guarantees every `Controller` field.value is concrete — even the string `""` — so no field ever starts uncontrolled.

**Complex — wrong**
```tsx
const form = useZodForm<InvoiceFormValues>(schema) // no defaultValues at all

<Controller
  control={form.control}
  name="client_id"
  render={({ field }) => (
    <ComboboxTrigger value={String(field.value ?? "")} onChange={(v) => field.onChange(v)} />
  )}
/>
```
Why it fails: leaving `client_id` out of `defaultValues` leaves `field.value` `undefined` on first render, so the Combobox mounts with an uncontrolled initial state and jumps to controlled once the user selects a client. In an edit/read flow where `client_id` may legitimately be `""` (see the `useInvoiceForm` schema at `ui/src/features/ar/hooks/use-invoice-form.ts:53-58`), the field starts uncontrolled, triggering React's "changing uncontrolled input to be controlled" console warning.

---

### §4 — When a component does not forward the ref the standard way (e.g. it exposes `inputRef`/`innerRef`), destructure the register result (`const { ref, ...rest } = register('name')`) and pass each property manually; do not assume every third-party input forwards ref and do not spread `register()` outright when it does not.

**Simple — right**
```jsx
const { ref, ...rest } = register("keyword")
<input ref={ref} {...rest} /> // DOM input forwards ref normally — fine to spread
```
Native elements forward the ref positionally, so spreading `register()` works.

**Simple — wrong** — violates: "do not spread `register()` outright when it does not [forward ref]"
```jsx
const { register } = useForm()
<MyFuzzyInput {...register("keyword")} innerRef={undefined} />
// MyFuzzyInput ignores `ref` — it reads node.inputRef, never forwarded.
```
Why it fails: `MyFuzzyInput` does not forward a standard `ref` — it reads `node.inputRef` (or `innerRef`) instead. Spreading `register()` passes `ref`, which the component ignores, so RHF never attaches the input node; focus-on-error and field registration both silently break.

**Complex — right**
```tsx
import { Controller, type Control } from "react-hook-form"

// A legacy/third-party combo that exposes `inputRef`, not a standard ref.
interface ExternalSelectProps {
  inputRef?: (node: HTMLInputElement | null) => void
  value: string
  onChange: (v: string) => void
}

// Destructure register() so the non-standard ref can be handed over
// manually instead of assuming the component forwards `ref`.
function LegacyField() {
  const { register } = useForm()
  const { ref, ...rest } = register("country")
  return <ExternalSelect inputRef={ref} value={""} onChange={() => {}} {...rest} />
}

// Controller passes `field.ref` explicitly the same way.
<Controller
  control={control}
  name="country"
  render={({ field }) => (
    <ExternalSelect inputRef={field.ref} value={field.value} onChange={field.onChange} />
  )}
/>
```
When the target component exposes `inputRef`/`innerRef` instead of forwarding a standard `ref`, you destructure the register result and pass `ref` to the component's own ref prop — never assume it accepts `{...register()}` wholesale.

**Complex — wrong**
```tsx
import { FormField } from "@/shared/forms/form-field"
import { Combobox } from "@/shared/ui/combobox" // exposes innerRef, no standard ref

<FormField
  form={form}
  name="country"
  label="Country"
  render={(field) => (
    <Combobox
      {...register("country")} // ref is spread, Combobox reads innerRef → lost
    />
  )}
/>
```
Why it fails: `<Combobox>` reads `innerRef`, not a standard forwardRef — but `{...register("country")}` only supplies the `ref` key the component never reads, so the field node is never attached to the DOM. That breaks error focus-on-submit and leaves the field unregistered; the value is silently dropped. Destructuring `const { ref, ...rest } = register("country")` and passing `innerRef={ref}` would fix it.

---

### §5 — To drive a field's value from outside the form, use the `useForm` `values` option instead of reaching for `Controller`.

**Simple — right**
```jsx
const asyncValue = useMyAsyncValue() // changes over time
const { register } = useForm({ values: { referral_code: asyncValue } })

<input {...register("referral_code")} />
```
The `values` option syncs the field whenever `asyncValue` changes — the form follows external state without a render-prop wrapper to force it controlled.

**Simple — wrong** — violates: "use the `useForm` `values` option instead of reaching for Controller"
```jsx
const asyncValue = useMyAsyncValue()
const { control, register } = useForm()

// Reaching for Controller JUST to push an external value in
<Controller
  control={control}
  name="referral_code"
  render={({ field }) => <input {...field} />}
/>
```
Why it fails: a plain native `<input>` was pulled under `Controller` only to feed an outside value in. The `values` option already does that cleanly and keeps the input uncontrolled — the `Controller` is pure overhead and makes a native input controlled for no reason.

**Complex — right**
```tsx
// ui/src/features/clients/components/delivery-address-form.tsx:135-143
// External async state (zip.tax autofill) drives city/state WITHOUT Controller:
const zipValue = useWatch({ control: form.control, name: "postal_code" }) ?? ""
const { status: zipStatus, data: zipData } = useZipAutofill(zipTouched ? zipValue : "")

useEffect(() => {
  if (zipStatus !== "success" || !zipData) return
  form.setValue("city", zipData.city, { shouldDirty: true })
  form.setValue("state", zipData.state, { shouldDirty: true })
}, [zipStatus, zipData, form])
```
When server/async data must land in a field, the Quotery codebase writes it with `form.setValue(...)` (optionally `shouldDirty`), or seeds via `form.reset(...)` (`use-invoice-form.ts:116-134`). Fields stay uncontrolled through `FormField`; no `Controller` is added just to inject external values.

**Complex — wrong**
```tsx
import { Controller } from "react-hook-form"

// Wrapping a native City input in Controller purely to force autofill in.
<Controller
  control={form.control}
  name="city"
  render={({ field }) => (
    <Input
      {...field}
      value={zipData?.city ?? field.value}
      onChange={field.onChange}
    />
  )}
/>
```
Why it fails: `city` is a native text input, so forcing it under `Controller` to show the zip.tax autofill value turns a normal uncontrolled field into a controlled one, adds a per-render render-prop subtree, and re-implements by hand what `values`/`setValue` already do. The same external data is pushed in far more simply with `form.setValue("city", zipData.city, { shouldDirty: true })` (see `delivery-address-form.tsx:141-142`).

---

All §N are self-contained. Detection references grouped by rule:
- §1/§2 — `rg -rn "Controller" src -g '*.tsx' | grep -v zodResolver`
- §3 — `rg -n "value={undefined}|changing uncontrolled" src`
- §4 — `rg -n "const \{[^}]*ref[^}]*\} = register" src -g '*.tsx'`
- §5 — `rg -n "Controller" src -g '*.tsx' -l | xargs rg -n "setValue|values:"`
