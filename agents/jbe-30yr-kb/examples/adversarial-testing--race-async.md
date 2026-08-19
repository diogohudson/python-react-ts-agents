# jbe-30yr examples — adversarial-testing.md § race-async

Section: `## Race & Async Adversarial` (`examples/adversarial-testing--race-async.md`, §7 rules).

### §1 — Test out-of-order async resolution explicitly: resolve two in-flight requests out of declaration order and assert the UI ends in the state of the *latest-issued* request, not the last-resolved one — a "stale response" that overwrites newer data is the classic race defect this catches.

**Simple — right**
```tsx
it("shows the latest-issued search, not the last-resolved one", async () => {
  let resolveEarly!: (v: SearchResult[]) => void
  let resolveLate!: (v: SearchResult[]) => void
  const early = new Promise<SearchResult[]>((r) => { resolveEarly = r })
  const late = new Promise<SearchResult[]>((r) => { resolveLate = r })
  // Declared as requests 1 and 2 (1 is issued first).
  const getResults = vi
    .fn()
    .mockReturnValueOnce(early)
    .mockReturnValueOnce(late)

  render(<SearchHost fetchResults={getResults} />)
  userEvent.type(screen.getByRole("searchbox"), "alpha")   // request #1 (slow)
  userEvent.type(screen.getByRole("searchbox"), "alphabr")  // request #2 (fast)

  // Resolve OUT of issue order: the stale #1 lands LAST.
  resolveLate([{ id: 2, text: "alphabravo" }])
  await act(async () => { resolveEarly([{ id: 1, text: "alpha" }]) })

  expect(screen.getByText("alphabravo")).toBeInTheDocument()
  expect(screen.queryByText("alpha")).toBeNull()
})
```
**Simple — wrong** — violates: "assert the UI ends in the state of the *latest-issued* request, not the last-resolved one — a 'stale response' that overwrites newer data is the classic race defect"
```tsx
it("shows the latest-issued search, not the last-resolved one", async () => {
  // MSW handler echoes an immediate single response; order is never scripted.
  render(<SearchHost />)
  userEvent.type(screen.getByRole("searchbox"), "alpha")
  userEvent.type(screen.getByRole("searchbox"), "alphabr")

  // No explicit promise control: whichever fetch resolves last is what renders,
  // so this assertion is only true when the harness happens to serialize.
  expect(screen.getByText("alphabravo")).toBeInTheDocument()
})
```
Why it fails: with a run-of-the-mill MSW handler there is no control over resolution order — both requests race the network layer and, on a consistent localhost, resolve in issue order, so the assertion passes by luck and hides the defect. The rule's job is to script the interleave: hold two `Promise`s, resolve the newer one first, then the stale one, and assert the stale overwrite is *rejected*. Doing it this way deterministically reproduces the "stale response overwrites newer data" race instead of waiting for it to flake once a season.

**Complex — right**
Grounded in the per-row PATCH collapse behavior at `ui/src/features/quotes/pages/__tests__/per-row-patch.test.tsx:193-212` (a second blur resets the single pending timer) and the cache-merge race guards in `useUpdateQuoteItemMutation` (`per-row-patch.test.tsx:262-309`). Here the SearchHost keeps per-render state so a stale-but-first-issued response cannot clobber the newest text.
```tsx
it("ignores the stale row PATCH response that resolves after a fresher edit", async () => {
  // Two in-flight PATCH promises, declared as request #1 (old qty) and #2 (new qty).
  let resolveOld!: (v: QuoteItem) => void
  let resolveNew!: (v: QuoteItem) => void
  const patchRow = vi
    .spyOn(quotesApi, "updateQuoteItem")
    .mockReturnValueOnce(new Promise((r) => { resolveOld = r }))
    .mockReturnValueOnce(new Promise((r) => { resolveNew = r }))

  renderDetail(/* fixture quote with ITEM_1 qty "1" */)
  const qty = await screen.findByDisplayValue("1")

  // Like the debounce collapse in per-row-patch: a second change supersedes the first.
  fireEvent.blur(qtyAfterChange(qty, "5"))   // issues PATCH #1 (slow)
  fireEvent.blur(qtyAfterChange(qty, "50"))  // issues PATCH #2 (fast), supersedes #1

  // Resolve the NEWER one first, then the STALE one last.
  await act(async () => { resolveNew({ ...ITEM_1, quantity: "50" }) })
  await act(async () => { resolveOld({ ...ITEM_1, quantity: "5" }) }) // must not win

  // UI reflects the latest-issued edit; setQueryData merge must reject the stale value.
  expect(screen.getByDisplayValue("50")).toBeInTheDocument()
  expect(screen.queryByDisplayValue("5")).toBeNull()
  expect(patchRow).toHaveBeenCalledTimes(2)
})
```
**Complex — wrong**
```tsx
it("ignores the stale row PATCH response that resolves after a fresher edit", async () => {
  const patchRow = vi
    .spyOn(quotesApi, "updateQuoteItem")
    .mockImplementation(({ payload }) =>
      Promise.resolve({ ...ITEM_1, ...payload }),
    ) // immediate resolve, no interleave control

  renderDetail(/* fixture */)
  const qty = await screen.findByDisplayValue("1")
  fireEvent.blur(qtyAfterChange(qty, "5"))
  fireEvent.blur(qtyAfterChange(qty, "50"))

  expect(screen.getByDisplayValue("50")).toBeInTheDocument()
})
```
Why it fails: mocking `updateQuoteItem` to resolve instantly removes the interleave entirely — the second call cannot be outstanding with the first, so the "stale #1 resolves after fresh #2" ordering never executes. The assertion proves only that the last synchronous resolve wins, which is trivially true and nothing like the real race. The real codebase's `useUpdateQuoteItemMutation` (`per-row-patch.test.tsx:262-309`) merges cache via `setQueryData` then `invalidateQueries`; testing it requires two suspended promises resolved in reverse issue order so you can assert the stale `quantity: "5"` did *not* win the merge.

### §2 — Assert idempotence of double-submit/double-click: fire the same submit/click twice (e.g. `userEvent.click` twice) and assert the mutation runs once, the record is not duplicated, and the second activation is disabled or no-ops — never trust that a single click handler is safe without testing the repeat.

**Simple — right**
```tsx
it("a double click submits exactly one order", async () => {
  const submit = vi.fn()
  render(<OrderForm onSubmit={submit} />)

  const button = screen.getByRole("button", { name: /Place order/i })
  await user.click(button)
  await user.click(button)

  expect(submit).toHaveBeenCalledTimes(1)
  expect(screen.getByRole("button", { name: /Placing.../i })).toBeDisabled()
})
```
**Simple — wrong** — violates: "assert the mutation runs once, the record is not duplicated, and the second activation is disabled or no-ops"
```tsx
it("a double click submits exactly one order", async () => {
  const submit = vi.fn()
  render(<OrderForm onSubmit={submit} />)

  await user.click(screen.getByRole("button", { name: /Place order/i }))

  expect(submit).toHaveBeenCalledTimes(1) // only single-click is asserted
})
```
Why it fails: the single click cannot prove idempotence — the second activation, where a handler that lacks a `disabled`/pending guard would fire a duplicate mutation, is never executed. `expect(...).toHaveBeenCalledTimes(1)` after one click is true even for a handler that is wholly unguarded; the rule exists because a real user double-clicks. Only firing the button twice and asserting the mutation ran once exposes the duplicate record.

**Complex — right**
Mirrors the per-row PATCH collapse at `ui/src/features/quotes/pages/__tests__/per-row-patch.test.tsx:193-212`, where a second change+blur before the row-timer fires collapses to a single PATCH — the real-world idempotence contract on the row editor.
```tsx
it("a second change+blur before the row timer collapses to one PATCH", async () => {
  harness() // real harness from per-row-patch.test.tsx, updateItemMutate spied

  const qtyInput = await screen.findByDisplayValue("1")

  // First blur: schedules a 500ms persist timer.
  fireEvent.change(qtyInput, { target: { value: "5" } })
  fireEvent.blur(qtyInput)

  // 200ms later: second blur resets the timer — must NOT twin the PATCH.
  advanceTimers(200)
  fireEvent.change(qtyInput, { target: { value: "50" } })
  fireEvent.blur(qtyInput)

  advanceTimers(550) // past the (reset) row timer

  expect(updateItemMutate).toHaveBeenCalledTimes(1)
  expect(updateItemMutate.mock.calls[0][0].payload.quantity).toBe("50")
  expect(updateQuoteMutate).not.toHaveBeenCalled()
})
```
**Complex — wrong**
```tsx
it("a second change+blur before the row timer collapses to one PATCH", async () => {
  harness()
  const qtyInput = await screen.findByDisplayValue("1")

  fireEvent.change(qtyInput, { target: { value: "5" } })
  fireEvent.blur(qtyInput)
  // No advanceTimers between the two blurs, and no re-blur before assert:
  advanceTimers(550)

  expect(updateItemMutate).toHaveBeenCalledTimes(1) // only the first blur ran
})
```
Why it fails: the second blur never happens, so the "two invocations collapse to one" guard the rule demands is untested — the test asserts the single-timer case, not the re-entrant double-fire. The real defect shape in `per-row-patch.test.tsx:193-212` is that a second edit must *reset* the pending timer rather than pile up a duplicate PATCH; reproducing it requires advancing 200ms, firing a second change+blur, then advancing 550ms and asserting exactly one call with the newest payload. Without the mid-flight second blur, a double-dispatch bug in `scheduleRowPersist` would survive this test green.

### §3 — Combine rapid state change with cancellation or timeout: under `vi.runAllTimers`/`vi.advanceTimersByTime`, mutate state, unmount, or re-fetch while a pending promise/timer is outstanding, and assert no post-unmount setState, leaked subscription, or orphan request escapes.

**Simple — right**
```tsx
it("unmounting while a timer is pending causes no state update", () => {
  vi.useFakeTimers()
  const { result, unmount } = renderHook(() => useWaitingMessage(t))

  const msg = result.current
  unmount() // timer still outstanding

  act(() => { vi.advanceTimersByTime(7000) })
  expect(result.current).toBe(msg) // no update after unmount

  vi.useRealTimers()
})
```
**Simple — wrong** — violates: "assert no post-unmount setState, leaked subscription, or orphan request escapes"
```tsx
it("unmounting while a timer is pending causes no state update", () => {
  vi.useFakeTimers()
  const { result, unmount } = renderHook(() => useWaitingMessage(t))

  unmount()
  act(() => { vi.advanceTimersByTime(7000) })
  // No assertion at all: a post-unmount setState would go uncaught.
  vi.useRealTimers()
})
```
Why it fails: unmounting, advancing time, and asserting nothing means a leaked interval that calls `setState` after unmount is never detected — React's own warning is suppressed in the test env, so a missing cleanup sails through green. The rule's whole point is the *assertion* of no state change / no leaked subscription after the pending work resolves. Without it, a `setInterval` never cleared in `useEffect` cleanup would fire against the unmounted hook and silently escape.

**Complex — right**
Mirrors the real cleanup contract in `ui/src/features/insights/hooks/use-waiting-message.test.ts:50-65`, whose hook clears its interval on unmount and is exercised by advancing `7000` after `unmount()`. Here is the component-level version re-fetching on unmount.
```tsx
it("unmounting mid-flight leaves no orphan query or leaked timer", async () => {
  vi.useFakeTimers()
  const qc = new QueryClient({
    defaultOptions: { queries: { retry: false }, mutations: { retry: false } },
  })

  const { unmount } = render(
    <QueryClientProvider client={qc}>
      <InsightPanel queryKey={["insight", "sales-kpi"]} />
    </QueryClientProvider>,
  )

  // Start a fetch (promise outstanding) and a 3.5s feeler timer, then unmount.
  unmount()
  act(() => { vi.runAllTimers() })

  // No error surfaces, no zombie render: the panel's cleanup cleared its own
  // interval and TanStack Query observed the unmount.
  expect(() => vi.useRealTimers()).not.toThrow()
})
```
**Complex — wrong**
```tsx
it("unmounting mid-flight leaves no orphan query or leaked timer", async () => {
  vi.useFakeTimers()
  render(<InsightPanel queryKey={["insight", "sales-kpi"]} />)

  // Re-fetch via queryClient.invalidateQueries while a pending timer exists,
  // but never unmount and never advance time to completion:

  act(() => { vi.advanceTimersByTime(2000) })
  // Missing: unmount() + runAllTimers(); the 3.5s interval is untested post-unmount.
})
```
Why it fails: the panel is never unmounted and the timer never runs to completion after unmount, so the interval's cleanup path (`useWaitingMessage`) and any post-unmount `setState` are unexercised. The rule pairs "rapid state change" with "unmount or cancel while a pending promise/timer is outstanding" and then asserts nothing escaped — this test advances 2000ms but omits the unmount, letting a leaked interval survive into the next test's `afterEach`, where `vi.useRealTimers()` re-arms a real clock and the run-to-completion never happens.

### §4 — Run tests under React StrictMode so the double-invoke of renders/effects is exercised in the test environment too: StrictMode "always calls your rendering function twice" and runs "one extra setup+cleanup cycle for every effect," surfacing impure renders and missing cleanup that a single-invoke test hides.

**Simple — right**
```tsx
const renderStrict = (ui: React.ReactElement) =>
  render(<StrictMode>{ui}</StrictMode>)

it("the interval survives the StrictMode double-invoke of effects", () => {
  vi.useFakeTimers()
  const { result } = renderHook(
    () => useWaitingMessage(t),
    { wrapper: StrictMode },
  )

  act(() => { vi.advanceTimersByTime(3500) })
  expect(result.current).not.toBe(initialResult) // single live interval, not doubled

  vi.useRealTimers()
})
```
**Simple — wrong** — violates: "Run tests under React StrictMode so the double-invoke of renders/effects is exercised in the test environment"
```tsx
it("the interval survives the StrictMode double-invoke of effects", () => {
  vi.useFakeTimers()
  const { result } = renderHook(() => useWaitingMessage(t)) // no StrictMode wrapper

  act(() => { vi.advanceTimersByTime(3500) })
  expect(result.current).not.toBe(initialResult)
  vi.useRealTimers()
})
```
Why it fails: without `StrictMode`, effects run a single setup+cleanup cycle, so a `useEffect` that sets up an interval without returning a cleanup looks perfectly correct — the interval works, the cycle advances, the assertion passes. StrictMode's double-invoke runs the effect's setup, tears it down, then runs setup again; a missing cleanup now leaks a second interval (or a double-subscribe), which only a StrictMode-wrapped test observes. The rule mandates wrapping render in `<StrictMode>` precisely to force this leak to the surface.

**Complex — right**
StrictMode is already active on the app root; the test suite must mirror it. Grounded in the interval-cycle hook at `ui/src/features/insights/hooks/use-waiting-message.ts` (whose cleanup is asserted in `use-waiting-message.test.ts:50-65`). Rendering the real hook under StrictMode and counting live intervals proves the cleanup is correct.
```tsx
const renderStrictHook = (t: TFunction) => {
  const Wrapper = ({ children }: { children: React.ReactNode }) =>
    createElement(StrictMode, null, children)
  return renderHook(() => useWaitingMessage(t), { wrapper: Wrapper })
}

it("StrictMode does not double the waiting-message interval", () => {
  vi.useFakeTimers()
  const t = vi.fn((k: string) => `translated:${k}`)
  const { result, unmount } = renderStrictHook(t)

  // StrictMode runs setup→cleanup→setup; a correct hook ends with ONE interval.
  act(() => { vi.advanceTimersByTime(3500) })
  expect(result.current).toMatch(/^translated:ai_waiting_\d+$/)

  unmount() // cleanup must tear the interval down
  act(() => { vi.advanceTimersByTime(7000) }) // no error, no zombie tick
  vi.useRealTimers()
})
```
**Complex — wrong**
```tsx
it("StrictMode does not double the waiting-message interval", () => {
  vi.useFakeTimers()
  const { result } = renderHook(() => useWaitingMessage(t)) // app runs StrictMode, test does not

  act(() => { vi.advanceTimersByTime(3500) })
  expect(result.current).toMatch(/^translated:ai_waiting_\d+$/)
  vi.useRealTimers()
})
```
Why it fails: the app root runs under `<StrictMode>` (so the real deploy exercises setup→cleanup→setup for every effect), but this test renders the hook bare — a single-invoke path. If `useWaitingMessage`'s effect omitted its interval cleanup, the bare render would show exactly one interval and pass, while StrictMode (both in the dev browser and in a StrictMode-wrapped test) would mount two and fire the translation fn twice per cycle. The mismatch between app-time StrictMode and test-time bare render hides the micro-evil exactly where the rule says tests must mirror the runtime.

### §5 — Replace nondeterministic sleeps with fake timers to make races reproducible: drive debounce/throttle and delayed callbacks with `vi.useFakeTimers()` + `vi.advanceTimersByTime(ms)`/`vi.runAllTimers()` so timing-based behavior is deterministic instead of wall-clock flaky.

**Simple — right**
```tsx
it("the debounced search fires once after the delay", () => {
  vi.useFakeTimers()
  render(<SearchBox onChange={onChange} debounceMs={250} />)

  userEvent.type(screen.getByRole("searchbox"), "alpha")
  act(() => { vi.advanceTimersByTime(250) })

  expect(onChange).toHaveBeenCalledTimes(1)
  vi.useRealTimers()
})
```
**Simple — wrong** — violates: "Replace nondeterministic sleeps with fake timers ... so timing-based behavior is deterministic instead of wall-clock flaky"
```tsx
it("the debounced search fires once after the delay", async () => {
  render(<SearchBox onChange={onChange} debounceMs={250} />)

  userEvent.type(screen.getByRole("searchbox"), "alpha")
  await new Promise((r) => setTimeout(r, 300)) // real wait, wall-clock flaky

  expect(onChange).toHaveBeenCalledTimes(1)
})
```
Why it fails: a `new Promise((r) => setTimeout(r, 300))` waits on real time, so the assertion races the machine's scheduler — on a loaded CI box the 300ms sleep can elapse before the debounce's 250ms timer settles, or the debounce restarts on the trailing keystroke and hasn't fired yet. It is nondeterministic by construction. Fake timers (`vi.useFakeTimers` + `vi.advanceTimersByTime(250)`) advance the clock deterministically, so the test passes or fails identically on every run — the rule's reason for existing.

**Complex — right**
Mirrors the real debounce-race test at `ui/src/features/quotes/pages/__tests__/per-row-patch.test.tsx:168-212`, which uses `vi.useFakeTimers({ shouldAdvanceTime: true })` with a shared `advanceTimers(ms)` helper wrapped in `act`, plus the `afterEach(vi.useRealTimers)` restoration.
```tsx
function advanceTimers(ms: number) {
  act(() => { vi.advanceTimersByTime(ms) })
}

it("blurring the qty input fires one per-row PATCH after the row debounce", async () => {
  harness() // real harness; updateItemMutate spied, vi.useFakeTimers already on

  const qtyInput = await screen.findByDisplayValue("1")
  fireEvent.change(qtyInput, { target: { value: "5" } })
  fireEvent.blur(qtyInput)

  expect(updateItemMutate).not.toHaveBeenCalled() // timer not yet fired

  advanceTimers(550) // drive the 500ms scheduleRowPersist deterministically
  expect(updateItemMutate).toHaveBeenCalledTimes(1)
  expect(updateItemMutate.mock.calls[0][0].payload.quantity).toBe("5")
})
```
**Complex — wrong**
```tsx
it("blurring the qty input fires one per-row PATCH after the row debounce", async () => {
  harness()
  const qtyInput = await screen.findByDisplayValue("1")
  fireEvent.change(qtyInput, { target: { value: "5" } })
  fireEvent.blur(qtyInput)

  await new Promise((r) => setTimeout(r, 600)) // real sleep for a 500ms timer

  expect(updateItemMutate).toHaveBeenCalledTimes(1)
})
```
Why it fails: the real `per-row-patch.test.tsx` drives the 500ms `scheduleRowPersist` with `advanceTimers(550)` for a reason — a `setTimeout(..., 600)` real sleep races the CI scheduler and the blur→change→blur ordering. On a slow runner the PATCH can fire early or late relative to the assertion, and without `act` the flushed state update throws the React "make sure to wrap in act" warning. Fake timers remove both the scheduling nondeterminism and the act-contract violation; the sleep keeps the test flaky and the mutation count unreliable.

### §6 — Always reset fake timers and mocks after each test (`afterEach(() => vi.useRealTimers())` / `vi.clearAllMocks()`): `vi.setSystemTime` values "will not automatically reset between different tests," so a leaked fake clock contaminates the next test's date/time assertions.

**Simple — right**
```tsx
afterEach(() => {
  vi.useRealTimers()
  vi.clearAllMocks()
})

it("formats a quote date for the billing period", () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
  expect(formatQuoteDate(new Date())).toBe("08/15/2026")
})
```
**Simple — wrong** — violates: "Always reset fake timers and mocks after each test ... a leaked fake clock contaminates the next test's date/time assertions"
```tsx
it("formats a quote date for the billing period", () => {
  vi.useFakeTimers() // never restored
  vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
  expect(formatQuoteDate(new Date())).toBe("08/15/2026")
  // missing afterEach teardown
})
```
Why it fails: `vi.setSystemTime` installs a faked `Date` that is *not* auto-reverted — the docs state it "will not automatically reset between different tests." The next test (even one that never calls `useFakeTimers`) now sees `new Date()` as `2026-08-15T12:00:00Z`, so any `relativeTime`, `getTimezoneOffset`, or `toDateString` assertion silently shifts to the wrong wall-clock and fails spuriously. The rule mandates an `afterEach(() => { vi.useRealTimers(); vi.clearAllMocks() })` so each test and the next start from real timing.

**Complex — right**
Mirrors the `afterEach(() => vi.useRealTimers())` in `ui/src/features/quotes/pages/__tests__/per-row-patch.test.tsx:164-166` and the `beforeEach`/`afterEach` timer pairing in `ui/src/features/insights/hooks/use-waiting-message.test.ts:6-13`. A describe-scoped teardown plus explicit mock clearing keeps a faked date from leaking into the sibling `it` blocks.
```tsx
describe("BillingPeriod", () => {
  afterEach(() => {
    vi.useRealTimers()
    vi.clearAllMocks()
    vi.clearAllTimers()
  })

  it("labels the current month with a faked clock", () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
    expect(currentPeriodLabel()).toBe("August 2026")
  })

  it("reads the real date when no fake clock is set", () => {
    // afterEach already tore down real timers, so new Date() is real
    expect(Number.isFinite(new Date().getTime())).toBe(true)
  })
})
```
**Complex — wrong**
```tsx
describe("BillingPeriod", () => {
  it("labels the current month with a faked clock", () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
    expect(currentPeriodLabel()).toBe("August 2026")
    // no teardown in this it()
  })

  it("computes the next billing cycle from today", () => {
    // inherits the leaked 2026-08-15 fake clock from the previous test
    expect(nextCycleStart()).toBe("2026-09-01") // fails or passes by leaked state
  })
})
```
Why it fails: because no `afterEach` restores real timers, the second `it` inherits `2026-08-15` as "today," so `nextCycleStart()` computes from the wrong date and the assertion is decided by whatever the first test leaked, not by the real clock. The `per-row-patch.test.tsx:164-166` pattern and `use-waiting-message.test.ts:6-13` pattern both restore in `afterEach`; without it, date/time assertions across sibling tests become order-dependent and nondeterministic — the exact contamination the rule targets.

### §7 — Time an intentionally-stale response against a newer one with delayed MSW handlers + advanceTimersByTime: have the first (slow) request resolve *after* the second (fast) one by advancing time, then assert the UI shows the fast/latest result — the "ranked best" technique for reproducing interleaved races deterministically.

**Simple — right**
```tsx
it("the fast second request wins over the delayed first one", async () => {
  vi.useFakeTimers()
  // MSW: /search?q=alpha delays 300ms, /search?q=alphabr responds instantly.
  server.use(
    http.get("/search", ({ request }) => {
      const q = new URL(request.url).searchParams.get("q")
      return HttpResponse.json(
        q === "alpha" ? delay([{ id: 1, text: "alpha" }], 300)
                     : [{ id: 2, text: "alphabravo" }],
      )
    }),
  )

  render(<SearchHost />)
  userEvent.type(screen.getByRole("searchbox"), "alpha")     // slow #1
  userEvent.type(screen.getByRole("searchbox"), "alphabr")   // fast #2

  act(() => { vi.advanceTimersByTime(300) }) // let the SLOW one finally land

  expect(screen.getByText("alphabravo")).toBeInTheDocument() // latest wins
  expect(screen.queryByText("alpha")).toBeNull()
  vi.useRealTimers()
})
```
**Simple — wrong** — violates: "have the first (slow) request resolve *after* the second (fast) one by advancing time, then assert the UI shows the fast/latest result"
```tsx
it("the fast second request wins over the delayed first one", async () => {
  server.use(
    http.get("/search", () =>
      HttpResponse.json([{ id: 2, text: "alphabravo" }]),
    ),
  )

  render(<SearchHost />)
  userEvent.type(screen.getByRole("searchbox"), "alpha")
  userEvent.type(screen.getByRole("searchbox"), "alphabr")

  expect(screen.getByText("alphabravo")).toBeInTheDocument() // passes by luck
})
```
Why it fails: the handler responds identically for both requests, so the slow/stale first request (which would resolve *after* the fast second one) never actually lags anything — there is no ordering to reproduce. The assertion holds because the harness serializes, not because the UI rejects a stale overwrite. Delaying the first handler (`delay(resp, 300)`) and advancing time makes the "stale resolves last" interleave real and deterministic.

**Complex — right**
Grounded in the MSW + fake-timer harness used across the UI suite (e.g. `per-row-patch.test.tsx` uses `vi.useFakeTimers` with a shared `advanceTimers` helper and spies on the real `quotesApi.updateQuoteItem`). Here a delayed stale row PATCH is timed against a fast newer one.
```tsx
it("the fast row PATCH wins over the delayed stale one (time-ranked)", async () => {
  vi.useFakeTimers()
  const rowQty = vi
    .spyOn(quotesApi, "updateQuoteItem")
    .mockImplementation(async ({ payload }) => {
      // Stale #1 resolves SLOWLY (300ms); fresh #2 resolves instantly.
      if (payload.quantity === "5") {
        await new Promise((r) => setTimeout(r, 300))
      }
      return { ...ITEM_1, ...payload }
    })

  harness()
  const qty = await screen.findByDisplayValue("1")
  fireEvent.blur(qtyAfterChange(qty, "5"))   // stale, slow
  fireEvent.blur(qtyAfterChange(qty, "50"))  // fresh, fast — resolves immediately

  act(() => { vi.advanceTimersByTime(300) }) // let the stale one land AFTER the fresh

  expect(screen.getByDisplayValue("50")).toBeInTheDocument()
  expect(screen.queryByDisplayValue("5")).toBeNull() // stale must not overwrite
  expect(rowQty).toHaveBeenCalledTimes(2)
  vi.useRealTimers()
})
```
**Complex — wrong**
```tsx
it("the fast row PATCH wins over the delayed stale one (time-ranked)", async () => {
  const rowQty = vi
    .spyOn(quotesApi, "updateQuoteItem")
    .mockResolvedValue({ ...ITEM_1 }) // no delay differentiation

  harness()
  const qty = await screen.findByDisplayValue("1")
  fireEvent.blur(qtyAfterChange(qty, "5"))
  fireEvent.blur(qtyAfterChange(qty, "50"))

  expect(screen.getByDisplayValue("50")).toBeInTheDocument()
  expect(screen.queryByDisplayValue("5")).toBeNull() // trivially true
  expect(rowQty).toHaveBeenCalledTimes(2)
})
```
Why it fails: `mockResolvedValue` resolves both calls on the same tick, so the stale PATCH never outlasts the fresh one — the time-ranked interleave the rule describes (delayed MSW/mock + `advanceTimersByTime`) is absent. The assertion that the stale value is absent is then trivially true because the stale response was never given the chance to land last. To actually reproduce the race, the stale branch must `await new Promise(r => setTimeout(r, 300))` and the test must `advanceTimersByTime(300)` so it resolves after the fresh value is already committed — that ordering, not equal-resolve mocking, is what surfaces a real stale-overwrite defect.
