# jbe-30yr examples — testing.md § mocking

### §1 — Create behavior stubs with vi.fn() and return values with .mockResolvedValue/.mockImplementation, then reset them between tests so implementations and call history do not leak.

**Simple — right**
```ts
const fetchCounts = vi.fn()
fetchCounts.mockResolvedValue({ quotes: 3, invoices: 1 })

beforeEach(() => {
  fetchCounts.mockReset() // clears mock.results and call history
})

it("shows the returned counts", async () => {
  fetchCounts.mockResolvedValue({ quotes: 3, invoices: 1 })
  await expect(fetchCounts()).resolves.toEqual({ quotes: 3, invoices: 1 })
})
```
**Simple — wrong**
```ts
const fetchCounts = vi.fn().mockResolvedValue({ quotes: 3, invoices: 1 })

it("works the first time", async () => {
  await fetchCounts()                    // ok, mock.results grows
})

it("still returns the first call's value", () => {
  // mock NOT reset: mock.results and call history leaked from the prior it()
  expect(fetchCounts).toHaveBeenCalledTimes(0) // FAILS — already called once
})
```
Why it fails: rule §1 demands the stub be reset between tests so implementations and call history do not leak. Here the `vi.fn` is created once at module scope with no `beforeEach`/`afterEach` reset, so the second test inherits the first test's call history and `toHaveBeenCalledTimes(0)` fails, and both t/ests become order-dependent instead of isolated.

**Complex — right**
Real file: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/compliance-banner.test.tsx` uses exactly this idiom — a module-scope `const apiGetMock = vi.fn()` plus a `beforeEach` reset (see lines ~14 and the test's setup):
```tsx
import { beforeEach, describe, expect, it, vi } from "vitest"
import { render, screen } from "@testing-library/react"
import { QueryClient, QueryClientProvider } from "@tanstack/react-query"
import type { Quote } from "@/features/quotes/types"

// Module-scope stub the query hook resolves through.
const apiGetMock = vi.fn()
vi.mock("@/shared/api/client", () => ({
  api: { get: (...args: unknown[]) => apiGetMock(...args), post: vi.fn() },
  API_BASE_URL: "",
}))

describe("useQuote", () => {
  beforeEach(() => {
    apiGetMock.mockReset()
  })

  it("returns the quote so the card can render", async () => {
    apiGetMock.mockResolvedValue({ data: { id: 1, total: 100 } })
    const client = new QueryClient()
    const { result } = renderHook(() => useQuote(1), {
      wrapper: ({ children }) => (
        <QueryClientProvider client={client}>{children}</QueryClientProvider>
      ),
    })
    await waitFor(() => expect(result.current).toBeDefined())
    expect(apiGetMock).toHaveBeenCalledWith("/quotes/1/")
  })
})
```
**Complex — wrong**
```tsx
const apiGetMock = vi.fn().mockResolvedValue({ data: { id: 1, total: 100 } })

describe("useQuote", () => {
  it("returns quote #1", async () => {
    const { result } = renderHook(() => useQuote(1), { wrapper: wrapClient })
    await waitFor(() => expect(result.current).toBeDefined())
  })

  it("requests the exact path", async () => {
    // apiGetMock already records the call from the first it(); not reset
    expect(apiGetMock).toHaveBeenCalledTimes(1) // FAILS: count = 2
  })
})
```
Why it fails: §1 requires resetting between tests so implementations and call history do not leak. The mock is never reset, so the second test's `toHaveBeenCalledTimes(1)` observes the first test's call too, and any `mockResolvedValue` override introduced in a later test silently replaces the shared module-scope implementation, coupling the tests.

### §2 — Mock whole modules with vi.mock factory functions, remembering vi.mock is hoisted above imports.

**Simple — right**
```ts
// Factories run hoisted to the top of the module, before any import resolves.
vi.mock("@/shared/date", () => ({
  formatCurrency: (n: number) => `$${n.toFixed(2)}`,
}))

import { formatCurrency } from "@/shared/date"
```
**Simple — wrong**
```ts
import { formatCurrency } from "@/shared/date"

// Referenced AFTER the import — hoisting pulls the factory above the import
// anyway, so the mock factory DOES run, but reading it here as if ordered
// reads the module at load time.
```
Why it fails: §2's point is that `vi.mock` factories are hoisted above imports. Relying on belief about lexical ordering, or referencing a symbol that the factory shadows inside the factory body before `import` is used, breaks: because the factory executes first, the imported binding points at the mock when the code eventually resolves, and mixing hoisted-factory references with top-level imported locals silently applies the mock to the whole module rather than the test you intended to isolate.

**Complex — right**
Real file: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/use-insights-identity.test.tsx` hoists a `vi.mock` factory above the `useAuth` import it replaces (lines ~6-8):
```tsx
import { describe, it, expect, vi } from "vitest"
import { renderHook } from "@testing-library/react"

// Factory hoists above the import below; mock the whole auth module.
vi.mock("@/app/providers/use-auth", () => ({
  useAuth: vi.fn(),
}))
import { useAuth } from "@/app/providers/use-auth"
import { useInsightsIdentity } from "./use-insights-identity"

it("returns anon sentinels when logged out", () => {
  vi.mocked(useAuth).mockReturnValue({
    me: null,
  } as unknown as ReturnType<typeof useAuth>)
  const { result } = renderHook(() => useInsightsIdentity())
  expect(result.current).toEqual({ tenantId: "anon", userId: "anon" })
})
```
**Complex — wrong**
```tsx
import { useAuth } from "@/app/providers/use-auth" // resolves the REAL module
import { useInsightsIdentity } from "./use-insights-identity"

vi.mock("@/app/providers/use-auth", () => ({ useAuth: vi.fn() })) // hoisted

it("returns anon when logged out", () => {
  // useAuth was bound at the top from the real module; the hoisted mock
  // replaced the module, so the real hook's injected useAuth is the mock —
  // but the test reads the shadowed local, not the mocked export.
  vi.mocked(useAuth).mockReturnValue({ me: null } as never)
  // often TypeScript "not assignable" or the mock never being observed
})
```
Why it fails: even though `vi.mock` is hoisted, the test places the mocked import AFTER a top-level `import` of the real module and then tries to read `useAuth` from the local binding. The hoisted factory replaces the module, but the reasoning about when the binding resolves is now order-confusing; the safer reading the section prescribes is to keep factories at the top and load the module through the mocked binding so the test asserts against the mock, not the shadowed original.

### §3 — Partially mock a module by importing the original inside the factory with await importOriginal() and overriding only the target export.

**Simple — right**
```ts
vi.mock("@/shared/utils", async () => {
  const actual = await vi.importOriginal<typeof import("@/shared/utils")>()
  return { ...actual, slugify: (s: string) => s.toLowerCase() }
})
// Every other export keeps its real implementation; only slugify is stubbed.
```
**Simple — wrong**
```ts
vi.mock("@/shared/utils", () => ({
  slugify: (s: string) => s.toLowerCase(),
}))
// The factory returns ONLY slugify — every other real export is now undefined.
```
Why it fails: §3 requires importing the original and overriding only the target export. The wrong factory returns a brand-new object with just `slugify`, so any sibling export (e.g. `formatDate`, `uid`) that the component or other tests rely on becomes `undefined` and throws, breaking far more than the one function being mocked.

**Complex — right**
Real file: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/layout/compliance-banner.test.tsx` partially mocks `react-router`, spreading the real module and overriding only `useNavigate` (its comment: "spread the actual react-router module, replace only useNavigate"):
```tsx
import { vi } from "vitest"

const navigateMock = vi.fn()
vi.mock("react-router", async () => {
  const actual =
    await vi.importActual<typeof import("react-router")>("react-router")
  return { ...actual, useNavigate: () => navigateMock }
})

// Test drives the banner; useNavigate resolves through navigateMock while
// MemoryRouter, useLocation, etc. still come from the real react-router.
```
**Complex — wrong**
```tsx
vi.mock("react-router", () => ({
  useNavigate: () => navigateMock,
}))
```
Why it fails: §3 demands the original be imported and only the target export overridden. Returning just `useNavigate` from the factory drops `MemoryRouter`, `Routes`, `Route`, and `useLocation` from the simulated module, so the moment a routed test renders inside `MemoryRouter` it imports an undefined export and the whole suite crashes instead of just overriding navigation.

### §4 — Spy on existing exports or objects with vi.spyOn(obj, 'method').mockImplementation(...) to assert calls on real code paths instead of rebuilding the object.

**Simple — right**
```ts
import { conversion } from "@/shared/units"

it("routes through the real conversion", () => {
  const spy = vi.spyOn(conversion, "toCelsius").mockImplementation((c: number) => c)
  expect(conversion.toCelsius(100)).toBe(100)
  expect(spy).toHaveBeenCalledWith(100)
  spy.mockRestore()
})
```
**Simple — wrong**
```ts
// Rebuilds the object by hand instead of spying on the existing export,
// so the code under test exercises a copy, not the real code path.
const conversion = { toCelsius: vi.fn((c: number) => c) }

it("routes through conversion", () => {
  expect(conversion.toCelsius(100)).toBe(100)
  // asserts against the rebuilt object; real conversion.toCelsius untouched
})
```
Why it fails: §4 says spy on the existing export with `vi.spyOn` so the test asserts calls on real code paths. The wrong version re-declares `conversion` as a fresh local object, so any module that imported the real `conversion` never sees the stub — the test asserts on a lookalike and gives false confidence that the actual code path was exercised.

**Complex — right**
```tsx
import { api } from "@/shared/api/client" // real api object
import type { Quote } from "@/features/quotes/types"

it("marks the whole fetch chain as used", async () => {
  // Spy the real exported api object, keep a fallback underneath.
  const getSpy = vi
    .spyOn(api, "get")
    .mockImplementation(async (path: string) => {
      return { data: { id: 1, total: 100 } as Quote }
    })

  await api.get("/quotes/1/")

  expect(getSpy).toHaveBeenCalledWith("/quotes/1/")
  getSpy.mockRestore()
})
```
**Complex — wrong**
```tsx
// Rebuilds the client instead of spying on the module-level api export.
const api = { get: vi.fn(async () => ({ data: { id: 1, total: 100 } })) }

it("marks the fetch chain", async () => {
  await api.get("/quotes/1/")
  // asserts against the local rebuild — the real `api` the app imports
  // from "@/shared/api/client" was never touched, so no real path is traced
})
```
Why it fails: §4 requires spying on existing exports with `vi.spyOn`. The wrong example shadows `api` with a fresh object literal, decoupling the test from the actual `@/shared/api/client` singleton the application imports — the assertion passes against a lookalike while the real network/client code path is left unverified and unspied.

### §5 — Enable fake time with vi.useFakeTimers() and restore with vi.useRealTimers(), pinning dates via vi.setSystemTime, and never leave fake timers or a mocked Date active across the file.

**Simple — right**
```ts
it("honours a pinned now", () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
  try {
    expect(new Date().toISOString()).toBe("2026-08-15T12:00:00.000Z")
  } finally {
    vi.useRealTimers() // always restored, even on assertion failure
  }
})
```
**Simple — wrong**
```ts
it("honours a pinned now", () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
  expect(new Date().toISOString()).toBe("2026-08-15T12:00:00.000Z")
  // vi.useRealTimers() never called
})
```
Why it fails: §5 says never leave fake timers or a mocked Date active across the file. The wrong test enables fake timers and pins the system time but never calls `vi.useRealTimers()`, so any test that runs afterwards (including `beforeEach`/`afterEach` and teardown) executes on the frozen clock — timers no longer advance, `Date.now()` stays pinned at 12:00:00Z, and the rest of the suite becomes order-dependent.

**Complex — right**
```tsx
import { afterEach, describe, it, expect, vi } from "vitest"
import userEvent from "@testing-library/user-event"

afterEach(() => {
  vi.useRealTimers() // guarantee restoration for the whole file
})

describe("relative time label", () => {
  it("shows 'Just now' under fake time", () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
    const { result } = renderHook(() => useRelativeTime(createdAt))
    expect(result.current).toBe("Just now")
  })
})
```
**Complex — wrong**
```tsx
it("shows 'Just now'", () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date("2026-08-15T12:00:00Z"))
  const { result } = renderHook(() => useRelativeTime(createdAt))
  expect(result.current).toBe("Just now")
})

it("shows a relative minute", () => {
  // Fake timers are STILL active from the prior test — no restore, no afterEach.
  const { result } = renderHook(() => useRelativeTime(createdAt))
  expect(result.current).toBe("1m ago") // FAILS: clock never advanced past freeze
})
```
Why it fails: §5 requires restoring real timers and pinning via `vi.setSystemTime`, and forbids leaving them active across the file. The wrong example fakes timers in the first test but never restores them and provides no `afterEach` teardown, so the second test inherits a frozen `Date` — its own relative-time computation can't observe the passage of time and the assertion fails, demonstrating cross-test leakage the section prohibits.
