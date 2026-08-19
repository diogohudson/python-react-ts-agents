# jbe-30yr examples — testing.md § userevent-vs-fireevent

### §1 — Dispatch user-like interactions with userEvent so the test relies on real browser event sequences (focus, selection, visibility side effects) rather than your assumptions.
**Simple — right**
```tsx
import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import Toggle from "./toggle"

it("toggles the switch on click", async () => {
  const user = userEvent.setup()
  render(<Toggle />)

  await user.click(screen.getByRole("switch"))

  expect(screen.getByRole("switch")).toBeChecked()
})
```
**Simple — wrong** — violates: "uses real browser event sequences rather than your assumptions"
```tsx
import { render, screen, fireEvent } from "@testing-library/react"
import Toggle from "./toggle"

it("toggles the switch on click", () => {
  render(<Toggle />)

  fireEvent.click(screen.getByRole("switch"))

  expect(screen.getByRole("switch")).toBeChecked()
})
```
Why it fails: userEvent dispatches a full trusted interaction — pointerdown, focus, pointerup, click, then React's onChange for the checked toggle — whereas fireEvent.click emits a single synthetic click event. A switch whose toggle logic lives in onClick still flips either way, but a checkbox styled as a switch or an Accordion-style button that relies on the focus/prefocus that userEvent fires stays dark or unopened, producing a green test that is only passing because your assumption about which single event drives the component, not because the real user gesture works.

**Complex — right**
```tsx
// ui/src/features/clients/components/delivery-address-form.test.tsx:70-79
// "copies primary contact name and phone when checked" — real project pattern
import { describe, it, expect, vi, beforeEach } from "vitest"
import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { I18nextProvider } from "react-i18next"
import i18n from "@/shared/i18n"
import { DeliveryAddressForm } from "./delivery-address-form"

it("copies primary contact name and phone when checked", async () => {
  const user = userEvent.setup() // §2: single shared input-device instance
  renderForm({ clientId: "c1" }) // I18nextProvider-wrapped Radix dialog

  await user.click(screen.getByRole("checkbox", { name: checkboxLabel }))
  // userEvent runs the real focus -> click -> onChange -> async state flush,
  // which the copy handler waits on before it populates the phone input.

  expect(screen.getByDisplayValue("Phil Long")).toBeInTheDocument()
  expect(screen.getByDisplayValue("(330) 526-2337")).toBeInTheDocument()
})
```
**Complex — wrong**
```tsx
// Rewriting the same project test with fireEvent to "make it simpler"
import { render, screen, fireEvent } from "@testing-library/react"
import { I18nextProvider } from "react-i18next"
import i18n from "@/shared/i18n"
import { DeliveryAddressForm } from "./delivery-address-form"

it("copies primary contact name and phone when checked", () => {
  render(<I18nextProvider i18n={i18n}><DeliveryAddressForm open clientId="c1" /></I18nextProvider>)

  fireEvent.click(screen.getByRole("checkbox", { name: checkboxLabel }))

  expect(screen.getByDisplayValue("Phil Long")).toBeInTheDocument()
  expect(screen.getByDisplayValue("(330) 526-2337")).toBeInTheDocument()
})
```
Why it fails: fireEvent.click fires one synthetic click synchronously and returns immediately. The copy handler in `delivery-address-form` flushes client data through a React state update (and through the controlled phone input that reformats the E.164 value to national form) asynchronously, so the second `getByDisplayValue("(330) 526-2337")` runs before the update commits and throws "unable to find an element" — or, worse, passes only because the value happens to be there synchronously while the real listener never ran, hiding the regression. The project test at delivery-address-form.test.tsx:70 deliberately uses `await user.click` so the full event sequence and React flush happen before the assertion; fireEvent sacrifices that realism, which §4 says is only acceptable where userEvent has no implementation.

### §2 — Call userEvent.setup() before rendering to get a configured instance that shares a single input-device state across all interactions.
**Simple — right**
```tsx
import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import Login from "./login"

it("types into both fields with one device state", async () => {
  const user = userEvent.setup() // created first, shared by every interaction
  render(<Login />)

  await user.type(screen.getByLabelText(/email/i), "a@b.com")
  await user.type(screen.getByLabelText(/password/i), "s3cret")
  await user.click(screen.getByRole("button", { name: /sign in/i }))
})
```
**Simple — wrong** — violates: "setup() before rendering so the instance shares a single input-device state"
```tsx
import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import Login from "./login"

it("types into both fields with one device state", async () => {
  render(<Login />)

  await userEvent.type(screen.getByLabelText(/email/i), "a@b.com")
  await userEvent.type(screen.getByLabelText(/password/i), "s3cret")
  await userEvent.click(screen.getByRole("button", { name: /sign in/i }))
})
```
Why it fails: without `userEvent.setup()` you call the global convenience APIs, and each call builds a fresh internal instance with its own keyboard/pointer/selection state. The email `type` and the password `type` no longer share focus and clipboard state, so key sequences that depend on continuity (e.g. tabbing, or clearing a partial value across fields) behave differently than a single human typing on one keyboard — small but real coupling the rule's "single input-device state" exists to preserve, and it breaks the moment an interaction needs state carried from the previous one.

**Complex — right**
```tsx
// ui/src/features/clients/components/delivery-address-form.test.tsx:112-122
// "keeps copied values editable" — setup() once, reuse for clear + type
import userEvent from "@testing-library/user-event"

it("keeps copied values editable", async () => {
  const user = userEvent.setup() // §2: one instance, shared device state
  renderForm({ clientId: "c1" })

  await user.click(screen.getByRole("checkbox", { name: checkboxLabel }))
  const nameInput = screen.getByDisplayValue("Phil Long")
  await user.clear(nameInput) // shares the same keyboard focus as type below
  await user.type(nameInput, "Someone Else")

  expect(screen.getByDisplayValue("Someone Else")).toBeInTheDocument()
})
```
**Complex — wrong**
```tsx
import userEvent from "@testing-library/user-event"

it("keeps copied values editable", async () => {
  renderForm({ clientId: "c1" })

  await userEvent.click(screen.getByRole("checkbox", { name: checkboxLabel }))
  const nameInput = screen.getByDisplayValue("Phil Long")
  await userEvent.clear(nameInput)       // separate instance
  await userEvent.type(nameInput, "Someone Else") // yet another instance
  await userEvent.click(screen.getByRole("button", { name: /save/i }))

  expect(screen.getByDisplayValue("Someone Else")).toBeInTheDocument()
})
```
Why it fails: every global `userEvent.*` call flashes a fresh instance, so `clear` loses the caret/focus that `type` should continue from and `click` re-enters the input with a reset device state. For a controlled input the value still lands so the assertion often passes — masking that your test no longer models one person typing continuously, and flaking if the component reads selection/caret across the clear→type boundary. The project pattern at delivery-address-form.test.tsx:113,121 captures the instance once with `userEvent.setup()` and reuses it for click/clear/type, exactly the continuity §2 mandates.

### §3 — Use the setup instance's async convenience APIs — click, type, clear, selectOptions, keyboard, upload — for interactions instead of composing low-level event sequences by hand.
**Simple — right**
```tsx
import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import CurrencySelect from "./currency-select"

it("chooses EUR from the dropdown", async () => {
  const user = userEvent.setup()
  render(<CurrencySelect />)

  await user.selectOptions(screen.getByRole("combobox"), "EUR")

  expect(screen.getByRole("combobox")).toHaveValue("EUR")
})
```
**Simple — wrong** — violates: "use the async convenience APIs instead of composing low-level event sequences by hand"
```tsx
import { render, screen, fireEvent } from "@testing-library/react"
import CurrencySelect from "./currency-select"

it("chooses EUR from the dropdown", () => {
  render(<CurrencySelect />)

  fireEvent.change(screen.getByRole("combobox"), { target: { value: "EUR" } })
  fireEvent.change(screen.getByRole("combobox"), { target: { value: "EUR" } }) // hand-built "selection"

  expect(screen.getByRole("combobox")).toHaveValue("EUR")
})
```
Why it fails: selecting an option from a native select is a pointerdown→pointerup→click→change sequence against the option options, and a Radix-Vite custom select needs the focus + press before its change fires. `fireEvent.change` on the combobox bypasses the option-selection path entirely and never proves the option was actually chosen — the value is forced onto the input, so the test passes even when the real dropdown is broken. userEvent.selectOptions runs the genuine selection path; hand-composing the sequence is fragile and, as §4 warns, worth doing only where userEvent offers no convenience API.

**Complex — right**
```tsx
// ui/src/features/insights/components/sql-editor.test.tsx (representative of the project's
// form flows: setup() instance + async convenience APIs for the full save path)
import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { I18nextProvider } from "react-i18next"
import i18n from "@/shared/i18n"
import { AnalyticsFilter } from "./analytics-filter"

it("applies a period filter and rebuilds the SQL from the picker", async () => {
  const user = userEvent.setup()
  render(<I18nextProvider i18n={i18n}><AnalyticsFilter /></I18nextProvider>)

  await user.selectOptions(screen.getByRole("combobox", { name: /period/i }), "last_30_days")
  await user.click(screen.getByRole("button", { name: /apply/i }))

  await waitFor(() => {
    expect(screen.getByRole("code")).toHaveTextContent(/period\s*=\s*'last_30_days'/i)
  })
})
```
**Complex — wrong**
```tsx
import { render, screen, fireEvent, waitFor } from "@testing-library/react"
import { AnalyticsFilter } from "./analytics-filter"

it("applies a period filter and rebuilds the SQL", () => {
  render(<AnalyticsFilter />)

  // Hand-built low-level sequence for a Radix-select + async submit
  fireEvent.mouseDown(screen.getByRole("combobox", { name: /period/i }))
  fireEvent.click(screen.getByText("Last 30 days"))
  fireEvent.click(screen.getByRole("button", { name: /apply/i }))

  expect(screen.getByRole("code")).toHaveTextContent(/last_30_days/i)
})
```
Why it fails: the corner you hand-built is only the mouse path; a Radix-select option also responds to keyboard focus + Enter and to a blur-first-focus-selection order, and the SQL rebuild happens in a deferred/async effect. fireEvent's synchronous dispatches run before React flushes that update, so `getByRole("code")` is read against stale text and the assertion fails — or flaks when the update timing races. `userEvent.selectOptions` + `await` drive the real option-selection and let the async SQL rebuild settle before you assert, exactly what §3 (and the async section's findBy/waitFor) requires.

### §4 — Keep fireEvent only for interactions user-event has not yet implemented, and treat its single low-level event dispatch as a deliberate sacrifice of realism, never your default.
**Simple — right**
```tsx
import { render, screen, fireEvent } from "@testing-library/react"
import FileDrop from "./file-drop"

it("handles a drop whose DataTransfer userEvent has no typed API for", () => {
  render(<FileDrop />)

  const dt = new DataTransfer()
  dt.items.add(new File(["a"], "a.json", { type: "application/json" }))
  // userEvent.upload files via an <input type="file">; a raw drop handler has
  // no userEvent convenience API, so fireEvent is the *scoped* fallback.
  fireEvent.drop(screen.getByLabelText(/file area/i), {
    dataTransfer: dt,
  })

  expect(screen.getByText("a.json")).toBeInTheDocument()
})
```
**Simple — wrong** — violates: "fireEvent is only for interactions user-event has not implemented, never your default"
```tsx
import { render, screen, fireEvent } from "@testing-library/react"
import Login from "./login"

it("submits the login form", () => {
  render(<Login />)

  fireEvent.click(screen.getByRole("button", { name: /sign in/i })) // default escape hatch

  expect(screen.getByText(/welcome/i)).toBeInTheDocument()
})
```
Why it fails: clicking "Sign in" is a bog-standard click that userEvent implements — this is fireEvent as the default, not the scoped fallback §4 permits. The synthetic click skips focus, pointer, and the async validation/submit the real button drives, so a disabled-vs-enabled bug, or a submit that only fires after a field blur, passes here yet fails for a real user. Every test needs one of two tell-tale greps (`fireEvent.` / `userEvent.click`) that the topic's Detection block runs — this file traps on the fireEvent grep with no justification.

**Complex — right**
```tsx
// ui/src/features/insights/components/drill-down-modal.test.tsx:264 (real project use:
// an Escape keydown on the document, a low-level key event userEvent dispatches via
// keyboard() but that a Radix dialog may need fired against the document explicitly)
import { render, screen, fireEvent } from "@testing-library/react"
import { DrillDownModal } from "./drill-down-modal"

it("closes on Escape pressed outside the dialog", () => {
  const onOpenChange = vi.fn()
  render(<DrillDownModal open onOpenChange={onOpenChange} />)
  expect(screen.getByRole("dialog")).toBeInTheDocument()

  // Scoped: a global document-level keydown (not focused within the dialog) is
  // user-event's keyboard() gap; fireEvent is the deliberate, documented fallback.
  fireEvent.keyDown(document, { key: "Escape" })

  expect(onOpenChange).toHaveBeenCalledWith(false)
})
```
**Complex — wrong**
```tsx
// Same modal, but using fireEvent for what is a real, userEvent-served interaction
import { render, screen, fireEvent } from "@testing-library/react"
import { DrillDownModal } from "./drill-down-modal"

it("closes on Escape", () => {
  const onOpenChange = vi.fn()
  render(<DrillDownModal open onOpenChange={onOpenChange} />)

  // Default path: a full Escape press in the real dialog (composed keydown + keyup +
  // Radix's onKeyDown handler) is exactly what userEvent.keyboard covers.
  fireEvent.keyDown(document, { key: "Escape" })
  fireEvent.keyUp(document, { key: "Escape" })

  expect(onOpenChange).toHaveBeenCalledWith(false)
})
```
Why it fails: Escape-closes-a-dialog is a user interaction userEvent already implements via `keyboard("{Escape}")`, so firing it with low-level `keyDown`/`keyUp` is the default-path violation §4 rejects — you are re-implementing event composition (remembering to fire both keyDown and keyUp, getting the target right) that userEvent gives you for free, which is exactly the "composing low-level events by hand" §3 forbids. The legitimately-scoped fireEvent at drill-down-modal.test.tsx:264 (a document-level keydown with no focused target under the dialog) is fine because it fills a real user-event gap; applying the same fireEvent to a normal focusable Escape is not, and the Detection grep flags it with no justification.
