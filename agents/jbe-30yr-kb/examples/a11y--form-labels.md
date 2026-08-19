# jbe-30yr examples — a11y.md § form-labels

## Field references

- `FormField` shared wrapper — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/form-field.tsx` — emits `<Label htmlFor={name}>` + `id` on the input + `aria-invalid`/`aria-describedby` on error
- `Form` + `useZodForm` — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/`
- `ClientForm` — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/clients/components/client-form.tsx`
- `<fieldset>` without `<legend>` — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/settings/components/ai-import-settings.tsx:171`

---

### §1 — Associate every control with a matching `<label for>`/`id` (or wrap), never a placeholder-only input
Associate every form control with a `<label>` using matching `for`/`id` (or wrap the control inside the label) so clicking the label focuses the control — a text input with only a placeholder is not labeled.

**Simple — right**
```tsx
<label htmlFor="email">Email</label>
<input id="email" type="email" aria-describedby="email-hint" />
<p id="email-hint">We never share your email.</p>
```
**Simple — wrong** — violates: "a text input with only a placeholder is not labeled"
```tsx
<input type="email" placeholder="you@example.com" />
```
Why it fails: A `placeholder` is not an accessible label — screen readers announce the input as an unlabeled edit field (or, on some SRs, the raw placeholder with no association), and clicking the text "placeholder" area does not focus the input. §1 requires a real `<label for>` linked by matching `id` so both the name is announced and the label is a focus target.

**Complex — right** — the shared `FormField` wires label + `id` + error link
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/form-field.tsx:38,50
// registered field gains id={name}; <Label htmlFor={name}> makes label ↔ input clickable + named.
import { FormField } from "@/shared/forms/form-field"
import { Form } from "@/shared/forms/form"
import { useZodForm } from "@/shared/forms/use-zod-form"
import { z } from "zod"

const schema = z.object({ email: z.string().email() })
type Values = z.infer<typeof schema>

export function ContactEmailForm() {
  const form = useZodForm<Values>(schema)
  return (
    <Form form={form}>
      <FormField
        form={form}
        name="email"
        label="Work email"
        required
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
<Form form={form}>
  {/* Label dropped; only placeholder + aria-errorkey-less input */}
  <div className="space-y-1.5">
    <Input type="email" placeholder="you@example.com" {...form.register("email")} />
  </div>
</Form>
```
Why it fails: Passing a bare `<Input placeholder>` into `Form` without a `FormField` drops the `<Label htmlFor>`/`id` pairing `FormField` provides (form-field.tsx:38,50). Every control in `ClientForm` relies on that wrapper (`client-form.tsx:227-253`); bypassing it leaves the input labeled only by placeholder, so the accessible name is empty and clicking the field's visible "Email" caption does nothing.

---

### §2 — Wrap related controls in a `<fieldset>` with a brief `<legend>` group label
Wrap groups of related controls (checkbox/radio sets, toggle groups) in a `<fieldset>` with a brief `<legend>` that acts as the group label, so each control is announced with its group context rather than in isolation.

**Simple — right**
```tsx
<fieldset>
  <legend>Preferred contact method</legend>
  <label><input type="radio" name="contact" value="email" /> Email</label>
  <label><input type="radio" name="contact" value="phone" /> Phone</label>
</fieldset>
```
**Simple — wrong** — violates: "so each control is announced with its group context rather than in isolation"
```tsx
<div>
  <p>Preferred contact method</p>
  <label><input type="radio" name="contact" value="email" /> Email</label>
  <label><input type="radio" name="contact" value="phone" /> Phone</label>
</div>
```
Why it fails: Without a `<fieldset>/<legend>`, a screen-reader user tabbing to each radio hears only "Email, radio button, not checked" — the group name "Preferred contact method" is never announced, and the unrelated `<p>` caption is skipped entirely. §2 requires the fieldset/legend pair so every control in the group announces its shared context.

**Complex — right** — a real fieldset that carries a `<legend>` as the group name
```tsx
{/* Contrast with the real ai-import-settings fieldset that omits the legend (see wrong side). */}
<fieldset>
  <legend className="text-sm font-medium">
    {t("ai_import.floor_label", "Minimum confidence to attempt a match")}
  </legend>
  <Slider
    min={0}
    max={1}
    step={0.05}
    value={[floor]}
    onValueChange={([v]) => setFloor(Math.min(v, ceiling - 0.05))}
    aria-label={t("ai_import.floor_label", "Minimum confidence to attempt a match")}
  />
  <div className="flex justify-between text-xs text-muted-foreground mt-1">
    <span>{t("ai_import.floor_low_end", "0 — More manual work")}</span>
    <span>{t("ai_import.floor_high_end", "1.0 — Fewer mistakes")}</span>
  </div>
</fieldset>
```
**Complex — wrong** — matches the shipped settings fieldset that lacks a `<legend>`
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/settings/components/ai-import-settings.tsx:171-195
<fieldset>
  <Label>
    {t("ai_import.floor_label", "Minimum confidence to attempt a match")}
  </Label>
  <p className="text-xs text-muted-foreground mb-3">
    {t("ai_import.floor_hint", "Lines below this number are left empty — you fill them in manually.")}
  </p>
  <Slider
    min={0} max={1} step={0.05}
    value={[floor]}
    onValueChange={([v]) => setFloor(Math.min(v, ceiling - 0.05))}
    aria-label={t("ai_import.floor_label", "Minimum confidence to attempt a match")}
  />
</fieldset>
```
Why it fails: The shipped `<fieldset>` (ai-import-settings.tsx:171) uses a `<Label>` + `<p>` inside the fieldset instead of a `<legend>`. AT treats `<Label>`/`<p>` as ordinary fieldset *content*, not the group label — so the Slider's `aria-label` is announced on the control itself, and the "group context" is never attached the way §2 intends. The right side puts the same text in a real `<legend>`, giving screen readers the named group.

---

### §3 — Give every button non-empty accessible text; add `alt`/text on image and graphical buttons
Give every button non-empty accessible text and provide `alt` text on image/graphical buttons (`<input type="image">`, `<img role="button">`) so the screen reader does not announce a bare "button".

**Simple — right**
```tsx
<button type="button" onClick={() => setOpen(false)}>
  <X aria-hidden="true" className="h-4 w-4" />
  <span className="sr-only">Close</span>
</button>
```
**Simple — wrong** — violates: "so the screen reader does not announce a bare 'button'"
```tsx
<button type="button" onClick={() => setOpen(false)}>
  <X className="h-4 w-4" />
</button>
```
Why it fails: An icon-only `<button>` with no text, no `aria-label`, and an SVG that is not `aria-hidden="true"` is announced as just "button" — the user cannot tell what it does. §3 wants non-empty accessible text: either real text, an `aria-label`, or `alt` for image buttons, plus `aria-hidden` on the decorative glyph so it is not double-announced.

**Complex — right** — a real icon-only action that carries `aria-label` + decorative glyph
```tsx
// Pattern used across shared Radix wrappers: the visible glyph is aria-hidden,
// the accessible name comes from aria-label / real text.
import * as Dialog from "@radix-ui/react-dialog"

<Dialog.Close className="absolute right-4 top-4">
  {/* visible glyph marked decorative so only the label is announced */}
  <X aria-hidden="true" className="h-4 w-4" />
  <span className="sr-only">
    {t("client_new.close_dialog", { defaultValue: "Close" })}
  </span>
</Dialog.Close>
```
**Complex — wrong**
```tsx
// A submit / trigger button with empty children — hides the action from AT
<Button type="button" onClick={onSubmit}>
  {/* whitespace + nothing */ }
</Button>
```
Why it fails: A `<Button>` with no children renders empty inner markup, so the accessibility tree sees a button with no name and announces it as a bare "button". The lucide `X`-style close buttons across `ClientForm`'s sibling dialogs would hit the same problem if their glyph were not `aria-hidden` and no text/`aria-label` were present. §3 mandates non-empty accessible text on every button, graphical or icon-only.

---

### §4 — Convey required/invalid state programmatically with `required` and `aria-invalid`, never color alone
Programmatically convey required and invalid state with the `required`/`aria-required="true"` and `aria-invalid="true"` attributes so assistive tech announces them — a red asterisk alone is invisible to blind users.

**Simple — right**
```tsx
<label htmlFor="email">Email *</label>
<input id="email" type="email" required aria-required="true" aria-invalid={hasError} />
```
**Simple — wrong** — violates: "a red asterisk alone is invisible to blind users"
```tsx
<label htmlFor="email" className="text-destructive">Email *</label>
<input id="email" type="email" />
```
Why it fails: The red asterisk is visual-only — it changes color/appearance but nothing in the accessibility tree marks the field required or invalid. A screen-reader user hears "Email, edit" with no signal that input is mandatory or wrong. §4 requires the `required`/`aria-required` and `aria-invalid` attributes (plus the error message in the described-by) that AT actually announces.

**Complex — right** — `FormField` emits `aria-invalid` + `aria-describedby` on error
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/forms/form-field.tsx:41-46,58
// On error the fed input gets aria-invalid + aria-describedby="<name>-error",
// and the error paragraph carries role="alert".
<FormField
  form={form}
  name="email"
  label="Email"
  required
  render={(field, error) => (
    <Input
      {...field}
      type="email"
      required
      aria-invalid={Boolean(error)}
      className={error ? "border-destructive focus-visible:ring-destructive" : ""}
    />
  )}
/>
```
**Complex — wrong**
```tsx
// The real Payment terms / State raw blocks carry only a Label + red asterisk, no aria attrs
// (mirrors client-form.tsx:335-338 — Label wraps a * span, no input-level required/aria-invalid)
<div className="space-y-1.5">
  <Label>
    {t("new.form.state_label", { defaultValue: "State" })}{" "}
    <span className="text-destructive">*</span>
  </Label>
  <Controller
    control={form.control}
    name="state"
    render={({ field }) => (
      <Select value={field.value} onValueChange={field.onChange}>
        <SelectTrigger className="text-sm">
          <SelectValue placeholder={t("new.form.state_placeholder", { defaultValue: "TX" })} />
        </SelectTrigger>
        <SelectContent className="max-h-48">
          {US_STATES.map(s => <SelectItem key={s} value={s}>{s}</SelectItem>)}
        </SelectContent>
      </Select>
    )}
  />
</div>
```
Why it fails: The real state block (client-form.tsx:335-356) marks required only with the red `<span className="text-destructive">*</span>` — the `<Select>` carries no `aria-required` and, when `formState.errors.state` fires, the error paragraph is rendered (client-form.tsx:351-355) but the select itself is not wired to `aria-invalid`/`aria-describedby` the way `FormField` does (form-field.tsx:41-46). A blind user hears "Combo box" with no required/invalid signal. §4 wants the state attributes threaded onto the actual control, not just the visual asterisk.

---

### §5 — Add `autocomplete` attributes for user-specific data (name, address, email, phone, birthdate)
Add appropriate `autocomplete` attributes to fields collecting user-specific data (name, address, email, phone, birthdate) per the WCAG input-purpose guidance to speed up and de-risk data entry.

**Simple — right**
```tsx
<label htmlFor="email">Email</label>
<input id="email" type="email" name="email" autoComplete="email" />
```
**Simple — wrong** — violates: "add appropriate autocomplete attributes to fields collecting user-specific data"
```tsx
<label htmlFor="email">Email</label>
<input id="email" type="email" name="email" />
```
Why it fails: Without `autoComplete`, browsers and password managers cannot prefill the user's stored email, phone, or address, making the user type data they already entered elsewhere. §5 wants the input-purpose token (`email`, `tel`, `given-name`, `street-address`, `postal-code`, `bday`) so the browser offers values or auto-fills the field correctly.

**Complex — right** — input-purpose autocomplete on real address + contact fields
```tsx
// Autocomplete tokens per WCAG 1.3.5 Input Purpose — on the real ClientForm address/contact fields.
<FormField
  form={form}
  name="address_1"
  label={t("new.form.address_1_label", { defaultValue: "Address line 1" })}
  required
  render={(field, error) => (
    <Input
      {...field}
      autoComplete="street-address"
      className={error ? "border-destructive focus-visible:ring-destructive" : ""}
    />
  )}
/>
<FormField
  form={form}
  name="contact_email"
  label={t("new.form.contact_email_label", { defaultValue: "Email" })}
  render={(field, error) => (
    <Input
      type="email"
      {...field}
      autoComplete="email"
      className={error ? "border-destructive focus-visible:ring-destructive" : ""}
    />
  )}
/>
```
**Complex — wrong** — matches the real ClientForm which sets none of these tokens
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/clients/components/client-form.tsx:313-314
<FormField
  form={form}
  name="address_1"
  label={t("new.form.address_1_label", { defaultValue: "Address line 1" })}
  required
  render={(field, error) => (
    <Input
      {...field}
      placeholder={t("new.form.address_1_placeholder", { defaultValue: "123 Industrial Pkwy" })}
      className={error ? "border-destructive focus-visible:ring-destructive" : ""}
    />
  )}
/>
```
Why it fails: The real `address_1` field (client-form.tsx:313-314) and `contact_email` (client-form.tsx:385-387) set only `placeholder` — no `autoComplete="street-address"` / `autoComplete="email"`. This is exactly the kind of PII/address data §5 targets. The project even has a `useZipAutofill` hook (client-form.tsx:21,114-121) for postal-code→city/state, but that is a manual API fill, not the browser input-purpose hook; the address/name/email inputs never announce their purpose to the browser or its password manager.
