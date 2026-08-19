# jbe-30yr knowledge base — react hooks — Best practices for React 19 hooks, grounded in react.dev official docs
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Rules of Hooks & eslint-plugin-react-hooks

1. Call Hooks only at the top level of a component or custom Hook — never inside an if/else branch, a loop, an early return, or any other non-top-level position. Hooks are position-sensitive by contract; a Hook that runs only on some renders or in a different order on other renders breaks React's calling convention and corrupts the hook state array.
2. Call Hooks only from React function components or custom Hooks. A Hook invoked from a plain JavaScript function, an event handler, or a utility module is a rules-of-hooks violation that React refuses to reconcile; route every Hook call through a React component or a function prefixed with the `use` convention.
3. Do not call Hooks inside loops, conditions, nested functions, try/catch/finally blocks, or functions passed to useMemo, useReducer, or useEffect. Conditionally calling useContext (or any Hook) based on a prop is the canonical violation — that conditional call sits inside a branch, so the call count diverges between renders.
4. Adopt eslint-plugin-react-hooks and ensure the `rules-of-hooks` and `exhaustive-deps` checks run in CI. Writing Hooks by hand and relying on manual review to catch violations is unacceptable; the linter is the enforcement layer that makes the top-level and top-of-component rules mechanically verifiable on every push.
5. Keep your component body a pure function so that, for identical inputs, every render yields the same Hooks order. Because every render of a pure function with the same inputs produces the same Hooks sequence, you must never try to conditionally call or reorder Hooks to skip work on some renders — that breaks purity and the Hooks call convention at once.

Detection:
```bash
# hooks in non-top-level or conditional positions
grep -rn '[A-Za-z]use[A-Z][a-zA-Z]*(' --include='*.tsx' --include='*.jsx' . | grep -E 'if |else|for \(|while \(|&&|\?|\{"true\}" |early'
# rule violations not covered by the linter (best-effort): find Hooks inside function bodies that aren't top-of-block
grep -rEn '^\s+(const |let ).*use(Hook|[A-Z][a-zA-Z]*)\(' --include='*.ts' --include='*.tsx' src/
# eslint-plugin-react-hooks not configured
grep -rn 'react-hooks' .eslintrc* eslint.config.* 2>/dev/null || echo "REACT_HOOKS_ESLINT_MISSING"
```

Examples: examples/react-hooks--rules-of-hooks-and-eslint.md (§1 = Rule 1, ... §5 = Rule 5)

## useEffect Semantics: Dependencies, Cleanup, and StrictMode

1. List every reactive value — props, state, and body-declared variables/functions — that your Effect reads in its dependency array. Choosing a smaller dependency array than the code reads, or suppressing the linter to omit deps, causes stale reads and missed synchronization; the dependency array must be an exact mirror of the reactive values the Effect body consumes.
2. Return a cleanup function that symmetrically undoes whatever your setup did, so the Effect can be interrupted by a change or by unmount. Omitting the cleanup logic that stops subscriptions, timers, sockets, or observers leaves resources live after the Effect is torn down.
3. Write Effects idempotent to a development-only setup→cleanup→setup cycle so StrictMode's double-invocation produces no visible difference. Logging, subscribing, or mutating on setup with no corresponding undo in cleanup surfaces duplicate behavior in dev; the Effect must tolerate running setup, cleanup, then setup again.
4. Use an empty `[]` dependency array only when the setup reads no reactive values, for example a constant declared outside the component. Passing `[]` while the Effect body reads props or state is a silent stale-read bug and a linter violation.
5. Create objects and functions inside the Effect instead of depending on render-created ones that churn every render. Depending on a fresh object/function literal that reconstitutes each render makes the Effect over-run on every render; construct ephemeral values inside the Effect body so they are not dependencies.
6. Only use an Effect to synchronize with an external system; if nothing external is involved, move the logic into an event handler or a derived computation. Using useEffect as a catch-all to compute derived UI, or to run a fetch on mount that a handler would handle, adds re-runs and delay for no synchronization benefit.
7. Treat Effects as client-only and never rely on them to run during server rendering. Because Effects do not run on the server, any critical initialization that must happen server-side must live outside an Effect — do not write server-critical logic inside useEffect.

Detection:
```bash
# [] deps on an Effect whose body reads props/state
grep -rEn 'useEffect\(\([^)]*\) => \{' --include='*.tsx' --include='*.jsx' src/ | grep -A5 'useEffect' | grep -E '\b(props\.|state\.|[a-zA-Z]+state|[a-zA-Z]+)\b' 
# Effects with a setup but no cleanup (no return from the effect fn)
grep -rEn 'useEffect\(\([^)]*\) => \{' --include='*.tsx' src/ | grep -A8 '=> {' | grep -vE 'return|return \('
# Effects with a non-empty effect fn but no dep array
grep -rEn 'setInterval|setTimeout|addEventListener|subscribe' --include='*.tsx' src/ | grep -vE 'clearInterval|clearTimeout|removeEventListener|unsubscribe|return .*=>|, \[\])'
```

Examples: examples/react-hooks--useeffect-dependencies-and-cleanup.md (§1 = Rule 1, ... §7 = Rule 7)

## Stale Closures & Race Guards in Async Effects

1. Use the functional updater `setCount(c => c + 1)` instead of reading stale state inside setInterval or long-running callbacks. Capturing an old state value in a closure (for example `count + 1`) inside an Effect with missing dependencies bakes a stale value into the callback and updates never accumulate.
2. Guard async Effects against race conditions with an ignore flag that is set in cleanup before the promise resolves. Calling setState after an await for a response that has since been superseded by a newer request corrupts state; set `ignore = true` in cleanup and check it before each post-await setState.
3. Read the latest props/state inside an Effect without triggering restarts by using useEffectEvent for that logic. Adding a state value as a dependency only to end stale reads re-runs the Effect on every change; an Effect Event lets you read the freshest value while keeping the Effect dependency array stable.
4. Move values you want to read without reacting to outside the component so they become non-reactive. Recreating a constant or config object inside the component and adding it to the dependency array forces needless Effect churn; hoist such values so they are stable and absent from the dependencies.

Detection:
```bash
# setState after await inside an async Effect without an ignore flag
grep -rEn 'await ' --include='*.tsx' --include='*.jsx' src/ | grep -A3 'useEffect' | grep -E 'set[A-Z].*\('
# stale count + 1 / state-in-closure patterns
grep -rEn '(count|\w+State) \+ 1|setInterval' --include='*.tsx' src/ | grep -vE '(c =>|prev =>|setCount\(c)'
# fetch/setState race risk in async effects
grep -rEn 'async \(\) => \{|\.then\(' --include='*.tsx' src/ | grep -E 'useEffect'
```

Examples: examples/react-hooks--stale-closures-and-race-guards.md (§1 = Rule 1, ... §4 = Rule 4)

## useMemo / useCallback: Avoid Premature Memoization

1. Treat useMemo as a pure performance optimization and never rely on it for correct behavior. Depending on useMemo as a semantic guarantee that a value will be cached is a misuse — React may discard the cached value at any time, so correctness must never hinge on memoization.
2. Skip useMemo unless the calculation is genuinely expensive, such as creating or looping over thousands of objects. Wrapping trivial string/array building in useMemo before any measured performance problem exists adds indirection without benefit.
3. Use useCallback only when you pass the same function reference to a memoized child component. Wrapping every handler in useCallback even though the receiving component is not memoized buys nothing, since the memo only matters when a memoized child compares against the previous reference.
4. Memoize nothing preemptively; add useMemo/useCallback only after profiling shows a real re-render bottleneck. Memoizing as much as possible up front reduces readability, and one always-fresh value in the dependency chain defeats the entire point by breaking the memo anyway.
5. Explicitly return your memoized object instead of using shorthand. Writing `useMemo(() => ({ ... }), deps)` with a bare object-literal body silently returns undefined, because an arrow with braces needs an explicit `return`; always use `useMemo(() => ({ ... }), deps)` with the explicit return.
6. Create a new function each render only when it breaks memo; function creation itself is not a problem to avoid. Avoid treating fresh functions or object literals as inherently expensive — creation cost is trivial, and the only reason to stabilize them is a memoized consumer that would otherwise re-render.

Detection:
```bash
# shorthand useMemo/useCallback without explicit return
grep -rEn 'use(Memo|Callback)\(\(\) => \{ [^}]* \}' --include='*.tsx' --include='*.jsx' src/ || true
# useMemo over trivial expressions
grep -rEn 'useMemo\(\(\) => ("|\x27|[A-Za-z]+ \+|\.map\(|\.join\()' --include='*.tsx' src/ 
# every handler wrapped in useCallback
grep -rEn 'useCallback' --include='*.tsx' src/ | wc -l
# memo usage without a memo() consumer
grep -rEln 'useCallback' --include='*.tsx' src/ | while read f; do grep -L 'memo(' "$f"; done
```

Examples: examples/react-hooks--premature-memoization.md (§1 = Rule 1, ... §6 = Rule 6)

## useRef vs State: When Each Is Right

1. Use useState for information that must be displayed on the screen, because state changes trigger a re-render. Storing UI-facing values in a ref updates silently without re-rendering, so the screen never reflects the change.
2. Use useRef for values you need to persist across renders and change without triggering a re-render, such as interval IDs or mutable handles. Tracking a timer or mutable handle in state re-renders on every tick for no user-visible reason.
3. Read or write ref.current only in event handlers or Effects, never during the render body. Reading or writing `myRef.current` inside the component body breaks the purity expectations of rendering, and React does not preserve such updates across renders.
4. Attach a ref to a DOM node and read node-style mutations such as focus or scroll from event handlers or Effects after mount. Trying to read a DOM ref.current as a value rendered into JSX is invalid because it is null before mount.
5. Forward a ref explicitly when a custom component should expose its inner DOM node. Passing ref to a custom component and expecting it to bind to its underlying DOM node automatically fails unless the component forwardRefs that node; without an explicit forwardRef, ref is not connected to any DOM node.

Detection:
```bash
# ref.current read or written inside the render body
grep -rEn '\bref\.current' --include='*.tsx' --include='*.jsx' src/ | grep -vE 'onClick|useEffect|useLayoutEffect|useCallback|addEventListener'
# a ref.current used as a JSX value (rendered) — null before mount
grep -rEn '\{[^}]*ref\.current[^}]*\}|\{[^}]*\.current[^}]*\}' --include='*.tsx' src/
# refs declared but never callback/forwarded on a custom component
grep -rEn 'useRef<' --include='*.tsx' src/
```

Examples: examples/react-hooks--useref-vs-state.md (§1 = Rule 1, ... §5 = Rule 5)

## useLayoutEffect & useSyncExternalStore

1. Use useLayoutEffect only when you must read layout, such as getBoundingClientRect, and commit state before the browser paints. Measuring and updating the DOM in useEffect happens after paint, causing a visible flicker from the wrong position.
2. Prefer useEffect over useLayoutEffect for default side effects, since useLayoutEffect blocks the browser paint. Reaching for useLayoutEffect for ordinary side effects slows the app by blocking repaint; reserve it for layout-critical pre-paint work only.
3. Read external stores such as Redux or Zustand during render with useSyncExternalStore, passing a subscribe and getSnapshot function. Reading an external store from an inline effect and copying it to state can flicker or skip updates; useSyncExternalStore reads synchronously during render to keep the view consistent.
4. Return an unsubscribe function from subscribe so useSyncExternalStore tears down the subscription cleanly. Subscribing to an external store without ever unsubscribing leaks listeners on unmount; the subscribe function must hand back the unsubscribe so the hook can detach.

Detection:
```bash
# setState from a manual external-store read in an effect (should be useSyncExternalStore)
grep -rEn 'getState\(\)|store\.getState|dispatch\(' --include='*.tsx' src/ || grep -rEn 'ExternalStore|externalStore' --include='*.tsx' src/
# useLayoutEffect used for ordinary (non-layout) side effects
grep -rEn 'useLayoutEffect' --include='*.tsx' src/ | grep -vE 'getBoundingClientRect|offsetHeight|offsetWidth|scrollHeight|clientHeight'
# subscribe without a returned unsubscribe
grep -rEn 'subscribe\(' --include='*.tsx' src/ | grep -vE 'return .*unsubscribe|=> *unsubscribe|-\.unsubscribe'
```

Examples: examples/react-hooks--uselayouteffect-and-sync-external-store.md (§1 = Rule 1, ... §4 = Rule 4)

## Custom Hooks: Reusing Stateful Logic

1. Name custom Hooks starting with `use` followed by a capital letter, and give the `use` prefix only to functions that call Hooks. Naming a hook-less helper `useSorted`, or failing to name a stateful function with `use`, breaks React's rule-inference convention and both misleads readers and disables linting.
2. Treat each custom Hook call as owning independent state; sharing a hook never shares its state between callers. Assuming two calls to the same custom Hook share the same state or the same effect is wrong — each call gets its own isolated state and effects.
3. Call only Hooks at the top level of the custom Hook body, and keep the Hook's code pure like a component body. Calling a Hook conditionally or mutating shared data inside a custom Hook violates the top-level rule and pollutes other components.
4. Extract an Effect into a custom Hook when it synchronizes with an external system, so intent and data flow are explicit. Leaving one-off external-system Effects inline and duplicating them across components scatters the synchronization and makes the contract implicit.
5. Start Effects by using the React API directly rather than inventing lifecycle hooks like useMount or useEffectOnce. Wrapping Effects in custom lifecycle hooks fits poorly into the React paradigm and hides the dependency contract that the dependency array is meant to expose.

Detection:
```bash
# 'use' name on a function that does not call any Hook
grep -rEn 'function use[A-Z]' --include='*.ts' --include='*.tsx' lib/ src/ | while read line; do f="${line%%:*}"; name="$(echo "$line" | grep -oE 'use[A-Z][a-zA-Z]*');; grep -L 'use[A-Z][a-zA-Z]*(' "$f" ; done
# non-'use' function calling Hooks (stateful but misnamed)
grep -rEn 'function [a-z][A-Za-z]*\(' --include='*.ts' --include='*.tsx' lib/ src/ | while read f; do grep -qE 'useState|useEffect|useRef|useMemo|useCallback' "$f" && echo "HOOK_CALLER_WITHOUT_USE_PREFIX: $f"; done
# duplicated inline Effects that should be custom hooks
grep -rcE 'useEffect' --include='*.tsx' src/ | sort -t: -k2 -rn | head
```

Examples: examples/react-hooks--custom-hooks.md (§1 = Rule 1, ... §5 = Rule 5)

## React 19: useTransition, useOptimistic, useActionState, useEffectEvent

1. Mark non-urgent state updates — large list renders, navigation, tabs — as Transitions with startTransition so they stay interruptible and non-blocking. Performing heavy synchronous state updates in urgent handlers freezes the UI; a Transition tells React this update is lower-priority and can be interrupted.
2. Wrap only the state-changing code inside startTransition, since Transitions interrupt and can be superseded by other updates. Queuing state updates after an await or setTimeout outside the startTransition callback escapes the Transition and makes the update urgent again.
3. Drive optimistic UI with useOptimistic, calling its setter only from within an Action so it reverts to real state when the Action settles. Calling the useOptimistic setter outside an Action triggers a warning and an immediate revert; optimistic state only persists while the matching Action is pending.
4. Use the reducer form `useOptimistic(currentState, reducer)` so optimistic state recomputes from fresh base state while an Action is pending. Reading stale base state to build the optimistic value is wrong when the underlying data can change mid-Action; the reducer re-derives from the current base state.
5. Capture form submission results with useActionState, passing the returned dispatchAction to the form's action prop so React wraps submission in a Transition. Managing form submit state manually with useState plus useEffect skips the built-in action state and its pending/formData handling.
6. Write the useActionState reducer with the `(previousState, actionPayload)` signature, reading FormData from the second argument. Treating the submitted FormData as the first argument of the action reducer shadows previous state and misorders the reducer contract.
7. Read latest props/state inside an Effect with useEffectEvent and omit the Effect Event from the dependency array. Including an Effect Event in the dependency array is flagged by the linter and makes the Effect re-run every render.
8. Invoke Effect Events only from Effects or other Effect Events, never from event handlers, and do not pass them to child components. Calling an Effect Event from an onClick or passing it down as a prop to another component violates the Event's contract and its non-reactive semantics.
9. Reserve useEffectEvent for genuine event-flavored logic; do not use it to hide dependencies from the dependency array. Wrapping reactive reads in an Effect Event just to silence the exhaustive-deps linter is a misuse that masks real dependency relationships.

Detection:
```bash
# setState-in-progress tracked with useState+useEffect instead of useActionState (form)
grep -rEn 'action=[{"]|onSubmit' --include='*.tsx' src/ | grep -E 'useState|useEffect'
# useOptimistic setter called outside an Action
grep -rEn 'setOptimistic\(' --include='*.tsx' src/ | grep -vE 'startTransition|async |() => '
# Effect Event included in deps
grep -rEn 'useEffectEvent|EffectEvent' --include='*.tsx' src/ | grep -E ',\s*\[|[,)]\s*\n\s*\['
# state update queued after await outside a Transition
grep -rEn 'await .*;\s*\n\s*set[A-Z]' --include='*.tsx' src/
```

Examples: examples/react-hooks--react-19-action-hooks.md (§1 = Rule 1, ... §9 = Rule 9)

## Sources
https://react.dev/reference/rules/rules-of-hooks
https://react.dev/reference/react/useEffect
https://react.dev/reference/react/useEffect#reading-latest-props-and-state
https://react.dev/reference/react/useEffectEvent
https://react.dev/reference/react/useMemo
https://react.dev/reference/react/useCallback
https://react.dev/reference/react/useRef
https://react.dev/reference/react/useLayoutEffect
https://react.dev/reference/react/useSyncExternalStore
https://react.dev/learn/reusing-logic-with-custom-hooks
https://react.dev/reference/react/useTransition
https://react.dev/reference/react/useOptimistic
https://react.dev/reference/react/useActionState
