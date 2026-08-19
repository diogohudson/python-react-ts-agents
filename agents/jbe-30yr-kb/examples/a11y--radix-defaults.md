# jbe-30yr examples — a11y.md § radix-defaults

Real project reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/`
- `dialog.tsx` — Radix `Dialog` wrapper; content is a custom `motion.div` with `role="dialog"`/`aria-modal="true"` (a documented React 19 exit-animation workaround, but behavior like Escape/focus/scroll-lock is still wired manually)
- `alert-dialog.tsx` — Radix `AlertDialog` wrapper, mirror pattern
- `tooltip.tsx` — Radix `Tooltip` wrapper with `forceMount` + `AnimatePresence`
- `sonner.tsx` — app-wide toast container (sonner, not raw Radix Toast)
- `src/shared/hooks/use-error-toast.ts` — `useErrorToast()` → `toast.error(translateApiError(err))`
- `src/features/quotes/components/ProductPickerDialog.tsx` — dialog consumer with explicit `DialogTitle`/`DialogDescription`
- `@/shared/lib/utils` — `cn(...)` helper

---

### §1 — Use Radix modal primitives for their built-in behavior instead of hand-rolling `aria-modal="true"` and Tab-cycling
**Simple — right**
```jsx
import * as Dialog from "@radix-ui/react-dialog"

// Let Radix own aria-modal, the focus trap, Escape, and focus-return.
<Dialog.Root>
  <Dialog.Trigger asChild>
    <button>Pick product</button>
  </Dialog.Trigger>
  <Dialog.Content className="rounded-lg border bg-background p-6 shadow-lg">
    <Dialog.Title>Pick a product</Dialog.Title>
    <p>Choose from the catalog.</p>
  </Dialog.Content>
</Dialog.Root>
```
**Simple — wrong** — violates: "Use Radix modal primitives (Dialog, AlertDialog) for their built-in behavior — aria-modal, inert background, automatic focus trap, and focus return to the trigger on Escape or close — instead of hand-rolling aria-modal and Tab-cycling"
```jsx
// Hand-rolled modal: a plain div re-implements everything Radix already does.
<div
  role="dialog"
  aria-modal="true"
  tabIndex={-1}
  onKeyDown={(e) => {
    if (e.key === "Escape") setOpen(false)
    // ... plus a hand-written Tab-cycling loop ...
  }}
>
  <h2>Pick a product</h2>
</div>
```
Why it fails: each hand-written piece is a chance to get it wrong. The Tab-cycling loop usually has an off-by-one or forgets to snapshot the trigger so focus can return to it; `aria-modal` claims modal semantics but the surrounding page is never made inert. Radix supplies all of this as a tested, maintained default for free — re-typing it duplicates the primitive's behavior and lands squarely on the `aria-modal=` grep in the detection section.

**Complex — right**
quotery keeps Radix's `Root`/`Trigger`/`Close`/`Title`/`Description` and preserves modal semantics on its custom content (`dialog.tsx:175-204`):
```tsx
// dialog.tsx — content is a motion.div, but modal semantics come from Radix's
// Root + explicit role="dialog" aria-modal="true" so the trap contract holds.
<motion.div
  ref={combinedRef}
  role="dialog"
  aria-modal="true"
  tabIndex={-1}
  className={cn(
    "fixed left-[50%] top-[50%] z-50 grid w-[calc(100vw-2rem)] max-w-lg … translate-x-[-50%] translate-y-[-50%] gap-4 overflow-y-auto border bg-background p-6 shadow-lg outline-none sm:rounded-lg",
    className,
  )}
  {...props}
>
  {children}
  {!hideClose && (
    <DialogPrimitive.Close className="…">
      <X className="h-4 w-4" />
      <span className="sr-only">Close</span>
    </DialogPrimitive.Close>
  )}
</motion.div>
```
**Complex — wrong**
```tsx
// A non-Radix "modal" that is only visually a dialog — no role, no aria-modal,
// no focus containment, and no return to the trigger.
<div className="fixed inset-0 bg-black/50" onMouseDown={() => setOpen(false)}>
  <div className="rounded-lg bg-white p-6">
    <h2 className="text-lg font-semibold">Pick a product</h2>
    <input autoFocus placeholder="Search…" />
    <button onClick={() => setOpen(false)}>Cancel</button>
  </div>
</div>
```
Why it fails: nothing announces it as a modal, nothing traps focus (the `autoFocus` input grabs focus but the user can Tab out of the "modal" into the page behind it), and there is no focus return on close. Screen-reader users and keyboard users have no reliable way in or out — the exact failure Radix's `aria-modal` + inert background + focus management exist to prevent.

---

### §2 — Rely on each Radix primitive's default keyboard interactions; do not wire ad-hoc handlers that conflict
**Simple — right**
```jsx
import * as Tooltip from "@radix-ui/react-tooltip"

// Escape to close, Shift+Tab to reverse, Space/Enter to activate — Radix owns these.
<Tooltip.Root>
  <Tooltip.Trigger asChild>
    <button aria-label="Sort ascending">⇅</button>
  </Tooltip.Trigger>
  <Tooltip.Content>Sort</Tooltip.Content>
</Tooltip.Root>
```
**Simple — wrong** — violates: "Rely on each Radix primitive's default keyboard interactions — Escape closes dialogs and tooltips, Shift+Tab reverses inside the trap, Space/Enter activate — and do not wire ad-hoc handlers that conflict with (and are overridden by) the primitive's built-in ones"
```jsx
<Tooltip.Root>
  <Tooltip.Trigger asChild>
    <button
      aria-label="Sort ascending"
      onKeyDown={(e) => {
        if (e.key === "Escape") closeTooltip(e)   // fights the primitive's Escape
        if (e.key === "Enter") e.stopPropagation() // swallows the default activate
      }}
    >⇅</button>
  </Tooltip.Trigger>
  <Tooltip.Content>Sort</Tooltip.Content>
</Tooltip.Root>
```
Why it fails: Radix attaches its own `onKeyDown` at the root and its Escape/Enter handling runs regardless; the ad-hoc `onKeyDown` on the trigger either fires in parallel (double close), or `stopPropagation` blocks the primitive's activation and the tooltip never opens by keyboard. It wires a registry the primitive already manages, contradicting the "rely on the default" rule.

**Complex — right**
quotery wraps `dialog.tsx` and keeps Radix's default keys; Escape dismissal is centralized and uses `defaultPrevented` so a consumer can still opt out without re-implementing keys (`dialog.tsx:150-168`):
```tsx
// dialog.tsx — Escape handled once, in the wrapper, honoring Radix's contract of
// revertible close via preventDefault instead of a competing per-trigger handler.
React.useEffect(() => {
  if (!open) return
  const onKey = (e: KeyboardEvent) => {
    if (e.key !== "Escape") return
    onEscapeKeyDownRef.current?.(e)
    if (e.defaultPrevented) return
    onOpenChange(false)
  }
  document.addEventListener("keydown", onKey, true)
  contentRef.current?.focus()
  return () => document.removeEventListener("keydown", onKey, true)
}, [open, onOpenChange])
```
**Complex — wrong**
```tsx
// A competing keydown handler on the trigger that closes the dialog *and* lets
// Radix's own Escape handling also fire → the dialog closes twice / state fights.
<DialogTrigger asChild>
  <button
    onKeyDown={(e) => {
      if (e.key === "Escape") {
        setOpen(false)            // overrides the primitive's focus-return path
        e.preventDefault()        // Radix then never runs its own close bookkeeping
      }
    }}
  >
    Open
  </button>
</DialogTrigger>
```
Why it fails: calling `setOpen(false)` and `preventDefault()` on Escape bypasses Radix's close bookkeeping — the focus return to the trigger and the `onOpenChange` signal the primitive expects never fire, leaving screen-reader context and focus in an inconsistent state. The wrapper already owns Escape centrally; a second handler is a second source of truth that wins against the primitive by accident.

---

### §3 — Provide the required accessible names on Radix primitives
**Simple — right**
```jsx
<Dialog.Root>
  <Dialog.Trigger asChild><button>Edit</button></Dialog.Trigger>
  <Dialog.Content className="…">
    <Dialog.Title>Edit product</Dialog.Title>  {/* required name for the dialog */}
    <Dialog.Description>Update price and stock.</Dialog.Description>
    <button>Save</button>
  </Dialog.Content>
</Dialog.Root>
```
**Simple — wrong** — violates: "Provide the required accessible names on Radix primitives: a Dialog.Title for every dialog, a label on Toast.Provider, and altText on every Toast.Action"
```jsx
<Dialog.Root>
  <Dialog.Trigger asChild><button>Edit</button></Dialog.Trigger>
  <Dialog.Content className="…">
    {/* No Dialog.Title — the dialog has no accessible name */}
    <p className="text-lg font-semibold">Edit product</p>
    <button>Save</button>
  </Dialog.Content>
</Dialog.Root>
```
Why it fails: Radix's `Content` computes its accessible name by walking for a `Title`; a styled `<p>` is not recognized, so the `dialog` role announces an empty name. Screen-reader users hear only "dialog" with no clue what it is. The rule is explicit: a `Dialog.Title` is required for every dialog, and the detection section greps each `Dialog.Root` for one.

**Complex — right**
quotery consumers wire `DialogTitle`/`DialogDescription` and pass `aria-describedby={undefined}` when there is no description (`ProductPickerDialog.tsx`):
```tsx
<DialogContent className="…">
  <DialogHeader>
    <DialogTitle>{t("pickProduct.title")}</DialogTitle>
    <DialogDescription>{t("pickProduct.subtitle")}</DialogDescription>
  </DialogHeader>
  <ProductSearchList onSelect={handleSelect} />
  <DialogFooter>
    <DialogClose asChild>
      <Button variant="outline">{t("common.cancel")}</Button>
    </DialogClose>
  </DialogFooter>
</DialogContent>
```
**Complex — wrong**
```tsx
<DialogContent className="…">
  {/* Title string is translated but rendered as bare text — not AlertDialog/Dialog Title */}
  <span className="text-lg font-semibold">{t("pickProduct.title")}</span>
  <p>{t("pickProduct.subtitle")}</p>
  <ProductSearchList onSelect={handleSelect} />
</DialogContent>
```
Why it fails: the heading-looking `<span>` is not `DialogPrimitive.Title`, so Radix never sees an accessible name for the `dialog` and `aria-label` is absent. The alert/dialog is unnamed and unlabelled for assistive tech even though it *looks* titled on screen — exactly what the §3 rule and its `Dialog.Root`/`aria-describedby` detection grep are checking for.

---

### §4 — Let Radix Toast manage its aria-live region and choose sensitivity deliberately; avoid stacking foreground toasts
**Simple — right**
```jsx
import * as Toast from "@radix-ui/react-toast"

<Toast.Provider label="Notifications" swipeDirection="right">
  {/* background: queued quietly, non-urgent */}
  <Toast.Root type="background" duration={6000}>
    <Toast.Title>Invoice exported</Toast.Title>
    <Toast.Description>file.pdf is available.</Toast.Description>
  </Toast.Root>
  <Toast.Viewport />
</Toast.Provider>
```
**Simple — wrong** — violates: "Let Radix Toast manage its aria-live region and choose the sensitivity deliberately — foreground for immediate user-action toasts that may clear the queue, background for non-urgent updates that are queued quietly — and avoid stacking several foreground toasts so earlier messages are not dropped by the screen reader"
```jsx
<Toast.Provider label="Notifications">
  {/* every toast forced foreground + piled up */}
  <Toast.Root type="foreground">…</Toast.Root>
  <Toast.Root type="foreground">…</Toast.Root>
  <Toast.Root type="foreground">…</Toast.Root>
  <Toast.Viewport />
</Toast.Provider>
```
Why it fails: Radix uses a single `aria-live="assertive"` region for the whole stack; flooding it with several `foreground` toasts means each new announce interrupts the current utterance and earlier messages get dropped before a screen reader voices them. Picking `foreground` for a non-urgent bulk status also over-announces. The rule says choose sensitivity deliberately and don't stack foreground toasts.

**Complex — right**
quotery centralizes toasts in `sonner.tsx` (a siloed toast surface with its own container) and funnels API errors through one `useErrorToast` hook, so non-urgent background updates and immediate errors don't pile up (`sonner.tsx`, `use-error-toast.ts:18-21`):
```tsx
// use-error-toast.ts — single choke point: one translated error toast per failure.
export function useErrorToast() {
  return (err: unknown) => toast.error(translateApiError(err))
}
// A status summary goes through the quieter "background" path, not foreground spam.
toast.success(t("offline.export.done"), { position: "bottom-right" })
```
**Complex — wrong**
```tsx
// Urgent + informational toasts emitted in a loop → the assertive region floods.
for (const item of missingRows) {
  toast.error(t("import.row_error", { row: item.row })) // foreground × dozens
}
```
Why it fails: each `toast.error` adds a foreground/assertive entry; with many failed rows the announcements interrupt each other and the screen reader drops the earlier messages before they're voiced, so the user never hears which rows failed. A single aggregated background toast ("3 rows failed — see the report") would be announced once, calmly, and keep the queue usable — the deliberate sensitivity choice §4 demands.

---

### §5 — Label icon-only Radix action/close buttons explicitly
**Simple — right**
```jsx
<Toast.Action asChild altText="Undo delete" onClick={undo}>
  <button>
    <Undo className="h-4 w-4" aria-hidden />  {/* glyph hidden from AT */}
    <span className="sr-only">Undo</span>      {/* explicit name for AT */}
  </button>
</Toast.Action>
```
**Simple — wrong** — violates: "Label icon-only Radix action/close buttons explicitly (aria-label=\"Close\" with aria-hidden on the visible glyph) so an icon-only toast close or dialog close button is named for screen-reader users"
```jsx
<Toast.Action asChild altText="Undo delete" onClick={undo}>
  <button>
    <Undo className="h-4 w-4" />  {/* no aria-label, no sr-only, not aria-hidden */}
  </button>
</Toast.Action>
```
Why it fails: the button's only content is a decorative SVG. Lucide icons are `aria-hidden` themselves but offer no accessible name, so the focused button announces as an empty/unlabeled control — "button" with nothing to say. §5 requires an explicit name (`aria-label="Close"`, `sr-only` text) paired with the visible glyph hidden from assistive tech.

**Complex — right**
quotery's shared dialog close button pairs the `X` glyph with an `sr-only` "Close" label (`dialog.tsx:196-201`):
```tsx
// dialog.tsx — icon-only close is named for screen readers even when the icon
// is visually bound to an aria-hidden glyph.
{!hideClose && (
  <DialogPrimitive.Close className="absolute right-4 top-4 rounded-sm …">
    <X className="h-4 w-4" />
    <span className="sr-only">Close</span>
  </DialogPrimitive.Close>
)}
```
**Complex — wrong**
```tsx
<DialogPrimitive.Close className="absolute right-4 top-4 …">
  <X className="h-4 w-4" />   {/* icon-only, no sr-only text, no aria-label */}
</DialogPrimitive.Close>
```
Why it fails: the only focusable name-bearing content is the lucide `X`, which is a decorative SVG with no accessible label — so the close control is announced as an unnamed "button". Keyboard and screen-reader users get no description of what it does. Adding `<span className="sr-only">Close</span>` (or `aria-label`) while keeping the glyph `aria-hidden` gives the button a real accessible name, matching §5 and the pattern already used in `dialog.tsx:196-201`.

---

Coverage: §1, §2, §3, §4, §5 — all five numbered rules of the "Radix UI accessibility defaults" section (`a11y.md:184-201`).
