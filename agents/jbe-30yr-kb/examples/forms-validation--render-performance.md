# jbe-30yr examples — forms-validation.md § render-performance

### §1 — Subscribe to field values inside the component that needs them with `useWatch`, which isolates re-renders to that hook's component instead of the form root; do not call `watch()` at the form root and let every input change re-render the whole form tree.

**Simple — right**
```tsx
import { useWatch } from "react-hook-form"

export function PostalCodeStat({ control }: { control: Control<FormValues> }) {
  const postalCode = useWatch({ control, name: "postal_code" })
  return (
    <p>
      Price basis: {postalCode ? `US tax for ${postalCode}` : "enter a ZIP"}
    </p>
  )
}
```

**Simple — wrong** — violates: "do not call `watch()` at the form root and let every input change re-render the whole form tree"
```tsx
export function QuoteForm() {
  const form = useForm<QuoteValues>({ resolver: zodResolver(quoteSchema) })

  // `watch()` without a selector subscribes the ENTIRE form component to every
  // field. Every keystroke in any input re-renders QuoteForm and its whole tree.
  const watchedValues = form.watch()

  return (
    <Form form={form}>
      <PostalCodeStat postalCode={watchedValues.postal_code} />
      {/* ...dozens of other fields... */}
    </Form>
  )
}
```

Why it fails: `form.watch()` at the form root registers `QuoteForm` as a subscriber of the whole form state and subscribes it to *every* field. Each keystroke marks `QuoteForm` dirty and re-renders it and every descendant — including fields whose value did not change. `useWatch` (the §1-mandated hook) subscribes *only* the hook's own component to a single name path, so a keystroke in `label` triggers just `PostalCodeStat`, not the whole tree.

**Complex — right**
```tsx
// src/features/clients/components/delivery-address-form.tsx:135
// Real project: useWatch isolates the ZIP-driven autofill/tax concern so the
// postal-code field alone re-renders when its value changes, not the form root.
const zipValue = useWatch({ control: form.control, name: "postal_code" }) ?? ""
const [zipTouched, setZipTouched] = useState(false)
const { status: zipStatus, data: zipData } = useZipAutofill(zipTouched ? zipValue : "")

useEffect(() => {
  if (zipStatus !== "success" || !zipData) return
  form.setValue("city", zipData.city, { shouldDirty: true })
  form.setValue("state", zipData.state, { shouldDirty: true })
}, [zipStatus, zipData, form])

const postalQuery = useValidatePostalCode(zipValue)
const postalValidating = postalQuery.isFetching
const postalFormatOk = /^\d{5}(-\d{4})?$/.test(zipValue.trim())
const postalIsValid =
  postalFormatOk &&
  postalResult?.valid === true &&
  postalResult.postal_code === zipValue.trim()
```

**Complex — wrong**
```tsx
export function DeliveryAddressForm({ ... }: DeliveryAddressFormProps) {
  const form = useZodForm<DeliveryAddressFormValues>(schema, {
    defaultValues: EMPTY_DELIVERY_ADDRESS,
  })

  // Subscribe-once at the root: every zip.tax cache store, every autofill
  // setValue, every keystroke re-renders the whole dialog + form tree.
  const allValues = form.watch()
  const zipValue = allValues.postal_code ?? ""

  // autofill + zip.tax + <FormField> rows are ALL children that re-render on
  // every single field change, defeating RHF's subscriber isolation.
  return (
    <Form form={form} onSubmit={handleValidSubmit} className="space-y-4">
      <FormField name="label" ... />
      <PostalTaxPanel postalCode={zipValue} /> {/* re-renders for address_1 too */}
      {/* ... */}
    </Form>
  )
}
```

Why it fails: `form.watch()` at the root couples the whole `DeliveryAddressForm` (a dialog with ~8 fields plus the zip.tax query panel) to every field subscription. Each keystroke in `label`, `address_1`, or `city` re-renders the entire dialog tree even though only `postal_code` drives `PostalTaxPanel`. The shipped code fixes this exact case with `useWatch` scoped to `postal_code` (`delivery-address-form.tsx:135`), so the expensive zip autofill/tax logic re-runs only when the postal code actually changes.

### §2 — Use `useWatch` only where render output needs live values; read non-rendering values with `getValues` to avoid re-renders entirely.

**Simple — right**
```tsx
import { getValues } from "react-hook-form"

export function onSubmit(values: FormValues) {
  // We only need the latest value inside a handler — no render input.
  const minimal = form.getValues("is_default")
  await api.save({ ...values, is_default: minimal })
}
```

**Simple — wrong** — violates: "read non-rendering values with `getValues` to avoid re-renders entirely"
```tsx
export function DisablePrimaryContactCheckbox() {
  const { form, clientId } = useForm
  // This value is used ONLY to compute a boolean inside an event handler, yet
  // subscribing via useWatch forces a re-render every time contact_name changes.
  const contactName = useWatch({ control: form.control, name: "contact_name" })
  const primaryIncomplete = !contactName
  // ...primaryIncomplete drives a `<p>` render...
}
```

Why it fails: §2's boundary is *render output*. When a value is consumed only to make an imperative decision — a `setValue`, a `shouldDisable` check inside an async submit, a comparison that stores into local state — subscribing with `useWatch` (or worse, `watch`) forces the component to re-render on every change for no benefit. `getValues` reads the current value synchronously without registering any subscription.

**Complex — right**
```tsx
// Real project: handleUsePrimaryChange reads client phone/name imperatively to
// decide whether to copy them, but it does NOT subscribe to contact_name so the
// form never re-renders for that copy decision.
const handleUsePrimaryChange = (checked: boolean | "indeterminate") => {
  const on = checked === true
  setUsePrimary(on)
  if (!on) return
  // getValues-style reads (via form) — no subscription, no re-render.
  if (primaryName) form.setValue("contact_name", primaryName, { shouldDirty: true })
  if (primaryPhone) form.setValue("contact_phone", primaryPhone, { shouldDirty: true })
}
// delivery-address-form.tsx:108-114
```

**Complex — wrong**
```tsx
export function SubmitButton() {
  const form = useZodForm(schema)
  // Only used to decide whether the save gate passes — an imperative check.
  // Subscribing here re-renders SubmitButton on every postal keystroke.
  const canSubmit = useWatch({ control: form.control, name: "postal_code" })
  const ok = /^\d{5}(-\d{4})?$/.test(canSubmit ?? "") || postalData?.[valid] === "not_configured"
  return (
    <Button type="submit" disabled={!ok}>
      Save
    </Button>
  )
}
```

Why it fails: the submit gate is computed once at render time from a value that does not need to be live-tracked by *this* component; it belongs in the submit handler (or a piece of state updated on blur). Making `SubmitButton` subscribe to `postal_code` means every keystroke in the field re-renders the button even when the disabled decision would be identical. The real form (`delivery-address-form.tsx:170`) computes `canSubmit` from data already read via the query hook at render, and reads the raw value with `useWatch` scoped to the field that *renders* — it does not add a separate subscriber purely for an imperative gate.

### §3 — Merge `useWatch()` with `getValues()` in a small hook when you need the freshest value and must avoid the execution-order gap around `setValue`.

**Simple — right**
```tsx
import { useWatch, Control, get } from "react-hook-form"

function useFreshestValue(control: Control<FormValues>, name: FieldPath<FormValues>) {
  // Live subscription keeps renders current...
  const watched = useWatch({ control, name }) as string
  // ...but setValue called in an effect can lag one render; getValues reads the
  // store directly, closing the gap.
  const freshest = (form.getValues(name) as string) || watched
  return freshest
}
```

**Simple — wrong** — violates: "must avoid the execution-order gap around `setValue`"
```tsx
export function PostalPanel() {
  // Only useWatch: when an effect calls form.setValue("city", ...) then reads
  // cityValue in the SAME tick, useWatch still returns the PREVIOUS value.
  const city = useWatch({ control, name: "city" })
  const cityMatchesZIP = city === zipData?.city // stale false until next render
}
```

Why it fails: `useWatch` returns the value captured at the last render. When `setValue` is invoked inside an effect (the precise §3 scenario — e.g. `form.setValue("city", zipData.city)` in `delivery-address-form.tsx:141`), the same synchronous tick still reads the old watched snapshot, so derived output is one render stale. Merging `getValues` into the same hook reads the authoritative store directly and closes that gap.

**Complex — right**
```tsx
// Real project pattern: autofill writes city/state, and the read is done from
// the store, not a watched snapshot, so the derived display is never behind.
function useZipCitySync(form: UseFormReturn<DeliveryAddressFormValues>, zipData?: ZipData) {
  // watch keeps the panel live...
  const postal = useWatch({ control: form.control, name: "postal_code" }) ?? ""
  // ...and the freshest city read comes from the store after setValue.
  const city = (form.getValues("city") as string) || zipData?.city || ""

  useEffect(() => {
    if (!zipData) return
    form.setValue("city", zipData.city, { shouldDirty: true })
    form.setValue("state", zipData.state, { shouldDirty: true })
  }, [zipData, form])

  return { postal, city }
}
```

**Complex — wrong**
```tsx
export function DeliveryAddressForm({ ... }) {
  const form = useZodForm<DeliveryAddressFormValues>(schema, { defaultValues: EMPTY })
  // Subscribe to the whole postal_code value + read a stale watched city.
  const postalCode = useWatch({ control: form.control, name: "postal_code" }) ?? ""
  const city = useWatch({ control: form.control, name: "city" }) ?? ""

  useEffect(() => {
    if (zipStatus !== "success" || !zipData) return
    form.setValue("city", zipData.city, { shouldDirty: true })
    // city below still holds the OLD value for this render tick.
    setDisplayCity(city) // stale: unknown / previous city
  }, [zipStatus, zipData, form, city])
}
```

Why it fails: the effect fires `setValue("city", ...)` while `city` (from `useWatch`) is still the previous snapshot, so `setDisplayCity(city)` captures the outdated value. The merged-hook approach reads the store via `getValues("city")` after `setValue`, which returns the freshly-written value in the same tick — no stale display, no extra subscription. The real code avoids this by reading city/state only through the store after autofill writes them (`delivery-address-form.tsx:139-143`).

### §4 — Isolate expensive per-field computations (including field-array logic) into a dedicated child component that subscribes via `useWatch`.

**Simple — right**
```tsx
export function PostalTaxPanel({ control }: { control: Control<FormValues> }) {
  // Expensive zip.tax query + message derivation live here, isolated.
  const zipValue = useWatch({ control, name: "postal_code" }) ?? ""
  const postalQuery = useValidatePostalCode(zipValue)
  // ...derived validation messages + the loader/check icons...
}
```

**Simple — wrong** — violates: "Isolate expensive per-field computations ... into a dedicated child component that subscribes via `useWatch`"
```tsx
export function QuoteForm() {
  const form = useForm<QuoteValues>()
  // watch at the root re-runs this expensive derived block on every field change:
  const postal = form.watch("postal_code")
  const postalQuery = useValidatePostalCode(postal) // refetch on ANY field edit
  // ...all fields + validation logic inlined into one giant component...
}
```

Why it fails: when the expensive per-field work lives beside the root form, it re-executes on *every* field's change because the root re-renders for all of them. §4 says extract that computation into a child component whose only subscription is `useWatch` on the driving field, so the costly work (here, a TanStack Query `useValidatePostalCode` call + message derivation) runs only when that specific field changes.

**Complex — right**
```tsx
// Real project: the ZIP tax/autofill is a self-contained concern reading only
// `postal_code` via useWatch — a focused child re-rendering independently of the
// dialog's other 7 fields.
function PostalStatusPanel({ form }: { form: UseFormReturn<DeliveryAddressFormValues> }) {
  const zipValue = useWatch({ control: form.control, name: "postal_code" }) ?? ""
  const [zipTouched, setZipTouched] = useState(false)

  const postalQuery = useValidatePostalCode(zipValue)          // TanStack Query 5
  const postalResult = postalQuery.data
  const postalValidating = postalQuery.isFetching
  const postalFormatOk = /^\d{5}(-\d{4})?$/.test(zipValue.trim())
  const postalIsValid =
    postalFormatOk && postalResult?.valid === true &&
    postalResult.postal_code === zipValue.trim()

  return postalValidating ? (
    <Loader2 className="h-4 w-4 animate-spin" />
  ) : postalIsValid ? (
    <CheckCircle2 className="h-4 w-4 text-emerald-500" />
  ) : null
}
// Mirrors delivery-address-form.tsx:135,149-161 + 290-297
```

**Complex — wrong**
```tsx
export function DeliveryAddressForm({ ... }) {
  const form = useZodForm<DeliveryAddressFormValues>(schema, { defaultValues: EMPTY })
  // Everything inline at the root — the zip.tax query + message derivation are
  // coupled to the whole dialog, so editing `label` triggers a refetch decision
  // and re-runs the expensive postal validation message builder.
  const zipValue = form.watch("postal_code") ?? ""
  const postalQuery = useValidatePostalCode(zipValue)   // re-runs on label/address_1 edits
  const postalMessage = (() => { /* long chain of status branches */ })()
  return ( /* 8 FormField rows all re-rendering together */ )
}
```

Why it fails: hoisting the postal concern into the root couples it to every field's render. Each keystroke in `label`, `address_1`, etc. re-runs `useValidatePostalCode`'s render-time work and the long `postalMessage` branch chain even though nothing about the postal code changed. Isolating that into `PostalStatusPanel` (as the shipped component does around `delivery-address-form.tsx:290-297`) confines the churn to the ZIP field.

### §5 — Destructure only the formState slices each component actually renders so RHF and React limit which subscribers re-render; do not destructure the entire formState object in components that need one slice.

**Simple — right**
```tsx
export function SaveButton() {
  const { isSubmitting } = useFormState() // or `const { isSubmitting } = form.formState`
  return <Button type="submit" disabled={isSubmitting}>Save</Button>
}
```

**Simple — wrong** — violates: "do not destructure the entire formState object in components that need one slice"
```tsx
export function SaveButton() {
  // Destructuring the WHOLE formState keeps SaveButton subscribed to dirtyFields,
  // touchedFields, errors, isValid, etc. — every field edit re-renders the button.
  const { isSubmitting, isDirty, dirtyFields, touchedFields, errors, isValid, ...rest } = form.formState
  return <Button type="submit" disabled={isSubmitting}>Save</Button>
}
```

Why it fails: RHF reconstructs `formState` on every state change; destructuring the whole object (or reading several unrelated slices) makes the component subscribe to every slice, so a `touchedFields` or `dirtyFields` update anywhere in the form re-renders this button. Reading only `isSubmitting` restricts the subscription so the button re-renders only when the submit flag changes.

**Complex — right**
```tsx
// Real project: consumers pull only the slices they render. The address form's
// submit gate reads the derived postal data (not a whole-formState dump), and
// FormField/useZodForm components consume exactly the slice they need.
import { useZodForm } from "@/shared/forms/use-zod-form"
import { Form } from "@/shared/forms/form"

export function DeliveryAddressDialog({ ... }) {
  const form = useZodForm<DeliveryAddressFormValues>(schema, { defaultValues: EMPTY })
  // Only the slices the submit button renders come off the form.
  const [isSubmitting, setSubmitting] = useState(false) // e.g. via TanStack Query isPending

  // error rendering happens per-field inside <FormField>, each subscribing to
  // just its own `errors.<name>`, not the whole formState.
  return (
    <Form form={form} onSubmit={handleValidSubmit} className="space-y-4">
      <FormField
        form={form}
        name="postal_code"
        render={(field, error) => (
          <Input {...field} aria-invalid={Boolean(error)} />
        )}
      />
      {/* ...other FormField rows, each a narrow subscriber... */}
    </Form>
  )
}
// Mirrors delivery-address-form.tsx:222 + 265-308 (per-field error rendering)
```

**Complex — wrong**
```tsx
export function DeliveryAddressForm({ ... }) {
  const form = useZodForm<DeliveryAddressFormValues>(schema, { defaultValues: EMPTY })
  // Pull EVERY slice into the root component:
  const {
    isSubmitting, isDirty, isValid, dirtyFields,
    touchedFields, errors, isSubmitSuccessful, isLoading, ...rest
  } = form.formState

  // The root now re-renders on any slice change — every keystroke, touch, and
  // error toggles across all fields re-renders the entire dialog tree, and
  // only one or two slices are actually read.
  return (
    <Form form={form} onSubmit={handleValidSubmit} className="space-y-4">
      {Object.keys(dirtyFields).map((name) => (
        <FieldRow key={name} name={name} error={errors[name]} />
      ))}
    </Form>
  )
}
```

Why it fails: the root subscribes to *every* `formState` slice via one broad destructure, so a `touchedFields` bump in `city` re-renders the whole dialog even though the button only needed `isSubmitting` and rows only need their own field's `errors`. The shipped `FormField` pattern (`form-field.tsx` under `src/shared/forms/`) subscribes each row to its specific `errors.<name>`, and `useZodForm` configures per-field error focus — keeping each re-render localized rather than whole-tree.
