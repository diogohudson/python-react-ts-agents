# jbe-30yr examples — testing.md § State spectrum — loading/error/empty/edge

### §1 — Assert eagerly-expected presence synchronously with getBy for matches and queryBy for non-matches; do not await a findBy when the element is already on screen.

**Simple — right**
```tsx
import { render, screen } from "@testing-library/react"

function StatusTag({ ready }: { ready: boolean }) {
  return (
    <div>
      <span>Status</span>
      {ready && <span>Ready</span>}
    </div>
  )
}

it("shows Ready synchronously and queryBy matches the absent state", () => {
  render(<StatusTag ready />)
  // Element is already on screen — getBy is the right call, no await.
  expect(screen.getByText("Ready")).toBeInTheDocument()
})

it("does not render Ready until ready", () => {
  render(<StatusTag ready={false} />)
  // Eager non-match — queryBy, not findBy.
  expect(screen.queryByText("Ready")).not.toBeInTheDocument()
})
```

**Simple — wrong** — violates: "do not await a findBy when the element is already on screen"
```tsx
it("shows Ready", async () => {
  render(<StatusTag ready />)
  // Element is already rendered synchronously — awaiting findBy adds a
  // needless waitFor retry loop and slows the suite for no realism gain.
  const tag = await screen.findByText("Ready") // WRONG: nothing is async here
  expect(tag).toBeInTheDocument()
})
```
Why it fails: `findByText` composes a `waitFor` poll (default 50ms interval, up to 1000ms) around an element that React renders on the very first commit. Every additional assertion on already-present markup costs a retry cycle the test does not need; the rule is to use `getBy` for what is already on screen so the assertion is immediate and honest about expectation.

**Complex — right**
```tsx
// https://github.com/dhdtech/quotery.io/ui — src/shared/components/query-state.tsx:40-53
// <QueryState> resolves its branch synchronously from the useQuery result already
// held in memory, so a component test hits the non-pending branch instantly.
import { render, screen } from "@testing-library/react"
import { QueryState } from "@/shared/components/query-state"

it("skips the skeleton synchronously when the query is already pending=false", () => {
  const query = buildQuery({ isPending: false, status: "success", data: { results: [] } })
  render(
    <QueryState
      query={query}
      skeleton={<div data-testid="skel" />}
      isEmpty={(data) => data.results.length === 0}
      emptyView={<div data-testid="empty" />}
    >
      {(data) => <div data-testid="ok">{data.results.length}</div>}
    </QueryState>,
  )
  // The success branch is eager — getBy, never findBy.
  expect(screen.getByTestId("ok")).toBeInTheDocument()
  expect(screen.queryByTestId("skel")).not.toBeInTheDocument()
  expect(screen.queryByTestId("empty")).not.toBeInTheDocument()
})
```
This mirrors the real `query-state.test.tsx:81-96` success test: `getByTestId("ok")` and no `await`/`findBy`, because the resolved query object is synchronously mapped to a single branch.

**Complex — wrong**
```tsx
it("renders the success branch", async () => {
  const query = buildQuery({ isPending: false, status: "success", data: { results: [] } })
  render(
    <QueryState
      query={query}
      skeleton={<div data-testid="skel" />}
      isEmpty={(data) => data.results.length === 0}
      emptyView={<div data-testid="empty" />}
    >
      {(data) => <div data-testid="ok">{data.results.length}</div>}
    </QueryState>,
  )
  // Three separate awaits on markup that is committed in the first render.
  const ok = await screen.findByTestId("ok")
  expect(ok).toBeInTheDocument()
  const skeleton = await screen.findByTestId("skel")
  expect(skeleton).not.toBeInTheDocument()
})
```
Why it fails: `QueryState` dispatches to a branch synchronously from the `query` object in memory — there is no microtask, timer, or fetch in flight. Three `findBy*` calls each install a `waitFor` poller for content that already exists (or, for `findByTestId("skel")`, polls up to 1000ms knowing it never appears — the skeleton is intentionally absent). The correct spectrum assertion is `getBy` for the present branch and `queryBy` for the absent one; `findBy` only earns its cost when the element actually appears after an async flush.

### §2 — Assert loading states with queryBy returning null for the unavailable data and getBy for the always-present loader or skeleton.

**Simple — right**
```tsx
function Profile() {
  return (
    <div>
      {isLoading && <div role="status">Loading…</div>}
      {!isLoading && <span>{name}</span>}
    </div>
  )
}

it("shows only the loader while loading — not the data", () => {
  render(<Profile isLoading name="" />)
  expect(screen.getByRole("status")).toBeInTheDocument()
  // Data is unavailable while loading — queryBy, and it must be null.
  expect(screen.queryByText(name)).not.toBeInTheDocument()
})
```
Note: `getByRole("status")` is the accessible way to assert the loader; it reaches the same node the a11y tree does.

**Simple — wrong** — violates: "Assert loading states with queryBy ... for the unavailable data"
```tsx
it("shows the loader while loading", async () => {
  render(<Profile isLoading name="" />)
  // Writing the unavailable-data assertion as an await makes it a retry
  // loop that can pass even when a later render accidentally mounts the data.
  const data = await screen.findByText(name) // WRONG: should be an eager queryBy null
  expect(data).not.toBeInTheDocument()
})
```
Why it fails: the whole point of the loading assertion is negative — "the data must NOT be present yet." Using `findBy` inverts the contract: `findByText` retries until something appears, so it only returns (and the test only "passes") if the data wrongly shows up, or it times out. A loading state must be proven with `queryBy...not.toBeInTheDocument()` for the unavailable data and `getBy` for the loader, so the test fails fast when a loading render leaks the data onto the screen.

**Complex — right**
```tsx
// https://github.com/dhdtech/quotery.io/ui — src/features/clients/pages/list.tsx:72-102
// ClientsListSkeleton mirrors the final table layout (headers + row skeletons) and is
// what <QueryState> renders while query.isPending; data rows render only on success.
import { render, screen } from "@testing-library/react"
import { QueryState } from "@/shared/components/query-state"

const skeleton = <div data-testid="clients-skeleton" />

it("renders the table skeleton while pending and keeps data rows absent", () => {
  render(
    <QueryState
      query={buildQuery({ isPending: true, status: "pending" })}
      skeleton={skeleton}
      isEmpty={(d) => d.results.length === 0}
      emptyView={<div data-testid="empty" />}
    >
      {(d) => <ClientsTable rows={d.results} />}
    </QueryState>,
  )
  // Loader is the always-present element — getBy.
  expect(screen.getByTestId("clients-skeleton")).toBeInTheDocument()
  // Unavailable data is asserted with queryBy returning null — not findBy.
  expect(screen.queryByRole("row", { name: /acme/i })).not.toBeInTheDocument()
})
```
This matches the pending case in `query-state.test.tsx:34-45`: the skeleton is asserted with a synchronous `getByTestId("skel")`, and empty/data nodes are asserted negatively.

**Complex — wrong**
```tsx
it("renders the skeleton while pending", async () => {
  render(
    <QueryState
      query={buildQuery({ isPending: true, status: "pending" })}
      skeleton={skeleton}
      isEmpty={(d) => d.results.length === 0}
      emptyView={<div data-testid="empty" />}
    >
      {(d) => <ClientsTable rows={d.results} />}
    </QueryState>,
  )
  const loader = await screen.findByTestId("clients-skeleton")
  expect(loader).toBeInTheDocument()
  // Awaiting a node that must not exist — findByText retries until 1000ms.
  await expect(screen.findByText("Acme Corp")).resolves.toBeDefined() // if data ever renders
  expect(screen.queryByText("Acme Corp")).not.toBeInTheDocument()      // this line is the assert
})
```
Why it fails: the skeleton is on screen in the first commit — a `findBy` around it is a needless waitFor. Worse, asserting the data's absence with `findByText` (which resolves only when the text exists) is self-contradictory: it either times out or passes for the wrong reason. The §2 contract is `getBy` for the ever-present skeleton and `queryBy ... .not.toBeInTheDocument()` for the data that is intentionally not rendered during loading — no `await` anywhere, because loading is a synchronous branch of `QueryState`.

### §3 — Assert error and empty states with getByText/getByRole against the visible message once it renders, never by expecting an empty NodeList from container.querySelector.

**Simple — right**
```tsx
function ErrorView({ message }: { message: string }) {
  return (
    <div role="alert">
      <p>{message}</p>
    </div>
  )
}

it("renders the error message role+text that the user sees", () => {
  render(<ErrorView message="Could not load invoices" />)
  expect(screen.getByRole("alert")).toHaveTextContent("Could not load invoices")
  expect(screen.getByText("Could not load invoices")).toBeInTheDocument()
})
```

**Simple — wrong** — violates: "never by expecting an empty NodeList from container.querySelector"
```tsx
it("shows nothing when the list errors", () => {
  const { container } = render(<RowList rows={[]} />)
  // Fragile: asserts "empty" by counting rows the test author knows are absent,
  // instead of asserting the message the user actually sees.
  expect(container.querySelectorAll("tbody tr").length).toBe(0)
})
```
Why it fails: asserting `querySelectorAll().length === 0` proves only that the DOM has no `<tr>` — it says nothing about whether an error message, an empty-state notice, or a mis-rendered fallback is present. It couples the test to internal markup, misses a regression where the rows vanish because of an error toast the user would see, and never signs off on the visible message. The rule is to assert the surfaced text/role (the error or empty statement) after the message renders via `getByText`/`getByRole`.

**Complex — right**
```tsx
// https://github.com/dhdtech/quotery.io/ui — src/shared/components/query-state.tsx:48-51
// On query.isError, <QueryState> renders <ErrorState>; the test asserts the visible
// translated message + retry button rather than an emptied result list.
import { render, screen } from "@testing-library/react"
import { QueryState } from "@/shared/components/query-state"
import { AppError } from "@/shared/api/errors"

it("renders ErrorState with the visible message on a failed query", () => {
  const err = AppError.from({ status: 500, message: "Invoices failed to load" })
  render(
    <QueryState
      query={buildQuery({ isError: true, error: err, status: "error" })}
      skeleton={<div data-testid="skel" />}
      isEmpty={(d) => d.results.length === 0}
      emptyView={<div data-testid="empty" />}
    >
      {(d) => <Rows rows={d.results} />}
    </QueryState>,
  )
  // Assert the message the user sees — role+text, never an empty NodeList.
  expect(screen.getByText(/Invoices failed to load/i)).toBeInTheDocument()
  expect(screen.getByRole("button", { name: /try again/i })).toBeInTheDocument()
  // The data list itself is gone — that is asserted via queryBy, not querySelectorAll.
  expect(screen.queryByTestId("ok")).not.toBeInTheDocument()
})
```
This mirrors the error case in `query-state.test.tsx:48-60`: after a failed query the test asserts with `getByText(/client/i)` (the translated error), still synchronous, and never touches `container.querySelector`.

**Complex — wrong**
```tsx
it("renders an empty table when the query errors", () => {
  const { container } = render(
    <QueryState
      query={buildQuery({ isError: true, error: AppError.from({ status: 500 }) })}
      skeleton={<div data-testid="skel" />}
      isEmpty={(d) => d.results.length === 0}
      emptyView={<div data-testid="empty" />}
    >
      {(d) => <Rows rows={d.results} />}
    </QueryState>,
  )
  // WRONG: proves row-absence, not the error message the user sees.
  expect(container.querySelectorAll("tbody tr").length).toBe(0)
})
```
Why it fails: `querySelectorAll("tbody tr").length === 0` is satisfied by the error branch, but it would also pass if the table were merely empty, or if the component crashed and rendered nothing at all. It never asserts the "Could not load" message or the Try-again button, so an error-to-success regression that swaps an informative ErrorState for a blank table stays green. State-spectrum §3 requires `getByText`/`getByRole` on the surfaced message; any `querySelectorAll`/`querySelector` empty-check is the flagged anti-pattern from the Detection grep (`querySelectorAll|querySelector` under `src/`).

### §4 — Cover loading, error, and empty states as separate assertions from the success path; never leave them untested in favour of the happy path alone.

**Simple — right**
```tsx
describe("<OrdersTable>", () => {
  it("renders rows on success")
  it("renders a skeleton while loading")
  it("renders the error message on failure")
  it("renders the empty notice when there are no orders")
})
// Four independent specs — every non-success state has its own assertion.
```

**Simple — wrong** — violates: "never leave them untested in favour of the happy path alone"
```tsx
describe("<OrdersTable>", () => {
  it("renders rows on success", () => {
    render(<OrdersTable orders={[{ id: 1 }]} />)
    expect(screen.getByText("ORDER-1")).toBeInTheDocument()
  })
  // Loading, error, and empty states are never asserted.
})
```
Why it fails: the suite only pins the happy path. Any later refactor that makes the component hang on `isPending`, swallow errors into a blank screen, or render an empty list as a raw `<table>` with nothing in it ships without a failing test — the loading/error/empty branches are exactly where those regressions hide, and no test guards them. Rule §4 demands loading, error, and empty each get a separate assertion so a future change to any branch is caught by name.

**Complex — right**
```tsx
// https://github.com/dhdtech/quotery.io/ui — src/shared/components/query-state.test.tsx:33-96
// The <QueryState> suite has one focused test per spectrum state:
//   - "renders skeleton while pending"   (getByTestId("skel"), pending branch)
//   - "renders error view when the query fails" (getByText(/client/i))
//   - "renders emptyView when isEmpty returns true" (getByTestId("empty"))
//   - "renders children with data when success and non-empty" (getByTestId("ok"))
import { describe, it, expect } from "vitest"

describe("<QueryState>", () => {
  it("renders skeleton while pending", () => {
    // ... query={buildQuery({ isPending: true}) } ...
    expect(screen.getByTestId("skel")).toBeInTheDocument()
  })

  it("renders error view when the query fails", () => {
    // ... query={buildQuery({ isError: true, error }) } ...
    expect(screen.getByText(/client/i)).toBeInTheDocument()
  })

  it("renders emptyView when isEmpty returns true", () => {
    // ... query={buildQuery({ data: { results: [] } }) } ...
    expect(screen.getByTestId("empty")).toBeInTheDocument()
  })

  it("renders children with data when success and non-empty", () => {
    // ... query={buildQuery({ data: { results: ["a"] } }) } ...
    expect(screen.getByTestId("ok")).toHaveTextContent("a")
  })
})
```
The real `query-state.test.tsx:33-96` is the model: four generated `buildQuery` fixtures, one `it` block per branch, each with its own synchronous assertion. Loading/error/empty are never collapsed into or shadowed by the success test.

**Complex — wrong**
```tsx
describe("<ClientsList>", () => {
  it("loads and shows clients", async () => {
    server.use(
      http.get("/api/clients", () => HttpResponse.json({ results: [CLIENT] })),
    )
    render(<ClientsList />)
    // Success asserted...
    expect(await screen.findByText("Acme Corp")).toBeInTheDocument()
    // ...then "coverage" of other states bolted onto the same happy-path test
    // by flipping the handler and re-rendering mid-test.
  })
  // No dedicated it for loading, error, or empty.
})
```
Why it fails: loading, error, and empty are shoved into the success test with mid-test `server.use` handler swaps and stray `findBy` calls, so a failure in the error path is misattributed to the "loads and shows clients" spec, states are re-run serially instead of named, and when one branch breaks it is unclear which behavior regressed. Splitting every branch into its own `it` (as `query-state.test.tsx` does) makes failures greppable by the exact state and keeps the happy path from silently swallowing the states the rule calls out as non-optional (§4).
