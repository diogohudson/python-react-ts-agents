# jbe-30yr examples — react-hooks.md § rules-of-hooks-and-eslint

### §1 — Call Hooks only at the top level of a component or custom Hook — never inside an if/else branch, a loop, an early return, or any other non-top-level position

**Simple — right**
```tsx
import { useState } from "react"

export function Viewer({ showPanel }: { showPanel: boolean }) {
  const [active, setActive] = useState("")
  return (
    <div onClick={() => setActive("tab")}>
      {showPanel ? <span>{active}</span> : null}
    </div>
  )
}
```
**Simple — wrong** — violates: "Call Hooks only at the top level of a component or custom Hook — never inside an if/else branch, a loop, an early return"
```tsx
import { useState } from "react"

export function Viewer({ showPanel }: { showPanel: boolean }) {
  if (showPanel) {
    // conditional Hook: only runs when showPanel is true
    const [active, setActive] = useState("")
  }
  return <div>panel</div>
}
```
Why it fails: `useState` is called inside an `if` branch, so its position in the render sequence changes between renders (runs when `showPanel` is true, skipped when false). React's hook state array does not record the branch that fired — it records the call order — so the state slot for every later Hook shifts and the component desyncs.

**Complex — right**
The quotery.io screensaver idle timer invokes `useRef` and `useEffect` unconditionally at the top of the `useIdleTimer` custom Hook, and the only conditional (`if (!enabled) return`) sits *after* all Hook calls inside the Effect body, not in the Hook body — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/screensaver/use-idle-timer.ts:14-16`:
```tsx
import { useEffect, useRef } from "react"
import { IDLE_RESET_THROTTLE_MS } from "./constants"

export function useIdleTimer({ enabled, timeoutMs, onIdle }: UseIdleTimerOpts): void {
  const onIdleRef = useRef(onIdle)          // top-level call, every render
  onIdleRef.current = onIdle                 // assignment in body, not a Hook

  useEffect(() => {                           // top-level call, every render
    if (!enabled) return                      // early return happens INSIDE the Effect
    // ... attach listeners, arm timer ...
  }, [enabled, timeoutMs])
}
```
**Complex — wrong** — violates: "Call Hooks only at the top level of a component or custom Hook — never inside an if/else branch, a loop, an early return"
```tsx
import { useEffect, useRef } from "react"

export function useIdleTimer({ enabled, timeoutMs, onIdle }: UseIdleTimerOpts): void {
  const onIdleRef = useRef(onIdle)
  if (enabled) {
    useEffect(() => {                      // Hook AFTER the conditional → illegal
      onIdleRef.current = onIdle
    }, [onIdle])
  }
  // ...
}
```
Why it fails: the `useEffect` call is placed after an `if` so it only runs when `enabled` is true. Flipping `enabled` from true→false removes one Hook from the sequence mid-lifecycle; React's hook array for the component no longer lines up and the custom Hook desyncs. The real `use-idle-timer.ts` instead guards *inside* the Effect (line 20 `if (!enabled) return`), keeping every Hook top-level.

### §2 — Call Hooks only from React function components or custom Hooks

**Simple — right**
```tsx
import { useState } from "react"

function formatLabel(count: number) {
  return `${count} items`   // plain helper, no Hook call
}

export function Cart() {
  const [count, setCount] = useState(0)
  return <span>{formatLabel(count)}</span>
}
```
**Simple — wrong** — violates: "Call Hooks only from React function components or custom Hooks"
```ts
// utils/format.ts — a plain module function, NOT a component or custom Hook
import { useState } from "react"

export function formatLabel() {
  const [count, setCount] = useState(0)   // useState invoked from a plain utility fn
  return `${count} items`
}
```
Why it fails: `useState` is called from a plain utility module function, which React treats as an ordinary function — not a component and not a `use`-prefixed custom Hook. React refuses to reconcile its hook array there, and the `useState` has no governing component instance.

**Complex — right**
The quotery.io auth hook is a top-level `useContext` call inside a `use`-prefixed custom Hook named `useAuth`, so its rendering state is owned by the consuming component rather than by a plain function — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/providers/use-auth.ts:4-9`:
```tsx
import { useContext } from "react"
import { AuthContext } from "./auth-provider"

export function useAuth() {              // custom Hook: `use` prefix + calls a Hook
  const context = useContext(AuthContext)
  if (context === undefined)
    throw new Error("useAuth must be used within an AuthProvider")
  return context
}
```
**Complex — wrong** — violates: "Call Hooks only from React function components or custom Hooks"
```ts
// services/session.ts — routing a Hook out of a component into a plain service module
import { useContext } from "react"
import { AuthContext } from "../app/providers/auth-provider"

export function getSessionToken() {       // NOT a component, NOT `use`-prefixed
  const context = useContext(AuthContext) // Hook called from a plain function
  return context?.token
}
```
Why it fails: `getSessionToken` is an ordinary function with no `use` prefix and no component identity, yet it calls `useContext`. React rejects the hook call outside render scope. The fix is what `use-auth.ts` does: reach `AuthContext` only through a `use`-prefixed custom Hook.

### §3 — Do not call Hooks inside loops, conditions, nested functions, try/catch/finally blocks, or functions passed to useMemo, useReducer, or useEffect

**Simple — right**
```tsx
import { useEffect, useState } from "react"

export function Users({ ids }: { ids: string[] }) {
  const [selected, setSelected] = useState<string[]>([])
  useEffect(() => {
    // logic lives here; the Hook call itself stays top-level
    setSelected([])
  }, [ids])
  if (selected.length === 0) return <span>none</span>
  return <span onClick={() => setSelected([])}>clear</span>
}
```
**Simple — wrong** — violates: "Do not call Hooks inside loops, conditions, nested functions, try/catch/finally blocks"
```tsx
import { useState } from "react"

export function Users({ ids }: { ids: string[] }) {
  try {
    const [selected, setSelected] = useState<string[]>([])  // Hook inside try/catch
  } catch (e) {
    console.error(e)
  }
  return <span>users</span>
}
```
Why it fails: `useState` is called inside a `try` block, so it is conditionally executed at a non-top-level position. Hooks cannot live in try/catch/finally because those blocks can short-circuit — the call count diverges between renders and React's hook array corrupts.

**Complex — right**
The quotery.io `useAuth` consumer pattern reads `useContext` once, then raises an error after the Hook call — no Hook is ever placed inside a conditional branch — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/app/providers/use-auth.ts:6-7`:
```tsx
export function useAuth() {
  const context = useContext(AuthContext)          // Hook at top level
  if (context === undefined) throw new Error("...") // guard AFTER the Hook call
  return context
}
```
**Complex — wrong** — violates: "Do not call Hooks inside loops, conditions, nested functions, try/catch/finally blocks"
```tsx
import { useState } from "react"
import { useQuery } from "@tanstack/react-query"   // TanStack Query 5

export function FeatureList({ flag }: { flag: boolean }) {
  // a canonical violation: conditionally calling useContext/Hook based on a prop
  const feature = flag ? useFeatureState() : undefined   // conditional Hook call
  const { data } = useQuery({ queryKey: ["features"], queryFn: () => fetchFeatures() })
  return <span>{feature ?? data}</span>
}

function useFeatureState() {
  return useState(false)                                // Hook inside a nested fn path
}
```
Why it fails: `useFeatureState` is invoked only when `flag` is truthy, so the hooks-of-hooks sequence differs by render. When `flag` flips, a Hook disappears from the chain in the middle, and the `useQuery` slot for every Hook below it is wrong. Conditional Hook calls based on a prop are explicitly the canonical violation in this rule.

### §4 — Adopt eslint-plugin-react-hooks and ensure the `rules-of-hooks` and `exhaustive-deps` checks run in CI

**Simple — right**
```bash
# eslint.config.js
import reactHooks from "eslint-plugin-react-hooks"
export default defineConfig([
  {
    files: ["**/*.{ts,tsx}"],
    extends: [reactHooks.configs.flat.recommended],   // enables rules-of-hooks + exhaustive-deps
    languageOptions: { ecmaVersion: 2020, globals: globals.browser },
  },
])
```
**Simple — wrong** — violates: "Adopt eslint-plugin-react-hooks and ensure the `rules-of-hooks` and `exhaustive-deps` checks run in CI"
```js
// eslint.config.js — react-hooks plugin absent entirely
import js from "@eslint/js"
export default defineConfig([{ files: ["**/*.{ts,tsx}"], extends: [js.configs.recommended] }])
```
Why it fails: no eslint-plugin-react-hooks means `rules-of-hooks` and `exhaustive-deps` are not running, so the top-level and top-of-component rules from §1–§3 are only caught by manual review. A stale-effect bug ships silently to CI.

**Complex — right**
The quotery.io UI already opts into the recommended flat config for the React Hooks plugin, so both `rules-of-hooks` and `exhaustive-deps` run as part of the lint step — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/eslint.config.js:6-7,24-28`:
```js
import reactHooks from "eslint-plugin-react-hooks"
import reactRefresh from "eslint-plugin-react-refresh"
import tseslint from "typescript-eslint"

export default defineConfig([
  globalIgnores(["dist"]),
  {
    files: ["**/*.{ts,tsx}"],
    extends: [
      js.configs.recommended,
      tseslint.configs.recommended,
      reactHooks.configs.flat.recommended,   // activates rules-of-hooks + exhaustive-deps
      reactRefresh.configs.vite,
    ],
    languageOptions: { ecmaVersion: 2020, globals: globals.browser },
  },
])
```
**Complex — wrong** — violates: "Adopt eslint-plugin-react-hooks and ensure the `rules-of-hooks` and `exhaustive-deps` checks run in CI"
```js
// eslint.config.js — plugin imported but never wired into `extends`
import reactHooks from "eslint-plugin-react-hooks"

export default defineConfig([
  {
    files: ["**/*.{ts,tsx}"],
    // comment: "we'll enable hooks rules soon" — but nothing activates them
    extends: [js.configs.recommended, tseslint.configs.recommended],
  },
])
```
Why it fails: importing the plugin does nothing — the check only turns on when `reactHooks.configs.*` (or an explicit `rules: { "react-hooks/rules-of-hooks": "error", "react-hooks/exhaustive-deps": "error" }`) is in the config. With no such entry, a conditional `useEffect` or a missing dep array passes lint and CI is green on a violation.

### §5 — Keep your component body a pure function so that, for identical inputs, every render yields the same Hooks order

**Simple — right**
```tsx
import { useState } from "react"

export function Toggle({ step = 1 }: { step?: number }) {
  const [count, setCount] = useState(0)   // same single Hook call on every render
  const next = count + step
  return (
    <button type="button" onClick={() => setCount(c => c + step)}>
      {next}
    </button>
  )
}
```
**Simple — wrong** — violates: "Keep your component body a pure function so that, for identical inputs, every render yields the same Hooks order"
```tsx
import { useState } from "react"

export function Toggle({ on }: { on: boolean }) {
  const hook = on ? useState(0) : null          // reorders/skips Hooks to skip work
  return <button type="button">{hook?.[0]}</button>
}
```
Why it fails: calling `useState` conditionally to "skip work on some renders" reorders the Hooks sequence by input. A pure component with the same inputs must yield the same Hooks order every render; this one yields one Hook when `on` is true and zero when false, breaking both purity and the calling convention at once.

**Complex — right**
The quotery.io screensaver idle timer keeps the render body pure: the `enabled` flag is read only *inside* the Effect's setup (where it decides whether to attach listeners), never to conditionally call the Hooks themselves — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/screensaver/use-idle-timer.ts:19-21`:
```tsx
const onIdleRef = useRef(onIdle)
onIdleRef.current = onIdle

useEffect(() => {
  if (!enabled) return                       // purity kept: both Hooks always run
  // attach listeners only when enabled ...
}, [enabled, timeoutMs])
```
**Complex — wrong** — violates: "Keep your component body a pure function so that, for identical inputs, every render yields the same Hooks order"
```tsx
import { useRef, useEffect } from "react"

export function useIdleTimer({ enabled, timeoutMs, onIdle }: UseIdleTimerOpts): void {
  const onIdleRef = useRef(onIdle)
  // trying to skip work by conditionally omitting the Effect → reorders Hooks
  if (enabled) useEffect(() => { onIdleRef.current = onIdle }, [timeoutMs])
  else useEffect(() => { /* noop cleanup path */ }, [])
}
```
Why it fails: the two branches call `useEffect` with different dependency arrays and different bodies, so the Hooks sequence depends on `enabled`. A component that is otherwise pure with identical inputs now yields different Hooks order across renders — the calling convention and purity break at once. The real `use-idle-timer.ts` keeps both Hooks unconditional and moves the `enabled` decision into the Effect body.
