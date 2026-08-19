# jbe-30yr examples — testing.md § fake-timers-userevent

Section: `## Fake timers + userEvent + delay` (`examples/testing--fake-timers-userevent.md`, §4 rules).

### §1 — When combining fake timers with userEvent, pass advanceTimers to userEvent.setup({advanceTimers: vi.advanceTimersByTime}) so the event delays advance; do not use delay:null as a workaround.

**Simple — right**
```tsx
it("clears the 'Copied!' flag after the timeout", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  const user = userEvent.setup({
    advanceTimers: vi.advanceTimersByTime,
  })

  render(<CopyConfirmation />)
  await user.click(screen.getByRole("button", { name: /Copy/i }))

  act(() => { vi.advanceTimersByTime(2100) })
  expect(screen.queryByText(/Copied!/i)).toBeNull()

  vi.useRealTimers()
})
```

**Simple — wrong** — violates: "pass advanceTimers to userEvent.setup({advanceTimers: vi.advanceTimersByTime}) so the event delays advance; do not use delay:null"
```tsx
it("clears the 'Copied!' flag after the timeout", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  const user = userEvent.setup({ delay: null }) // <-- hiding the delay, not advancing it

  render(<CopyConfirmation />)
  await user.click(screen.getByRole("button", { name: /Copy/i }))

  act(() => { vi.advanceTimersByTime(2100) })
  expect(screen.queryByText(/Copied!/i)).toBeNull()

  vi.useRealTimers()
})
```
Why it fails: `delay: null` disables user-event's per-keystroke/click `setTimeout` delays so the interaction is synchronous — which is exactly the *opposite* of what fake timers need. user-event schedules its internal delays through the global timer queue; with fake timers enabled those delays are intercepted, and without `advanceTimers` wired the interaction's own promise never settles, leaving the click half-applied. Wiring `advanceTimers: vi.advanceTimersByTime` tells user-event to drive its delays through the same fake clock, so `act(() => vi.advanceTimersByTime(...))` can actually flush the interaction.

**Complex — right**
Matches the real test at `ui/src/features/quotes/components/__tests__/quote-sent-confirmation.test.tsx:106-128`.
```tsx
it("resets 'Copied!' after 2 seconds", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  const user = userEvent.setup({
    advanceTimers: vi.advanceTimersByTime,
  })

  renderConfirmation()

  await act(async () => {
    await user.click(screen.getByRole("button", { name: /Copy share link/i }))
  })

  expect(screen.getByText(/Copied!/i)).toBeInTheDocument()

  act(() => {
    vi.advanceTimersByTime(2100)
  })

  expect(screen.getByText(/Copy share link/i)).toBeInTheDocument()
  expect(screen.queryByText(/Copied!/i)).toBeNull()

  vi.useRealTimers()
})
```
Any later `userEvent` call in the same test must reuse the same `user` instance so a single device/timer state is shared (per §2 of the `userEvent over fireEvent` section).

**Complex — wrong**
```tsx
it("resets 'Copied!' after 2 seconds", async () => {
  vi.useFakeTimers() // no { shouldAdvanceTime: true }; real setTimeout swallows
  const user = userEvent.setup() // no advanceTimers -> click never flushes

  renderConfirmation()
  await user.click(screen.getByRole("button", { name: /Copy share link/i }))

  expect(screen.getByText(/Copied!/i)).toBeInTheDocument()

  act(() => {
    vi.advanceTimersByTime(2100)
  })

  expect(screen.queryByText(/Copied!/i)).toBeNull() // assertion never reached
})
```
Why it fails: with fake timers active but `advanceTimers` not passed to `setup()`, the `await user.click(...)` hangs waiting on a timer that only a fake-clock advance could release — the test either times out or the later `vi.advanceTimersByTime` runs before the click's native `setTimeout` was even scheduled, so the component's own 2-second timer is never flushed and `Copied!` stays on screen. Real `use-waiting-message.test.ts:29` and `products list.test.tsx:225-227` confirm the required wiring.

### §2 — Tune the inter-event pacing with the delay option (default 0) to let other async code run between typed characters.

**Simple — right**
```tsx
it("builds the filter URL after a debounced search", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  const user = userEvent.setup({
    advanceTimers: vi.advanceTimersByTime,
    delay: 20, // let the debounce's setTimeout run between keystrokes
  })

  render(<ProductList />)
  const input = screen.getByPlaceholderText(/sku, name/i)
  await user.type(input, "vintage wide")

  await act(async () => { await vi.advanceTimersByTimeAsync(350) })
  expect(...debounced value applied...)

  vi.useRealTimers()
})
```

**Simple — wrong** — violates: "Tune the inter-event pacing with the delay option (default 0) to let other async code run between typed characters."
```tsx
it("builds the filter URL after a debounced search", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  const user = userEvent.setup({
    advanceTimers: vi.advanceTimersByTime,
    delay: 0, // default; every keystroke lands in one synchronous burst
  })

  render(<ProductList />)
  await user.type(screen.getByPlaceholderText(/sku, name/i), "vintage wide")

  await act(async () => { await vi.advanceTimersByTimeAsync(350) })
  expect(...debounced value applied...)

  vi.useRealTimers()
})
```
Why it fails: `delay: 0` delivers all keystrokes back-to-back with no inter-character `setTimeout`, so any per-key async work (chained re-render, an on-change handler that awaits a query, a debounce that resets its timer on each keystroke) never gets a chance to interleave. The final value may still type, but intermediate state transitions the component depends on are skipped, and a debounce that restarts its own timer collapses into a single burst that can race the `advanceTimersByTimeAsync` flush. A small non-zero `delay` yields control back to the microtask/macrotask queue between characters, which is what the real List debounce test at table rows needs.

**Complex — right**
Matches the real test at `ui/src/features/products/pages/__tests__/list.test.tsx:222-244`, adding the `delay` tuning the rule calls for.
```tsx
it("writes the debounced search to ?q= and clears it when emptied", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  try {
    const user = userEvent.setup({
      advanceTimers: (ms) => vi.advanceTimersByTime(ms),
      delay: 25, // thread-safe pacing so each keypress flushes independently
    })
    renderList()
    const input = screen.getByPlaceholderText(/sku, name/i)

    await user.type(input, "vintage wide")
    await act(async () => { await vi.advanceTimersByTimeAsync(350) })
    expect(screen.getByTestId("location-search").textContent).toContain("q=vintage+wide")

    await user.clear(input)
    await act(async () => { await vi.advanceTimersByTimeAsync(350) })
    expect(screen.getByTestId("location-search").textContent).not.toContain("q=")
  } finally {
    vi.clearAllTimers()
    vi.useRealTimers()
  }
})
```

**Complex — wrong**
```tsx
it("writes the debounced search to ?q= and clears it when emptied", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  const user = userEvent.setup({
    advanceTimers: (ms) => vi.advanceTimersByTime(ms),
    delay: 0, // burst typing; debounce never settles per key
  })
  renderList()
  const input = screen.getByPlaceholderText(/sku, name/i)

  await user.type(input, "vintage wide")
  await act(async () => { await vi.advanceTimersByTimeAsync(350) })
  expect(screen.getByTestId("location-search").textContent).toContain("q=vintage+wide") // flaky: partial q=
})
```
Why it fails: with `delay: 0` every typed character is processed in one synchronous batch, so the debounced location-search render can observe an intermediate substring like `q=vint` rather than the final `q=vintage+wide` once `advanceTimersByTimeAsync(350)` flushes mid-burst. The assertion is timing-dependent across runs. A non-zero `delay` makes each keystroke an independently-advanceable event, so the debounce has a stable full value to commit — the real test also wraps state changes in `act(...)` for the same reason.

### §3 — When asserting on states updated asynchronously from interaction, wrap the assertion in waitFor/findBy rather than assuming the interaction flushed synchronously.

**Simple — right**
```tsx
it("shows the waiting message once the timeout elapses", async () => {
  vi.useFakeTimers()
  render(<InsightPanel />)

  act(() => { vi.advanceTimersByTime(3500) })

  // the state update lands on the next effect/tick; waitFor re-polls
  await waitFor(() => {
    expect(screen.getByText(/still working/i)).toBeInTheDocument()
  })

  vi.useRealTimers()
})
```

**Simple — wrong** — violates: "wrap the assertion in waitFor/findBy rather than assuming the interaction flushed synchronously."
```tsx
it("shows the waiting message once the timeout elapses", async () => {
  vi.useFakeTimers()
  render(<InsightPanel />)

  act(() => { vi.advanceTimersByTime(3500) })

  // fragile: synchronous read races the effect that flips to the waiting state
  expect(screen.getByText(/still working/i)).toBeInTheDocument()

  vi.useRealTimers()
})
```
Why it fails: `vi.advanceTimersByTime(3500)` fires the timer, but the state update it triggers is scheduled on a later tick or in a `useEffect` that has not yet committed when the synchronous assertion runs. `getByText` does not retry, so it throws "unable to find an element" even though the text will appear a tick later. `waitFor`/`findBy` re-poll the DOM until the callback stops throwing, which is required whenever the rendered state changes as a side effect of a timer firing rather than synchronously inside `render`.

**Complex — right**
Mirrors the shape of `ui/src/features/insights/hooks/use-waiting-message.test.ts:29` and `quote-sent-confirmation` §1, showing a findBy-based read.
```tsx
it("surfaces the waiting prompt only after the set time", async () => {
  vi.useFakeTimers()
  render(<InsightPanel queryKey={['insight', 'sales-kpi']} />)

  act(() => { vi.advanceTimersByTime(3500) })

  // findBy* = getBy composed with waitFor: retries until the async UI lands
  expect(await screen.findByText(/still analyzing your sales/i)).toBeInTheDocument()

  vi.useRealTimers()
})
```

**Complex — wrong**
```tsx
it("surfaces the waiting prompt only after the set time", async () => {
  vi.useFakeTimers()
  render(<InsightPanel queryKey={['insight', 'sales-kpi']} />)

  act(() => { vi.advanceTimersByTime(3500) })

  // assumes the timer flush already committed the state synchronously
  expect(screen.getByText(/still analyzing your sales/i)).toBeInTheDocument()

  vi.useRealTimers()
})
```
Why it fails: the timer fires at 3500ms but the waiting-message state lives in a hook (`use-waiting-message`) that flips its flag asynchronously relative to the `act` block that advances time. Between `vi.advanceTimersByTime` and the `getByText` call there is still a pending render commit, so the registered role/text is absent and the assertion fails. Using `findByText` composes a `waitFor` around the query, which is the rule's mandated fix — same root cause as the simpler case, just operating on the project's real Insights hook flow.

### §4 — Restore real timers after each test so subsequent tests and cleanup run on real timing; never call vi.useFakeTimers without a matching teardown.

**Simple — right**
```tsx
it("clears the state after the idle timeout", () => {
  vi.useFakeTimers()
  render(<Screensaver />)
  act(() => { vi.advanceTimersByTime(IDLE_TIMEOUT_MS) })
  expect(screen.getByText(/you've been idle/i)).toBeInTheDocument()
  vi.useRealTimers()
})
```

**Simple — wrong** — violates: "Restore real timers after each test ... never call vi.useFakeTimers without a matching teardown."
```tsx
it("clears the state after the idle timeout", () => {
  vi.useFakeTimers() // <-- never restored
  render(<Screensaver />)
  act(() => { vi.advanceTimersByTime(IDLE_TIMEOUT_MS) })
  expect(screen.getByText(/you've been idle/i)).toBeInTheDocument()
  // missing vi.useRealTimers()
})
```
Why it fails: fake timers remain installed for the rest of the file. The next test's `render` + React `act` cleanup runs under a frozen clock, so `waitFor` polls never advance, `setTimeout`-based UI never appears, and the RTL auto-cleanup between tests hangs or throws timeouts. The rule requires a 1:1 pairing of `useFakeTimers` with `useRealTimers` (ideally in a `finally` / `afterEach`) so each test and the framework's teardown run on real timing.

**Complex — right**
Matches the `try/finally` restoration in `ui/src/features/products/pages/__tests__/list.test.tsx:241-242` and the explicit teardown in `quote-sent-confirmation.test.tsx:127`.
```tsx
describe("Product list search", () => {
  afterEach(() => {
    vi.clearAllTimers()
    vi.useRealTimers()
  })

  it("writes the debounced search to ?q=", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true })
    const user = userEvent.setup({ advanceTimers: vi.advanceTimersByTime })

    renderList()
    const input = screen.getByPlaceholderText(/sku, name/i)
    await user.type(input, "vintage wide")
    await act(async () => { await vi.advanceTimersByTimeAsync(350) })
    expect(screen.getByTestId("location-search").textContent).toContain("q=vintage+wide")
    // teardown runs real timers AFTER the expect, so nothing leaks to the next it()
  })
})
```

**Complex — wrong**
```tsx
describe("Product list search", () => {
  it("writes the debounced search to ?q=", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true })
    const user = userEvent.setup({ advanceTimers: (ms) => vi.advanceTimersByTime(ms) })

    renderList()
    const input = screen.getByPlaceholderText(/sku, name/i)
    await user.type(input, "vintage wide")
    await act(async () => { await vi.advanceTimersByTimeAsync(350) })
    expect(screen.getByTestId("location-search").textContent).toContain("q=vintage+wide")
    // fake timers left on; next it() in this file inherits the frozen clock
  })

  it("still renders fresh data", async () => {
    // inherits fake timers: query prefetch / waitFor never settle
    renderList()
    await waitFor(() => expect(screen.getByRole("table")).toBeInTheDocument()) // times out
  })
})
```
Why it fails: the first test leaves fake timers installed, so the second `it` inherits a frozen clock and its `waitFor`/`findBy` never advance, producing a 1000ms timeout even though the component is correct. The real codebase guards against exactly this leak — `list.test.tsx:241-242` restores in `finally`, `use-idle-timer.test.ts` and `screensaver` tests pair each `useFakeTimers` with `useRealTimers` (often via `afterEach`) so user-event and RTL cleanup run on real timing between tests.
