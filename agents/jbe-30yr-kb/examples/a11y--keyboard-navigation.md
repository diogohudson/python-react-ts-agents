# jbe-30yr examples — a11y.md § keyboard-navigation

### §1 — Keep the tab sequence consistent with reading order (LTR: left-to-right, top-to-bottom) and expose every interactive element to the keyboard; a mouse-only button that Tab cannot reach is an interaction-blocking defect.

**Simple — right**
```tsx
// A clickable control must be focusable and activate on the keyboard.
// A real <button> is in the tab order by default and fires on Enter/Space.
<button type="button" onClick={handleSave}>
  <SaveIcon aria-hidden="true" />
  Save
</button>
```
**Simple — wrong** — violates: "expose every interactive element to the keyboard — a mouse-only button that Tab cannot reach is an interaction-blocking defect"
```tsx
// <div onClick> is not focusable and not in the tab order; the keyboard
// can never reach it. Only a mouse user can trigger handleSave.
<div onClick={handleSave} className="cursor-pointer">Save</div>
```
Why it fails: a plain `<div>` has no implicit focusability — Tab skips it, and it emits no keyboard events, so `onClick` fires only for pointing devices. §1 holds that every interactive element must be reachable by Tab and activatable by keyboard, so this is an interaction-blocking defect for keyboard-only users.

**Complex — right**
```tsx
// ui/src/shared/hooks/use-row-navigation.ts:90-93 — interactive table rows
// are made real keyboard targets (tabIndex={0}) and activate on Enter/Space.
onKeyDown: (event) => {
  if (event.target !== event.currentTarget) return
  if (event.key === "Enter" || event.key === " ") {
    event.preventDefault()
    onActivate(event)
  }
},
// getInteractiveRowProps returns role="button", tabIndex: 0 (use-row-navigation.ts:74-80)
```
**Complex — wrong**
```tsx
// A clickable card that relies on onClick alone and never enters the tab order.
<div
  className="cursor-pointer"
  onClick={() => navigate(`/quotes/${q.id}`)}
>
  <QuoteTitle title={q.title} />
  <Amount value={q.total} />
</div>
```
Why it fails: the card stays in the DOM before a real link/button and is click-only — no `tabIndex`, no `role`, no Enter/Space handler. Screen-reader and keyboard users cannot open the quote, exactly the class of interaction-blocking defect §1 targets. The correct pattern in this stack is the `useRowNavigation` row contract (`role="button"` + `tabIndex: 0` + Enter/Space handling) or a real `<button>`/`<a>`.

### §2 — Provide a visible focus indicator on every keyboard-focusable element and never remove it with `outline: 0` / `outline: none`; visible focus is a WCAG 2.4.7 requirement.

**Simple — right**
```tsx
// Keep a visible focus affordance. Rely on the default outline, or replace
// it with an equivalent visible ring — never silently remove it.
<button
  type="button"
  onFocus={() => setShowHelper(true)}
  className="focus-visible:ring-2 focus-visible:ring-primary focus:bg-muted"
>
  {t("common:edit", { defaultValue: "Edit" })}
</button>
```
**Simple — wrong** — violates: "never remove it with `outline: 0` or `outline: none`; visible focus is a WCAG 2.4.7 requirement"
```css
/* Global kill-switch — every element loses its focus ring. */
*:focus {
  outline: none;
}
```
Why it fails: `*:focus { outline: none }` removes the only default focus indicator the browser provides. A keyboard user navigating the page now has no way to see which element holds focus, directly violating WCAG 2.4.7 (Focus Visible) that §2 names. If the outline is removed at all, it must be replaced by a paired visible indicator such as a ring or box-shadow.

**Complex — right**
```tsx
// ui/src/shared/hooks/use-row-navigation.ts:18-19 — inset focus ring, not
// outline: 0 with nothing in its place. The role/content guidance: replace
// the outline with `ring` when the ring is also visible to keyboard focus.
export const INTERACTIVE_ROW_CLASS =
  "cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset"
```
**Complex — wrong**
```tsx
// A custom focus style that is functionally invisible against the surface.
<button
  type="button"
  className="focus:outline-none focus:opacity-70"
  onClick={() => void approve(bill.id)}
>
  {t("bills.approve", { defaultValue: "Approve" })}
</button>
```
Why it fails: the `focus:outline-none` here is paired only with a 70% opacity nudge — which is not a reliable focus indicator (edges blend into the list, no distinct ring/border, low contrast against the row). A keyboard user tabs to the row and sees no clear focus target. §2 permits removing the default outline only when an equally visible indicator replaces it; `focus:opacity-70` on an all-grey button does not satisfy that.

### §3 — Support arrow keys to move focus within composite widgets (menu, tabs, listbox, tree, radiogroup) while Tab and Shift+Tab move between components — do not force one Tab press per widget item.

**Simple — right**
```tsx
// Roving tabindex on a tool/tab bar: exactly one item is tabbable; arrows
// move focus with element.focus(); only when focus moves onto the bar does
// Tab leave the component.
function handleKeyDown(e: React.KeyboardEvent, idx: number, count: number) {
  if (e.key !== "ArrowRight" && e.key !== "ArrowLeft") return
  e.preventDefault()
  const next = e.key === "ArrowRight" ? (idx + 1) % count : (idx - 1 + count) % count
  ;(e.currentTarget.parentElement!.children[next] as HTMLElement).focus()
}
```
**Simple — wrong** — violates: "do not force one Tab press per widget item"
```tsx
// Every tab is individually tabbable → N Tab presses to cross the bar,
// and no arrow-key support at all.
<div role="tablist">
  {tabs.map((tab) => (
    <button role="tab" tabIndex={0} key={tab.id}>{tab.label}</button>
  ))}
</div>
```
Why it fails: with `tabIndex={0}` on every tab, a keyboard user spends one Tab press per item just to traverse the widget — the exact behavior §3 prohibits. It also exposes no arrow-key interaction, so a user landing on the bar cannot move within it via arrows.

**Complex — wrong**
```tsx
// A filter chip group rendered as focus-all buttons + keydown on the list:
// no roving tabindex, arrows do nothing, and the per-key handler is applied
// to the container, not the focused item.
<div onKeyDown={handleChipKeys}>
  {statuses.map((s) => (
    <button key={s} tabIndex={0} className="chip" onClick={() => setFilter(s)}>
      {statusLabel(s)}
    </button>
  ))}
</div>
```
Why it fails: `tabIndex={0}` on every chip forces one Tab press per chip (§3's target), and the arrow-key support is absent — `handleChipKeys` is never described with a roving `tabIndex`/`element.focus()` contract. This matches a real class in the codebase where status filter chips are buttons but not an arrow-driven radiogroup: the §3-compliant shape is a single `tabIndex="0"` plus `tabIndex="-1"` on the rest and arrow handlers that move `document.activeElement`.

### §4 — Add a skip-link as the very first focusable element that is visible on focus and jumps to the `id` of the main content, so keyboard users do not tab through header navigation on every page.

**Simple — right**
```html
<a class="skip-link" href="#main-content">Skip to content</a>
<nav>…site nav…</nav>
<main id="main-content">…content…</main>
```
**Simple — wrong** — violates: "visible on focus" — "Tab immediately jumps to the target without heading first" — "skip-link as the very first focusable element"
```html
<div class="skip-link" href="#main-content" tabindex="-1">Skip</div>
<nav>…</nav>
<main id="main-content"></main>
```
Why it fails: the skip target uses `div` with `tabindex="-1"` — it is never tabbable and never appears in the tab sequence, so a keyboard user can never reach or activate it. §4 requires the skip-link to be the FIRST focusable element and visible on focus; an untabbable element is neither `focus`-visible nor first in the sequence.

**Complex — right**
```tsx
// ui/src/shared/layout/page-shell.tsx:64-69 — the app's skip link. It is the
// first focusable element in the shell, visually hidden until :focus, then
// fixed overlay with a visible ring, jumping to #main-content.
<a
  href="#main-content"
  className="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-[100] focus:rounded-lg focus:bg-primary focus:px-4 focus:py-2 focus:text-primary-foreground focus:shadow-lg"
>
  {t("common:skip_to_content", { defaultValue: "Skip to content" })}
</a>
// <main id="main-content" className="flex flex-1 flex-col overflow-hidden">
```
**Complex — wrong**
```tsx
// A skip link placed AFTER the header/sidebar instead of first, and hidden
// forever (it only becomes visible on hover, never on keyboard focus).
<AppSidebar />
<header>…topbar…</header>
<main id="main-content">
  <a className="opacity-0 hover:opacity-100" href="#main-content">
    {t("common:skip_to_content", { defaultValue: "Skip to content" })}
  </a>
</main>
```
Why it fails: the skip link is not the first focusable element — Tab must already move through the sidebar and topbar before reaching it, defeating the purpose §4 fixes (skipping repeated header navigation). It is also not `focus`-visible: `opacity-0` hides it until a pointer hovers, so a keyboard user focusing it gets no visible cue, violating the "visible on focus" requirement.

### §5 — Never assign keyboard shortcuts that collide with browser or OS modifiers (`Meta+single key`, `Alt+F-key`, CapsLock/Insert/ScrollLock combinations, `Ctrl+Option` on macOS); define alternative activation paths for any shortcut you do add.

**Simple — right**
```tsx
// A single-key shortcut guarded to a context (input focused), with a visible
// alternative (a button) that reaches the same action — never a bare
// Meta+single-key global.
useEffect(() => {
  function onKey(e: KeyboardEvent) {
    if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return
    if (e.key === "?") openHelp()
  }
  window.addEventListener("keydown", onKey)
  return () => window.removeEventListener("keydown", onKey)
}, [])
```
**Simple — wrong** — violates: "never assign keyboard shortcuts that collide with browser or OS modifiers — `Meta+single key`, `Alt+F-key`"
```tsx
useEffect(() => {
  function onKey(e: KeyboardEvent) {
    if (e.metaKey && e.key === "f") openSearch()   // collides with browser Find
    if (e.altKey && e.key === "f") focusFileMenu() // collides with app menu mnemonic
  }
  window.addEventListener("keydown", onKey)
  return () => window.removeEventListener("keydown", onKey)
}, [])
```
Why it fails: `Cmd/Ctrl+F` is the browser's universal Find — a `metaKey && e.key === "f"` handler swallows it and hijacks a built-in, and `Alt+F` collides with the menu mnemonic on many OSes. §5 bans exactly these `Meta+single key` and `Alt+F-key` collisions and requires an alternative activation path.

**Complex — right**
```tsx
// ui/src/shared/layout/topbar.tsx:74-76 — the global command palette is gated
// to the standard Cmd/Ctrl+K convention (no reserved single-key, no Alt+F),
// and the palette itself is independently reachable by a visible button.
function handler(e: KeyboardEvent) {
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
    e.preventDefault()
    setCommandOpen(true)
  }
}
// The command palette is opened from a visible topbar button too (the
// alternative activation path), so the shortcut never becomes the only way in.
```
**Complex — wrong**
```tsx
// A global listener that binds a bare Meta+r and an Alt+1, then also maps
// the Enter key inside a form while no alternative button exposes the action.
useEffect(() => {
  const onKey = (e: KeyboardEvent) => {
    if (e.metaKey && e.key.toLowerCase() === "r") void refreshQuote() // Cmd+R = browser reload
    if (e.altKey && e.key === "1") focusFirstField()                  // Alt+1 often menu-independent
  }
  window.addEventListener("keydown", onKey)
  return () => window.removeEventListener("keydown", onKey)
}, [refreshQuote])
```
Why it fails: `Cmd+R` is the browser's reload — overriding it yanks a reserved OS/browser binding (§5's explicit `Meta+single key` case) and, with no equivalent visible control, removes the required alternative activation path. A keyboard user cannot recover the shortcut if they cannot `Tab` to an equivalent affordance.
