# jbe-30yr examples — a11y.md § live-regions

### §1 — Place live-region attributes or roles in the initial markup (or via JS before any content is injected) and begin with an empty region, then inject text in a separate step, because an update to a region only gets announced when the live-region state existed before the change

**Simple — right**
```html
<div id="resultCount" role="status" aria-live="polite"></div>
<script>
  // region already in the DOM and live; text injected in a separate step is announced
  fetchResults().then((n) => {
    document.getElementById("resultCount").textContent = `${n} results`;
  });
</script>
```

**Simple — wrong** — violates: "Place live-region attributes or roles in the initial markup ... and begin with an empty region, then inject text in a separate step"
```html
<div id="results"></div>
<script>
  // region has no live role in the initial markup; the first textContent assignment
  // is the very moment the attribute is added, so nothing is announced
  fetchResults().then((n) => {
    const el = document.getElementById("results");
    el.setAttribute("aria-live", "polite");
    el.textContent = `${n} results`;
  });
</script>
```
Why it fails: The live region exists as a plain `<div>` in the initial markup. When the fetch resolves, the handler adds `aria-live="polite"` and writes text in the same synchronous step. Assistive technology only watches a region that was already live before the content change, so this first update — and any until the node is re-rendered — is silently dropped.

**Complex — right**
Real project usage — the saving status chip is always mounted as a live region and only its text is swapped, so each state change is announced.
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/quotes/components/SavingPill.tsx:34-69
export function SavingPill({ state }: SavingPillProps) {
  const { t } = useTranslation()
  if (state === "idle") return null           // legitimately absent while idle
  if (state === "saving") {
    return (
      <span role="status" aria-live="polite" className="...">
        <Loader2 className="h-3 w-3 animate-spin" />
        {t("quotes:saving", { defaultValue: "Saving…" })}
      </span>
    )
  }
  return (
    <span role="status" aria-live="polite" className="...">
      <AlertCircle className="h-3 w-3" />
      {t("quotes:save_error", { defaultValue: "Couldn't save" })}
    </span>
  )
}
```
The `role="status"` span is rendered with its live semantics before any text lands in it on each state flip, so "saving" and "saved"/"error" are each announced.

**Complex — wrong**
```tsx
let liveRendered = false
export function ResultCount({ count }: { count: number }) {
  const ref = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (!liveRendered) {
      // live semantics injected in the same tick as the first text write
      ref.current?.setAttribute("aria-live", "polite")
    }
    liveRendered = true
    // mutation happens after (not with) the attribute, but the attribute also lands late
  }, [count])
  if (count === 0) return null
  return <div ref={ref}>{count} results</div>
}
```
Why it fails: The element this component returns is absent when `count === 0`, so the first mount both creates the node and assigns its live attribute and first text in one render pass. A live region must precede its content injection; the initial text delivery here happens before the region is ever announced, so screen-reader users never hear it.

### §2 — Prefer `aria-live="polite"` by default for non-urgent updates such as search results, status counters, and chat messages, and reserve `aria-live="assertive"` strictly for time-sensitive critical messages that justify interrupting the user's current reading

**Simple — right**
```html
<!-- polite: search-results count — safe to queue behind the current reading -->
<div role="status" aria-live="polite">
  <span id="count">0</span> results
</div>
```

**Simple — wrong** — violates: "reserve `aria-live="assertive"` strictly for time-sensitive critical messages that justify interrupting the user's current reading"
```html
<!-- assertive used for a routine, non-urgent count -->
<div aria-live="assertive">
  <span id="count">0</span> results
</div>
```
Why it fails: An `aria-live="assertive"` region immediately interrupts whatever the assistive-tech user is reading mid-sentence. A search hit count is a background status — polite is correct. Using assertive for it makes the screen reader halt the user's current content on every count change, which is disruptive and unjustified.

**Complex — right**
Real project usage — the save/error chip uses `aria-live="polite"` because persistence status should never interrupt a review or read.
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/quotes/components/SavingPill.tsx:39-40
<span role="status" aria-live="polite" className="...">
  <Loader2 className="h-3 w-3 animate-spin" />
  {t("quotes:saving", { defaultValue: "Saving…" })}
</span>
```
Reserved for genuinely critical, time-sensitive use only — an assertive region is warranted for something like "Your session is about to expire" or a destructive-action confirmation, never for a routine save indicator.

**Complex — wrong**
```tsx
function ApiHealthPill({ healthy }: { healthy: boolean }) {
  return (
    <span
      aria-live="assertive"           // routine connectivity status — not critical
      className="rounded-full bg-muted px-2 py-0.5 text-xs"
    >
      {healthy ? "API OK" : "API down"}
    </span>
  )
}
```
Why it fails: This is exactly the case §2 calls out — a status counter used with `aria-live="assertive"` for a routine, non-urgent update. The API health state is a background condition the user did not explicitly request, so it should be `aria-live="polite"` (or dropped entirely). Marking it assertive makes the screen reader frequently interrupt the user to announce a background pulse.

### §3 — Use `role="status"` for polite status messages and `role="alert"` for critical validation errors, and add the redundant `aria-live="polite"` to status/log roles for cross-screen-reader compatibility; never stack `role="alert"` with `aria-live="assertive"`, which double-speaks in VoiceOver on iOS

**Simple — right**
```html
<!-- status: non-critical progress, with the redundant polite for compatibility -->
<div role="status" aria-live="polite">3 of 5 invoices imported</div>
<!-- alert: critical validation error, no extra assertive layer -->
<div role="alert">Payment failed. Please retry.</div>
```

**Simple — wrong** — violates: "never stack `role="alert"` with `aria-live="assertive"`, which double-speaks"
```html
<div role="alert" aria-live="assertive">Payment failed. Please retry.</div>
```
Why it fails: `role="alert"` already maps to an implicit `aria-live="assertive"`. Adding the explicit attribute means two assertive announcements chain from one element, and VoiceOver on iOS announces the message twice. The alert role alone is sufficient — no explicit `aria-live` modifier belongs on it.

**Complex — right**
Real project usage — status is preserved for non-critical updates, and the critical validation error uses `role="alert"` with no `aria-live` stack.
```tsx
// status: /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/quotes/components/SavingPill.tsx:62-63
<span role="status" aria-live="polite">…</span>

// alert: /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/auth/pages/login.tsx:457-463
{error && (
  <div
    className="rounded-xl bg-destructive/10 border border-destructive/20 px-4 py-3 text-sm text-destructive"
    role="alert"
  >
    {error}
  </div>
)}
```
The login failure is genuinely critical (the user's action failed and they need to know) so it carries `role="alert"` — and no `aria-live="assertive"` is stacked on it.

**Complex — wrong**
```tsx
function ImportFailure({ messages }: { messages: string[] }) {
  return (
    <div role="alert" aria-live="assertive">   // double-speak stack
      {messages.join("; ")}
    </div>
  )
}
```
Why it fails: `role="alert"` already implies assertive politeness, so `aria-live="assertive"` is redundant and, per the rule, double-speaks in VoiceOver on iOS. Validation errors presented this way should keep only `role="alert"`. If the message were a non-critical status, the correct fix is to drop the alert role entirely and use `aria-live="polite"` instead — not to stack both.

### §4 — Set `aria-atomic="true"` when the live region updates but the full context is needed (e.g. only the minutes span of a clock changes) and the default additions/text behavior is insufficient, and set `aria-relevant` explicitly when the removals of content matter beyond just additions

**Simple — right**
```html
<div role="status" aria-live="polite" aria-atomic="true">
  Timer: <span id="min">1</span>:<span id="sec">00</span>
</div>
```
`aria-atomic="true"` makes the screen reader re-read the whole clock on each change instead of just the mutated second span.

**Simple — wrong** — violates: "Set `aria-atomic="true"` when the live region updates but the full context is needed"
```html
<div role="status" aria-live="polite">
  Timer: <span id="min">1</span>:<span id="sec">00</span>
</div>
```
Why it fails: Without `aria-atomic="true"`, a live region announces only the specific node that changed — on each second tick the screen reader announces just the `#sec` value ("30", "29", "28"…) with no minutes context. A countdown or clock needs the full "1:30 → 1:29" context, so the whole region must be marked atomic.

**Complex — right**
Real project usage — the deadline indicator is a live-status banner; when the count bucket changes the whole label is meant to be digested. The day delta is derived and rendered as one atomic piece.
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/finance/components/deadline-countdown.tsx:94-106
if (variant === "banner") {
  return (
    <div
      className={cn(
        "flex items-center gap-2 rounded-md px-3 py-2 text-sm font-medium",
        bucket.className,
      )}
      role="status"
      aria-live="polite"
    >
      <Icon aria-hidden="true" className="h-4 w-4" />
      <span>{label}</span>
    </div>
  )
}
```
Where a region's inner text changes but the whole statement must be re-read (e.g. only the day number updates inside "Due in 2 days"), add `aria-atomic="true"` to the region so the screen reader utters the full label, and set `aria-relevant="removals additions"` whenever items being removed (not just added) are the meaningful change.

**Complex — wrong**
```tsx
function ImportProgress({ remaining, total }: { remaining: number; total: number }) {
  return (
    <div role="status" aria-live="polite">
      {remaining > 0
        ? `${total - remaining} of ${total} imported`
        : "All invoices imported"}
    </div>
  )
}
```
Why it fails: The label is a single text node whose whole value is replaced on each update, yet the region is not atomic and its removals (the in-progress sentence being replaced by the done sentence) are not declared relevant. A screen reader may announce fragments instead of the complete updated statement — exactly the insufficiency `aria-atomic="true"` exists to fix.

### §5 — Keep alerts visible and never auto-dismiss them, and never rely on a page-load-present notice to serve as an alert — screen readers do not announce content that is already in the DOM at load

**Simple — right**
```html
<!-- alert stays on screen until the user acts; shows after the failure happens, not at load -->
<div id="sessionWarning" role="alert"></div>
<script>
  fetchState().then((s) => {
    if (s.expiring) {
      document.getElementById("sessionWarning").textContent =
        "Your session expires in 2 minutes.";
    }
  });
</script>
```

**Simple — wrong** — violates: "never rely on a page-load-present notice to serve as an alert"
```html
<!-- present in the initial HTML: announced at page load as content, not as an alert -->
<p role="alert" class="notice">Your session will expire in 2 minutes.</p>
```
Why it fails: Screen readers announce static content that is already in the DOM at page load as part of the page, not as a live alert — `role="alert"` only triggers on an insertion/change that happens after the region exists. An alert present in the initial HTML is never announced as an alert, so the critical message is invisible to AT users.

**Complex — right**
Real project usage — the card error is injected only after the tokenization attempt fails, and it stays on screen until the user retries; it is not auto-dismissed by a timer.
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/billing/components/finix-card-form.tsx:132-139
{error ? (
  <p
    role="alert"
    className="rounded-lg border border-destructive/20 bg-destructive/10 p-3 text-sm text-destructive"
  >
    {error}
  </p>
) : null}
```
The `role="alert"` markup is only present once `error` is set — it enters the DOM after the failure, so it is announced as a genuine alert, and it persists until the next submit clears/overwrites it (no `setTimeout` auto-hide).

**Complex — wrong**
```tsx
function PaymentStatus({ error }: { error: string | null }) {
  return (
    <div>
      {error && <p role="alert">{error}</p>}   // ok
      <div role="alert" aria-hidden={false} className="hidden text-xs">
        Static form help never removed
      </div>
    </div>
  )
}
```
Why it fails: Any alert actually mounted at initial render — including a "session expires soon" notice pre-rendered into the DOM — is announced as ordinary page content, not as an alert. The `role="alert"` region must be empty/injected after the event, and an auto-dismissing toast (`setTimeout` → remove) would strip the visible alert the rule requires users to be able to read at their own pace. Neither pattern is an effective alert.
