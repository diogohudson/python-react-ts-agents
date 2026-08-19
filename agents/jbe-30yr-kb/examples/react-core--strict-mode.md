# jbe-30yr examples — react-core.md § StrictMode & Double Invocation

### §1 — Wrap the app root (or any subtree) in `<StrictMode>` so development surfaces impure renders, missing effect cleanup, and missing ref cleanup; shipping without it hides bug patterns that only surface under double invocation.

**Simple — right**
```tsx
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>
);
```

**Simple — wrong** — violates: "shipping without it hides bug patterns"
```tsx
import { createRoot } from "react-dom/client";

createRoot(document.getElementById("root")!).render(<App />); // no StrictMode
```
Why it fails: Without `<StrictMode>` wrapping the root, none of the double-invocation checks run — an impure render that mutates during render, a missing effect cleanup, or a missing ref cleanup all pass silently in dev because StrictMode is what would surface them. Shipping bare hides exactly the bugs the rule wants surfaced.

**Complex — right**
```tsx
// Root with <StrictMode> so the whole subtree gets dev checks.
createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <App />
    </QueryClientProvider>
  </StrictMode>
);
```

**Complex — wrong**
```tsx
// Trimming StrictMode during a "fix that annoying double effect in dev" session.
createRoot(document.getElementById("root")!).render(
  <QueryClientProvider client={queryClient}>
    <App />
  </QueryClientProvider>
);
```
Why it fails: Removing StrictMode to silence the double-firing effect in dev also removes the detector for every other impurity — a lingering missing cleanup, a `Math.random()` in a memo, an unkeyed list. The double-invoke was the *evidence* of a real bug; ripping out StrictMode hides the detector for the whole app instead of fixing the underlying effect.

### §2 — Write components, initializers, and `useMemo`/`useReducer` functions as PURE, because StrictMode invokes each twice in development and renders the subtree with different output to reveal impurity.

**Simple — right**
```tsx
function Badge({ count }: { count: number }) {
  return <span>{count}</span>; // pure — same input, same output
}

const labels = useMemo(() => ["new", "draft"], []); // pure initializer
```

**Simple — wrong** — violates: "as pure, because StrictMode invokes each twice"
```tsx
let renderCount = 0;
function Badge({ count }: { count: number }) {
  renderCount += 1;           // impure: mutates module state during render
  return <span>{count}</span>;
}
```
Why it fails: StrictMode invokes `Badge` twice in dev. The `renderCount += 1` mutation runs twice per mount, so the counter is wrong — and, worse, in production (no double-invoke) it differs again — proving the component was never pure. The doubled output is the detector firing on a render-body side effect.

**Complex — right**
```tsx
const settings = useMemo(() => computeSettings(), [runtimeDeps]); // pure fn
```

**Complex — wrong**
```tsx
const settings = useMemo(() => {
  void analytics.track("settings-computed");  // side effect inside a memo
  return computeSettings();
}, [runtimeDeps]);
```
Why it fails: `useMemo` is a pure compute slot; StrictMode runs the memo initializer twice in dev, so `analytics.track` fires twice. When a reviewer sees a side effect (a log, a push, a call) in an initializer or memo, the double-invoke will expose it as doubled — the fix is to move the tracking to an Effect or event handler, not to leave the impurity for production where StrictMode would not catch it.

### §3 — Return a cleanup function from every Effect, because StrictMode runs one extra setup+cleanup+setup cycle that exposes a missing cleanup by leaking or double-firing a resource.

**Simple — right**
```tsx
useEffect(() => {
  const id = setInterval(() => doPoll(), 1000);
  return () => clearInterval(id); // cleanup returned
}, []);
```

**Simple — wrong** — violates: "return a cleanup function from every Effect"
```tsx
useEffect(() => {
  const id = setInterval(() => doPoll(), 1000);
  // no cleanup returned — interval leaks
}, []);
```
Why it fails: StrictMode runs setup+cleanup+setup once on mount in dev. Without the returned cleanup, the first interval is never cleared, so you get *two* intervals polling (double-firing), and on every remount the old one leaks. The doubling is StrictMode exposing exactly the missing cleanup §3 says every Effect must return.

**Complex — right**
```tsx
useEffect(() => {
  const subscription = quoteBus.subscribe(handleQuote);
  return () => subscription.unsubscribe();
}, []);
```

**Complex — wrong**
```tsx
useEffect(() => {
  quoteBus.on("change", handleQuote);   // subscribes, never unsubscribes
}, []);
```
Why it fails: Under StrictMode the effect runs setup, then cleanup (none), then setup again — the event emitter gets TWO `change` listeners. Handlers double-fire on every quote update, and each subsequent mount adds another leak. The missing `return () => quoteBus.off("change", handleQuote)` is the exact cleanup §3 demands, and the doubled events are its dev signal.

### §4 — Return a cleanup function from every callback ref, because StrictMode runs an extra setup+cleanup cycle on ref callbacks; with an empty cleanup, entries get doubled.

**Simple — right**
```tsx
const ref = useCallback((node: HTMLElement | null) => {
  if (!node) return;
  resizeObserver.observe(node);
  return () => resizeObserver.unobserve(node); // cleanup on detach
}, []);
```

**Simple — wrong** — violates: "with an empty cleanup, entries get doubled"
```tsx
const ref = useCallback((node: HTMLElement | null) => {
  if (node) registry.add(node);   // adds, but never returns cleanup
}, []);
```
Why it fails: StrictMode runs the ref callback and then immediately re-runs it (detach+reattach). Because the callback returns no cleanup, the old entry stays in `registry` AND the new one is added — entries get doubled. Returning `() => registry.delete(node)` keeps add/remove balanced across the extra dev cycle.

**Complex — right**
```tsx
const setChartRef = useCallback((el: HTMLCanvasElement | null) => {
  if (!el) return;
  chartInit(el);
  return () => { chartDestroy(el); resizeObserver.unobserve(el); }; // full unbox
}, []);
```

**Complex — wrong**
```tsx
const setChartRef = useCallback((el: HTMLCanvasElement | null) => {
  if (el) chartInit(el);  // no cleanup → detach and re-attach leak a second chart
}, []);
```
Why it fails: The ref callback acquires a resource (initializes a chart) on attach. Under StrictMode's extra attach/detach/attach, the first chart is never destroyed, so two charts are allocated for one element — a doubled entry. Only a returned cleanup that tears down the previous chart on detach keeps the cycle symmetric, which is precisely §4's requirement.

### §5 — Rely on StrictMode having ZERO production impact — all checks are development-only and it runs no extra passes in production builds.

**Simple — right**
```tsx
// <StrictMode> in main.tsx is harmless for the prod bundle's byte size & perf.
createRoot(el).render(<StrictMode><App /></StrictMode>);
```
STATED: StrictMode adds no runtime work in production; it only enables dev checks.

**Simple — wrong** — violates: "all checks are development-only"
```tsx
// Guarding against "StrictMode overhead" by dropping it from prod via env.
const Root = import.meta.env.DEV
  ? ({ children }) => <StrictMode>{children}</StrictMode>
  : ({ children }) => <>{children}</>;
```
Why it fails: This assumes StrictMode costs something in production, but §5 says it has zero production impact — the dev-only double-invoke never runs in a prod build. Wrapping the env dance adds a render layer and misleads a reader into thinking StrictMode is "expensive"; it adds nothing for the concern it claims to solve.

**Complex — right**
```tsx
// StrictMode left unconditional — dev gets the checks, prod ignores it for free.
createRoot(el).render(
  <StrictMode>
    <RouterProvider router={router} />
  </StrictMode>
);
```

**Complex — wrong**
```tsx
// "Optimization": conditionally mount StrictMode only in dev, everywhere else without.
{import.meta.env.DEV ? <StrictMode><App /></StrictMode> : <App />}
```
Why it fails: Because StrictMode has zero production impact, the DEV-conditional wrapper is pure noise in prod and — worse — it no-ops the *whole detection story* if the dev/prod split is ever miscomputed. The rule's point is that you never need to condition it away; leaving it unconditional everywhere is the correct, lowest-footprint choice.

### §6 — Treat the extra invocation as affecting only pure render paths and effect lifecycle, NEVER event-handler code; StrictMode does not call event handlers twice.

**Simple — right**
```tsx
function SaveButton() {
  return <button onClick={() => persist()}>Save</button>; // handler NOT double-invoked
}
```

**Simple — wrong** — violates: "StrictMode does not call event handlers twice"
```tsx
function SaveButton() {
  const persist = () => submitOrder(); // pure-looking, but a handler
  return <button onClick={persist}>Save</button>;
}
```
Why it fails: Jumping to "defensive idempotency" because you think StrictMode double-fires the handler is wrong — StrictMode never re-runs event handlers. Wrapping `persist` in a guard "because StrictMode" masks nothing and adds noise; the impure path is already fine here because handlers are exempt from double invocation.

**Complex — right**
```tsx
// Order placed ONCE per click — handlers are outside StrictMode's double-invoke.
<button onClick={() => createQuote.mutate({ id })}>Create</button>
```

**Complex — wrong**
```tsx
// "Make the click idempotent to survive StrictMode" — the wrong non-issue.
const onClick = () => {
  if (submitted.current) return;   // ref guard that StrictMode never required
  createQuote.mutate({ id });
};
```
Why it fails: StrictMode does not call event handlers twice, so the `submitted.current` guard solves a problem that does not exist — and the guard itself is a module/ref-level workaround of the exact kind the rules elsewhere forbid (masking with a global guard). The mutation is already single-fire per click; the guard only adds forgetting-risk and mis-trains the reader about what StrictMode actually doubles (pure render paths + effect lifecycle, never handlers).
