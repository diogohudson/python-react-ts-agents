# jbe-30yr knowledge base — react core
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Props & Composition

1. Declare props by destructuring them in the function signature — `function Avatar({ person, size })` — with curlies inside the parentheses; never read implementation details off a naked `props` object throughout the body.
2. Provide default prop values with `=` in the destructuring signature, and rely on that default only when the prop is missing or explicitly `undefined`; a default does NOT apply when the parent passes `null` or `0`.
3. Treat props as immutable snapshots — never reassign or mutate a prop received from the parent; when the data must change, ask the parent to pass a new value instead of editing it in place.
4. Model wrappers, grids, and panels as a `children` prop so the parent fills the hole with arbitrary JSX; do not hardcode the element's inner content inside the wrapper.
5. Pass JSX as `children` rather than forwarding a long prop list, so a parent state change re-renders the parent but skips the stable child subtree that is passed as JSX.
6. Use `{...props}` spread forwarding only when a component truly passes all props through untouched, and reserve it for thin pass-through wrappers; reaching for it in most components signals poor decomposition.
7. Keep components render-pure: the same inputs (props, state, context) must produce the same JSX; never mutate a prop or pre-existing state during render, because React's caching and re-rendering depend on that purity contract.
8. Express multiple-DOM-node composition by letting the parent decide which element children render into, keeping layout wrappers decoupled from the content they hold; do not copy a fixed content subtree into several near-identical wrappers.

Detection:
- `grep -rnE 'props\.[a-zA-Z]+' --include=*.tsx --include=*.tsx src | grep -v 'children'` — `props.x` reads indicate a component that failed to destructure its props.
- `grep -rnE 'function [A-Z][a-zA-Z]+\(props\)' --include=*.tsx src` — naked `props` parameter not unpacked in the signature.
- `grep -rn '\.\.\.props' --include=*.tsx src` — spread forwarding; audit each hit for pass-through-wrapper justification.
- `rg -n 'props\.(push|splice|pop|reverse)|\.current\s*=.*\s+' src --include=*.tsx` — mutation of props or refs during render.

Examples: examples/react-core--props-and-composition.md (§N = Nth rule above)

## Conditional Rendering

1. Return different JSX trees with `if`/`return` when the branch swaps the whole root element or early-returns; a ternary is not always the right tool for large, unrelated UI trees.
2. Render an element conditionally with `condition && <JSX/>`, and place a real boolean on the left of `&&`; writing `{messageCount && <p>…</p>}` makes React render the literal `0` when the count is zero.
3. Choose between two elements with the ternary `condition ? a : b`, wrapping branched JSX in parentheses for readability; do not nest ternaries several levels deep inside JSX.
4. Return `null` (or rely on React's `null`/`undefined`/`false` holes) only to render nothing, and prefer conditionally including or excluding the element from the parent instead of returning `null` for every hidden case.
5. Factor complex conditionals into a `let` variable assigned with `if` so the JSX reads as plain output rather than burying multi-step logic inline in JSX expressions.
6. Choose the conditional pattern by data: `if`/`return` for different root trees, ternary for two small branches, `&&` for show-or-nothing; do not apply one style regardless of whether a branch renders different trees or nothing.
7. Extract a child component when a ternary or conditional expression becomes too nested, keeping JSX shallow instead of leaving deeply nested ternaries in the render output.
8. Prefer data-driven rendering — lookup objects or arrays — over chains of conditionals or `switch` statements when logic is branching over data (e.g. a drink/recipe map keyed by name).

Detection:
- `grep -rnE '\{[^}]*&&[^}]*\}' --include=*.tsx src` — `&&` conditionals; inspect the left operand for non-boolean values like a count.
- `rg -n '\?[^:]*\?[^:]*:' --include=*.tsx src` — nested ternaries worth extracting into a component or a `let` variable.
- `rg -n 'switch\s*\(' --include=*.tsx src` — data-branching that could be a lookup object keyed by name.

Examples: examples/react-core--conditional-rendering.md (§N = Nth rule above)

## Stable Unique Keys

1. Give every JSX element produced inside `map()` a `key` that is unique among its siblings and stable across renders; omitting it triggers React's "Each child in a list should have a unique key" warning.
2. Use the item's inherent database primary key or UUID as the list `key`; do not use the array `index`, which causes subtle state/DOM bugs when items are inserted, deleted, or reordered.
3. Never generate a key during render — `key={Math.random()}` re-keys every item each render and forces all components and DOM to be recreated, losing input and destroying performance.
4. Place the `key` on the extracted list component itself (in the array loop), not on a root element inside the extracted component where it is not part of the array context.
5. Remember `key` is a React hint, never a prop: pass the id separately when the component needs it (`<Profile key={id} userId={id} />`); components never receive `key` as a prop.
6. Use explicit `<Fragment key={...}>` when one list item must render multiple sibling DOM nodes, because the `<>` shorthand cannot take a key.
7. Reuse the same key values safely across multiple different arrays — keys need uniqueness only among siblings of a single array; do not force global uniqueness.
8. Choose keys that identify an item throughout its lifetime so React can match, insert, delete, and reorder items correctly instead of treating moved items as new elements.

Detection:
- `rg -n '\.map\(' --include=*.tsx src | rg -v 'key='` — `map()` calls with no `key` prop on the mapped element.
- `rg -n 'key=\{index\}' --include=*.tsx src` — index as key; the classic state/DOM corruption anti-pattern.
- `rg -n 'key=\{Math\.random|key=\{crypto' --include=*.tsx src` — keys generated at render time.

Examples: examples/react-core--stable-unique-keys.md (§N = Nth rule above)

## Events

1. Wire interactions to event-handler props such as `onClick`, `onChange`, and `onSubmit` on built-in elements, letting handlers run outside the render pass; never perform side effects in the render body because they "belong to the component."
2. Put side effects that respond to user input in event handlers rather than in render or `useEffect`, since handlers always run outside rendering; pull API calls, mutations, and analytics out of the render body.
3. Use state setters inside event handlers to update the screen, treating event handlers as the non-pure (side-effectful) layer; never mutate props or pre-existing objects from an input change.
4. Treat event-handler code as free to run arbitrary side effects — a handler is NOT re-run by StrictMode for double-invocation debugging the way render and effects are, so impure handler logic is expected and normal.

Detection:
- `rg -n '(fetch|axios|\.post|\.get|analytics|gtag|await)\s*\(' --include=*.tsx src | rg -v 'onClick|onChange|onSubmit|useEffect|function'` — side effects potentially living in the render body instead of an event handler.
- `rg -n '\{\s*\{\s*\{\s*\(' --include=*.tsx src` — render-body logic that belongs in a handler; brittle, use judgment.
- `grep -rnE '\beffect|\bwillChange|never relies' --include=*.tsx src` — placeholder; use `rg -n 'Math\.random|Date\.now|\.push\('` inside a component body to spot render-time impurity.

Examples: examples/react-core--events.md (§N = Nth rule above)

## Refs, Refs-as-Props & Cleanup

1. Hold DOM nodes and non-rendering values (timeout ids, interval ids, imperative handles) in `useRef`, which returns `{ current: ... }`; do not store timer ids in state, which forces pointless re-renders.
2. Choose `useState` for any value that must trigger a re-render and `useRef` only for values readable by handlers/effects that never drive output; mutating `ref.current` does not re-render the UI.
3. Do not read or write `ref.current` during render except the narrow first-render-initialization case; read and write refs in handlers and effects, because React does not track ref changes and render-time reads behave unpredictably.
4. In React 19, pass `ref` to your own function component as a normal prop (`function MyInput({ ref }) { return <input ref={ref} />; }`) without `forwardRef`.
5. Forward an accepted `ref` prop down to a child built-in element so it resolves to the underlying DOM node; otherwise `ref.current` stays null.
6. Return a cleanup function from a callback ref so React calls it (instead of `null`) when the ref detaches, and call the old cleanup before invoking a new ref callback; do not rely on the backward-compatible callback-with-`null` detach path React plans to remove.
7. Return cleanup from any ref callback that acquires resources (subscribes, adds to a list) so detach and re-attach stay balanced and nothing leaks across mounts.
8. Give each component instance its own ref rather than a shared module/global variable, so timers and DOM handles stay per-instance and clear/set cannot race between components.

Detection:
- `rg -n 'useState|set.*Tim|setInterval|setTimeout' --include=*.tsx src | rg -n 'useState'` — check whether timer/interval ids are being held in state instead of `useRef`.
- `rg -n 'ref=\{ref\}' src --include=*.tsx | rg -v 'useRef|forwardRef'` — refs passed to custom components that may not accept a ref prop.
- `rg -n 'useCallback|callback ref|ref=\{(node)' --include=*.tsx src` — inspect callback refs for a returned cleanup function.
- `rg -n '\.current' --include=*.tsx src | rg -v 'useRef|function|=>'` — ref reads/writes; flag any that sit in the render body.

Examples: examples/react-core--refs.md (§N = Nth rule above)

## Error Boundaries

1. Guard a subtree with an error boundary implementing `static getDerivedStateFromError` (to set fallback state) and optional `componentDidCatch` (to log); without a boundary, a render exception unmounts the whole app.
2. Use `static getDerivedStateFromError` — a pure function returning new state — to drive the fallback UI; do not call `setState` in `componentDidCatch` for that, which is deprecated.
3. Do error logging only in `componentDidCatch`, which receives the error and a `componentStack`, and keep `getDerivedStateFromError` side-effect-free (no analytics there).
4. Place boundaries at a meaningful granularity — e.g. one around a message list and one around each message, not one around every trivial leaf or avatar.
5. Catch event-handler, async (`setTimeout`/`requestAnimationFrame`), SSR, and boundary-own errors with `try/catch` or other means, because error boundaries cannot catch them — they catch only render/lifecycle/constructor errors of children.
6. Prefer the battle-tested `react-error-boundary` package over hand-writing the class, since there is no function-component form of an error boundary yet.

Detection:
- `rg -n '(getDerivedStateFromError|componentDidCatch|ErrorBoundary)' --include=*.tsx --include=*.ts src` — find existing boundaries and assess coverage.
- `rg -ln '\.map\(|return \(' --include=*.tsx src | rg -l 'fetch|await'` — likely-lazy data regions lacking a surrounding error boundary for async/render failures.
- `grep -rn 'react-error-boundary' src package.json` — prefers the package over a hand-rolled class.

Examples: examples/react-core--error-boundaries.md (§N = Nth rule above)

## Suspense & React.lazy

1. Wrap a lazy-imported component in `<Suspense>` with a `fallback` so a loading UI shows while its code chunk loads; without the boundary it suspends with no fallback.
2. Call `lazy()` at module top level, never inside a component, so the eagerly-imported component definition is stable instead of being recreated and resetting state every render.
3. Ensure the module loaded by `lazy()` uses a default export; React resolves the promise's `.default` to the component, so a named export fails.
4. Expect the lazy-imported chunk to be fetched only once and cached — `load` runs a single time and later renders show no loading state; do not treat lazy components as loading on every render.
5. Rely on the nearest error boundary to catch a rejected lazy import (a chunk-load failure), since the rejection throws to it; leaving one out crashes the app on a failed load.
6. Use Suspense for code splitting today rather than raw Suspense for data fetching, which React does not yet target for bare data fetching.

Detection:
- `rg -n 'lazy\(' --include=*.tsx --include=*.ts src` — verify each `lazy()` is at module top level (not inside a component body).
- `rg -n 'lazy\([^)]*\)' src --include=*.tsx | rg -v 'Suspense'` — lazy components with no `<Suspense>` boundary in scope.
- `rg -n 'export const' --include=*.tsx src | rg 'lazy|components/'` — named exports consumed by `lazy()` that should be default exports.

Examples: examples/react-core--suspense-and-lazy.md (§N = Nth rule above)

## StrictMode & Double Invocation

1. Wrap the app root (or any subtree) in `<StrictMode>` so development surfaces impure renders, missing effect cleanup, and missing ref cleanup; shipping without it hides bug patterns that only surface under double invocation.
2. Write components, initializers, and `useMemo`/`useReducer` functions as pure, because StrictMode invokes each twice in development and renders the subtree with different output to reveal impurity.
3. Return a cleanup function from every Effect — StrictMode runs one extra setup+cleanup+setup cycle that exposes a missing cleanup by leaking or double-firing a resource.
4. Return a cleanup function from every callback ref, because StrictMode runs an extra setup+cleanup cycle on ref callbacks; with an empty cleanup, entries get doubled.
5. Rely on StrictMode having zero production impact — all checks are development-only and it runs no extra passes in production builds.
6. Treat the extra invocation as affecting only pure render paths and effect lifecycle, never event-handler code; StrictMode does not call event handlers twice.

Detection:
- `rg -n 'StrictMode' --include=*.tsx --include=*.ts src --include=main.*` — confirm `<StrictMode>` wraps the app root.
- `rg -n 'useEffect\(' --include=*.tsx src -A3` — inspect each Effect for a returned cleanup function.
- `rg -n 'useMemo\(|useReducer\(' --include=*.tsx src` — audit initializer/selector functions for side effects (mutations, log calls).

Examples: examples/react-core--strict-mode.md (§N = Nth rule above)

## Render Lifecycle & Reconciliation

1. Keep components pure so React can safely skip re-rendering a component when its props have not changed; dependence on outside mutation breaks the same-inputs-same-output contract that makes skipping safe.
2. Pass expensive children as JSX (via `children`) so a parent state change re-renders the parent but skips the stable child subtree; passing fresh elements re-renders the child on every parent update even when its props are unchanged.
3. Drive screen updates via state setters, never by mutating props or pre-existing variables during render; a mutation 'update' is invisible to reconciliation.
4. Reserve externally visible side effects for event handlers first, and only then `useEffect` as a last resort; network calls and analytics must never run during the render pass, which must stay side-effect-free for reconciliation.
5. Let reconciliation match list items by stable identity — React updates only what changed when items move, insert, or delete; recreated keys or omitted keys rebuild the entire list DOM each render, losing input and state.

Detection:
- `rg -n '\.push\(|\.splice\(|\+=|props\.\w+\s*=' --include=*.tsx src` — in-place mutation of props/state during render.
- `rg -n '(fetch|axios|await)\s*\([^)]*\)' --include=*.tsx src | rg -v 'onClick|useEffect|function'` — side effects in the render body.
- `rg -n '\.map\(.*=>.*<' --include=*.tsx src | rg -v 'key='` — unkeyed lists force React to recreate DOM on reorder.

Examples: examples/react-core--render-lifecycle.md (§N = Nth rule above)

## Sources

https://react.dev/learn/passing-props-to-a-component
https://react.dev/learn/keeping-components-pure
https://react.dev/learn/conditional-rendering
https://react.dev/learn/rendering-lists
https://react.dev/learn/referencing-values-with-refs
https://react.dev/reference/react/useRef
https://react.dev/reference/react-dom/components/common
https://react.dev/reference/react/Component
https://react.dev/reference/react/lazy
https://react.dev/reference/react/StrictMode
