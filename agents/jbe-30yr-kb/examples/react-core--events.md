# jbe-30yr examples — react-core.md § events

### §1 — Wire interactions to event-handler props such as `onClick`, `onChange`, and `onSubmit` on built-in elements, letting handlers run outside the render pass; never perform side effects in the render body because they 'belong to the component.'
**Simple — right**
```tsx
function LikeButton({ postId }: { postId: string }) {
  return (
    <button
      type="button"
      onClick={() => {
        /* run on click, outside render */
        console.log("liked", postId)
      }}
    >
      Like
    </button>
  )
}
```
**Simple — wrong** — violates: "never perform side effects in the render body"
```tsx
function LikeButton({ postId }: { postId: string }) {
  console.log("liked", postId) // side effect during render
  return <button type="button">Like</button>
}
```
Why it fails: The `console.log` runs every time this component renders — on every parent re-render, prop change, or context update — not once per click. React calls the render body for rendering, and render must be pure; any side effect written there fires on renders it had nothing to do with and breaks the purity contract that reconciliation relies on. The effect must go inside the `onClick` handler, which runs outside the render pass.
**Complex — right**
```tsx
// ui/src/features/profile/components/security-tab.tsx:70 — wired to the <form>
<form onSubmit={handleSubmit} className="space-y-4 max-w-sm">
```
**Complex — wrong**
```tsx
function SecurityTab() {
  // ⛔ side effect in the render body — mutates external state while rendering
  posthog?.capture("password_change_attempt") // fires on EVERY render, not on submit

  const [newPassword, setNewPassword] = useState("")
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault()
        /* real work */
      }}
    >
      {/* ... */}
    </form>
  )
}
```
Why it fails: The `posthog?.capture(...)` call sits in the render body, so every re-render − every `setNewPassword`, every parent update, StrictMode's development double-invocation − fires an analytics event that has nothing to do with a submit. `posthog` and other SDKs exist precisely to be called from event handlers (or `useEffect` for non-input-driven events), never from render. This is the exact pattern §1's detection grep (`rg -n 'analytics|gtag'` in the render body, not inside `onClick/onSubmit/useEffect`) is meant to catch.

### §2 — Put side effects that respond to user input in event handlers rather than in render or `useEffect`, since handlers always run outside rendering; pull API calls, mutations, and analytics out of the render body.
**Simple — right**
```tsx
function TrackButton({ onTrack }: { onTrack: () => void }) {
  return <button onClick={onTrack}>Track</button> // side effect lives in the handler
}
```
**Simple — wrong** — violates: "pull API calls, mutations, and analytics out of the render body"
```tsx
function TrackButton({ trackId }: { trackId: string }) {
  void fetch(`/api/track/${trackId}`) // fired on EVERY render
  return <button type="button">Track</button>
}
```
Why it fails: The `fetch` runs on every render, not when the user clicks. A network call in the render body fires on each parent update, remount, or StrictMode re-invocation, spamming the API with requests the user never asked for and causing React to re-run an impure render. The request must be dispatched from the event handler, which always runs outside rendering.
**Complex — right**
```tsx
// ui/src/features/profile/components/security-tab.tsx:37 — the exact pattern this rule endorses
const handleSubmit = async (e: React.FormEvent) => {
  e.preventDefault()
  if (!canSubmit) return
  setError("")
  setSaving(true)
  try {
    await changePassword({
      current_password: currentPassword,
      new_password: newPassword,
    })
    toast.success(
      t("security.password.success", {
        defaultValue: "Password changed. Your other sessions were signed out.",
      }),
    )
    setCurrentPassword("")
    setNewPassword("")
    setConfirmPassword("")
  } catch (err) {
    setError(translateApiError(err))
  } finally {
    setSaving(false)
  }
}
// security-tab.tsx:70  →  <form onSubmit={handleSubmit} ...>
```
**Complex — wrong**
```tsx
function SecurityTab() {
  const [newPassword, setNewPassword] = useState("")

  // ⛔ the API call lives in render — fires on every re-render, not on submit
  const { data, error } = useQuery({
    queryKey: ["change-password", newPassword],
    queryFn: () => changePassword({ current_password: "", new_password: newPassword }),
  })

  return (
    <form
      onSubmit={(e) => e.preventDefault()}
      onChange={() => setNewPassword("x")}
    >
      <PasswordInput
        value={newPassword}
        onChange={(e) => setNewPassword(e.target.value)}
      />
      <Button type="submit">Change password</Button>
    </form>
  )
}
```
Why it fails: The mutation was smuggled into `useQuery`'s `queryFn`, so it runs through TanStack Query's cache orchestration and the query re-executes on every change of `newPassword` (the queryKey depends on it) and on refetch — a password-change POST fired on keystrokes and refetches, not on submit. A state-changing side effect must be issued from `handleSubmit` (the event handler), where it runs exactly once per user action. §1's detection command flags this: `fetch/await` appears outside `onClick/onChange/onSubmit`/`useEffect`, i.e. in the render body through the query layer.

### §3 — Use state setters inside event handlers to update the screen, treating event handlers as the non-pure (side-effectful) layer; never mutate props or pre-existing objects from an input change.
**Simple — right**
```tsx
function Toggle() {
  const [on, setOn] = useState(false)
  return (
    <button onClick={() => setOn((v) => !v)}>
      {on ? "On" : "Off"}
    </button>
  )
}
```
**Simple — wrong** — violates: "never mutate props or pre-existing objects from an input change"
```tsx
function Toggle({ on, onToggle }: { on: boolean; onToggle: () => void }) {
  return (
    <button
      onClick={() => {
        on = !on        // ⛔ reassigning/mutating the `on` prop
        onToggle()       // parent never told of the value, state desyncs
      }}
    >
      {on ? "On" : "Off"}
    </button>
  )
}
```
Why it fails: `on` is a prop received from the parent — an immutable snapshot. Reassigning it inside the handler mutates the received value without going through `setState`, so React's reconciliation never sees the change and the UI does not re-render; the parent still holds the old `on`. Screen updates must come from state setters in the handler, and for prop-driven data you call the parent's callback (`onToggle`) with the new value so the parent re-renders with fresh props.
**Complex — right**
```tsx
// ui/src/features/profile/components/security-tab.tsx — state setters drive the screen update
const handleSubmit = async (e: React.FormEvent) => {
  e.preventDefault()
  if (!canSubmit) return
  setError("")                       // clears prior result
  setSaving(true)                    // flips button to "Changing…"
  // ...
  setCurrentPassword("")
  setNewPassword("")                 // resets inputs via state, not DOM mutation
  setConfirmPassword("")
}
// each input: onChange={(e) => setNewPassword(e.target.value)}
```
**Complex — wrong**
```tsx
function SecurityTab({ tenant }: { tenant: Tenant }) {
  // ⛔ mutates a pre-existing object received as a prop, inside the handler
  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault()
    tenant.security?.passwordChangedAt = new Date().toISOString() // mutating `tenant` prop
    await changePassword({ current_password: "", new_password: "x" })
  }
  return <form onSubmit={handleSubmit}>{/* ... */}</form>
}
```
Why it fails: `tenant` is a prop (in practice also the TanStack Query cache entry backing it). Assigning `tenant.security.passwordChangedAt` mutates that object in place, so the query cache's identity is unchanged; no re-render fires, and the next refetch overwrites the "update" as if nothing happened. The correct screen update is `setState` (e.g. `setSavedAt(...)`) or invalidating the query (`queryClient.invalidateQueries({ queryKey: ["tenant"] })`) so the parent's query layer re-fetches and passes fresh props. This is the "mutation 'update' is invisible to reconciliation" trap from §3.

### §4 — Treat event-handler code as free to run arbitrary side effects — a handler is NOT re-run by StrictMode for double-invocation debugging the way render and effects are, so impure handler logic is expected and normal.
**Simple — right**
```tsx
function SaveButton() {
  return (
    <button
      type="button"
      onClick={() => {
        window.localStorage.setItem("save-flag", "1") // impure side effect — fine in a handler
      }}
    >
      Save
    </button>
  )
}
```
**Simple — wrong** — violates: "a handler is NOT re-run by StrictMode for double-invocation"
```tsx
function SaveButton() {
  // ⛔ impure logic relocated into render "so it doesn't feel side-effectful"
  const dirty = Math.random() > 0.5 // non-deterministic during render
  return (
    <button type="button" onClick={() => void 0}>
      {dirty ? "Save" : "Stale"}
    </button>
  )
}
```
Why it fails: `Math.random()` during render makes the render non-deterministic — StrictMode intentionally double-invokes the render to expose exactly this impurity, so the button label can flicker between "Save"/"Stale" across the two invocations and break reconciliation-caching. The attempt to move side-effectfulness away from the handler backfired: the handler is the one place side effects are explicitly allowed and NOT double-invoked. Random/PI/Date/state-deterministic UI decisions that must drive output belong in `useState` + a handler, never computed fresh in render.
**Complex — right**
```tsx
// ui/src/features/profile/components/security-tab.tsx — the handler runs ALL side effects freely
const handleSubmit = async (e: React.FormEvent) => {
  e.preventDefault()
  if (!canSubmit) return
  setError("")                       // setState side effect
  setSaving(true)
  try {
    await changePassword({           // async API call — impure, allowed here
      current_password: currentPassword,
      new_password: newPassword,
    })
    toast.success(...)               // external toast side effect
    setCurrentPassword("")
    setNewPassword("")
    setConfirmPassword("")
  } catch (err) {
    setError(translateApiError(err))
  } finally {
    setSaving(false)
  }
}
```
Side effects are expected and normal here precisely because this handler is never double-invoked by StrictMode. The `changePassword` POST fires once per click, `toast.success` shows once per success, and the `setState` calls trigger exactly one reconciliation. Contrast the render body: StrictMode runs it twice in development, so any side effect written there (an API call, a `toast`, a `posthog.capture`) would fire twice during a single render pass. §4's rule is the reason the project's side-effect-full code is concentrated in `onSubmit`/`onClick`/`onChange` handlers (like `security-tab.tsx:37`) and kept out of render.
