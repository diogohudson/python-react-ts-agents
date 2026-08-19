# jbe-30yr examples — testing.md § a11y-assertions

Ruleset: **Accessibility assertions with jest-dom** (5 rules). Stack for complex examples: React 19, Vite 8, Vitest, TypeScript 6, Tailwind 4, TanStack Query 5, react-hook-form, i18next, Radix UI primitives, `@testing-library/jest-dom/vitest`.

---

### §1 — Assert presence with toBeInTheDocument() and visibility with toBeVisible(), which checks display/visibility/opacity/hidden and the visible ancestor chain

**Simple — right**
```tsx
import { render, screen } from "@testing-library/react"

it("renders the primary action", () => {
  render(<button>Save draft</button>)
  expect(screen.getByRole("button", { name: /save draft/i })).toBeInTheDocument()
  expect(screen.getByRole("button", { name: /save draft/i })).toBeVisible()
})
```

**Simple — wrong** — violates: "Assert presence with toBeInTheDocument() and visibility with toBeVisible(), which checks display/visibility/opacity/hidden and the visible ancestor chain"
```tsx
it("renders the primary action", () => {
  render(<button style={{ display: "none" }}>Save draft</button>)
  expect(screen.getByRole("button", { name: /save draft/i })).toBeInTheDocument()
})
```
Why it fails: `toBeInTheDocument()` only proves the node is attached to the DOM; it never checks whether a user can actually see or interact with it. The button here has `display: "none"` and is therefore invisible to the accessibility tree, so this assertion passes while the button is unusable. Only `toBeVisible()` walks the `display`, `visibility`, `opacity`, `hidden`, and visible-ancestor chain that `toBeVisible()`'s contract requires.

**Complex — right**
```tsx
// Real pattern — quote-detail action bar keeps actions mounted but hidden until ready.
import { render, screen } from "@testing-library/react"
import { QuoteActions } from "./quote-actions" // Tailwind 4: hidden = display:none

it("hides the payable button until the action resolves", async () => {
  render(<QuoteActions quote={quoteFixture} />)
  const pay = screen.getByRole("button", { name: /pay now/i })
  // pay is still mounted (getByRole succeeds) but the user cannot see it,
  // so toBeInTheDocument() alone would be satisfied by an invisible node.
  expect(pay).toBeInTheDocument()
  await waitFor(() => expect(pay).toBeVisible())
})
```

**Complex — wrong**
```tsx
it("shows the pay button after the query settles", async () => {
  render(<QuoteActions quote={quoteFixture} />)
  const pay = screen.getByRole("button", { name: /pay now/i })
  expect(pay).toBeInTheDocument()
  // A class like "hidden" (Tailwind 4: display:none) still passes the above.
  // The DUT never transitions to visible — no waitFor on toBeVisible.
  await waitFor(() => expect(pay).toBeInTheDocument()) // same lie, just deferred
})
```
Why it fails: Both branches assert only DOM attachment, never visibility. The rule exists because `toBeVisible()` is the assertion that encodes the user's perspective; `toBeInTheDocument()` is a weaker canary. Claiming a hidden button "renders" with `toBeInTheDocument()` lets an `invisible`/`hidden` regression in the Tailwind class land silently, and wrapping the same weak assertion in `waitFor` does not make it stronger.

---

### §2 — Assert semantics with toHaveAccessibleName, toHaveAccessibleDescription, toHaveRole, and toHaveFocus rather than raw markup or aria attributes

**Simple — right**
```tsx
it("names the close button accessibly", () => {
  render(
    <button aria-label="Close dialog" onClick={vi.fn()}>
      ✕
    </button>,
  )
  expect(screen.getByRole("button")).toHaveAccessibleName("Close dialog")
  expect(screen.getByRole("button")).toHaveRole("button")
})
```

**Simple — wrong** — violates: "Assert semantics with toHaveAccessibleName, toHaveAccessibleDescription, toHaveRole, and toHaveFocus rather than raw markup or aria attributes"
```tsx
it("marks up the close button", () => {
  render(<button aria-label="Close dialog" onClick={vi.fn()}>✕</button>)
  expect(screen.getByRole("button")).toHaveAttribute("aria-label", "Close dialog")
})
```
Why it fails: The rule forbids asserting raw `aria-*` attributes because they describe markup, not semantics. `aria-label` is only a *hint* toward the accessible name — the label can come from content, `aria-labelledby`, or `<label>`, and mismatches between an `aria-label` attribute and the resolved name pass the attribute check while failing real accessibility. `toHaveAccessibleName` reads the actual computed name from the accessibility tree, which is the contract a user (and a screen reader) perceives.

**Complex — right**
```tsx
// Real pattern — Radix UI Dialog; the icon-only ✕ has no text content, so its
// accessible name must be asserted via the computed name, not the glyph.
import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { QuoteDialog } from "./quote-dialog" // Radix *Dialog.Root + *Dialog.Close

it("gives the icon-only close button a stable accessible name", () => {
  render(<QuoteDialog open />)
  expect(screen.getByRole("button", { name: /close/i })).toHaveAccessibleName(
    "Close dialog",
  )
})
```

**Complex — wrong**
```tsx
it("icon close button is wired up", async () => {
  const user = userEvent.setup()
  render(<QuoteDialog open />)
  const close = screen.getByRole("button")
  expect(close).toHaveAttribute("aria-label", "Close dialog") // brittle: markup
  await user.click(close)
})
```
Why it fails: `toHaveAttribute("aria-label", ...)` freezes the DOM to a single attribute shape. Radix's `*Dialog.Close` may resolve the name from `aria-labelledby` pointing at a visually-hidden title, or the translator may localize the string through i18next so the literal `"Close dialog"` never appears as a literal attribute. The assertion then breaks on correct, accessible markup. `toHaveAccessibleName("Close dialog")` matches the resolved name regardless of which mechanism produced it and survives those legitimate refactors.

---

### §3 — Prefer toBeDisabled and toBeEnabled over negations, since they resolve the state from the user's perspective including disabled parent fieldsets

**Simple — right**
```tsx
it("disables submit until the form is valid", () => {
  render(<form aria-label="checkout"><input required aria-label="email" /><button>Pay</button></form>)
  expect(screen.getByRole("button", { name: /pay/i })).toBeDisabled()
})
```

**Simple — wrong** — violates: "Prefer toBeDisabled and toBeEnabled over negations, since they resolve the state from the user's perspective including disabled parent fieldsets"
```tsx
it("enables submit when the form is valid", () => {
  render(<form aria-label="checkout"><input aria-label="email" defaultValue="a@b.c" /><button>Pay</button></form>)
  expect(screen.getByRole("button", { name: /pay/i }).getAttribute("disabled")).toBeNull()
})
```
Why it fails: The rule rejects both directions of negation. `expect(el).not.toHaveAttribute("disabled")` passes for an element that is *functionally disabled* through a parent `<fieldset disabled>`, because the child node itself carries no `disabled` attribute. Reading `getAttribute("disabled")` is the same markup-over-semantics trap: it answers "is this attribute present?" not "can the user activate this?". `toBeDisabled()` inverts the DOM and resolves state from the user's perspective, so it reports the fieldset-inherited disablement correctly.

**Complex — right**
```tsx
// Real pattern — strategy-picker disables choices while a strategy is locked.
// src/features/products/components/strategy-picker.test.tsx:29-35
it("disables all options when the picker is disabled", () => {
  render(<StrategyPicker value="balanced_mix" onChange={vi.fn()} disabled />)
  const buttons = screen.getAllByRole("button")
  for (const btn of buttons) {
    expect(btn).toBeDisabled()
  }
})
```

**Complex — wrong**
```tsx
// Real counter-pattern — same DUT, wrong assertion. Every button has no
// `disabled` attribute any longer; the state moved to a parent wrapper that the
// Radix/grouping encodes as aria-disabled or as a disabled fieldset.
it("disables all options when the picker is disabled", () => {
  render(<StrategyPicker value="balanced_mix" onChange={vi.fn()} disabled />)
  const buttons = screen.getAllByRole("button")
  for (const btn of buttons) {
    expect(btn.getAttribute("disabled")).not.toBeNull()
  }
})
```
Why it fails: `getAttribute("disabled")` / `not.toBeNull()` is a negation-of-attribute, precisely what the rule forbids. Once `StrategyPicker` expresses disabled state through a wrapping `<fieldset disabled>` (so individual Radix buttons inherit it), every button has no own `disabled` attribute, the loop fails, and the test both misleads and blocks a legitimate accessibility refactor. `toBeDisabled()` follows the fieldset ancestry and reports the user-visible state.

---

### §4 — Assert form values with toHaveValue / toHaveDisplayValue and validity with toBeRequired/toBeInvalid/toBeValid instead of reading input.value

**Simple — right**
```tsx
it("reflects typed value and required validity", async () => {
  const user = userEvent.setup()
  render(<input aria-label="Email" type="email" required />)
  const input = screen.getByLabelText(/email/i)
  await user.type(input, "a@b.c")
  expect(input).toHaveValue("a@b.c")
  expect(input).toBeRequired()
  expect(input).toBeValid()
})
```

**Simple — wrong** — violates: "Assert form values with toHaveValue / toHaveDisplayValue and validity with toBeRequired/toBeInvalid/toBeValid instead of reading input.value"
```tsx
it("reflects typed value", async () => {
  const user = userEvent.setup()
  render(<input aria-label="Email" type="email" />)
  const input = screen.getByLabelText(/email/i) as HTMLInputElement
  await user.type(input, "a@b")
  expect(input.value).toBe("a@b")
})
```
Why it fails: `input.value` reads a raw string property and, critically, treats an empty/`""` value the same whether it came from user input or from userEvent clearing. It cannot represent validity at all. `toHaveValue` (and its display counterpart `toHaveDisplayValue` for read-only `<select>`/`<output>`/`contenteditable`) asserts the committed value through jest-dom's semantic lens, and `toBeRequired`/`toBeInvalid`/`toBeValid` expose the constraint-violation API that a raw `.value` read hides — an email input holding `"a@b"` is invalid, which the wrong test above never notices.

**Complex — right**
```tsx
// Real pattern — profile-tab reset flow asserts committed name value, not a
// raw property read. src/features/tenant-settings/components/profile-tab.test.tsx:426-438
it("resets the name field to the tenant default", async () => {
  const user = userEvent.setup()
  render(<ProfileTab tenant={tenantFixture} />)
  const nameInput = screen.getByLabelText(/^Name/)
  await user.clear(nameInput)
  await user.type(nameInput, "Changed Name")
  expect(nameInput).toHaveValue("Changed Name")
  await user.click(screen.getByRole("button", { name: "Reset" }))
  await waitFor(() => expect(nameInput).toHaveValue("Acme Corp"))
})
```

**Complex — wrong**
```tsx
it("resets the name field to the tenant default", async () => {
  const user = userEvent.setup()
  render(<ProfileTab tenant={tenantFixture} />)
  const nameInput = screen.getByLabelText(/^Name/) as HTMLInputElement
  await user.clear(nameInput)
  await user.type(nameInput, "Changed Name")
  expect(nameInput.value).toBe("Changed Name") // raw read, nothing about validity
  // Reset is driven here, but the async defaultValue restore is asserted as a
  // synchronous property read, racing React's committed update.
  await user.click(screen.getByRole("button", { name: "Reset" }))
  expect(nameInput.value).toBe("Acme Corp") // reads before React commits
})
```
Why it fails: Two compounding offences. (1) `nameInput.value` bypasses the semantic matchers — any rollback to an invalid state goes undetected, and the read is indistinguishable from a committed value. (2) The async restore is asserted out of `waitFor`, so it races React's commit; `toHaveValue` + `waitFor` (as in the right version) waits for the committed value. The rule exists precisely to force the jest-dom validity-aware matchers in a waitFor, not raw property reads.

---

### §5 — Set up the matchers once in a setup file by importing '@testing-library/jest-dom/vitest' and registering that file in vitest setupFiles, never importing ad hoc per test file

**Simple — right**
```ts
// src/test/setup.ts
import "@testing-library/jest-dom/vitest"

// simply importing the matcher registration in a single setup file makes
// toBeInTheDocument / toBeVisible / toHaveValue, etc. available everywhere.
export {}
```

**Simple — wrong** — violates: "Set up the matchers once in a setup file by importing '@testing-library/jest-dom/vitest' and registering that file in vitest setupFiles, never importing ad hoc per test file"
```tsx
// first line of a unit test:
import { render, screen } from "@testing-library/react"
import "@testing-library/jest-dom/vitest"
...
```
Why it fails: `@testing-library/jest-dom` is a global-mutating module — it registers matchers on the whole `expect`. Importing it per test file is redundant (each file re-registers the same globals), bloats module maps, and — the real hazard — if the file that *relies* on the matchers runs before any file that imports it, or the per-file import is scoped tightly, Vitest's matcher registry can miss the registration and throw `TypeError: expect(...).toBeVisible is not a function`. The rule says import it exactly once in a setup file listed in `vitest.setupFiles`, so the registration always precedes every test.

**Complex — right**
```tsx
// Real pattern — the project imports the matchers once in src/test/setup.ts
// (line: `import "@testing-library/jest-dom/vitest"`) and registers that file,
// plus the locale pre-seeder, in vitest.config.ts:
//   setupFiles: ["./src/test/pre-setup-locale.ts", "./src/test/setup.ts"]
// Tests then call the matchers without any local import.
import { render, screen } from "@testing-library/react"

it("shows a toast when the save fails", async () => {
  render(<ApiKeysCard onError={vi.fn()} />)
  await userEvent.type(screen.getByLabelText(/api key/i), "sk_123")
  await userEvent.click(screen.getByRole("button", { name: /save/i }))
  expect(await screen.findByRole("alert")).toBeInTheDocument()
  expect(screen.getByRole("alert")).toBeVisible()
})
```

**Complex — wrong**
```tsx
// Real counter-pattern — a test file that re-imports the matchers ad hoc
// instead of relying on the registered setup file.
import { render, screen } from "@testing-library/react"
// BAD: shadows the single global registration and re-registers per file.
import "@testing-library/jest-dom/vitest"

it("shows a toast when the save fails", async () => {
  render(<ApiKeysCard onError={vi.fn()} />)
  await userEvent.click(screen.getByRole("button", { name: /save/i }))
  // The registration here is file-local and order-dependent: if any earlier
  // test file did not import the matchers, the toBeVisible matcher may not be
  // registered when this runs, and the suite is slow because each file pays
  // the import cost.
  expect(screen.getByRole("alert")).toBeVisible()
})
```
Why it fails: The rule's phrase "never importing ad hoc per test file" is a load-order guarantee: jest-dom's matchers are registered as a side effect, and registration must happen before the first assertion that uses them. A scattered-per-file import couples "does this suite pass" to module evaluation order and adds redundant work to every file. The single setup-file registration (src/test/setup.ts, wired through `vitest.setupFiles`) guarantees the matchers exist before *any* test runs, which is the only ordering that is safe under Vitest's parallel/threads pool.
