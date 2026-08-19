# jbe-30yr examples — forms-validation.md § dirty-touched-state

Section: **Dirty / touched / form-state semantics** (Examples: examples/forms-validation--dirty-touched-state.md, §2 = reading formState in a stale callback). React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5 / zod 4 / react-hook-form / i18next / Radix UI.

Real anchors used below:
- `ui/src/shared/forms/form-field.tsx:29-32` — reads `formState.touchedFields` + `formState.isSubmitted` per field to gate which errors render.
- `ui/src/features/tenant-settings/components/profile-tab.tsx:63-66` — `useZodForm` with `mode: "all"`, `defaultValues` from persistent data.
- `ui/src/features/tenant-settings/components/profile-tab.tsx:88-92` — builds the save payload from `formState.dirtyFields` only.
- `ui/src/features/tenant-settings/components/profile-tab.tsx:75-78` — reads `form.formState.errors` inside a `useEffect` dependency array (the correct, non-stale pattern).

---

### §1 — Track per-field change with dirtyFields and touchedFields; do not derive them from raw value equality or local state

**Simple — right**
```tsx
const { isDirty, dirtyFields, touchedFields } = form.formState
```

Read the derived maps straight from `formState`. Let react-hook-form own the bookkeeping: it marks a field dirty the moment its value differs from `defaultValues`, and touched on blur/submit — regardless of how many keystrokes or reverts happen in between.

**Simple — wrong** — violates: "do not derive 'edited' or 'touched' from raw value equality or local component state that ignores RHF's state"
```tsx
const [edited, setEdited] = useState(false)

<Input
  onChange={(e) => {
    setEdited(e.target.value !== initialValue) // local value-equality tracking
    field.onChange(e.target.value)
  }}
/>
```

Why it fails: `edited` is derived from string equality against a captured `initialValue` and bypasses RHF entirely. It goes stale the moment the initial value is reset/refetched, says "edited" even when the user reverts the field to the original value, and is invisible to RHF — so save handlers, `formState.isDirty`, and the render tree can disagree about the same field. RHF already tracks the exact answer in `dirtyFields`; hand-rolling it guarantees a drift between the local flag and the form state.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx:88-92
async function handleSave() {
  const valid = await form.trigger()
  if (!valid) { /* toast field errors */ return }
  const values = form.getValues()
  const dirtyValues = Object.keys(form.formState.dirtyFields).reduce((acc, key) => {
    acc[key] = (values as Record<string, unknown>)[key] // only changed fields hit the API
    return acc
  }, {} as Record<string, unknown>)
  updateMutation.mutate({ id: tenant.id, payload: { ...dirtyValues, logo: logoFile ?? undefined } })
}

// ui/src/shared/forms/form-field.tsx:29-32 — touched gates which errors render
const touched = (form.formState.touchedFields as any)[name as string] as boolean | undefined
const error = (touched || form.formState.isSubmitted) ? err : undefined
```

The save payload is built exclusively from `formState.dirtyFields`, so only fields the user actually changed are sent, and `form-field.tsx` reads `touchedFields` to decide whether a field's validation error is visible yet. Both facts flow from RHF's state instead of from local equality checks.

**Complex — wrong**
```tsx
async function handleSave() {
  const values = form.getValues()
  const changed: Record<string, unknown> = {}
  ;(Object.keys(values) as Array<keyof ProfileValues>).forEach((key) => {
    if (values[key] !== profileDefaults(tenant)[key]) changed[key] = values[key]
  })
  // sends values, not dirtyFields — leaks unchanged fields and double-sends on revert
  updateMutation.mutate({ id: tenant.id, payload: { ...changed, logo: logoFile ?? undefined } })
}
```

Why it fails: this recomputes "changed" by comparing each stored value against `profileDefaults(tenant)`. It is wrong on two counts grounded in §1: (a) a field the user edited and then reverted to the default still passes the inequality check and is sent, even though RHF's `dirtyFields` would have cleared it; and (b) reverting an untouched field that happens to differ from the current default also gets sent, so the payload is not "what the user changed". The single source of truth for edits is `formState.dirtyFields` (as the right example uses); comparing raw values duplicates RHF's logic and drifts from it.

---

### §2 — Use formState.isDirty / isSubmitting / isValid to drive disabled states, destructured in component scope; do not read them in a stale callback

**Simple — right**
```tsx
function SaveButton() {
  const { isDirty, isSubmitting } = form.formState // destructured in render scope
  return (
    <Button type="submit" disabled={!isDirty || isSubmitting}>
      {isSubmitting ? "Saving…" : "Save changes"}
    </Button>
  )
}
```

Destructuring `formState` in the component body subscribes the component to those slices, so it re-renders the instant a value flips dirty or submission starts. The button tracks the live form.

**Simple — wrong** — violates: "do not read formState inside a callback that closes over a stale snapshot so buttons and flags rerender late"
```tsx
<Button
  type="submit"
  disabled={
    !(form.formState.isDirty && !form.formState.isSubmitting) // read inside the render of a parent that does not subscribe
  }
  onClick={() => {
    if (!form.formState.isValid) return // stale read inside an event handler
  }}
>
```

Why it fails: `form.formState.isValid` (and friends) read inside an `onClick` or any callback executes against the snapshot captured at the last *render*, not the current live state. A value typed just before the click updates the underlying field data but the `isValid` here is still the pre-keystroke boolean, so the guard can reject a now-valid form (or accept an invalid one). The correct pattern from §2 is to destructure the slices at the top of the component scope (`const { isValid } = form.formState`) so React subscribes and the value is fresh on every render.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx:57-66 + 75-78
const form = useZodForm<ProfileValues>(buildProfileSchema(t), {
  defaultValues: profileDefaults(tenant),
  mode: "all",
})
// sync defaults when tenant refetches — reset() re-hydrates dirtyFields too
useEffect(() => {
  form.reset(profileDefaults(tenant))
  // eslint-disable-next-line react-hooks/exhaustive-deps
}, [tenant.updated_at])

const errorCount = Object.keys(form.formState.errors).length // read in render scope
useEffect(() => {
  onFormStateChange?.(errorCount) // captures the current count, not a stale one
}, [errorCount, onFormStateChange])
```

Here `form.formState.errors` is read during render to compute `errorCount`, and the returned value (not the formState object) feeds the effect. That is the §2-correct shape: any value you need inside a callback/effect is materialized in component scope and put on the dependency array, never read as `form.formState.*` from inside the closure.

**Complex — wrong**
```tsx
const form = useZodForm<ProfileValues>(buildProfileSchema(t), {
  defaultValues: profileDefaults(tenant),
  mode: "all",
})

useEffect(() => {
  // reads the formState snapshot captured when this effect ran — stale after edits
  onFormStateChange?.(Object.keys(form.formState.errors).length)
  // missing errorCount from deps, so it never re-runs on the "correct" key either
  // eslint-disable-next-line react-hooks/exhaustive-deps
}, [tenant.updated_at])
```

Why it fails: the length is computed by reading `form.formState.errors` *inside* the `useEffect`, whose dependency array only lists `tenant.updated_at`. After the user edits a field, the form state changes but the effect does not re-run, so the tab badge keeps reporting an old error count — a literal example of "reading formState inside a callback that closes over a stale snapshot [so] flags rerender late" (§2). The fix is what the right example does: read `errors` in component scope, store the plain number, and put that number in the deps list.

---

### §3 — Validation rules run against the form mode and never block typing

**Simple — right**
```tsx
const form = useZodForm(quoteSchema, { mode: "all" })

<Input {...field} type="email" placeholder="billing@acme.com" />
```

The zod rule (an email constraint) lives in the schema and runs at the mode the form is configured with (`mode: "all"` → validate on change + blur). Typing is never interrupted; the input stays free-form and validation reacts to what is entered.

**Simple — wrong** — violates: "keep them as rules, not native HTML restrictions"
```tsx
<Input
  type="email"
  maxLength={10}             // hard-caps typing
  pattern="[0-9-]+"          // native HTML blocks anything that does not match live
  {...field}
/>
```

Why it fails: `maxLength` truncates the user's input and a native `pattern` prevents keystrokes that do not match from even landing — both block typing, which §3 forbids ("never block typing"). It also puts validation in two places: the native attributes do not free the form from its zod rules, so you now maintain constraints twice (HTML + zod) and they can disagree. Validation belongs in the zod schema, run by the form's `mode`; HTML `pattern`/`maxLength` should not be the enforcement mechanism.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx:237-240 — EIN input masks live but validates via the schema
<Input
  id="ein"
  value={field.value ?? ""}
  maxLength={10}
  onBlur={field.onBlur}
  className={cn(fieldState.error ? "border-destructive" : "")}
  onChange={(e) => {
    const digits = e.target.value.replace(/\D/g, "").slice(0, 9)
    field.onChange(digits.length <= 2 ? digits : `${digits.slice(0, 2)}-${digits.slice(2)}`)
  }}
/>
```

Typing is never blocked: `maxLength={10}` is a soft cap on a normalized mask the handler itself produces, and the real validity rule (a 9-digit EIN, optional dash) lives in the zod schema `buildProfileSchema`. The widget transforms the input and surfaces `fieldState.error`, but the constraint enforcement is the schema running under the form mode, exactly as §3 requires.

**Complex — wrong**
```tsx
// EIN masked with a "custom" rule bolted onto the handler — not the schema
const einPattern = /^\d{2}-\d{7}$/
<Input
  value={field.value ?? ""}
  onChange={(e) => {
    const v = e.target.value
    if (!einPattern.test(v)) {
      // silently drop the keystroke that would break the pattern — BLOCKS typing
      field.onChange(prev => prev)
      return
    }
    field.onChange(v)
  }}
/>
```

Why it fails: the mask handler actively swallows keystrokes that would break an inline regex, gating what the user can type. That is exactly the §3 violation — "never block typing" — and the pattern lives in the component instead of the schema, so it is not validated by the form at all and can diverge from the zod rule that actually decides validity. The form's mode never gets a chance to run because the value change is discarded first.

---

### §4 — Keep field names stable across renders; changing a name mid-lifecycle resets the field's state

**Simple — right**
```tsx
name={"ein"}        // static string, stable across every render
```

A constant field name lets react-hook-form keep the field's internal state (dirty/touched/errors) across re-renders and value updates. Re-registration never happens because the name is identical on each render.

**Simple — wrong** — violates: "never generate a new input name each render"
```tsx
name={`${index}`}              // re-derived each render
name={`name-${Math.random()}`} // new string every render
name={`${field.prefix}-name`}  // depends on state that changes across renders
```

Why it fails: each of these evaluates to a different string per render, so react-hook-form treats the field as a *newly registered* field on every render — it discards the previous field's dirty/touched/error state and re-registers, which §4 calls out directly ("changing a name mid-lifecycle re-registers the field and resets its state"). The input flashes back to untouched/unvalidated and any live error disappears, even when the value itself never changed.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx:153-184 — accent_color registered once
<Controller
  control={form.control}
  name="accent_color"                     // stable literal name
  render={({ field, fieldState }) => (
    <Input
      value={field.value}
      onChange={(e) => field.onChange(e.target.value)}
      maxLength={7}
      className="w-28 font-mono"
    />
  )}
/>
```

`accent_color` is a compile-time literal, so react-hook-form registers it once and its dirty/touched/error state survive every color-swatch click and hex keystroke. The name does not depend on `index`, a counter, or a changing prop, which is what keeps the field stable (§4).

**Complex — wrong**
```tsx
// line-items keyed by an unstable name derived from a prop that changes per render
<Controller
  control={form.control}
  name={`line-${lineItem.uid}-${lineItem.revision}`} // uid+revision changes mid-editing
  render={({ field, fieldState }) => (
    <Input value={field.value} onChange={(e) => field.onChange(e.target.value)} />
  )}
/>
```

Why it fails: every time `lineItem.revision` changes (a quantity edit, a re-pricing that bumps the revision) the field name becomes a new string. React-hook-form unregisters the old name and registers the new one, so dirty/touched state and any active error are wiped on a state change §4 explicitly warns about ("changing a name mid-lifecycle re-registers the field and resets its state"). A user editing this line sees its validation results vanish as they type. The name must be stable (e.g. just `line-${lineItem.uid}`), with the revision value tracked separately, not folded into the field identity.
