# jbe-30yr examples — a11y.md § focus-management

Source section: `## Focus management (modal trap & return)` in `a11y.md`.

---

### §1 — Trap focus inside modal dialogs so Tab and Shift+Tab cycle within the dialog, and return focus to the invoking trigger element when the dialog closes — do not let Tab escape into the background page or leave `document.activeElement` as `<body>` on close.

**Simple — right**
```html
<button id="open-ticket" aria-haspopup="dialog">Open ticket</button>
<div role="dialog" aria-modal="true" aria-labelledby="ticket-title" tabindex="-1">
  <h2 id="ticket-title">New ticket</h2>
  <input placeholder="Subject" />
  <button>Submit</button>
  <button data-close>Cancel</button>
</div>
<script>
  const trigger = document.getElementById("open-ticket")
  const dialog = document.querySelector('[role="dialog"]')
  function trap(e) {
    const focusables = dialog.querySelectorAll("input, button")
    const first = focusables[0], last = focusables[focusables.length - 1]
    if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus() }
    else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus() }
  }
  dialog.addEventListener("keydown", trap)
  dialog.querySelector('[data-close]').addEventListener("click", () => {
    dialog.hidden = true
    trigger.focus() // next Tab resumes from the trigger, not <body>
  })
</script>
```
**Simple — wrong** — violates: "trap focus inside modal dialogs ... return focus to the invoking trigger element when the dialog closes — do not ... leave `document.activeElement` as `<body>` on close"
```html
<div role="dialog" aria-modal="true" aria-labelledby="ticket-title">
  <h2 id="ticket-title">New ticket</h2>
  <input placeholder="Subject" />
  <button>Submit</button>
  <button onclick="this.closest('[role=dialog]').hidden = true">Cancel</button>
</div>
```
Why it fails: there is no Tab/Shift+Tab handler, so keyboard users tab straight through the dialog into the background page. On Cancel the closest dialog is just hidden and nothing calls `.focus()` — `document.activeElement` falls to `<body>` and the next Tab press starts at the top of the page instead of resuming from the button that opened the dialog.

**Complex — right**
```tsx
// features/tickets/components/ticket-dialog.tsx — cite blocks similar to
// features/clients/components/client-create-dialog.tsx:80-108 (Radix Dialog)
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogDescription } from "@/components/ui/dialog"
import { useRef, useEffect } from "react"

export function TicketDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (v: boolean) => void }) {
  const titleId = useRef("ticket-dialog-title")
  return (
    // Radix Dialog traps focus, renders aria-modal on the Content, and returns
    // focus to the trigger on close — the root does the trap for you.
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent aria-labelledby={titleId.current}>
        <DialogHeader>
          <DialogTitle id={titleId.current}>
            <Trans i18nKey="tickets.new.title" />
          </DialogTitle>
          <DialogDescription>
            <Trans i18nKey="tickets.new.body" />
          </DialogDescription>
        </DialogHeader>
        <form data-ticket-form>{/* … */}</form>
      </DialogContent>
    </Dialog>
  )
}
```
**Complex — wrong** — violates: "trap focus inside modal dialogs so Tab and Shift+Tab cycle within the dialog, and return focus to the invoking trigger element"
```tsx
import { useEffect, useRef } from "react"

export function HandRolledModal({ open, onClose }: { open: boolean; onClose: () => void }) {
  const isOpen = useRef(open)
  useEffect(() => {
    isOpen.current = open
  }, [open])

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="m-title"
      style={{ display: open ? "block" : "none" }}
    >
      <h2 id="m-title">New ticket</h2>
      <input placeholder="Subject" aria-label="Subject" onKeyDown={() => {}} />
      <button type="button" onClick={onClose}>
        Cancel
      </button>
    </div>
  )
}
```
Why it fails: this hand-rolled render re-implements modal facts the section forbids guessing at. There is no focus trap (the empty `onKeyDown` does nothing), so when `open` flips to `true` the browser focuses `<body>` and Tab falls through to the background page. On close no explicit `.focus()` is called, so `document.activeElement` stays `<body>`. Radix Dialog already ships the trap and focus-return (§1 of the Radix defaults section); hand-rolling `aria-modal` duplicates work and drops what the primitive provides for free.

---

### §2 — Provide an accessible name via `Dialog.Title` (rendered to `aria-labelledby`) on every dialog, and pass `aria-describedby={undefined}` explicitly when no `Dialog.Description` is supplied so a stale default `aria-describedby` never points at nothing.

**Simple — right**
```html
<div role="dialog" aria-modal="true" aria-labelledby="del-title">
  <h2 id="del-title">Delete invoice?</h2>
  <p id="del-desc">This cannot be undone.</p>
  <button>Delete</button>
  <button aria-label="Cancel">Cancel</button>
</div>
```
**Simple — wrong** — violates: "pass `aria-describedby={undefined}` explicitly when no `Dialog.Description` is supplied so a stale default `aria-describedby` never points at nothing"
```html
<div role="dialog" aria-modal="true" aria-labelledby="del-title">
  <h2 id="del-title">Delete invoice?</h2>
  <button>Delete</button>
  <button aria-label="Cancel">Cancel</button>
</div>
```
Why it fails: the dialog has a name (`aria-labelledby` → the h2) but no `aria-describedby`, and no description element exists. If a wrapper/library default injects `aria-describedby="<some-id>"` and that id is not in the DOM, the screen reader resolves a dangling pointer and either announces an empty description or silently drops it — the name works but the description reference is stale garbage.

**Complex — right**
```tsx
// features/referral/components/referral-modal.tsx (authorial): a confirmed-action
// dialog that carries only a Title — no Description on purpose.
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogClose } from "@/components/ui/dialog"

export function ConfirmDeleteModal({ open, onOpenChange }: ConfirmDeleteModalProps) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent aria-describedby={undefined}>
        {/* explicit undefined so no stale default describedby is emitted */}
        <DialogHeader>
          <DialogTitle>
            <Trans i18nKey="referral.confirm.title" />
          </DialogTitle>
        </DialogHeader>
        <DialogClose asChild>
          <Button variant="destructive">
            <Trans i18nKey="referral.confirm.delete" />
          </Button>
        </DialogClose>
      </DialogContent>
    </Dialog>
  )
}
```
**Complex — wrong** — violates: "Provide an accessible name via `Dialog.Title` ... on every dialog, and pass `aria-describedby={undefined}` explicitly when no `Dialog.Description` is supplied"
```tsx
import { Dialog, DialogContent } from "@/components/ui/dialog"

export function ConfirmDeleteModal({ open, onOpenChange }: ConfirmDeleteModalProps) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      {/* No DialogTitle → role="dialog" has no accessible name;
          no aria-describedby={undefined} → stale default may dangle. */}
      <DialogContent>
        <p>Are you sure?</p>
        <Button variant="destructive">Delete</Button>
      </DialogContent>
    </Dialog>
  )
}
```
Why it fails: two independent defects. First, dropping `DialogTitle` leaves `role="dialog"` anonymous — the screen reader announces a generic "dialog" with nothing to identify it. Second, omitting `aria-describedby={undefined}` lets Radix's default describedby pointer ride along; when the default `id` doesn't resolve to a description in the DOM, it becomes that dangling reference the rule forbids. The right block supplies `DialogTitle` (the name) and explicitly nulls the described-by when there is no `Dialog.Description`.

---

### §3 — Use `tabindex="0"` for elements already in the natural tab order and `tabindex="-1"` for programmatic-only focus targets (focus-return anchors, closed menu items); never use positive `tabindex` values to reorder the tab sequence — reorder the DOM to match reading order instead.

**Simple — right**
```html
<!-- natural order, DOM already matches reading order; flags use -1 so they
     are programmatically focusable but skipped by the Tab key -->
<input placeholder="Name">
<button>Submit</button>
<div tabindex="-1" id="summary-anchor">Saved.</div>
```
**Simple — wrong** — violates: "never use positive `tabindex` values to reorder the tab sequence — reorder the DOM to match reading order instead"
```html
<h2>Summary</h2>
<button tabindex="1">Save</button>       <!-- jumps ahead -->
<a href="/help" tabindex="2">Help</a>     <!-- jumps ahead -->
<input tabindex="3" placeholder="Notes">  <!-- jumped to the front -->
```
Why it fails: positive `tabindex` rips elements out of DOM order and invents a brand-new sequence (Save → Help → Notes) that ignores reading order. A keyboard user tabs straight to Save before touching the heading above it; screen-reader virtual cursor (which follows DOM) and the keyboard tab order now disagree. Fix is to put the three controls in the DOM in the order they should be tabbed and drop every `tabindex`.

**Complex — right**
```tsx
// shared/components/picker.tsx:299 — a focus-return anchor that must be
// programmatically focusable but NOT in the natural tab sequence.
<span
  role="button"
  tabIndex={-1}                 // reachable via .focus() only, skipped by Tab
  aria-label={clearLabel}
  onClick={e => {
    e.stopPropagation()
    handlePick(null)
  }}
>
  <X className="h-3.5 w-3.5" />
</span>
```
**Complex — wrong** — violates: "never use positive `tabindex` values to reorder the tab sequence"
```tsx
// Wrong: forcing the trigger to the front of the tab order per-keyboard —
// this fights the DOM order and breaks reading-order consistency.
<button tabIndex={2} onClick={openDialog}>Open</button>      {/* → 2nd */}
<input tabIndex={1} placeholder="Search" />                  {/* → 1st */}
<input tabIndex={3} placeholder="Notes" />                   {/* → 3rd */}
```
Why it fails: the numbers manufacture a sequence (Search → Open → Notes) unrelated to visual/DOM reading order. Per §3 the correct move is to reorder the JSX so `<button>Open</button>` sits in the DOM where it should be tabbed, then drop `tabIndex` entirely. Positive values make keyboard focus and the screen-reader DOM cursor disagree, and any later DOM edit silently renumbers the sequence.

---

### §4 — Use the roving tabindex pattern for composite widgets (menus, tabs, radiogroups): exactly one `tabindex="0"` plus `tabindex="-1"` on the rest, moving focus with arrow-key handlers calling `element.focus()`, or use `aria-activedescendant`; never make every widget item individually Tab-reachable.

**Simple — right**
```html
<ul role="tablist" aria-label="Quote sections">
  <li role="tab" tabindex="0" aria-selected="true">Items</li>
  <li role="tab" tabindex="-1" aria-selected="false">Totals</li>
  <li role="tab" tabindex="-1" aria-selected="false">Uploads</li>
</ul>
<script>
  const tabs = [...document.querySelectorAll('[role="tab"]')]
  tabs.forEach(t => t.addEventListener("keydown", e => {
    if (e.key !== "ArrowRight") return
    const next = tabs[(tabs.indexOf(t) + 1) % tabs.length]
    tabs.forEach(x => { x.tabIndex = -1; x.setAttribute("aria-selected", "false") })
    next.tabIndex = 0
    next.setAttribute("aria-selected", "true")
    next.focus()
  }))
</script>
```
**Simple — wrong** — violates: "never make every widget item individually Tab-reachable"
```html
<ul role="tablist" aria-label="Quote sections">
  <li role="tab" tabindex="0">Items</li>   <!-- every item Tab-reachable -->
  <li role="tab" tabindex="0">Totals</li>
  <li role="tab" tabindex="0">Uploads</li>
</ul>
```
Why it fails: three separate `tabindex="0"` means three Tab presses to move between tabs, and no arrow-key handler moves focus at all. Composite widgets are meant to be one tab stop; each extra stop forces the keyboard user to walk an entire row to change a single selection and blocks the arrow-key interaction screen-reader users expect.

**Complex — right**
```tsx
// features/products/components/category-picker.tsx — roving tabindex on options:
// exactly one active item with tabindex -1 on the rest, arrow keys move it.
const [activeOption, setActiveOption] = useState(-1)

function handleKeyDown(e: React.KeyboardEvent, idx: number) {
  if (e.key === "ArrowDown") { e.preventDefault(); setActiveOption(min(idx + 1, options.length - 1)) }
  else if (e.key === "ArrowUp") { e.preventDefault(); setActiveOption(max(idx - 1, 0)) }
  else if (e.key === "Enter") { e.preventDefault(); onSelect(options[idx]) }
}
```
**Complex — wrong** — violates: "exactly one `tabindex="0"` plus `tabindex="-1"` on the rest ... never make every widget item individually Tab-reachable"
```tsx
// Wrong: every option is Tab-reachable and selection happens only on mouse down
// — no arrow-key roving and no single active stop.
{options.map((opt, idx) => (
  <li key={opt.id} role="option" tabIndex={0} onClick={() => onSelect(opt)}>
    {opt.label}
  </li>
))}
```
Why it fails: each `<li role="option" tabIndex={0}>` becomes its own tab stop (N stops for N options) and there is no `onKeyDown` arrow handler — ArrowDown/Up do nothing, so keyboard users cannot move through options and must Tab through the entire list. The roving pattern requires exactly one `tabIndex="0"` (here only the item matching `activeOption`) with `tabIndex="-1"` on the rest and arrow keys calling `focus()`.

---

### §5 — Ensure a focused element always exists — when the focused element is removed or hidden (deleted list row, closed dialog), programmatically move focus to a logical replacement so keyboard and screen-reader users are never stranded on `<body>`.

**Simple — right**
```html
<ul id="rows">
  <li><button class="del">Delete row</button></li>
  <li tabindex="-1" id="row2-btn-focus">…</li>
</ul>
<script>
  document.querySelectorAll(".del").forEach(btn => btn.addEventListener("click", () => {
    const li = btn.closest("li")
    // replacement: a logical neighbor focus anchor
    li.nextElementSibling?.setAttribute("tabindex", "-1")
    li.nextElementSibling?.focus()
    li.remove()
  }))
</script>
```
**Simple — wrong** — violates: "when the focused element is removed or hidden (deleted list row, closed dialog), programmatically move focus to a logical replacement"
```html
<script>
  document.querySelectorAll(".del").forEach(btn => btn.addEventListener("click", () => {
    btn.closest("li").remove()   // node (and the focused button) gone
  }))
</script>
```
Why it fails: the button that had focus is removed from the DOM while it is `document.activeElement`. The browser then resets activeElement to `<body>`, so the next Tab press (or the screen reader's route) starts from the top of the page, stranding the user far from the deleted row's context.

**Complex — right**
```tsx
// features/warehouse/components/warehouse-sticker-dialog.tsx (focus return on
// close): Radix restores focus to the trigger; but when a targeted node dies,
// move focus yourself — here closing returns to the caller's declared anchor.
export function StickerDialog({ open, onOpenChange }: …) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent aria-describedby={undefined}>
        <DialogTitle><Trans i18nKey="wh.sticker.title" /></DialogTitle>
        <StickerForm onSubmit={() => onOpenChange(false)} />
      </DialogContent>
    </Dialog>
  )
}

// When a row is removed while focused, hand focus to a live neighbor first.
function deleteRow(row: HTMLLIElement) {
  const next = row.nextElementSibling ?? row.previousElementSibling
  ;(next as HTMLElement | null)?.focus()   // replacement before removal
  row.remove()
}
```
**Complex — wrong** — violates: "programmatically move focus to a logical replacement so keyboard and screen-reader users are never stranded on `<body>`"
```tsx
// Wrong: the focused row is removed with no focus hand-off.
function removeFocusedRow(row: HTMLLIElement): void {
  row.remove()            // focused node vanishes → activeElement becomes <body>
}
```
Why it fails: `row.remove()` deletes the node that owns `document.activeElement`, and the browser silently resets activeElement to `<body>`. A screen-reader user hears nothing about where they are and their next Tab jump restarts at the page top. The fix calls `.focus()` on a logical replacement (next/previous sibling, or the dialog trigger for a freshly-closed dialog) before the node is removed, so focus lands where the user can continue.

---

### §6 — Use the native `disabled` HTML attribute when an element should leave the tab order entirely, but use `aria-disabled="true"` (which keeps the element focusable) for discoverability-important controls such as menu items, tabs, and toolbar options that users still need to find.

**Simple — right**
```html
<!-- Submit leaves the tab order entirely when the form has no changes -->
<button type="submit" disabled>Submit</button>

<!-- Menu item must stay discoverable/focusable while inactive -->
<button role="menuitem" aria-disabled="true"
        onclick="return false">Archive</button>
```
**Simple — wrong** — violates: "use `aria-disabled="true"` (which keeps the element focusable) for discoverability-important controls such as menu items"
```html
<button role="menuitem" disabled>Archive</button>
```
Why it fails: native `disabled` on a `role="menuitem"` strips it from both the tab order and the accessibility tree — the menu item vanishes entirely when the user is scanning the menu with arrow keys or the screen reader. The whole point of a disabled menu item/tab is to be *findable* while inactive; native `disabled` removes it instead of merely blocking activation.

**Complex — right**
```tsx
// shared/ui/breadcrumb.tsx:67 — the current page is a discoverable-but-inert
// landmark link: aria-disabled (focusable) rather than native disabled.
const BreadcrumbPage = React.forwardRef<HTMLSpanElement, React.ComponentPropsWithoutRef<"span">>(
  ({ className, ...props }, ref) => (
    <span
      ref={ref}
      role="link"
      aria-disabled="true"      // stays focusable — user can land on the current page
      aria-current="page"
      className={cn("font-normal text-foreground", className)}
      {...props}
    />
  ),
)
```
**Complex — wrong** — violates: "use the native `disabled` HTML attribute when an element should leave the tab order entirely, but use `aria-disabled="true"` ... for discoverability-important controls"
```tsx
// Wrong: forcing a discoverable menu/tab item out with native disabled.
export function NewItemMenu() {
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button variant="ghost"><MoreHorizontal /></Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end">
        <DropdownMenuItem disabled>            {/* native disabled → unfindable */}
          <Trans i18nKey="menu.newItem" />
        </DropdownMenuItem>
        <DropdownMenuItem onSelect={() => openInvoice()}>
          <Trans i18nKey="menu.newInvoice" />
        </DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}
```
Why it fails: native `disabled` on a `DropdownMenuItem` removes it from the tab order and the accessibility tree, so an inactive "New item" (e.g. feature flag off) is invisible while the user arrows through the menu. Per §6 it should use `aria-disabled="true"` (staying focusable and findable) so the user sees the item exists, hears "New item, disabled", and is never left wondering why the option vanished.

---

Coverage: §1–§6 of `## Focus management (modal trap & return)` all covered. Real-code anchors: `features/clients/components/client-create-dialog.tsx:80-108` (Radix Dialog), `shared/components/picker.tsx:299` (`tabIndex={-1}` focus anchor), `shared/ui/breadcrumb.tsx:67` (`aria-disabled`).
