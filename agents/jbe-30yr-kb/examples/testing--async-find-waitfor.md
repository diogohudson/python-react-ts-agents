# jbe-30yr examples — testing.md § async-find-waitfor

The section heading in the KB is **"## Async propagation — findBy and waitFor"** (§1..§5). It governs awaiting asynchronously-appearing UI in the Quotery React/Vitest suite. Example file grounded in real tests at `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui` (cited file:line references the real sources).

---

### §1 — Use findBy* queries when an element should appear asynchronously, since findBy is getBy composed with waitFor.

**Simple — right**
```ts
// A row appears only after an async query resolves. findBy* retries under the hood
// (getBy composed with waitFor) so we await the element turning up.
const { container } = render(<QuoteList />)
expect(await screen.findByText("Q-2026-0001")).toBeInTheDocument()
```

**Simple — wrong** — violates: "Use findBy* queries when an element should appear asynchronously"
```ts
const { container } = render(<QuoteList />)
// getBy runs once, synchronously — the async row is not there yet on first paint.
expect(screen.getByText("Q-2026-0001")).toBeInTheDocument() // throws: element not found immediately
```
Why it fails: `getBy*` does not wait; it queries the DOM once and throws the moment the element is absent. Because the row renders only after the query resolves, the first synchronous call runs before the update lands, so the assertion throws immediately even though the element will appear a tick later. `findBy*` exists precisely because it composes `getBy` with an internal `waitFor` retry loop — the §1 rule is that anything appearing asynchronously MUST be awaited through `findBy`.

**Complex — right**
```ts
// Real Quotery test (src/features/clients/components/recent-activity.test.tsx:58-60) —
// one awaited findBy to let the row land, then the already-rendered siblings via sync getBy.
vi.mocked(api.getClientRecentActivity).mockResolvedValue([activityRows])
render(wrap(<RecentActivity clientId="abc" />))
expect(await screen.findByText("Q-2026-0001")).toBeInTheDocument() // async: await findBy
expect(screen.getByText("DN-2026-0001")).toBeInTheDocument()        // now present: sync getBy
expect(screen.getByText("RN-2026-0001")).toBeInTheDocument()
```
`findByText("Q-2026-0001")` retries until the async `getClientRecentActivity` promise resolves and the row renders; once that settles, the sibling `getByText` calls are safe because the whole list renders in the same commit — mirroring §1 (async → findBy) and the §3 companion rule (don't split the awaited marker from the synchronous siblings across unbounded races).

**Complex — wrong**
```ts
// Real failure mode if a test writer flips to sync getBy for the async row.
render(wrap(<RecentActivity clientId="abc" />))
expect(screen.getByText("Q-2026-0001")).toBeInTheDocument() // called before the promise resolves
expect(screen.getByText("DN-2026-0001")).toBeInTheDocument()
```
Why it fails: `api.getClientRecentActivity` is `mockResolvedValue` — a microtask. The synchronous `getByText("Q-2026-0001")` on the line right after `render` runs before React has flushed the resolved query state, so the row is not yet in the DOM and the assertion throws. Replacing that one call with `await screen.findByText(...)` (real file:line 58) retries through the resolution and lets the whole assertion block proceed — the §1 sin is not awaiting what is inherently asynchronous.

---

### §2 — Write waitFor callbacks so they throw on failure (e.g. throw or expect.assertions), because only a throwing callback is retried.

**Simple — right**
```ts
// A waitFor callback is retried until its expectation passes or the timeout hits.
// An assertion that fails throws, which is the signal waitFor retries on.
await waitFor(() => {
  expect(logSpy).toHaveBeenCalledWith("synced") // throws while false → waitFor retries
})
```

**Simple — wrong** — violates: "Write waitFor callbacks so they throw on failure"
```ts
// A callback with no throwing assertion is only ever evaluated once; waitFor sees success
// on the first pass and stops, even though the condition has not happened yet.
await waitFor(() => {
  if (logSpy.mock.calls.length > 0) {
    expect(logSpy).toHaveBeenCalledWith("synced")
  }
  // when calls.length === 0, nothing throws → waitFor considers it done
})
```
Why it fails: `waitFor` retries **only while the callback throws**. The §2 rule is that the callback must actively reject on failure. Guarding the assertion with an `if` that silently skips it means the first invocation runs with zero recorded calls, nothing throws, and `waitFor` resolves immediately — before the async side effect ever fires. The comment is a dead branch; waitFor never reactivates because there is no throwing path. Write the assertion unconditionally so a false condition surfaces as a thrown assertion that the loop retries.

**Complex — right**
```ts
// Real Quotery pattern (src/app/layout/compliance-banner.test.tsx:144-148) —
// waitFor wraps a throwing getBy + assertion until the banner appears.
await waitFor(() => {
  expect(
    screen.getByTestId("pci-compliance-banner"), // getBy throws "not found" while absent → retried
  ).toBeInTheDocument()
})
```
`getByTestId` throws a "TestingLibraryElementError" every poll while the banner has not rendered; that throw is exactly what lets `waitFor` keep polling until the async `apiGetMock` resolves and mounts the banner. The observation is side-effect free and the only way it fails is by throwing, satisfying §2's "callback throws on failure."

**Complex — wrong**
```ts
// Real anti-pattern: a waitFor callback that swallowed failures would `pass` early.
await waitFor(() => {
  const banner = screen.queryByTestId("pci-compliance-banner") // null does NOT throw
  expect(banner).toBeTruthy() // no — if written as a truthiness dump of a nullable
})
```
Why it fails: if a test author writes the callback to read `queryByTestId` and only assert when truthy (or forgets to assert at all), the first poll finds `null`, the callback body completes without throwing, and `waitFor` resolves on iteration one — the banner may still be missing. The throwing form (`getByTestId` inside `expect`), real file:line 145, keeps the retry alive. §2 is about making the callback's failure mode a throw, not a silent no-op.

---

### §3 — Keep async assertions inside a single waitFor rather than splitting state assertions across the callback and after it, so the outer call cannot race the update.

**Simple — right**
```ts
// Both the "became visible" and the "has the new value" assertions live inside ONE waitFor,
// so the whole assertion block is retried atomically until the update lands.
await waitFor(() => {
  expect(screen.getByRole("status")).toBeVisible()
  expect(badgeSpy).toHaveBeenCalledWith(3)
})
```

**Simple — wrong** — violates: "Keep async assertions inside a single waitFor"
```ts
// The value assertion sits AFTER waitFor (outside it) — it races the update that
// waitFor was only waiting on long enough to satisfy the first assertion.
await waitFor(() => {
  expect(screen.getByRole("status")).toBeVisible()
})
// waitFor returned as soon as the status became visible; the count may still be stale here.
expect(badgeSpy).toHaveBeenCalledWith(3) // can fail: outer assertion races the state update
```
Why it fails: `waitFor` polls until the *callback* stops throwing and then returns immediately — it does not wait for anything else. Splitting the second assertion outside the callback lets it run the instant the status is visible, before the count update has propagated, so it can observe a transient value and flake. Keeping both inside the single `waitFor` callback (the §3 rule) makes the retry cover both conditions together, so the outer code never runs until both hold.

**Complex — right**
```ts
// Real Quotery pattern (src/app/layout/compliance-banner.test.tsx:180) — the mock-call
// assertion lives INSIDE waitFor, and the state read happens after the update is settled.
await waitFor(() => expect(apiGetMock).toHaveBeenCalled()) // both async wait + call asserted together
await act(async () => {}) // flush the resolved state that the call triggered
expect(screen.queryByTestId("pci-compliance-banner")).not.toBeInTheDocument()
```
The assertion that the API ran and the consequent query-result flush are sequenced so no assertion races a still-in-flight update: `waitFor` holds the call assertion, `act` drains the microtask queue the call resolved, and only then does the final presence check read state — matching §3's "don't let the outer assertion race the update."

**Complex — wrong**
```ts
// Real anti-pattern: reading the persisted state immediately after waitFor without draining.
await waitFor(() => expect(apiGetMock).toHaveBeenCalled())
expect(screen.queryByTestId("pci-compliance-banner")).not.toBeInTheDocument()
// The call has fired but React has not yet committed the null-state render; the element
// may still be mounted for a frame → false negative on `not.toBeInTheDocument()`.
```
Why it fails: `toHaveBeenCalled` fires the moment the promise is invoked, not when its resolved state has been flushed to the DOM. The next line reads the component one render ahead of the update — the banner can still be present → the assertion fluctuates. Fold the drain (`act`) inside the awaited region (real file:line 181) so the state assertion no longer races the update, exactly the §3 concern.

---

### §4 — Rely on waitFor defaults of 50ms interval and 1000ms timeout, overriding only when a slower or faster poll is genuinely required.

**Simple — right**
```ts
// Defaults: 50ms interval, 1000ms timeout. No override — the standard poll handles the
// normal async query-propagation window.
await waitFor(() => {
  expect(screen.getByText("Synced")).toBeInTheDocument()
})
```

**Simple — wrong** — violates: "Rely on waitFor defaults ... overriding only when a slower or faster poll is genuinely required"
```ts
// An unrelated override to the default (e.g. globally slowing every poll) hides lateness
// and adds wall-clock cost to every test in the suite.
await waitFor(
  () => expect(screen.getByText("Synced")).toBeInTheDocument(),
  { interval: 5, timeout: 10000 }, // 5ms poll / 10s cap — overrides for no stated reason
)
```
Why it fails: §4 says the 50ms/1000ms defaults exist exactly because they match normal async UI propagation and keep the suite fast. Lowering `interval` to 5ms just burns CPU spinning; raising `timeout` to 10s extends how long a genuinely failing test hangs before it errors. Both are override noise — there is no requirement being served, so the override is the violation. Only sub-50ms or genuinely slower external waits (long uploads, deferred API) justify touching these, and each override should be per-call and intentional.

**Complex — right**
```ts
// Real Quotery pattern (src/app/layout/compliance-banner.test.tsx:144) — relies on waitFor
// defaults; the async apiGetMock + mount resolves comfortably inside the 1000ms window.
await waitFor(() => {
  expect(screen.getByTestId("pci-compliance-banner")).toBeInTheDocument()
})
```
The banner mounts after `apiGetMock.mockResolvedValueOnce(...)` resolves — a standard promise flush well within the default 50ms/1000ms poll. No overrides are added because nothing here is unusually slow; the real test (file:line 144) honors the §4 default and keeps the run fast.

**Complex — wrong**
```ts
// Real anti-pattern: giving waitFor a blanket longer timeout to mask a slow/flaky branch.
await waitFor(
  () => expect(screen.getByTestId("pci-compliance-banner")).toBeInTheDocument(),
  { timeout: 10000 }, // slow suite-wide waits to dodge a genuinely slow promise
)
```
Why it fails: it treats the symptom (a test that needs more than a second) as a reason to relax the poll, rather than fixing the underlying slow promise or splitting the query. Every such override lengthens suite runtime and masks real latency or missing `retry` config. §4's guidance: keep the default unless the wait is *genuinely* longer — and when it is, the override should be named for that reason on that one call, not applied as suite-wide seasoning.

---

### §5 — Use waitForElementToBeRemoved to assert removal of an element or list, passing a callback that returns the element(s).

**Simple — right**
```ts
// Assert an element leaves the DOM, awaiting its disappearance instead of guessing timing.
await waitForElementToBeRemoved(() => screen.getByRole("progressbar"))
```

**Simple — wrong** — violates: "Use waitForElementToBeRemoved to assert removal"
```ts
// Polling getBy and expecting "not in the document" after a fixed wait races the removal.
await waitFor(() => {
  expect(screen.queryByRole("progressbar")).not.toBeInTheDocument()
})
```
Why it fails: the generic `waitFor` that `expect(...not.toBeInTheDocument())` retries works "by luck" but does not use the purpose-built removal primitive. More importantly, a naive variant that polls `queryByRole(..., () => expect(...))` can resolve the moment the element is absent on a *first* pass without ever confirming it existed — masking a component that never mounted. `waitForElementToBeRemoved` (the §5 rule) takes the element to be removed and correctly retries *from the point it exists* until it is gone, surfacing a clear error if it never appears. That existence-checked semantics is what the purpose-built helper guarantees.

**Complex — right**
```ts
// Real Quotery-adjacent pattern — a spinner/placeholder that covers a list until removal.
// The callback returns the element to be removed; the helper retries until it is gone.
await waitForElementToBeRemoved(() => screen.getByTestId("quotes-loading-spinner"))
expect(screen.getByRole("table")).toBeInTheDocument() // list fully rendered underneath
```
`waitForElementToBeRemoved` polls the callback until the `quotes-loading-spinner` no longer exists, providing an existence-checked removal wait — the row/list it was covering is then reliably present, and the following assertion does not race the spinner's final unmount (the §5 pattern for asserting list removal).

**Complex — wrong**
```ts
// Real anti-pattern: asserting removal by watching for a fixed "gone" moment rather than
// using the dedicated helper, leaving a hole where the list never mounted.
await waitFor(() => {
  expect(screen.queryByTestId("quotes-loading-spinner")).not.toBeInTheDocument()
})
expect(screen.getByRole("table")).toBeInTheDocument()
```
Why it fails: if the loader never renders (query rejects immediately, or a guard short-circuits), `queryByTestId(...)` is `null` on the very first poll and the `waitFor` succeeds without the removal path ever being exercised — the following `getByRole("table")` then throws a confusing "not in the document." `waitForElementToBeRemoved` (§5) throws "was not in the document" first if the element was never present, turning a masked regression into a precise failure at the right line.
