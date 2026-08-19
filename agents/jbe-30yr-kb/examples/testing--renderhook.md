# jbe-30yr examples — testing.md § renderhook

Section: `## Testing custom hooks with renderHook` (testing.md:136). Five numbered rules. Complex examples grounded in the quotery.io UI codebase (`/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui`).

### §1 — Exercise custom hooks with renderHook and read the latest committed value via result.current, never a snapshot taken before React committed an update.
**Simple — right**
```ts
const { result } = renderHook(() => useCounter())

// read AFTER React has flushed side effects / state updates
expect(result.current.count).toBe(1)
```
**Simple — wrong** — violates: "read the latest committed value via result.current, never a snapshot taken before React committed an update"
```ts
const { result } = renderHook(() => useCounter())
const snapshot = result.current // captured BEFORE the count update committed
expect(snapshot.count).toBe(1) // flakes: may still be stale
```
Why it fails: `result.current` is only guaranteed to reflect committed state after the render/effect flush. Grabbing a local variable `const x = result.current` freezes a pre-commit value that can lag a state update or an async query; the assertion then races React's commit phase. In the quotery.io codebase the same rule is the entire point of the referential-stability test: `ui/src/features/insights/use-insights-identity.test.tsx:32-36` captures `const first = result.current`, then asserts `expect(result.current).toBe(first)` — the assertion always reads `result.current` *after* `rerender()`, never a stale `first`.

**Complex — right**
Grounded in `use-insights-identity.test.tsx:39-48` — assert on freshly-read `result.current` after each mutation, not on any pre-render capture.
```ts
// ui/src/features/insights/use-insights-identity.test.tsx (renderHook + rerender pattern)
it("is disabled when clientId is empty", () => {
  const { result } = renderHook(() => useClientPaymentsSummary(""), {
    wrapper: wrapWith(),
  })
  // read AFTER commit — the query has flushed to idle
  expect(result.current.fetchStatus).toBe("idle")
  expect(clientsApi.fetchClientPaymentsSummary).not.toHaveBeenCalled()
})
```
**Complex — wrong**
```ts
it("is disabled when clientId is empty", () => {
  const { result } = renderHook(() => useClientPaymentsSummary(""), {
    wrapper: wrapWith(),
  })
  const idleStatus = result.current.fetchStatus // pre-flush capture
  expect(idleStatus).toBe("idle")
  expect(clientsApi.fetchClientPaymentsSummary).not.toHaveBeenCalled()
})
```
Why it fails: reading `fetchStatus` into `idleStatus` before the query cache has settled can observe a transient `"fetching"` or pending value; the later assertion does not re-read `result.current`, so a late-committed value is silently ignored. `ui/src/features/clients/hooks/use-client-payments.test.tsx:42-48` reads `result.current.fetchStatus` directly at assert time — never as a captured local — which is what makes the idle assertion deterministic.

### §2 — Pass props to the hook on first render via the initialProps option and update them later with rerender(props) so rerender behaviour is covered.
**Simple — right**
```ts
const { result, rerender } = renderHook(({ name }) => useGreeting(name), {
  initialProps: { name: "Alice" },
})
expect(result.current).toBe("Hello Alice")

rerender({ name: "Bob" })
expect(result.current).toBe("Hello Bob")
```
**Simple — wrong** — violates: "Pass props to the hook on first render via the initialProps option and update them later with rerender(props)"
```ts
const { result, rerender } = renderHook(() => useGreeting("Alice"))
// "Alice" is baked into the closure — there is no prop to change
rerender() // signature: rerender(newProps)
expect(result.current).toBe("Hello Bob") // still "Hello Alice"
```
Why it fails: with no `initialProps` and a zero-arg `renderHook` callback, the hook receives nothing to re-run. Calling `rerender()` without new props re-invokes the same closure with the same value, so the expected changed branch of the hook never executes and rerender behaviour is untested.

**Complex — right**
Grounded in `use-document-title.test.tsx:162-185` — `initialProps` carries the title, and `rerender({ title: "Second" })` re-executes with fresh props.
```ts
// ui/src/shared/hooks/use-document-title.test.tsx (initialProps + rerender(props))
it("updates the title when the title prop changes", async () => {
  function Consumer({ title }: { title: string | null }) {
    useDocumentTitle(title)
    return null
  }

  const { rerender } = renderHook(({ title }) => Consumer({ title }), {
    initialProps: { title: "First" as string | null },
    wrapper: Wrapper,
  })

  await waitFor(() => {
    expect(document.title).toBe("First")
  })

  rerender({ title: "Second" })

  await waitFor(() => {
    expect(document.title).toBe("Second")
  })
})
```
**Complex — wrong**
```ts
it("updates the title when the title prop changes", async () => {
  function Consumer({ title }: { title: string | null }) {
    useDocumentTitle(title)
    return null
  }

  const { rerender } = renderHook(() => Consumer({ title: "First" }), {
    wrapper: Wrapper,
  })
  await waitFor(() => expect(document.title).toBe("First"))

  rerender({ title: "Second" }) // no initialProps -> props ignored
  await waitFor(() => expect(document.title).toBe("Second")) // still "First"
})
```
Why it fails: `"First"` is captured inside the component closure rather than delivered through `initialProps`, so `rerender({ title: "Second" })` has nothing to pass down; the `Consumer` re-renders with the same hard-coded `"First"`, and the second branch of the hook never runs. The file documents the working shape precisely at `use-document-title.test.tsx:168-181` where `initialProps` plus `rerender({…})` are required to change the title.

### §3 — Provide providers/context through the wrapper option so the hook executes inside the same provider tree as the app.
**Simple — right**
```ts
const { result } = renderHook(() => useTheme(), {
  wrapper: ({ children }) => <ThemeProvider>{children}</ThemeProvider>,
})
expect(result.current).toBe("dark")
```
**Simple — wrong** — violates: "Provide providers/context through the wrapper option so the hook executes inside the same provider tree as the app"
```ts
const { result } = renderHook(() => useTheme())
// no provider -> throws "useTheme must be used within ThemeProvider"
```
Why it fails: custom hooks that read context (TanStack Query, react-router, a theme/i18n provider) throw when their Provider is absent. Without `wrapper`, the hook runs outside the provider tree the app uses, so `result.current` can never be produced.

**Complex — right**
Grounded in `use-client-payments.test.tsx:16-27` — the `wrapWith` helper mounts `QueryClientProvider` + `MemoryRouter` as the wrapper so the hook sees the real app provider tree.
```ts
// ui/src/features/clients/hooks/use-client-payments.test.tsx (wrapper with providers)
function wrapWith(initialEntries: string[] = ["/clients/abc"]) {
  return function Wrapper({ children }: { children: React.ReactNode }) {
    const qc = new QueryClient({
      defaultOptions: { queries: { retry: false, gcTime: 0 } },
    })
    return (
      <MemoryRouter initialEntries={initialEntries}>
        <QueryClientProvider client={qc}>{children}</QueryClientProvider>
      </MemoryRouter>
    )
  }
}

it("forwards paid_via / since / until from the URL to the fetch fn", async () => {
  renderHook(() => useClientPaymentsSummary("client-1"), {
    wrapper: wrapWith(["/clients/c1?paid_via=stripe&since=2026-01-01&until=2026-02-01"]),
  })
  await waitFor(() => {
    expect(clientsApi.fetchClientPaymentsSummary).toHaveBeenCalledWith(
      "client-1",
      { paid_via: "stripe", since: "2026-01-01", until: "2026-02-01" },
    )
  })
})
```
**Complex — wrong**
```ts
it("forwards URL query params to the fetch fn", async () => {
  renderHook(() => useClientPaymentsSummary("client-1")) // no wrapper
  await waitFor(() => {
    expect(clientsApi.fetchClientPaymentsSummary).toHaveBeenCalledWith(
      "client-1",
      { paid_via: "stripe", since: "2026-01-01", until: "2026-02-01" },
    )
  })
})
```
Why it fails: `useClientPaymentsSummary` reads the router's `useSearchParams` and a QueryClient from context. With no `wrapper`, there is neither a `MemoryRouter` (so the URL params in the expectation can never arrive) nor a `QueryClientProvider` (so the query would throw). The wrapper at `use-client-payments.test.tsx:16-27` — mounting the same `MemoryRouter`+`QueryClientProvider` stack as the app — is what lets the hook execute inside the real provider tree.

### §4 — Tear down side effects with unmount() when asserting cleanup or heap behaviour.
**Simple — right**
```ts
const { unmount } = renderHook(() => usePolling(1000))
// ... assert live behaviour ...
unmount()
expect(clearIntervalSpy).toHaveBeenCalled() // cleanup on unmount ran
```
**Simple — wrong** — violates: "Tear down side effects with unmount() when asserting cleanup or heap behaviour"
```ts
const { result } = renderHook(() => usePolling(1000))
expect(result.current).toBeDefined()
// no unmount() -> the interval keeps running; cleanup never asserted
```
Why it fails: side effects (intervals, subscriptions, observers, event listeners) registered by the hook are only released when renderHook tears the component down. Skipping `unmount()` leaves the interval/subscription alive and never asserts the hook's cleanup path, so memory/leak regressions go undetected.

**Complex — right**
Grounded in `use-document-title.test.tsx:111-146` — the code deliberately unmounts a child (via a controlled toggle) so the title-clear cleanup runs against a still-alive Provider.
```ts
// ui/src/shared/hooks/use-document-title.test.tsx (clearing side effect on unmount)
it("clears the explicit title on unmount (reverts to fallback)", async () => {
  function ToggleParent() {
    const [show, setShow] = useState(true)
    return (
      <MemoryRouter initialEntries={["/dashboard"]}>
        <DocumentTitleProvider>
          {show ? <Inner setShow={setShow} /> : null}
        </DocumentTitleProvider>
      </MemoryRouter>
    )
  }
  function Inner({ setShow }: { setShow: (v: boolean) => void }) {
    useDocumentTitle("Temp Title")
    ;(Inner as unknown as Record<string, unknown>).hide = () => setShow(false)
    return null
  }

  render(<ToggleParent />)
  await waitFor(() => expect(document.title).toBe("Temp Title"))

  act(() => {
    ;(Inner as unknown as { hide: () => void }).hide()
  })

  await waitFor(() => expect(document.title).toBe("Quotery"))
})
```
**Complex — wrong**
```ts
it("reverts the document title to the fallback on unmount", async () => {
  // renderHook().unmount() unmounts the ENTIRE tree including the Provider,
  // so the Provider cannot react to the Consumer's cleanup setState.
  const { unmount } = renderHook(() => useDocumentTitle("Temp Title"), {
    wrapper: Wrapper,
  })
  await waitFor(() => expect(document.title).toBe("Temp Title"))
  unmount()
  expect(document.title).toBe("Quotery") // fails: Provider already gone too
})
```
Why it fails: when `unmount()` tears down the whole wrapper tree — including `DocumentTitleProvider` — the Provider is unmounted before it can observe the Consumer's cleanup `setTitle(null)`, so the title never reverts. The code at `use-document-title.test.tsx:112-114` documents exactly this trap and pivots to `render()` with a controlled `show` toggle (lines 115-145) so only the Consumer unmounts while the Provider survives to act on the cleanup.

### §5 — Prefer testing hooks indirectly through a component with render unless you are publishing the hook standalone.
**Simple — right**
```ts
render(<CounterView />)
await user.click(screen.getByRole("button", { name: /increment/i }))
expect(screen.getByText("Count: 1")).toBeInTheDocument()
```
**Simple — wrong** — violates: "Prefer testing hooks indirectly through a component with render unless you are publishing the hook standalone"
```ts
const { result } = renderHook(() => useCounter())
await act(() => result.current.increment())
expect(result.current.count).toBe(1)
```
Why it fails: `renderHook` tests the hook in isolation, bypassing the component that wires DOM, events, and accessibility. For a hook that is only ever consumed by UI, this couples the test to internal hook mechanics and loses the user-visible interaction the app actually depends on; the standalone path is only justified when the hook is exported for reuse on its own.

**Complex — right**
Grounded in the quotery.io pattern of testing through a rendered component with real events (the `use-document-title` suite renders `ToggleParent` / consumers and asserts on `document.title`, i.e. observable app output rather than hook internals).
```ts
// Test the hook through what the app renders, not the hook API.
render(<ToastRegion />) // ToastRegion mounts useToast internally
fireEvent.click(screen.getByRole("button", { name: /send/i }))
await waitFor(() => {
  expect(screen.getByRole("alert")).toHaveTextContent("Quote sent")
})
```
**Complex — wrong**
```ts
const { result } = renderHook(() => useToast())
await act(async () => {
  result.current.push("Quote sent", "success")
})
// asserts on internal state, not on anything a user sees
expect(result.current.toasts).toHaveLength(1)
```
Why it fails: `result.current.push(...)` drives the hook's internal API directly and asserts on `result.current.toasts`, so a broken `ToastRegion` rendering (missing `[role="alert"]`, wrong i18n key, broken button handler) still passes. Quotery's `use-document-title.test.tsx:132` instead renders the composed `ToggleParent` and asserts the resulting `document.title` (`use-document-title.test.tsx:134-145`), which is the user-observable contract. Reserve `renderHook` for hooks published standalone (e.g. `ui/src/features/insights/use-insights-identity.ts` libraries) where no component exists to render.
