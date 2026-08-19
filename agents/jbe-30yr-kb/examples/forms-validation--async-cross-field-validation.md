# jbe-30yr examples — forms-validation.md § async-cross-field-validation

### §1 — Validate whole-object invariants in zod with `.refine` on the object schema, pinning the error to a field via `{ path: ['confirm'] }`; do not encode cross-field checks as per-field rules that cannot see other fields' values

**Simple — right**
```ts
import { z } from "zod";

const schema = z
  .object({
    password: z.string().min(8),
    confirm: z.string().min(8),
  })
  // whole-object invariant: sees BOTH fields's values
  .refine((vals) => vals.password === vals.confirm, {
    path: ["confirm"], // pin the error to the confirm field, not the object root
    message: "Passwords do not match",
  });
```
**Simple — wrong** — violates: "do not encode cross-field checks as per-field rules that cannot see other fields' values"
```ts
const schema = z.object({
  password: z.string().min(8).refine((pw) => pw === confirm, {
    message: "Passwords do not match",
  }),
  confirm: z.string().min(8),
});
```
Why it fails: the per-field `refine` on `password` receives only the password value — the closure `confirm` is not a field the refine can read, so the comparison is either against a stale/undefined outer variable or simply cannot be expressed. The check silently never runs the invariant for the real confirm value; the error cannot be pinned to `confirm` because the refine doesn't own it. The rule requires building the whole-object invariant on the object schema (which sees every field) and pinning the issue with `path`.

**Complex — right**
```tsx
// ui/src/features/client-portal/pages/set-password.tsx:20-40 (real project code)
function setPasswordSchema(t: (key: string) => string) {
  return z
    .object({
      password: z
        .string()
        .min(1, t("auth.confirm_required"))
        .superRefine((val, ctx) => {
          for (const rule of passwordRuleKeys(val)) {
            ctx.addIssue({ code: z.ZodIssueCode.custom, message: t(`password_rule.${rule}`) });
          }
        }),
      confirm: z.string().min(1, t("auth.confirm_required")),
    })
    // whole-object invariant — sees password AND confirm, pins to confirm
    .refine((vals) => vals.password === vals.confirm, {
      path: ["confirm"],
      message: t("auth.password_mismatch"),
    });
}
```
**Complex — wrong**
```tsx
function setPasswordSchema(t: (key: string) => string) {
  return z.object({
    password: z.string().min(1).refine((pw) => pw === values.confirm, {
      message: t("auth.password_mismatch"),
    }),
    confirm: z.string().min(1),
  });
}
```
Why it fails: `values.confirm` is not in scope inside a per-field refinement, so this doesn't compile or references undefined state — the confirm cross-check is unexpressible as a per-field rule on `password`. Even if patched with a top-level `let values`, it would be stale and the issue would be pinned to `password` instead of `confirm`, so RHF would focus/render the error on the wrong field. The correct shape (set-password.tsx:36-39) puts the invariant on the object and pins `path: ["confirm"]`.

### §2 — Use zod `.superRefine((val, ctx) => ctx.addIssue(...))` when a field must yield multiple issues or specific error codes

**Simple — right**
```ts
import { z } from "zod";

const password = z
  .string()
  .superRefine((val, ctx) => {
    if (val.length < 8) ctx.addIssue({ code: z.ZodIssueCode.custom, message: "Too short" });
    if (!/[A-Z]/.test(val)) ctx.addIssue({ code: z.ZodIssueCode.custom, message: "Needs uppercase" });
    if (!/\d/.test(val)) ctx.addIssue({ code: z.ZodIssueCode.custom, message: "Needs a digit" });
  });
// produces up to THREE issues on the one field
```
**Simple — wrong** — violates: "must yield multiple issues" (a `.refine` returns a single boolean and can emit at most one issue)
```ts
const password = z.string().refine(
  (val) => val.length >= 8 && /[A-Z]/.test(val) && /\d/.test(val),
  { message: "Password is invalid" } // one generic message regardless of which rule failed
);
```
Why it fails: `.refine` can only report one boolean per call — the user sees "Password is invalid" with no indication that the length, the uppercase, AND the digit rule all failed. `.superRefine` gives `ctx.addIssue` per violation, so each independent failure surfaces as its own issue (and its own React Hook Form `errors.password` message).

**Complex — right**
```tsx
// ui/src/features/client-portal/pages/set-password.tsx:26-33 (real project code)
password: z
  .string()
  .min(1, t("auth.confirm_required"))
  .superRefine((val, ctx) => {
    for (const rule of passwordRuleKeys(val)) {
      ctx.addIssue({ code: z.ZodIssueCode.custom, message: t(`password_rule.${rule}`) });
    }
  }),
```
**Complex — wrong**
```tsx
password: z
  .string()
  .min(1, t("auth.confirm_required"))
  .refine((val) => passwordRuleKeys(val).length === 0, {
    message: t("auth.password_invalid"), // one catch-all; loses which rule(s) broke
  }),
```
Why it fails: `passwordRuleKeys(val)` computes the full list of weak rules, but `.refine` collapses it to a single `message` when the list is non-empty — the real code would pass the per-rule strings to `t("password_rule.…")` and surface every failing rule via `ctx.addIssue`, exactly as set-password.tsx:27-32 does. A catch-all message hides how to fix it.

### §3 — Explicitly declare when a refinement runs with the `when` parameter so the cross-field check only executes when its dependent fields have individually validated; do not let it silently skip or run on unrelated non-continuable issues

**Simple — right**
```ts
import { z } from "zod";

const schema = z
  .object({
    email: z.string().email(),
    confirmEmail: z.string().email(),
  })
  .refine(
    (vals) => vals.email === vals.confirmEmail,
    { path: ["confirmEmail"], message: "Emails do not match" },
    // runs ONLY once the base fields have passed validation
    { when: (vals) => !!vals.email && !!vals.confirmEmail },
  );
```
**Simple — wrong** — violates: "do not let it silently skip or run on unrelated non-continuable issues"
```ts
const schema = z
  .object({
    email: z.string().email(),
    confirmEmail: z.string().email(),
  })
  .refine(
    (vals) => vals.email === vals.confirmEmail,
    { path: ["confirmEmail"], message: "Emails do not match" },
    // no `when` — or a `when` that ignores emptiness — so the check
    // runs against empty strings and reports "Emails do not match"
    // while BOTH fields are still blank
  );
```
Why it fails: without a `when` guard the invocation-based refine runs even where a dependent field is empty/invalid, producing a misleading cross-field error on a field the user has not yet meaningfully filled. The rule requires declaring `when` so the cross-field check only executes once its dependent fields have individually validated — otherwise the refinement fires on unrelated, non-continuable issues.

**Complex — right**
```tsx
import { z } from "zod";
import { zodResolver } from "@hookform/resolvers/zod";
import { useForm } from "react-hook-form";

const schema = z
  .object({
    email: z.string().email(),
    confirmEmail: z.string().email(),
  })
  .refine(
    (vals) => vals.email === vals.confirmEmail,
    { path: ["confirmEmail"], message: "Emails do not match" },
    // only compare once both fields hold a valid email
    { when: (vals) => vals.email !== "" && vals.confirmEmail !== "" },
  );

type FormValues = z.infer<typeof schema>;

export function ContactForm() {
  const form = useForm<FormValues>({
    resolver: zodResolver(schema),
    mode: "onTouched",
    defaultValues: { email: "", confirmEmail: "" },
  });
  const { register, formState } = form;

  return (
    <form className="space-y-4">
      <input {...register("email")} type="email" placeholder="Email" />
      {formState.errors.email && <p className="text-sm text-red-600">{formState.errors.email.message}</p>}
      <input {...register("confirmEmail")} type="email" placeholder="Confirm email" />
      {formState.errors.confirmEmail && (
        <p className="text-sm text-red-600">{formState.errors.confirmEmail.message}</p>
      )}
    </form>
  );
}
```
**Complex — wrong**
```tsx
const schema = z.object({
  email: z.string().email(),
  confirmEmail: z.string().email(),
}).refine(
  (vals) => vals.email === vals.confirmEmail,
  { path: ["confirmEmail"], message: "Emails do not match" },
  // no `when` declared, and no emptiness guard
);
```
Why it fails: with `mode: "onTouched"` the user blurs an empty confirm-email and immediately gets "Emails do not match" even though neither field holds text — the non-continuable empty state triggered the cross-field refine. Adding the `when` guard (as in the right version) confines the invariant to the case where both dependent fields actually validated, so the comparison only runs when it is meaningful.

### §4 — Work async by making the onSubmit handler async and awaiting server work inside it; fetch validation-dependent data in effects or the submit handler, not inside synchronous per-field rules

**Simple — right**
```ts
// async submit: await server work inside the handler
async function onSubmit(data: { email: string }) {
  await checkEmailTaken(data.email); // server lookup lives HERE
  submitToServer(data);
}
```
**Simple — wrong** — violates: "not inside synchronous per-field rules"
```ts
const schema = z.object({
  // a synchronous per-field rule doing network I/O
  email: z.string().refine(async (email) => {
    const res = await fetch(`/api/email-taken?q=${email}`);
    return !(await res.json()).taken;
  }, { message: "Email already in use" }),
});
```
Why it fails: zod refinements are synchronous from React Hook Form's perspective — returning a `Promise<boolean>` from a `.refine` under a sync resolver does not await correctly, fires during every render path, and blocks the defined async submit flow. The rule says network I/O for validation-dependent data belongs in the async `onSubmit` handler (or an effect), not in synchronous per-field rules.

**Complex — right**
```tsx
// ui/src/features/auth/pages/set-password.tsx:63-67 pattern — async onSubmit awaiting server work
import { useZodForm } from "@/shared/forms/use-zod-form";
import { portalCompleteInvite } from "@/features/client-portal/hooks";

const handleSubmit = async (values: SetPasswordValues) => {
  setError(null);
  setSubmitting(true);
  try {
    await portalCompleteInvite(token, values.password); // server work awaited here
    await refresh();
    navigate("/store", { replace: true });
  } catch (err: unknown) {
    // AppError -> setError(...) or setError("password", ...) onto the field
  } finally {
    setSubmitting(false);
  }
};

// form's onSubmit is itself submitted via handleSubmit by Form
<Form form={form} onSubmit={handleSubmit} className="space-y-4">
  ...
</Form>
```
**Complex — wrong**
```tsx
const schema = z.object({
  email: z.string().refine(async (email) => {
    // network I/O inside a sync per-field refine — broken under a sync resolver
    const { data } = await axios.get(`/api/users/by-email/${email}`);
    return !data.exists;
  }, { message: "Email already registered" }),
});
```
Why it fails: the sync resolver can't await the refine's Promise, so taken-emails are not caught during client-side validation and the request fires repeatedly/render-bound; the rule explicitly forbids fetching in synchronous per-field rules and mandates the async `onSubmit` handler (with `setError` on failure) instead.

### §5 — Pass `handleSubmit(onValid, onInvalid)` so an invalid submit routes to the error handler and validated data routes to the success handler

**Simple — right**
```ts
// invalid submit -> onInvalid; valid submit -> onValid
handleSubmit(
  (data) => { console.log("valid", data); }, // onValid
  (errors) => { console.log("invalid", errors); }, // onInvalid
)(event);
```
**Simple — wrong** — violates: "validated data routes to the success handler" / "invalid submit routes to the error handler"
```ts
handleSubmit((data) => {
  // only one callback — onInvalid defaults to a no-op, so an invalid
  // submit is silently swallowed and the user gets no error routing
  save(data);
});
```
Why it fails: `handleSubmit`'s second argument is the validation-error callback; omitting it means when validation fails the promise resolves with the errors object and nothing consumes them, so invalid submissions are dropped with no feedback. The rule requires both handlers so invalid data reaches the error handler and validated data reaches the success handler.

**Complex — right**
```tsx
// ui/src/features/ap/pages/bill-detail.tsx pattern — two-arg handleSubmit
const { handleSubmit } = useZodForm(schema, {});

const onValid = async (data: BillFormValues) => {
  setSubmitting(true);
  try {
    await SomeMutation.mutateAsync(data);
  } finally {
    setSubmitting(false);
  }
};
const onInvalid = (errors: FieldsErrors) => {
  // invalid data routed here — focus/report, do not mutate
  console.error("validation failed", errors);
  toast.error(t("form.invalid"));
};

export function BillForm() {
  return (
    <form onSubmit={handleSubmit(onValid, onInvalid)} className="space-y-6">
      ...
    </form>
  );
}
```
**Complex — wrong**
```tsx
// only one argument — onInvalid is a no-op
<form onSubmit={handleSubmit(async (data) => { await mutate(data); })} className="space-y-6">
  ...
</form>
```
Why it fails: passing a single callback leaves `onInvalid` as a no-op, so an invalid bill (e.g. a negative amount) submits nothing and yet no error handler runs to surface the issue — the user clicks Save, nothing happens, and there's no error routing. The two-arg form guarantees `onInvalid` receives the fields' errors while `onValid` receives the validated data, matching bill-detail.tsx's split.

---
All 5 rules (§1-§5) of the "Async & cross-field validation" section are covered.
