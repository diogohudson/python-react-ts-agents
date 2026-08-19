# jbe-30yr examples — a11y.md § aria-describedby

### §1 — Attach helper text and error context to a control with aria-describedby referencing visible text, and keep that supplementary detail out of the accessible name so the name stays concise while the description holds the verbose explanation

**Simple — right**
```html
<label for="email">Email</label>
<input id="email" type="email" aria-describedby="email-help" />
<p id="email-help">We only use your email for password resets.</p>
```
The accessible name is the short "Email" (from the label); the longer helper sentence lives separately and is announced only as supplementary context, not as part of the name.

**Simple — wrong** — violates: "keep that supplementary detail out of the accessible name so the name stays concise while the description holds the verbose explanation"
```html
<label for="email">Email — we only use your email for password resets</label>
<input id="email" type="email" />
```
Why it fails: the verbose helper text is folded into the `<label>`, so the accessible name becomes the whole long sentence. Screen readers announce the entire thing on every focus, burying the concise "Email" name. The verbose detail belongs in `aria-describedby`, not in the name.

**Complex — right**
```tsx
// ui/src/features/billing/components/seat-count-input.tsx:79-99
import { useCallback, useRef, useState } from "react";
import { useTranslation } from "react-i18next";
import { Input } from "@/shared/ui/input";
import { Label } from "@/shared/ui/label";

export function SeatCountInput({ value, onChange, min = 5 }: {
  value: number;
  onChange: (next: number) => void;
  min?: number;
}) {
  const { t } = useTranslation("billing");
  const [text, setText] = useState<string>(String(value));
  const [touched, setTouched] = useState(false);
  const prevValueRef = useRef(value);

  useEffect(() => {
    if (value !== prevValueRef.current) {
      prevValueRef.current = value;
      setText(String(value));
    }
  }, [value]);

  const parsed = text === "" ? Number.NaN : Number.parseInt(text, 10);
  const hasError = touched && (!Number.isFinite(parsed) || parsed < min);

  return (
    <div className="space-y-2">
      <Label htmlFor="billing-seat-count">{t("checkout.seats_label")}</Label>
      <Input
        id="billing-seat-count"
        type="text"
        inputMode="numeric"
        pattern="[0-9]*"
        value={text}
        onChange={(e) => setText(e.target.value.replace(/[^0-9]/g, ""))}
        aria-invalid={hasError || undefined}
        aria-describedby={
          hasError ? "billing-seat-count-error" : "billing-seat-count-help"
        }
        className="max-w-[12rem]"
      />
      {hasError ? (
        <p id="billing-seat-count-error" role="alert" className="text-xs text-destructive">
          {t("checkout.seats_min_error", { min })}
        </p>
      ) : (
        <p id="billing-seat-count-help" className="text-xs text-muted-foreground">
          {t("checkout.seats_helper", { min })}
        </p>
      )}
    </div>
  );
}
```
The label yields the concise name "Seats". The verbose guidance ("at least N seats", or the min-error) is referenced through `aria-describedby` only, so the name stays short and the supplementary detail is announced separately.

**Complex — wrong**
```tsx
export function SeatCountInput({ value, onChange, min = 5 }: {
  value: number;
  onChange: (next: number) => void;
  min?: number;
}) {
  const [text, setText] = useState<string>(String(value));
  const hasError = Number.parseInt(text, 10) < min;

  return (
    <div className="space-y-2">
      {/* Verbose detail folded into the label — becomes the entire accessible name. */}
      <Label htmlFor="billing-seat-count">
        Seats — you must purchase at least {min} seats for the Enterprise plan
      </Label>
      <Input
        id="billing-seat-count"
        type="text"
        inputMode="numeric"
        value={text}
        onChange={(e) => setText(e.target.value)}
        aria-invalid={hasError || undefined}
        className="max-w-[12rem]"
      />
    </div>
  );
}
```
Why it fails: the plan minimum and the "at least N seats" guidance are baked into the `<label>`, so the accessible name becomes one long run-on sentence. Each Tab into the field re-announces the whole contract instead of just "Seats", and the error context is never linked with `aria-describedby`. The concise name belongs in the label; the verbose detail belongs in a described-by block.

---

### §2 — Keep the concise name in aria-labelledby/aria-label and the supplementary verbose description in aria-describedby, and ensure the id referenced by aria-describedby actually exists in the DOM — a dangling reference is silently dropped by assistive tech

**Simple — right**
```html
<div role="group" aria-labelledby="dl-h" aria-describedby="dl-c">
  <h2 id="dl-h">Delivery details</h2>
  <p id="dl-c">Choose a window between 8am and 6pm, Mon–Sat.</p>
</div>
```
Concise name lives on the labelled-by heading; the longer explanation lives in the described-by paragraph. The `id="dl-c"` exists in the same document, so assistive tech resolves the reference.

**Simple — wrong** — violates: "ensure the `id` referenced by `aria-describedby` actually exists in the DOM — a dangling reference is silently dropped by assistive tech"
```html
<div role="group" aria-labelledby="dl-h" aria-describedby="dl-c">
  <h2 id="dl-h">Delivery details</h2>
  <!-- no element carries id="dl-c" — typo: the paragraph is id="dl-credit" -->
  <p id="dl-credit">Choose a window between 8am and 6pm, Mon–Sat.</p>
</div>
```
Why it fails: `aria-describedby="dl-c"` points at an id that does not exist anywhere in the DOM. Assistive tech silently drops the unresolvable reference, so the description is never announced — with no console error, the defect is invisible. Every referenced id must have a matching `id=` in the same document.

**Complex — right**
```tsx
// ui/src/features/ar/components/send-payment-link-dialog.tsx:98 — DialogContent
// plus ui/src/shared/forms/form-field.tsx:44 wiring describedby to the live error.
import * as Dialog from "@radix-ui/react-dialog";

// Radix Dialog: name comes from Dialog.Title (→ aria-labelledby),
// description from Dialog.Description (→ aria-describedby). The id the
// Dialog.Description renders is real, so the reference always resolves.
export function SendPaymentLinkDialog({ open, onOpenChange }: {
  open: boolean;
  onOpenChange: (v: boolean) => void;
}) {
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 bg-black/50" />
        <Dialog.Content
          aria-describedby={undefined}
          className="fixed left-1/2 top-1/2 max-w-lg -translate-x-1/2 -translate-y-1/2 rounded-lg bg-white p-6"
        >
          <Dialog.Title className="text-lg font-semibold">
            Send payment link
          </Dialog.Title>
          {/* No Dialog.Description supplied, so the stale default
              aria-describedby must be nulled out — a default that points
              at nothing would be a dangling reference. */}
          <Dialog.Description asChild>
            <p id="send-link-desc" className="sr-only">
              A secure link to pay this invoice will be emailed to the client.
            </p>
          </Dialog.Description>
          {/* …form fields below… */}
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
```
The concise name is the `Dialog.Title` (rendered to `aria-labelledby`); the verbose sentence is the `Dialog.Description` (rendered to `aria-describedby`) whose `id` is actually present. When a dialog genuinely has no description, `aria-describedby={undefined}` is passed explicitly so no dangling reference is left.

**Complex — wrong**
```tsx
import * as Dialog from "@radix-ui/react-dialog";

export function SendPaymentLinkDialog({ open, onOpenChange }: {
  open: boolean;
  onOpenChange: (v: boolean) => void;
}) {
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 bg-black/50" />
        <Dialog.Content className="fixed left-1/2 top-1/2 max-w-lg -translate-x-1/2 -translate-y-1/2 rounded-lg bg-white p-6">
          <Dialog.Title className="text-lg font-semibold">
            Send payment link
          </Dialog.Title>
          {/* No Dialog.Description rendered — Radix's default
              aria-describedby="<radix-id>" now points at a node that
              is not in the DOM. Dangling reference. */}
          <p id="send-link-desc" className="hidden">
            A secure link to pay this invoice will be emailed to the client.
          </p>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
```
Why it fails: the `Dialog.Description` is never rendered, so Radix keeps its default `aria-describedby` pointing at an id that does not exist in the DOM — a dangling reference silently dropped by assistive tech. The intended description paragraph uses `id="send-link-desc"` but is not wired into the dialog's `aria-describedby`, so it is dead weight. The correct pattern is `aria-describedby={undefined}` when no description exists, or a real connected `Dialog.Description` when one does.

---

### §3 — Point aria-describedby at lightweight plain-text description content, and reach for aria-details instead when the supporting content is extensive or has its own semantic structure (lists, links, headings, tables)

**Simple — right**
```html
<input id="phone" type="tel" aria-describedby="phone-hint" />
<p id="phone-hint">Use the +xx country code.</p>
```
A single short plain-text sentence is exactly the lightweight description `aria-describedby` is designed for.

**Simple — wrong** — violates: "reach for `aria-details` instead when the supporting content is extensive or has its own semantic structure (lists, links, headings, tables)"
```html
<input id="badge" type="text" aria-describedby="badge-rules" />
<ul id="badge-rules">
  <li>Must be 10–16 characters</li>
  <li>At least one number and one letter</li>
  <li>No spaces or special characters</li>
  <li><a href="/security/faq">See the full policy</a></li>
</ul>
```
Why it fails: a multi-item list with a link is extensive structured content, not a lightweight plain-text blurb. `aria-describedby` linearizes it into one run-on description and announces flattened list text, losing the semantics of the list and the link; `aria-details` preserves that structure for assistive tech to navigate.

**Complex — right**
```tsx
// Representative stack-accurate pattern (React 19 / Radix / Tailwind 4):
// a short described-by hint for the field, and aria-details for the rich
// requirements list so its structure is preserved.
export function BadgeNameField() {
  return (
    <div className="space-y-2">
      <label htmlFor="badge-name" className="text-sm font-medium">
        Badge name
      </label>
      <input
        id="badge-name"
        aria-describedby="badge-hint"
        aria-details="badge-details"
        className="w-full rounded-md border px-3 py-2 text-sm"
      />
      <p id="badge-hint" className="text-xs text-muted-foreground">
        This name appears on every printed badge.
      </p>
      {/* Extensive structured rules stay in aria-details, not describedby. */}
      <details id="badge-details">
        <summary>Badge name rules</summary>
        <ul className="list-disc pl-4">
          <li>Must be 10–16 characters</li>
          <li>At least one number and one letter</li>
          <li>No spaces or special characters</li>
        </ul>
      </details>
    </div>
  );
}
```
The one-line hint is `aria-describedby` (lightweight plain text); the multi-item requirements list with its own `<ul>` structure is `aria-details`, so AT can present the list and let the user navigate its structure instead of flattening it.

**Complex — wrong**
```tsx
export function BadgeNameField() {
  return (
    <div className="space-y-2">
      <label htmlFor="badge-name" className="text-sm font-medium">
        Badge name
      </label>
      <input
        id="badge-name"
        aria-describedby="badge-all"
        className="w-full rounded-md border px-3 py-2 text-sm"
      />
      {/* The whole requirements list is jammed through describedby,
          flattening list + link semantics into one long announcement. */}
      <ul id="badge-all" className="list-disc pl-4">
        <li>Must be 10–16 characters</li>
        <li>At least one number and one letter</li>
        <li><a href="/security/faq">See the full policy</a></li>
      </ul>
    </div>
  );
}
```
Why it fails: `aria-describedby="badge-all"` points at a semantic `<ul>` with several items and a link. Screen readers linearize the quoted content into one run-on phrase, so the list structure and the link are lost and the announcement is hard to parse. Rich, structured supporting content belongs in `aria-details`, not `aria-describedby`.

---

### §4 — Do not duplicate the label text inside the description — the description supplements the accessible name, it never replaces or repeats it

**Simple — right**
```html
<label for="zip">ZIP code</label>
<input id="zip" type="text" aria-describedby="zip-hint" />
<p id="zip-hint">For a US address use a 5-digit format.</p>
```
The description adds the "5-digit format" detail and does not echo "ZIP code" back.

**Simple — wrong** — violates: "the description supplements the accessible name, it never replaces or repeats it"
```html
<label for="zip">ZIP code</label>
<input id="zip" type="text" aria-describedby="zip-hint" />
<p id="zip-hint">ZIP code — use a 5-digit format.</p>
```
Why it fails: the description starts by repeating the label "ZIP code", which screen readers announce twice back-to-back (once from the name, once from the description). The description must only add new context, not restate the name it supplements.

**Complex — right**
```tsx
// ui/src/features/client-portal/pages/login.tsx:92 + :110 — describedby swaps
// in the validation error, without restating the field's own label wording.
import { useState } from "react";
import { useNavigate } from "react-router";
import { useTranslation } from "react-i18next";
import { z } from "zod";

import { Form } from "@/shared/forms/form";
import { FormField } from "@/shared/forms/form-field";
import { Input } from "@/shared/ui/input";
import { portalLogin } from "@/features/client-portal/hooks";

const loginSchema = (t: (k: string) => string) =>
  z.object({
    email: z.string().email(t("auth.email_invalid")),
    password: z.string().min(1, t("auth.password_required")),
  });

export default function LoginPage() {
  const { t } = useTranslation("client_portal");
  const form = useForm(loginSchema(t), {
    defaultValues: { email: "", password: "" },
  });

  return (
    <Form form={form} className="space-y-4">
      <FormField
        form={form}
        name="email"
        required
        label={t("auth.email")}
        render={(field, fieldError) => (
          <Input
            {...field}
            type="email"
            autoComplete="email"
            aria-invalid={fieldError ? true : undefined}
            aria-describedby={fieldError ? "email-error" : undefined}
          />
        )}
      />
      {/* The error message supplements the field — it carries the
          problem, never the field's own "Email" label wording. */}
      <p id="email-error" className="text-xs text-destructive">
        {t("auth.email_invalid")}
      </p>
    </Form>
  );
}
```
The label yields the name "Email"; the description is the validation error ("Enter a valid email"), which adds the failure context without echoing the word "Email" again.

**Complex — wrong**
```tsx
export default function LoginPage() {
  const { t } = useTranslation("client_portal");
  const form = useForm(loginSchema(t), {
    defaultValues: { email: "", password: "" },
  });

  return (
    <Form form={form} className="space-y-4">
      <FormField
        form={form}
        name="email"
        required
        label={t("auth.email")}
        render={(field, fieldError) => (
          <Input
            {...field}
            type="email"
            aria-invalid={fieldError ? true : undefined}
            aria-describedby={fieldError ? "email-error" : undefined}
          />
        )}
      />
      {/* Restates the field's own name in the description. */}
      <p id="email-error" className="text-xs text-destructive">
        {t("auth.email_invalid_label_repeat", {
          defaultValue: "Email — enter a valid email address.",
        })}
      </p>
    </Form>
  );
}
```
Why it fails: the error message leads with "Email —", duplicating the field's accessible name from its label. A user tabbing to the field hears "Email, invalid, edit text" and then the description announces "Email — enter a valid email address", repeating the word "Email" twice in a row. The description should only add the problem ("Enter a valid email address"), leaving the field name to the label.
