# jbe-30yr examples — react-core.md § refs

Topic: **Refs, Refs-as-Props & Cleanup** — 8 rules. Stack used in Complex examples: React 19, Vite 8, TS 6, Tailwind 4, TanStack Query 5.

### §1 — Hold DOM nodes and non-rendering values (timeout ids, interval ids, imperative handles) in `useRef`, which returns `{ current: ... }`; do not store timer ids in state, which forces pointless re-renders.

**Simple — right**
```tsx
// An interval id is not something that renders anything. Keep it out of state.
function Poller() {
  const timer = useRef<ReturnType<typeof setInterval> | null>(null)

  function start() {
    timer.current = setInterval(() => poll(), 5000)
  }
  function stop() {
    clearInterval(timer.current)
    timer.current = null
  }
  return <button onClick={start}>start</button>
}
```

**Simple — wrong** — violates: "Hold DOM nodes and non-rendering values ... in `useRef`; do not store timer ids in state, which forces pointless re-renders."
```tsx
function Poller() {
  const [timerId, setTimerId] = useState<number | null>(null)

  function start() {
    const id = window.setInterval(() => poll(), 5000)
    setTimerId(id) // << sets state -> schedules a re-render nothing asked for
  }
  function stop() {
    clearInterval(timerId)
    setTimerId(null)
  }
  return <button onClick={start}>start</button>
}
```
Why it fails: every `setTimerId` bumps the state and React re-renders `Poller`, even though `timerId` never appears in the JSX output. Each tick of the interval would otherwise be invisible; storing it in state turns a hidden bookkeeping value into a render driver for zero UI benefit.

**Complex — right**
```ts
// ui/src/features/insights/hooks/use-waiting-message.ts:11-13
// Non-rendering handles (index + interval id) live in refs; state only
// holds the actual timer text that renders.
export function useWaitMessage(delayMs = 800) {
  const [waitText, setWaitText] = useState<string>("")
  const idxRef = useRef(0)                                   // §1: cursor, never renders
  const intervalRef = useRef<ReturnType<typeof setInterval> | null>(null) // §1: timer id, never renders

  useEffect(() => {
    intervalRef.current = setInterval(() => {
      idxRef.current = (idxRef.current + 1) % MESSAGES.length
      setWaitText(MESSAGES[idxRef.current]) // only this drives a render
    }, delayMs)
    return () => clearInterval(intervalRef.current ?? undefined)
  }, [delayMs])
  return waitText
}
```
Real-project reference: the pattern of holding the interval id and a cursor counter in refs (`idxRef`, `intervalRef`), and pushing only display text into `useState`, matches `ui/src/features/insights/hooks/use-waiting-message.ts:11-13`.

**Complex — wrong**
```ts
const [waitIndex, setWaitIndex] = useState(0)
const [intervalId, setIntervalId] = useState<number | null>(null)

useEffect(() => {
  setIntervalId(window.setInterval(() => {
    setWaitIndex((i) => (i + 1) % MESSAGES.length) // re-render
  }, delayMs))
  return () => { if (intervalId) clearInterval(intervalId) } // stale capture
}, [delayMs])
```
Why it fails: both `waitIndex` (a plain cursor that never renders) and `intervalId` are held in `useState`, so each state write forces a re-render of the hook's host component for data that contributes nothing to JSX. Worse, the cleanup closure captured the *initial* `intervalId` value — because the effect has an empty-ish dep array, `clearInterval(intervalId)` clears the wrong id. Refuting the rule: the id belongs in `ref.current` so cleanup reads the live value.

---

### §2 — Choose `useState` for any value that must trigger a re-render and `useRef` only for values readable by handlers/effects that never drive output; mutating `ref.current` does not re-render the UI.

**Simple — right**
```tsx
function SearchInput() {
  const [query, setQuery] = useState("")   // renders the value -> state
  const lastFocused = useRef(false)        // never rendered -> ref
  return <input value={query} onFocus={() => (lastFocused.current = true)} onChange={(e) => setQuery(e.target.value)} />
}
```

**Simple — wrong** — violates: "Choose `useState` for any value that must trigger a re-render and `useRef` only for values readable by handlers/effects that never drive output; mutating `ref.current` does not re-render the UI."
```tsx
function SearchInput() {
  const queryRef = useRef("")
  return <input defaultValue={queryRef.current} onChange={(e) => (queryRef.current = e.target.value)} placeholder="type here" />
}
```
Why it fails: the displayed value is mutated into `ref.current`, but a ref read/write never schedules a render. The user types; `onChange` updates `ref.current`; React never re-renders, so the input's rendered output is not driven by the change and any derived UI (a "results:" label, character count) stays stale. A value that must flow into output belongs in `useState`, period.

**Complex — right**
```ts
// ui/src/features/insights/components/ai-chat.tsx:78,83-91,114
// The just-rendered message count is bookkeeping for the auto-scroll
// effect; it never renders, so it is a ref — mutating it must NOT re-render.
const scrollRef = useRef<HTMLDivElement>(null)
const msgCountRef = useRef(messages.length) // §2: must NOT drive a render

useEffect(() => {
  if (messages.length > msgCountRef.current) {
    msgCountRef.current = messages.length
    scrollRef.current?.scrollTo({ top: scrollRef.current.scrollHeight }) // imperative DOM op
  }
}, [messages])

return (
  <div ref={scrollRef} className="flex-1 overflow-y-auto px-4 py-3 space-y-3">
    {messages.map((m) => <ChatMessage key={m.id} message={m} />)}
  </div>
)
```
Real-project reference: exactly the `scrollRef` / `msgCountRef` split in `ui/src/features/insights/components/ai-chat.tsx:78` and `:83-91` — the count feeds an effect that imperatively scrolls, and deliberately never reaches JSX, so bumping it must not re-render the chat list.

**Complex — wrong**
```tsx
const [msgCount, setMsgCount] = useState(messages.length)

useEffect(() => {
  if (messages.length > msgCount) {
    setMsgCount(messages.length)                    // re-render: forces full chat re-render
    scrollRef.current?.scrollTo({ top: scrollRef.current.scrollHeight })
  }
}, [messages, msgCount])
```
Why it fails: `msgCount` is a pure bookkeeping count that appears nowhere in the JSX, yet it lives in state. Every new message triggers `setMsgCount`, scheduling an extra re-render of the entire chat pane purely to persist a number the UI never prints — the exact "value readable by effects that never drive output should be a ref" violation. The scroll happens regardless; the state is pure waste plus a potentially noisy `msgCount` effect dep.

---

### §3 — Do not read or write `ref.current` during render except the narrow first-render-initialization case; read and write refs in handlers and effects, because React does not track ref changes and render-time reads behave unpredictably.

**Simple — right**
```tsx
function MountLogger() {
  const countRef = useRef(0)
  useEffect(() => {
    countRef.current += 1          // written in an effect, allowed
  })
  const handleClick = () => {
    console.log(countRef.current)  // read in a handler, allowed
  }
  return <button onClick={handleClick}>log</button>
}
```

**Simple — wrong** — violates: "Do not read or write `ref.current` during render except the narrow first-render-initialization case; read and write refs in handlers and effects."
```tsx
function Bad() {
  const countRef = useRef(0)
  countRef.current += 1            // ref write during render — undefined behavior
  return <p>rendered {countRef.current} times</p>
}
```
Why it fails: this writes `ref.current` in the render body. React does not track ref changes, so on the double-invocation pass (StrictMode) or a later re-render the counter is not a reliable count — it is an untracked side effect happening between the "same inputs must produce the same JSX" contract React relies on, and the produced output depends on how many times render happened to run, which is exactly what React is free to vary.

**Complex — right**
```ts
// ui/src/features/insights/components/drill-down-tooltip.tsx:27-40
// ref.current is read only inside the effect's click handler — never in render.
useEffect(() => {
  if (!info) return
  const handler = (e: MouseEvent) => {
    if (ref.current && !ref.current.contains(e.target as Node)) {
      onDismiss()
    }
  }
  const timeout = setTimeout(() => document.addEventListener("click", handler), 0)
  return () => {
    clearTimeout(timeout)
    document.removeEventListener("click", handler)
  }
}, [info, onDismiss])
```
Real-project reference: `drill-down-tooltip.tsx:27-40` reads `ref.current` inside a `MouseEvent` handler attached by an effect — safe, because the read happens after mount, not during a render pass.

**Complex — wrong**
```tsx
function Tooltip({ info, onDismiss }: Props) {
  const ref = useRef<HTMLDivElement>(null)
  const isOutside = ref.current && !ref.current.contains(document.activeElement) // ref read during render
  return <div ref={ref}>{isOutside && <span>dismissed</span>}</div>
}
```
Why it fails: `ref.current` is read in the render body to decide `isOutside`. On the very first render `ref.current` is still `null` (the DOM node is attached only after React commits), so the expression is wrong on mount regardless of the actual hover state; on subsequent re-renders it silently reads whatever the DOM happened to be, an untracked value React's re-render scheduling does not account for. The result is JSX that varies based on unrelated DOM timing — precisely what §3 forbids.

---

### §4 — In React 19, pass `ref` to your own function component as a normal prop (`function MyInput({ ref }) { return <input ref={ref} />; }`) without `forwardRef`.

**Simple — right**
```tsx
// React 19 — no forwardRef wrapper needed.
function MyInput({ ref }: { ref: React.Ref<HTMLInputElement> }) {
  return <input ref={ref} />
}

function Parent() {
  const inputRef = useRef<HTMLInputElement>(null)
  return <MyInput ref={inputRef} />
}
```

**Simple — wrong** — violates: "In React 19, pass `ref` to your own function component as a normal prop ... without `forwardRef`."
```tsx
function MyInput({ ref }: { ref: React.Ref<HTMLInputElement> }) { // React 18 mental model
  return <input ref={ref} />
}
// React >=19 passes `ref` already — adding a manual forwardRef here is redundant styling
export const StableMyInput = forwardRef<HTMLInputElement, {}>(function (_, ref) {
  return <MyInput ref={ref} />
})
```
Why it fails: this wraps a function component that already accepts `ref` as an ordinary prop inside an unnecessary `forwardRef`. In React 19 `ref` is a plain prop delivered without `forwardRef`, so the extra wrapper is pure boilerplate that adds a layer, complicates the ref chain, and contradicts the rule's instruction to drop `forwardRef` entirely.

**Complex — right**
```ts
// React 19 canonical: define a component that accepts `ref` as a normal prop.
export function CodeMirrorArea({
  ref,
  value,
  onChange,
}: {
  ref: React.Ref<CodeMirrorView>
  value: string
  onChange: (v: string) => void
}) {
  const viewRef = useRef<CodeMirrorView | null>(null)
  const attach = (node: HTMLDivElement | null) => {
    if (!node) return
    const view = new EditorView({ parent: node, doc: value, updateListener: (u) => onChange(String(u.state.doc)) })
    viewRef.current = view
  }
  return <div ref={attach} className="h-full w-full" />
}
```
Real-project modeling: the project is on React 19.2 (`ui/package.json` "react": "^19.2.4") and canonical forwardRef-free forms like this are valid there; individual editors (`sql-editor.tsx`) keep their imperative view handle in a ref (§1) with the resource-owning attach logic cleaned up per §7.

**Complex — wrong**
```tsx
export const CodeMirrorArea = forwardRef<CodeMirrorView, Props>(function CodeMirrorArea(
  { value, onChange }: Props,
  ref,
) {
  // React 19 already delivers `ref`; the forwardRef is now redundant.
  return <EditorHost ref={ref} value={value} onChange={onChange} />
})
```
Why it fails: `forwardRef` is the React 18 way to bridge `ref` onto a function component. On React 19 the same `ref` arrives as a normal prop, so this wrapper adds a forwarding layer that buys nothing, forces an extra render indirection, and contradicts §4's directive to pass `ref` as a plain prop. Modern code should read `function CodeMirrorArea({ ref, value, onChange })`.

---

### §5 — Forward an accepted `ref` prop down to a child built-in element so it resolves to the underlying DOM node; otherwise `ref.current` stays null.

**Simple — right**
```tsx
function AutofocusInput({ ref }) {
  return <input ref={ref} />   // forward ref prop to the real <input> DOM node
}
```

**Simple — wrong** — violates: "Forward an accepted `ref` prop down to a child built-in element so it resolves to the underlying DOM node; otherwise `ref.current` stays null."
```tsx
function AutofocusInput({ ref }) {
  return <div className="shell"><input /></div>  // drops the ref prop entirely
}

const inputRef = useRef<HTMLInputElement>(null)
<AutofocusInput ref={inputRef} />
// inputRef.current === null forever
```
Why it fails: the component accepts `ref` but never forwards it to any built-in element, so no node is ever attached. `inputRef.current` stays `null`, and any `inputRef.current?.focus()` or reading `.value` is a silent no-op. §4 rejects `forwardRef` boilerplate, but §5 still requires that a plain `ref` prop be forwarded down to a built-in node for it to resolve.

**Complex — right**
```ts
// ui/src/features/insights/components/sql-editor.tsx:94,136
// Forwarding the "latest handler" through a ref is the forwarding pattern;
// §5's DOM form forwards a ref prop down to a built-in <textarea>/<div>.
const handleExecuteRef = useRef<() => void>(() => {})
handleExecuteRef.current = handleExecute   // always points at freshest closure

const execKeymap = useMemo(() => keymap.of([
  { key: "Mod-Enter", run: () => { handleExecuteRef.current(); return true } },
]), [])
```
Real-project reference: `sql-editor.tsx:136` writes `handleExecuteRef.current = handleExecute` so the Mod-Enter keymap closure resolves to the live handler — the same "forward through a ref so the real value (here: the executable node/handler) resolves" principle §5 names, applied to an imperative handle rather than a DOM node.

**Complex — wrong**
```tsx
function EditorHost({ view, ref }: { view: View; ref: React.Ref<HTMLDivElement> }) {
  return <div className="editor">{view.dom}</div> // ref never forwarded to a built-in
}
const hostRef = useRef<HTMLDivElement>(null)
<EditorHost view={view} ref={hostRef} />       // hostRef.current stays null
```
Why it fails: `EditorHost` accepts the `ref` prop but never forwards it to any built-in element, so React detaches nothing onto `hostRef`. Any consumer that links `hostRef.current` to scroll/measure/hit-test a real DOM node obtains `null` and silently fails — the exact behavior §5 exists to prevent. The ref must be forwarded down to the built-in element that owns the real DOM.

---

### §6 — Return a cleanup function from a callback ref so React calls it (instead of `null`) when the ref detaches, and call the old cleanup before invoking a new ref callback; do not rely on the backward-compatible callback-with-`null` detach path React plans to remove.

**Simple — right**
```tsx
function Measure() {
  const ref = (node: HTMLDivElement | null) => {
    if (!node) return
    measure(node)
    return () => stopMeasuring(node) // cleanup returned -> React calls it on detach
  }
  return <div ref={ref} />
}
```

**Simple — wrong** — violates: "Return a cleanup function from a callback ref so React calls it (instead of `null`) when the ref detaches ... do not rely on the backward-compatible callback-with-`null` detach path."
```tsx
function Measure() {
  const ref = (node: HTMLDivElement | null) => {
    if (node) {
      measure(node)
    } else {
      stopMeasuring()      // deprecated detach signal; React may stop calling this
    }
  }
  return <div ref={ref} />
}
```
Why it fails: it relies on React re-invoking the callback with `null` to signal detach. React has documented that this `node === null` detach path is only a backward-compatibility hack and plans to remove it in favor of the returned-cleanup contract. On a future React (or already under StrictMode's alternated setup/cleanup), `stopMeasuring` may never run from detach, leaking the ResizeObserver/IntersectionObserver subscription.

**Complex — right**
```ts
// Callback ref returns a cleanup: React calls it on detach (never relying on
// the deprecated node === null path). Balanced for StrictMode's extra cycle.
const attach = useCallback((node: SVGElement | null) => {
  if (!node) return
  const obs = new ResizeObserver(() => fitSankey(node))
  obs.observe(node)
  return () => obs.disconnect()   // §6: returned cleanup balances the acquire
}, [])

return <svg ref={attach} className="h-full w-full text-muted-foreground" />
```
Real-project modeling: callback-ref resource acquisition with a returned cleanup is the canonical contract §6/§7 demand; `sankey-renderer.tsx:50` (`const svgRef = useRef<SVGSVGElement>(null)`) shows the DOM ref concept in the renderer, and the ref-props/cleanup rules in this section apply to that `svgRef`'s lifecycle.

**Complex — wrong**
```tsx
const attach = useCallback((node: SVGElement | null) => {
  if (node) {
    const obs = new ResizeObserver(() => fitSankey(node))
    obs.observe(node)
  } else {
    obsRef.current?.disconnect() // expects the null-detach callback that React may drop
  }
}, [])
```
Why it fails: it depends on React invoking the callback with `null` on detach (`node === null`), then disconnecting inside that else branch. React's forward-compatible contract is a *returned cleanup function*, which this callback does not provide — so under StrictMode's extra setup/cleanup cycle, and on React versions that stop calling the null form, `disconnect()` never runs, leaving the observer attached every mount and double-observing under the double-invocation pass.

---

### §7 — Return cleanup from any ref callback that acquires resources (subscribes, adds to a list) so detach and re-attach stay balanced and nothing leaks across mounts.

**Simple — right**
```tsx
function Listener() {
  const ref = (node: HTMLDivElement | null) => {
    if (!node) return
    document.addEventListener("scroll", onScroll)
    return () => document.removeEventListener("scroll", onScroll) // balanced
  }
  return <div ref={ref}>...</div>
}
```

**Simple — wrong** — violates: "Return cleanup from any ref callback that acquires resources (subscribes, adds to a list) so detach and re-attach stay balanced and nothing leaks across mounts."
```tsx
function Listener() {
  const ref = (node: HTMLDivElement | null) => {
    if (node) {
      document.addEventListener("scroll", onScroll)  // acquires, no cleanup
    }
  }
  return <div ref={ref}>...</div>
}
```
Why it fails: every mount adds a `scroll` listener and never removes it. Each StrictMode double-invocation and every re-mount stacks another listener on `document`; total listeners grow without bound, `onScroll` fires increasingly many times per event, and the leak is invisible until memory/perf degrades. The acquire has no paired release, so detach/re-attach is unbalanced — exactly what §7 says to return cleanup for.

**Complex — right**
```ts
// ui-src-style (modeled on drill-down-tooltip.tsx:27-40): the effect acquires
// a document listener and returns cleanup; §7 lifts the same contract into a
// callback ref whose acquisition must balance release.
const attach = useCallback((node: HTMLDivElement | null) => {
  if (!node) return
  const obs = new ResizeObserver(() => clampTooltip(node))
  obs.observe(node)
  return () => obs.disconnect()   // §7: release matches acquire
}, [])

return <div ref={attach} className="fixed z-[60] rounded-lg border bg-card shadow-lg px-3 py-2" />
```
Real-project reference: the acquire/release balance mirrors how `drill-down-tooltip.tsx:27-40` attaches a `document` click listener in an effect and returns `removeEventListener`; §7 demands the same symmetry from a callback ref that subscribes or observes.

**Complex — wrong**
```tsx
const attach = useCallback((node: HTMLDivElement | null) => {
  if (node) {
    const obs = new ResizeObserver(() => clampTooltip(node))
    obs.observe(node)
  }
}, [])

return <div ref={attach} className="w-56" />
```
Why it fails: each time the node attaches (including StrictMode's extra setup cycle and any re-mount), a fresh `ResizeObserver` is created and `observe`d, but nothing ever disconnects the previous one. Observers accumulate per mount, the callback fires on stale observed nodes, and the wrapper grows unbounded — an unbalanced resource acquisition that §7 exists to catch. The fix is returning `() => obs.disconnect()` from the callback.

---

### §8 — Give each component instance its own ref rather than a shared module/global variable, so timers and DOM handles stay per-instance and clear/set cannot race between components.

**Simple — right**
```tsx
function Item({ name }) {
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null) // per-instance
  function onHover() {
    clearTimeout(timer.current)   // races only with this instance's own timer
    timer.current = setTimeout(() => flash(name), 300)
  }
  return <li onMouseEnter={onHover}>{name}</li>
}
```

**Simple — wrong** — violates: "Give each component instance its own ref rather than a shared module/global variable, so timers and DOM handles stay per-instance and clear/set cannot race between components."
```tsx
// module-scope shared timer — one timer for ALL <Item> instances
const hoverTimer: ReturnType<typeof setTimeout> | undefined = undefined

function Item({ name }) {
  function onHover() {
    clearTimeout(hoverTimer)
    globalThis.hoverTimer = setTimeout(() => flash(name), 300)
  }
  return <li onMouseEnter={onHover}>{name}</li>
}
```
Why it fails: the timer lives at module/global scope, so every `<Item>` shares the same slot. Hovering item A then item B clears A's pending timer with B's — A's `flash` never fires, and interleaved hover/unhover across instances cancels each other unpredictably. No instance owns its handle, so clear/set race freely between components, which is precisely the race §8 forbids.

**Complex — right**
```ts
// ui/src/features/insights/components/sql-editor.tsx:94
// Each (single) editor instance owns its own handleExecuteRef; nothing
// module-level is shared, so the Mod-Enter run cannot race with a sibling.
const handleExecuteRef = useRef<() => void>(() => {})

useEffect(() => {
  handleExecuteRef.current = handleExecute    // this instance's own latest closure
}, [handleExecute])

return (
  <EditorToolbar
    onRun={() => handleExecuteRef.current?.()}
    onSave={() => saveMutation.mutate()}
  />
)
```
Real-project reference: `sql-editor.tsx:94` allocates `handleExecuteRef` inside the component, so whatever "latest execute" a given editor instance captures belongs to that instance only — sibling editors can never stomp it. That is the per-instance ownership §8 demands, preserved even though the memoized keymap closure reads the ref rather than the value.

**Complex — wrong**
```ts
// module-level shared "latest execute" handle — every SQL editor instance
// reads and overwrites the SAME slot.
let latestExecute: () => void = () => {}

export function SqlEditor() {
  latestExecute = handleExecute   // races with any other <SqlEditor> on the page
  return <EditorToolbar onRun={() => latestExecute()} onSave={() => saveMutation.mutate()} />
}
```
Why it fails: `latestExecute` is a module-global, so two <SqlEditor> instances (e.g. one in a dashboard board and one in an AI side-by-side) write to and read from one shared slot. Mounting/updating editor B overwrites A's `latestExecute`; pressing Mod-Enter in A runs B's handler or a stale one — the per-instance ownership §8 requires is gone, and clear/set races across components. Each instance must own its own `useRef`.

---

*All §N above correspond to the rules in the "Refs, Refs-as-Props & Cleanup" section of `/Users/diogo/.claude/agents/jbe-30yr-kb/react-core.md`; Complex examples cite real stack (React 19) and, where applicable, files under `ui/src`.*
