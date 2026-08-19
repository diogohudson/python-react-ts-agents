# jbe-30yr examples — adversarial-testing.md § a11y

Stack: React 19 · Vite 8 · TS 6 · Tailwind 4 · TanStack Query 5 · zod 4 · react-hook-form · i18next · Radix UI · Vitest + Testing Library.

### §1 — Drive interactions through the accessibility tree with `getByRole(role, { name: ... })` as the top-preference query, filtering by accessible name (label text, button content, `aria-label`)

**Simple — right**
```ts
import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"

it("dismisses via the labelled button", async () => {
  const user = userEvent.setup()
  render(<DismissBanner label="Dismiss banner" />)
  // role + accessible name: what a screen-reader user encounters, not DOM structure
  await user.click(screen.getByRole("button", { name: "Dismiss banner" }))
  expect(onDismiss).toHaveBeenCalledTimes(1)
})
```
**Simple — wrong** — violates: "`getByRole` is the most preferred query … it most closely resembles the user experience"
```ts
await user.click(screen.getByTestId("banner-dismiss"))
```
Why it fails: `getByTestId` queries the DOM path, not the accessible contract. A refactor that changes `data-testid="banner-dismiss"` to `data-testid="dismiss-btn-v2"` (or wraps the button in a span) breaks the test even though the button a screen-reader user presses is unchanged and fully labelled. It also ignores the accessible name, so it does not disambiguate between two dismissed actions the way a user does.

**Complex — right**
```ts
// ui/src/app/layout/past-due-banner.test.tsx:163 — real code
const cta = screen.getByRole("link", { name: /update payment method/i })
expect(cta).toHaveAttribute("href", "/settings/billing")
// ui/src/app/layout/past-due-banner.test.tsx:183
await user.click(screen.getByRole("button", { name: /dismiss banner/i }))
```
The banner's CTA and dismiss are queried by role + accessible name (the label text / `aria-label`), matching the "Update payment method" link and "Dismiss banner" button exactly as a screen-reader user hears them. Running the whole a11y query through the accessibility tree means a Tailwind class swap or an extra wrapping `<div>` does not break these assertions.
**Complex — wrong**
```ts
// ui/src/features/insights/components/date-range-selector.test.tsx:33 — real
it("renders the trigger button", () => {
  expect(screen.getByRole("button")).toBeTruthy() // no { name: ... } filter
})
```
Why it fails: `getByRole("button")` without `{ name: ... }` matches the *first* button in the a11y tree. When a popover/preset list renders additional buttons ("Last 7 Days", "Apply", …), the bare query either silently targets the wrong control or throws on ambiguity, whereas real users disambiguate by the accessible name. Per the detection rule `getByRole` used without `name:` hides which labelled control is under test.

### §2 — Test the full keyboard-only path for every interactive control: assert focus order, activation via `Enter`/`Space` (buttons) and arrow keys (selects/comboboxes/radiogroups), and that focus is not trapped or dropped

**Simple — right**
```ts
it("opens the combobox with the keyboard and focuses its input", async () => {
  const user = userEvent.setup()
  render(<Typeahead />)
  await user.tab()                    // focus reaches the trigger in DOM order
  expect(screen.getByRole("button")).toHaveFocus()
  await user.keyboard("{Enter}")      // keyboard activation, not mouse
  expect(screen.getByRole("combobox")).toHaveFocus()
})
```
**Simple — wrong** — violates: "never test an interactive control through a `mouse` click without its keyboard twin"
```ts
await user.click(screen.getByRole("button"))
expect(screen.getByRole("combobox")).toBeInTheDocument()
```
Why it fails: a mouse `click` proves the pointer path only. If the trigger opens on `onClick` but the focus handler / `onKeyDown` that handles `Enter`/`Space` is missing, a keyboard-only user never opens the control — the mouse-only test stays green while the real control is unreachable by keyboard. The keyboard twin is non-negotiable for every interactive control.

**Complex — right**
```ts
// ui/src/shared/components/typeahead-select.test.tsx — real combobox path
it("lets a keyboard-only user type and pick an option", async () => {
  const user = userEvent.setup()
  render(<TypeaheadSelect options={["Apple", "Banana"]} onChange={onChange} />)
  await user.click(screen.getByRole("button"))          // open
  const input = screen.getByRole("combobox")
  expect(input).toHaveFocus()                             // focus lands in the field
  await user.keyboard("Apl")                              // type to filter listbox
  expect(screen.getAllByRole("option")).toHaveLength(1)   // listbox options announced
  await user.keyboard("{ArrowDown}{Enter}")               // keyboard select, not click
  expect(onChange).toHaveBeenCalledWith("Apple")
})
```
**Complex — wrong**
```ts
it("selects an option", async () => {
  const user = userEvent.setup()
  render(<TypeaheadSelect options={["Apple", "Banana"]} onChange={onChange} />)
  await user.click(screen.getByRole("button"))
  // mouse-only pick: no keyboard move into the listbox, no Enter/Space activation
  await user.click(screen.getByText("Apple"))
  expect(onChange).toHaveBeenCalledWith("Apple")
})
```
Why it fails: the pick is done entirely by pointer. Radix `Combobox`/`Select` open and close on `Enter`/`Escape`/`ArrowDown`/`Space`, and options are activated by arrow keys — none of that is exercised. If the keyboard `onSelect` branch or the `aria-activedescendant`/option focus wiring regressed, this test still passes while a keyboard user can no longer choose an option. It also asserts nothing about focus escape, so a trapped focus inside the popover goes unnoticed.

### §3 — Assert the screen-reader flow end-to-end: announce landmark, navigate into the primary action, read the result, receive error/status feedback via live regions (`role="status"`/`alert`)

**Simple — right**
```ts
it("announces a validation error through a live region", async () => {
  render(<EmailField />)
  await userEvent.click(screen.getByRole("button", { name: "Save" }))
  // error is announced via role="alert", not just painted as red text
  const alert = await screen.findByRole("alert")
  expect(alert).toHaveTextContent(/is required/i)
})
```
**Simple — wrong** — violates: "a missing announcement, not just a visible DOM change, is the a11y defect"
```ts
render(<EmailField />)
await userEvent.click(screen.getByRole("button", { name: "Save" }))
expect(screen.getByText(/is required/i)).toBeInTheDocument()
```
Why it fails: asserting only that some text is *in the DOM* passes even when the message is a plain `<p>` outside a `role="alert"`/`aria-live` region. A sighted user sees the red text; a screen-reader user hears nothing because nothing was announced. The defect is the missing live-region announcement, which a `getByText` query cannot detect.

**Complex — right**
```ts
// ui/src/features/insights/components/typeahead / form feedback — live region
it("announces currency-format error via a status live region", async () => {
  renderForm() // i18next provider + react-hook-form
  await user.tab()                                  // navigate into primary action
  expect(screen.getByLabelText(/amount/i)).toHaveFocus()
  await user.keyboard("12.5.7")                      // invalid decimal
  await user.tab()
  // role=status live region is appended to the inline error; screen reader hears it
  const status = await screen.findByRole("status")
  expect(status).toHaveTextContent(
    t("quotes:line.validation.invalid_amount", { defaultValue: "Enter a valid amount" }),
  )
})
```
**Complex — wrong**
```ts
it("shows an invalid-amount error", async () => {
  renderForm()
  await user.type(screen.getByLabelText(/amount/i), "12.5.7")
  await user.tab()
  // asserts DOM presence only — no live region, no announcement contract
  expect(screen.getByText(/valid amount/i)).toBeInTheDocument()
})
```
Why it fails: the error is asserted by visible text, ignoring the announcement path. In the real stack the inline field error is rendered by Radix/field markup that must be flagged `role="alert"`/`aria-describedby` to reach the virtual cursor. This test would still pass if the error were a decorative `<span hidden>`-style element that no screen reader announces, so a missing announcement regression slips through.

### §4 — Assert the layout at a 320px-wide viewport: primary action, nav, and forms remain reachable and usable without horizontal scrolling or hidden controls

**Simple — right**
```ts
it("keeps the primary action usable at 320px", () => {
  window.resizeTo(320, 640)
  render(<Toolbar />)
  const save = screen.getByRole("button", { name: /save/i })
  expect(save).toBeVisible()
  expect(save.getBoundingClientRect().right).toBeLessThanOrEqual(320) // no off-canvas
})
```
**Simple — wrong** — violates: "a desktop-authored grid commonly fails" the 320px WCAG target
```ts
it("renders the toolbar", () => {
  render(<Toolbar />) // default jsdom viewport, no width pin
  expect(screen.getByRole("button", { name: /save/i })).toBeInTheDocument()
})
```
Why it fails: `toBeInTheDocument` passes even when the button is laid out beyond the right edge (overflow-hidden) or horizontally scrollable out of reach. Without pinning to 320px, the desktop-authored grid is never actually exercised at the WCAG narrow target, so a primary action pushed off-screen at 320px is not caught.

**Complex — right**
```ts
beforeEach(() => {
  Object.defineProperty(window, "innerWidth", { writable: true, configurable: true, value: 320 })
  window.dispatchEvent(new Event("resize")) // sync the responsive grid/media hook
})
it("keeps quote table actions reachable at 320px without horizontal scroll", () => {
  render(<QuoteTable rows={[fixtureRow]} />) // TanStack Query + i18next wired
  const rows = screen.getAllByRole("row")
  const primary = screen.getByRole("button", { name: /edit quote/i })
  expect(primary).toBeVisible()
  // Tailwind 4: the row grid collapses to a vertical card below sm — nothing spills past the viewport
  expect(primary.getBoundingClientRect().left).toBeGreaterThanOrEqual(0)
  expect(primary.getBoundingClientRect().right).toBeLessThanOrEqual(320)
})
```
**Complex — wrong**
```ts
it("renders the quote table actions", () => {
  render(<QuoteTable rows={[fixtureRow]} />)
  // desktop assertion at jsdom's default 1024 width — small-viewport path never ran
  expect(screen.getByRole("button", { name: /edit quote/i })).toBeInTheDocument()
})
```
Why it fails: no width is pinned, so the `sm:`/`md:` breakpoint collapse and the narrow-column overflow are never exercised. The `edit` action may exist in the DOM but be clipped by an `overflow-x-auto` wrapper at 320px, or hidden behind a "More" menu that the desktop-only test never opens. Asserting reachability + bounding-box within 320px — not mere presence — is the WCAG-2.1.1 guard this rule demands.

### §5 — Respect `prefers-reduced-motion`: assert animations/carousels/transitions are disabled or reduced when `matchMedia('(prefers-reduced-motion: reduce)')` is true, as a testable branch

**Simple — right**
```ts
function prefersReducedMotion() {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}
it("disables animation when reduced motion is requested", () => {
  vi.spyOn(window, "matchMedia").mockReturnValue({ matches: true } as MediaQueryList)
  expect(hasIntroAnimation()).toBe(false)
})
```
**Simple — wrong** — violates: "factor this as a testable branch rather than an untested CSS-only decoration"
```ts
// motion is only off in a Tailwind `motion-reduce:` class; no JS branch, no test
<button className="motion-safe:animate-pulse">Save</button>
```
Why it fails: `motion-safe:animate-pulse` is a pure-CSS decoration. Nothing in the test suite reads the `(prefers-reduced-motion: reduce)` media state, so a component that *must* change its render/behavior (stop an auto-advancing carousel, disable an entrance transform) has zero behavioral coverage. The reduced-motion path exists only in CSS and is never asserted, so a regression that animates anyway goes unnoticed.

**Complex — right**
```ts
// ui/src/features/dashboard/pages/dashboard.tsx:60-64 — real helper
function useReducedMotion() {
  if (typeof window === "undefined") return false
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}
// ui/src/features/screensaver/engine.tsx:73-81 — real: reducedMotion flows down a branch
it("renders the HUD scene without its entrance transition when reduced motion is on", () => {
  vi.spyOn(window, "matchMedia").mockImplementation((q) =>
    q.includes("prefers-reduced-motion") ? ({ matches: true } as MediaQueryList) : ({ matches: false } as MediaQueryList),
  )
  render(<Screensaver scene="hud" />)
  expect(screen.getByTestId("hud-scene").className).not.toContain("animate-enter")
})
```
**Complex — wrong**
```ts
it("renders the HUD scene", () => {
  // no matchMedia stub — runs with the system default (typically false)
  render(<Screensaver scene="hud" />)
  expect(screen.getByTestId("hud-scene")).toBeInTheDocument()
})
```
Why it fails: without mocking `matchMedia` to return `matches: true`, the reduced-motion branch of `useReducedMotion`/`screensaver` is never taken. The scene is only asserted to exist, never asserted to *stop its entrance animation* under `reduce`. Because the codebase routes `reducedMotion` (from `window.matchMedia`) into scene variants, the branch is a real JS fork — and untested, it can silently regress to always-animate, hurting vestibular users.

### §6 — Test every user-facing string through the i18n pipeline so a missed key fails instead of leaking a raw key into the DOM; cover RTL, long labels, and plural/date/number formatting with an explicit locale

**Simple — right**
```ts
it("renders a translated label, not the raw key", async () => {
  render(<I18nextProvider i18n={i18n}><MyComponent /></I18nextProvider>)
  void i18n.changeLanguage("en-US")
  // assert the RESOLVED value, not the key string
  expect(screen.getByRole("heading", { name: "Add quote" })).toBeInTheDocument()
})
```
**Simple — wrong** — violates: "a missed key fails the test instead of leaking a raw key into the DOM"
```ts
render(<MyComponent />) // no i18next provider, no locale
expect(screen.getByText("quotes.actions.add_quote")).toBeInTheDocument()
```
Why it fails: the test targets the raw key string `quotes.actions.add_quote` as if it were final copy. If the key is missing from the resource bundle, the component renders the literal `quotes.actions.add_quote` and this assertion *passes*, masking the leak. Pinning the test to the resolved value (`"Add quote"` after `changeLanguage`) makes a missing key fail exactly as the rule requires.

**Complex — right**
```ts
// ui/src/shared/components/typeahead-select.tsx:246 — real: t("common:typeahead.no_results")
it("shows the localized no-results message, not the key", async () => {
  render(<I18nextProvider i18n={i18n}><TypeaheadSelect options={[]} /></I18nextProvider>)
  void i18n.changeLanguage("pt-BR")           // explicit extreme-ish locale
  await userEvent.click(screen.getByRole("button"))
  expect(screen.getByRole("combobox")).toBeInTheDocument()
  // falls back to the defaultValue literal, never a raw "common:typeahead.no_results" leak
  await waitFor(() =>
    expect(screen.queryByText("common:typeahead.no_results")).not.toBeInTheDocument(),
  )
  const msg = await screen.findByText("No results.")
  expect(msg).toHaveTextContent("No results.")
})
```
**Complex — wrong**
```ts
it("renders an empty state", async () => {
  render(<TypeaheadSelect options={[]} />) // provider + i18n instance absent
  await userEvent.click(screen.getByRole("button"))
  // asserts against the raw key/defaultValue instead of a resolved bundle value
  expect(screen.getByText("common:typeahead.no_results")).toBeInTheDocument()
})
```
Why it fails: i18next is not mounted, so `t("common:typeahead.no_results", { defaultValue: "No results." })` renders the fallback text and the *raw key never resolves*. Asserting the key string bakes the unresolved fallback in as "correct", so an actual missing/typo'd key in the resource bundle is undetected. The real typeahead `t("common:typeahead.min_chars_hint", …)`/`t("common:typeahead.no_results", …)` calls must be exercised through a mounted i18n instance with an explicit locale so a leaked key fails loudly.

### §7 — Keep tests on the accessible contract so they survive refactors: prefer role/label/text over classes, ids, or `data-testid`, reserving `getByTestId` for what "can't match by role or text"

**Simple — right**
```ts
it("sorts by the role/label contract", async () => {
  render(<Table />)
  await userEvent.click(screen.getByRole("columnheader", { name: "Total" }))
  expect(screen.getByRole("columnheader", { name: "Total" })).toHaveAttribute("aria-sort", "descending")
})
```
**Simple — wrong** — violates: "reserving `getByTestId` for what can't match by role or text"
```ts
await userEvent.click(screen.getByTestId("total-header"))
expect(screen.getByTestId("total-header")).toHaveAttribute("aria-sort", "descending")
```
Why it fails: the query is anchored to `data-testid="total-header"`. If the header is re-rendered as a `<th>` with a button inside and `data-testid` moves or is dropped, the test breaks for a reason unrelated to behavior — while a `getByRole("columnheader", { name: "Total" })` query survives because the accessible columnheader role + name "Total" is unchanged.

**Complex — right**
```ts
// ui/src/shared/components/typeahead-select.test.tsx:165,248 — real role-based contract
const input = screen.getByRole("combobox")            // contract, immune to markup churn
await user.type(input, "a")
await user.click(screen.getByRole("button"))          // trigger through role, not testid
expect(screen.getByRole("combobox")).toBeInTheDocument()
```
The combobox contract is expressed as role (`combobox`, `button`, `option`) + name, so a Radix version bump that renames internal DOM nodes or classes does not break these assertions — only a change in the *accessible experience* (lost combobox role, removed name) does.
**Complex — wrong**
```ts
// ui/src/features/insights/components/date-range-selector.test.tsx:33,39 — real over-reliance
it("renders the trigger button", () => {
  expect(screen.getByRole("button")).toBeTruthy()     // no name — brittle to sibling count
})
it("shows default label when no value is provided", () => {
  expect(screen.getByText("Last 12 Months")).toBeTruthy() // plain text, locale-fixed literal
})
```
Why it fails: `getByRole("button")` with no `{ name }` and `getByText("Last 12 Months")` couple the test to exact DOM/locale literals. Adding another preset button breaks `getByRole("button")` on ambiguity; switching the label to a translated `t("date_range.last_12_months")` string or bumping the locale breaks `getByText("Last 12 Months")` even though the accessible control is identical. Role+name (e.g. `getByRole("button", { name: /last 12 months/i })`) keeps the assertion intact across both refactors, matching the rule's intent that role/label/text queries survive markup and wording churn while `getByTestId` is reserved for genuinely un-matchable nodes.
