# jbe-30yr examples — testing.md § query-priority

## Field references

- Query priority order: `getByRole` → `getByLabelText` → `getByPlaceholderText` → `getByText` → `getByDisplayValue` → `getByAltText`/`getByTitle` → `getByTestId` last — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/` tests
- `role="alert"` + `data-testid` collision example — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/recollection-banner.tsx:72-76`

---

### §1 — Reach for getByRole first, filter by accessible name
Reach for `getByRole` as your top choice for nearly every assertion, using the `name` option to filter by accessible name; if `getByRole` does not reach the element, the markup is the problem, not the test.

**Simple — right**
```tsx
import { render, screen } from "@testing-library/react"

it("dismisses the banner", async () => {
  render(<RecollectionBanner />)
  await user.click(screen.getByRole("button", { name: /dismiss banner/i }))
})
```
**Simple — wrong** — violates: "reach for getByRole as your top choice"
```tsx
// drops to getByText and misses the button's real accessible name
const dismiss = screen.getByText(/dismiss/i)
await user.click(dismiss)
```
Why it fails: `getByText` matches the text node, not the role — it will happily collide with the CTA copy or match an `aria-hidden` icon's parent. §1 wants the button found by its *role* (`button`) filtered by accessible *name* (`dismiss banner`), which is exactly how a user and a screen reader locate it; dropping to text loses the singular, unambiguous accessible-name match and can throw "found multiple elements".

**Complex — right** — the project flags the CTA by role, not text
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/recollection-banner.test.tsx:133-137
const cta = screen.getByRole("link", { name: /re-enter payment method/i })
expect(cta).toHaveAttribute(
  "href",
  "/company-settings/billing/payment-method",
)
```
**Complex — wrong**
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/recollection-banner.test.tsx:106
// getByTestId on an element that already exposes role="alert"
expect(screen.getByTestId("recollection-banner")).toBeInTheDocument()
```
Why it fails: The banner element already carries `role="alert"` and an `aria-live` region (`recollection-banner.tsx:73-74`), so the correct query is `screen.getByRole("alert", { name: /upgraded our payment processor/i })`. Reachling for `getByTestId` instead skips the accessible-name check entirely — §1 says the markup (`role="alert"` on the same node) is the test's best target, and a test that asserts only a testid never verifies the user-facing, a11y-tree semantics the banner was written around.

---

### §2 — Query in the fixed priority order, testId last
Query in this fixed priority order — `getByRole`, then `getByLabelText`, then `getByPlaceholderText`, then `getByText`, then `getByDisplayValue`, then `getByAltText`/`getByTitle`, and `getByTestId` last.

**Simple — right**
```tsx
// prefer the most accessible query that still matches ONE element
screen.getByRole("textbox", { name: "Client name" })
// fall down the ladder only when the element has no role/label
screen.getByPlaceholderText("Acme Inc.")
```
**Simple — wrong** — violates: "getByTestId last"
```tsx
// jumps straight past role/label/text to a testid
screen.getByPlaceholderText("Enter client name")  // placeholder USED correctly
// …but a sibling assertion reaches for the same container's testid
expect(screen.getByTestId("client-form")).toBeVisible()
```
Why it fails: The element exposed in the a11y tree has an implicit `textbox` role and a placeholder; the higher-priority `getByRole("textbox", { name: … })` is the first query that must be tried to establish intent. Jumping straight to `getByTestId` for an element that has a real role skips the ladder; the moment the design removes the placeholder (valid), the text/by rule says the test's highest valid priority query changes and the test using the testid silently stops checking accessibility.

**Complex — right** — priority applied against real project queries
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/components/widget-card.test.tsx:72
// getByLabelText (2nd rung) — the button exposes aria-label "Duplicate"
const duplicateBtn = screen.getByLabelText("Duplicate")
// getByRole (1st rung) still preferred where a role exists:
await user.click(screen.getByRole("button", { name: "Configure" }))
```
**Complex — wrong**
```tsx
// testid used where a role/label already exists — the whole ladder is skipped
await user.click(screen.getByTestId("duplicate-action"))
expect(screen.getByTestId("duplicate-action")).toBeEnabled()
```
Why it fails: `getByLabelText("Duplicate")` already resolves the button in `widget-card.test.tsx:72`, which sits above `getByTestId` in the §2 rung order. Replacing it with `getByTestId("duplicate-action")` not only reads lower on the ladder but couples the test to an arbitrary `data-*` attribute that carries none of the accessible semantics the icon button was given (`aria-label`), so the test would pass even if the element became roleless and unreachable for assistive tech.

---

### §3 — Query every a11y-tree element by role; a missing match = inaccessible UI
Query every element exposed in the accessibility tree with `getByRole`, and treat a missing role match as a signal that your UI is inaccessible rather than as a reason to switch query tools.

**Simple — right**
```tsx
// the live region has role="alert" — assert it by role, not by testid
it("announces the payment change", () => {
  render(<RecollectionBanner />)
  expect(
    screen.getByRole("alert", { name: /upgraded our payment processor/i }),
  ).toBeInTheDocument()
})
```
**Simple — wrong** — violates: "missing role match = inaccessible UI, not a reason to switch tools"
```tsx
// no role match, so the author reaches for a testid instead of fixing markup
expect(screen.queryByRole("alert")).toBeNull() // ← surprise, the alert is there
expect(screen.getByTestId("recollection-banner")).toBeInTheDocument()
```
Why it fails: If a role query comes up empty, §3 says the *markup* is at fault — the element isn't in the a11y tree, so **no** query (testid included) can claim it is accessible. Fabricating a testid to work around the empty role result hides a real accessibility regression: a screen-reader user never "hears" the banner the visual user sees. The test asserting by testid passes while the UI stays broken for assistive tech.

**Complex — right** — the node already carries the role, so use it
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/recollection-banner.tsx:72-76
// the banner div exposes: role="alert" aria-live="polite" data-testid="recollection-banner"
import { render, screen } from "@testing-library/react"

it("cancelled tenants see no alert", () => {
  mockUseAuth.mockReturnValue({ me: makeMe({ cancelled_at: "2026-06-01T00:00:00Z" }), ... })
  renderBanner()
  expect(screen.queryByRole("alert", { name: /payment processor/i })).not.toBeInTheDocument()
})
```
**Complex — wrong**
```tsx
// the SAME component's value is asserted through getByTestId at test line 106,
// while the element already has an explicit role
expect(screen.getByTestId("recollection-banner")).toBeInTheDocument()
expect(
  screen.getByText(/upgraded our payment processor/i),  // roll the copy into an OR
).toBeInTheDocument()
```
Why it fails: The banner node declares `role="alert"` (`recollection-banner.tsx:73`) — it is exposed in the a11y tree by design. Asserting it via `getByTestId` (test:106) and a bare `getByText` fragment (test:108-109) never checks the accessible name, so the many variants (`recollection_required` vs `cancelled_at`) are only distinguished by raw text, not by distinct roles. §3's invariant — every a11y-tree element queried by role, missing match ⇒ inaccessible — is violated the moment the query-by-role path is abandoned for concurrent rehydration race-prone text matching.

---

### §4 — Reserve getByTestId for the rare no-role, no-meaningful-text case
Reserve `getByTestId` for cases where you cannot match by role or text, or where the text is dynamic and meaningless; never use test IDs as a generic escape hatch.

**Simple — right**
```tsx
// a raw canvas region / a purely decorative div with no role and dynamic text
expect(screen.getByTestId("sparkline-canvas")).toBeInTheDocument()
```
**Simple — wrong** — violates: "never use test IDs as a generic escape hatch"
```tsx
it("renders the dashboard title", () => {
  // the heading has role="heading" + a stable accessible name — testid is unjustified
  expect(screen.getByTestId("dashboard-title")).toHaveTextContent("Overview")
})
```
Why it fails: A heading exposes the `heading` role and a real accessible name, so `getByRole("heading", { level: 1, name: /overview/i })` is both possible and correct. Using a testid here is a generic escape hatch: it couples the test to an implementation detail and, unlike the role query, gives no signal whether the heading is exposed in the a11y tree. §4 allows testid only when there is genuinely no role or the text is dynamic/meaningless — neither is true for a stable heading.

**Complex — right** — testid is genuinely justified for the raw canvas
```tsx
// A <canvas> is exposed in the a11y tree only via an aria-label it does not
// reliably have; matching by role/name is impossible, so testid is the escape hatch.
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/components/...canvas
it("mounts the chart canvas", () => {
  render(<Sparkline data={[1, 2, 3]} />)
  expect(screen.getByTestId("sparkline-canvas")).toBeInTheDocument()
})
```
**Complex — wrong**
```tsx
// every banner instance is asserted only via getByTestId, across 3 components,
// even though every banner node carries role="alert"
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/compliance-banner.test.tsx:146
expect(screen.getByTestId("pci-compliance-banner")).toBeInTheDocument()
```
Why it fails: `pci-compliance-banner` is a `div` with a `role="alert"` region — the same pattern as `recollection-banner.tsx:72-76`. The test asserts the whole banner through its testid only, so the `role="alert"` semantics (the reason the banner exists) are never asserted. That is exactly the generic-escape-hatch use §4 forbids: the element *has* a role, so the role query is the correct first pick; the testid is a lazy habit that under-tests the accessibility contract the banner was authored to provide.

---

### §5 — Use getByLabelText for form fields, not getByPlaceholderText
Use `getByLabelText` for form fields rather than `getByPlaceholderText`, since a placeholder is not a substitute for a label.

**Simple — right**
```tsx
it("lets me edit the profile name", async () => {
  render(<ProfileTab />)
  const name = screen.getByLabelText("Full name")  // label, not placeholder
  await user.clear(name)
  await user.type(name, "Maria Silva")
})
```
**Simple — wrong** — violates: "a placeholder is not a substitute for a label"
```tsx
const name = screen.getByPlaceholderText("e.g. Maria Silva") // placeholder used as the locator
await user.type(name, "Maria Souza")
```
Why it fails: A placeholder is a hint, not a label — it disappears on focus (so the locator becomes stale the moment a value is entered), is announced differently by screen readers, and is not read as the field's name. §5 has the field located by its real accessible name (`getByLabelText("Full name")`), which survives focus, survives a value being typed, and proves the input has a meaningful label — the placeholder query proves none of those.

**Complex — right** — real project: toolbars/icon buttons located by label
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/components/widget-card.test.tsx:159
await userEvent.click(screen.getByLabelText("Configure"))
// …and form controls reached by their labels, never by placeholder text
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/components/drill-down-modal.test.tsx:394
expect(screen.getByLabelText("Previous page")).toBeDisabled()
```
**Complex — wrong**
```tsx
// searches a user-facing search box by its placeholder "filter events"
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/settings/components/webhook-event-picker.test.tsx:121
const searchInput = screen.getByPlaceholderText(/filter events/i)
await userEvent.type(searchInput, "invoice.created")
```
Why it fails: `getByPlaceholderText(/filter events/i)` locates the control only while it is empty — the instant the test types `invoice.created` the placeholder vanishes and the query would miss; it also reads nothing about whether the field is properly labelled for assistive tech. §5 mandates `getByLabelText` for the field; the label is stable whether the field is empty or filled, and it doubles as proof the input has a real accessible name, which the placeholder assertion never verifies.

---
