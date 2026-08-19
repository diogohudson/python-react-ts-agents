# jbe-30yr examples — a11y.md § react19-a11y

### §1 — Use the ref-as-prop (drop `forwardRef`) for new function components, since `ref` is central to focusing elements, driving live regions, and integrating accessible widgets — in React 19 `ref` is a normal prop on function components.
**Simple — right**
```tsx
// React 19: ref is just a prop. No forwardRef wrapper needed.
function IconButton({
  ref,
  label,
  children,
}: {
  ref: React.Ref<HTMLButtonElement>;
  label: string;
  children: React.ReactNode;
}) {
  return (
    <button ref={ref} aria-label={label} type="button">
      {children}
    </button>
  );
}
```
**Simple — wrong** — violates: "Use the ref-as-prop (drop `forwardRef`)" — the new function component is still wrapped in the deprecated `forwardRef`, even though React 19 allows `ref` as a plain prop:
```tsx
// Deprecated in React 19 — forwardRef adds an unnecessary second render-layer.
const IconButton = React.forwardRef<HTMLButtonElement, IconButtonProps>(
  ({ label, children }, forwardedRef) => (
    <button ref={forwardedRef} aria-label={label} type="button">
      {children}
    </button>
  ),
);
```
Why it fails: The rule requires new function components to take `ref` as a normal prop. Wrapping in `forwardRef` still works but is deprecated in React 19, adds a wrapper component to the tree that obscures the name in DevTools, and carries a per-component type burden. More importantly for a11y, the extra indirection makes it easier to mis-wire the ref that a widget's focus management depends on — `ref` is exactly how you drive focus into an accessible widget, so you want it to flow to the DOM node directly, not through a deprecated hoop.

**Complex — right**
```tsx
// ui/src/features/suppliers/components/quick-add-dialog-open.tsx (representative)
// React 19 ref-as-prop: the parent focuses the field inside a Radix Dialog after open.
import * as React from "react";
import { Search } from "lucide-react";

type ProductSearchButtonProps = {
  ref: React.Ref<HTMLButtonElement>;
  onOpen: () => void;
};

export function ProductSearchButton({ ref, onOpen }: ProductSearchButtonProps) {
  return (
    <button
      ref={ref} // plain prop — forwarded straight to the DOM in React 19
      type="button"
      onClick={onOpen}
      className="inline-flex h-9 items-center gap-2 rounded-md border px-3 text-sm"
    >
      <Search aria-hidden className="h-4 w-4" />
      Search products
    </button>
  );
}
```
**Complex — wrong**
```tsx
import * as React from "react";

// forwardRef retained on a brand-new flat function component.
export const ProductSearchButton = React.forwardRef<
  HTMLButtonElement,
  { onOpen: () => void }
>(({ onOpen }, ref) => (
  <button
    ref={ref}
    type="button"
    onClick={onOpen}
    className="inline-flex h-9 items-center gap-2 rounded-md border px-3 text-sm"
  >
    <Search aria-hidden className="h-4 w-4" />
    Search products
  </button>
));
ProductSearchButton.displayName = "ProductSearchButton";
```
Why it fails: The component is new code on the React 19 stack (Vite 8 / TS 6) yet still uses the deprecated `forwardRef` API plus a manual `displayName` patch. Using React 19's ref-as-prop removes the wrapper layer and the `displayName` ceremony, and keeps `ref` flowing to the DOM button directly — which is what the a11y story needs, since a parent that opens the Radix Dialog must pass that same ref back to the trigger so focus returns to it on close.

### §2 — Render document metadata (`<title>`, `<meta>`, `<link>`) inside the owning component and let React hoist it to `<head>`, keeping the page title screen-reader-accurate — do not manually mutate `document.head` in a `useEffect`.
**Simple — right**
```tsx
export function QuotePage() {
  return (
    <>
      <title>My Quotes — Quotery</title>
      <main>
        <h1>My Quotes</h1>
      </main>
    </>
  );
}
```
**Simple — wrong** — violates: "do not manually mutate `document.head` in a `useEffect`" — the title is set by direct DOM mutation instead of the React 19 metadata element:
```tsx
import { useEffect } from "react";

export function QuotePage() {
  useEffect(() => {
    document.title = "My Quotes — Quotery";
  }, []);
  return (
    <main>
      <h1>My Quotes</h1>
    </main>
  );
}
```
Why it fails: The rule forbids imperative head mutation in an effect. `document.title = ...` in a `useEffect` runs after paint, is invisible to React's render/commit lifecycle, and can be clobbered by sibling effects competing for the same `<title>`. Server-rendered output (where this matters even more) would not include the title at all, leaving the screen reader with a stale or generic page title. React 19's `<title>` element is hoisted to `<head>`, deduplicated, and SSR-serialized, so the title is accurate on first render.

**Complex — right**
```tsx
// ui/src/features/purchasing/pages/order-detail.tsx (uses useDocumentTitle)
// A per-page locale-aware title that reacts to a loaded Order, rendered declaratively.
import { useDocumentTitle } from "@/shared/hooks/use-document-title";
import { useQuery } from "@tanstack/react-query";

export function OrderDetailPage({ orderId }: { orderId: string }) {
  const { data: order } = useQuery({
    queryKey: ["orders", orderId],
    queryFn: () => getOrder(orderId),
  });

  useDocumentTitle(
    order ? `PO-${order.number} — Purchasing` : "Purchasing — Quotery",
  );

  return <main>{/* order detail */}</main>;
}
```
**Complex — wrong**
```tsx
import { useEffect } from "react";
import { useQuery } from "@tanstack/react-query";

export function OrderDetailPage({ orderId }: { orderId: string }) {
  const { data: order } = useQuery({
    queryKey: ["orders", orderId],
    queryFn: () => getOrder(orderId),
  });

  // Direct DOM head mutation in an effect — exactly what the rule bans.
  useEffect(() => {
    document.title = order ? `PO-${order.number} — Purchasing` : "Purchasing — Quotery";
  }, [order]);
  return <main>{/* order detail */}</main>;
}
```
Why it fails: This matches the actual wrong pattern found in the codebase — `ui/src/app/portal/PortalApp.tsx:64` mutates `document.title` inside a `useEffect`. It runs post-paint, is a manual side effect outside React's model, and competes with any other `useEffect` writing the title (last-writer-wins, order-dependent). The React 19 `<title>`/metadata-element approach — which the `useDocumentTitle` provider wraps for SSR correctness — keeps the title declarative, deduplicated, and screen-reader-accurate on the initial render.

### §3 — Return a cleanup function from ref callbacks (wrapping any side effect in braces) so listeners and ARIA relationships are torn down on unmount, and never write an implicit one-line ref callback that returns an expression, which TypeScript rejects as ambiguous with cleanup functions.
**Simple — right**
```tsx
// Braces + explicit cleanup: the listener is attached on mount and removed on unmount.
function FocusableInput() {
  return (
    <input
      ref={(node) => {
        if (node) {
          node.addEventListener("focus", handleFocus);
        }
        return () => {
          node?.removeEventListener("focus", handleFocus);
        };
      }}
    />
  );
}
```
**Simple — wrong** — violates: "never write an implicit one-line ref callback that returns an expression" — the callback has no braces, so what is intended as an assignment expression is returned and TypeScript misreads it as a cleanup function:
```tsx
function FocusableInput() {
  return (
    // Implicit-return ref callback — returns ensureFocus(node), typed as a "cleanup".
    <input ref={(node) => ensureFocus(node)} onFocus={handleFocus} />
  );
}
```
Why it fails: The rule requires braces around a side-effect ref callback that returns cleanup. An arrow ref callback without braces (`node => expression`) returns the expression's value; React 19's ref-callback typing interprets a returned function as the cleanup to run on unmount. Here `ensureFocus(...)` isn't a function to call on cleanup — but TypeScript can't tell, so the code fails to compile or, worse, an actual function value gets invoked as cleanup. Wrapping the body in braces and returning an explicit `return () => { ... }` makes the teardown unambiguous.

**Complex — right**
```tsx
// ui/src/features/insights/components/drill-down-tooltip.tsx (representative ref handling)
// A positioned tooltip that wires a ResizeObserver on mount and tears it down on unmount.
function DrillDownTooltip({ info, onDismiss }: TooltipProps) {
  const ref = React.useCallback((node: HTMLDivElement | null) => {
    if (!node) return;
    const obs = new ResizeObserver(() => {
      /* re-clamp against viewport */
    });
    obs.observe(node);
    return () => obs.disconnect(); // cleanup: observer torn down on unmount
  }, []);

  return (
    <div ref={ref} className="fixed z-[60] rounded-lg border bg-card px-3 py-2 text-sm">
      {/* ... */}
    </div>
  );
}
```
**Complex — wrong**
```tsx
function DrillDownTooltip({ info, onDismiss }: TooltipProps) {
  return (
    <div
      ref={(node) => observeTooltip(node)} // implicit return — TS sees a stray "cleanup" fn
      className="fixed z-[60] rounded-lg border bg-card px-3 py-2 text-sm"
    >
      {/* ... */}
    </div>
  );
}
```
Why it fails: The implicit-return ref callback (`node => observeTooltip(node)`) returns whatever `observeTooltip` yields. If `observeTooltip` returns a teardown function, React 19 treats it as the cleanup and calls it on unmount; if it returns void it is silently dropped. Neither is the intended "observe, then disconnect on unmount" lifecycle, and TS rejects the implicity-returned expression as ambiguous with a cleanup signature. The braced form returns an explicit `() => obs.disconnect()` so the ARIA-adjacent observer relationship (positioning) is reliably torn down on unmount.

### §4 — Use React Actions (`useActionState`/`useTransition`) for form pending and error states, and render returned errors inside `role="alert"` or a live region so assistive tech announces them instead of managing pending/error manually with `useState`.
**Simple — right**
```tsx
import { useActionState } from "react";

async function submitNote(_prev: Note, formData: FormData) {
  const text = String(formData.get("text"));
  if (!text) throw new Error("A note is required");
  return note; // success value
}

function NoteForm() {
  const [state, formAction, isPending] = useActionState(submitNote, null);

  return (
    <form action={formAction}>
      <label htmlFor="note">Note</label>
      <input id="note" name="text" aria-invalid={state instanceof Error} />
      {state instanceof Error && (
        <p role="alert">{state.message}</p> // announced, not silently in state
      )}
      <button disabled={isPending}>{isPending ? "Saving…" : "Save"}</button>
    </form>
  );
}
```
**Simple — wrong** — violates: "managing pending/error manually with `useState`" — the error and pending flag live in local state and are never announced to assistive tech:
```tsx
import { useState } from "react";

function NoteForm() {
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setSaving(true);
    setError(null);
    try {
      await saveNote(...);
    } catch (err) {
      setError(String(err)); // error only painted into state — no live region
      return;
    } finally {
      setSaving(false);
    }
  }
  return (
    <form onSubmit={handleSubmit}>
      <input name="text" />
      {error && <p className="text-destructive">{error}</p>}
      <button disabled={saving}>{saving ? "Saving…" : "Save"}</button>
    </form>
  );
}
```
Why it fails: The rule mandates React Actions for pending/error and announcing errors in `role="alert"` or a live region. The wrong example manages a `saving`/`error` state machine by hand with `useState`, and paints the error as plain text that appears only after the submit handler resolves — a screen reader receives no announcement because the error is not an `alert`/live region and the sibling state changes are silent. `useActionState` folds pending + error + the returned value into one hook and the returned error lands in `role="alert"`, which IS announced.

**Complex — right**
```tsx
// ui/src/features/clients/components/client-form.tsx (representative — zod + RHF on the React 19 stack)
// Server-ish submit via useActionState; hydration/validation errors rendered into role="alert".
import * as React from "react";
import { useActionState } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";

const clientSchema = z.object({
  name: z.string().min(1, "Client name is required"),
  email: z.string().email("Email must be valid").optional(),
});

async function createClient(_prev: { ok: boolean }, formData: FormData) {
  const parsed = clientSchema.safeParse(Object.fromEntries(formData));
  if (!parsed.success) {
    return { ok: false, error: parsed.error.issues[0].message }; // returned error
  }
  await apiCreateClient(parsed.data);
  return { ok: true, error: null };
}

export function ClientForm() {
  const [state, formAction, isPending] = useActionState(createClient, { ok: true, error: null });
  const form = useForm({ resolver: zodResolver(clientSchema) });

  return (
    <form action={formAction}>
      <label htmlFor="client-name">Client name</label>
      <input id="client-name" name="name" aria-invalid={!!form.formState.errors.name} />
      {state.error && (
        <p role="alert" className="text-sm text-destructive">{state.error}</p>
      )}
      <button type="submit" disabled={isPending}>
        {isPending ? "Saving…" : "Save client"}
      </button>
    </form>
  );
}
```
**Complex — wrong**
```tsx
import * as React from "react";
import { useState } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";

const clientSchema = z.object({
  name: z.string().min(1, "Client name is required"),
});

export function ClientForm() {
  const [isPending, setIsPending] = useState(false); // manual pending
  const [serverError, setServerError] = useState<string | null>(null); // manual error
  const form = useForm({ resolver: zodResolver(clientSchema) });

  async function onSubmit(values: z.infer<typeof clientSchema>) {
    setIsPending(true);
    setServerError(null);
    try {
      await apiCreateClient(values);
    } catch (err) {
      setServerError(String(err)); // error is only a React state update — no alert/live region
    } finally {
      setIsPending(false);
    }
  }

  return (
    <form onSubmit={form.handleSubmit(onSubmit)}>
      <input {...form.register("name")} />
      {serverError && <p className="text-sm text-destructive">{serverError}</p>}
      <button type="submit" disabled={isPending}>{isPending ? "Saving…" : "Save client"}</button>
    </form>
  );
}
```
Why it fails: The wrong form tracks `isPending` and `serverError` by hand with `useState` and registers only `form.handleSubmit`. The returned server error is written into local state with a plain `<p>` — it appears visually but produces no screen-reader announcement because it is not a `role="alert"`/live region. `useActionState` replaces the whole `isPending`/`error`/value triple, and the component keeps the returned error inside `role="alert"` as the rule requires, so the failure that occurred is announced to assistive tech rather than only painted as silent DOM text.

### §5 — Ensure server and client render identical HTML — no `Date.now()`, `Math.random()`, or `window/document` checks during render — to avoid hydration mismatches that break ARIA output and live-region timing.
**Simple — right**
```tsx
export function SignalStrength() {
  return <span aria-label="Signal strength: 3 of 5 bars">●●●○○</span>;
}
```
**Simple — wrong** — violates: "no `Date.now()`, `Math.random()`, or `window/document` checks during render" — render-time non-determinism yields different HTML on server vs. client and breaks the live region:
```tsx
export function SignalStrength() {
  // Non-deterministic during render — server bakes one value, client re-renders another.
  const bars = Math.round(Math.random() * 5);
  return <span aria-label={`Signal strength: ${bars} of 5 bars`}>{fill(bars)}</span>;
}
```
Why it fails: The rule forbids any render-time value that differs between the server and client pass. `Math.random()` creates divergent HTML on each render; during hydration the mismatch throws off the React tree reconciliation, and because it changes the text content that a live region would announce, assistive tech may receive stale or never-matching content. The computed value must be moved out of render (prop, query result, or a stable initial value) so server and client emit byte-identical markup with a deterministic live region.

**Complex — right**
```tsx
// ui/src/features/quotes/pages/quote-list.tsx (representative — data-driven, query-loading)
// Rendering only from TanStack Query result + formatters; nothing time/random at render time.
import { useQuery } from "@tanstack/react-query";

export function QuoteListPage() {
  const { data, isPending } = useQuery({
    queryKey: ["quotes"],
    queryFn: listQuotes,
  });

  return (
    <main>
      <h1>Quotes</h1>
      {isPending && <p role="status">Loading quotes…</p>}
      <ul>
        {data?.map((q) => (
          <li key={q.id}>
            <a href={`/quotes/${q.id}`} className="underline">
              {q.number} — {q.clientName}
            </a>
          </li>
        ))}
      </ul>
    </main>
  );
}
```
**Complex — wrong**
```tsx
import { useQuery } from "@tanstack/react-query";

export function QuoteListPage() {
  const { data, isPending } = useQuery({ queryKey: ["quotes"], queryFn: listQuotes });
  return (
    <main>
      <h1>Quotes</h1>
      {isPending && (
        <p role="status">
          {`Updated ${new Date().toLocaleTimeString()}`} {/* render-time now — hydration mismatch */}
        </p>
      )}
      <ul>
        {data?.map((q) => (
          <li key={q.id}>{q.number}</li>
        ))}
      </ul>
    </main>
  );
}
```
Why it fails: `new Date().toLocaleTimeString()` runs during render, so the server serializes one time string and the client renders a different one at hydration time — a hydration mismatch that breaks reconciliation. Because that volatile text sits inside a `role="status"` live region, the mismatch also mangles live-region timing: the region's pre-change text is unstable, so announcers can drop or double-announce the update. The right form derives everything from the query result and fixed strings, keeping server and client (and therefore the ARIA output and its live-region timing) identical.
