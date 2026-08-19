# jbe-30yr examples — typescript.md § Discriminated Unions, Narrowing & satisfies

### §1 — Model variant data as a discriminated union where each member carries a shared literal discriminant property (e.g. `kind: 'circle' | 'square'`) instead of a wide `string` field.

**Simple — right**
```ts
type Shape =
  | { kind: "circle"; radius: number }
  | { kind: "square"; sideLength: number }

function area(s: Shape): number {
  // Discriminant is a literal union, so each branch is precisely typed.
  if (s.kind === "circle") return s.radius * s.radius * Math.PI
  return s.sideLength * s.sideLength
}
```

**Simple — wrong** — violates: "a shared literal discriminant property (e.g. `kind: 'circle' | 'square'`) instead of a wide `string` field"
```ts
interface Shape {
  kind: string // wide — any string
  radius?: number
  sideLength?: number
}

function area(s: Shape): number {
  // 'kind' is just a string: nothing forbids "hexagon", so these reads are
  // unprovable and runtime-guarded with undefined forgiveness.
  if (s.kind === "circle") return s.radius! * s.radius! * Math.PI
  return s.sideLength! * s.sideLength!
}
```

Why it fails: With `kind: string`, the discriminant conveys no information. TypeScript cannot know `s.radius` exists in the `circle` branch, so the writer reaches for `!` (a non-null assertion that adds no runtime check) and an invalid `kind: "hexagon"` slips silently through to a `NaN`/TypeError at runtime. The whole point of a discriminated union is that the literal discriminant both enumerates the variants and drives granular typing per branch; a wide `string` gives you neither.

**Complex — right**
```ts
// ui/src/features/clients/types.ts:67 — ClientActivityEntry
export type ClientActivityKind = "quote" | "delivery_note" | "return_note"

export interface ClientActivityEntry {
  /** Literal discriminant — drives per-branch routing below. */
  kind: ClientActivityKind
  id: string
  quote_id: string
  number: string
  status: string
  total: string | null
  created_at: string
}
```

Why it satisfies the rule: `kind` is a closed literal union, not `string`. Every activity entry is exactly one of three document kinds, and the type system enforces it at compile time — the API cannot hand back a fourth kind without a type error, and consumers can switch on `kind` to get fully-typed branches (see §2). The shape is a true discriminated union over a single shared tag.

**Complex — wrong**
```ts
export interface ClientActivityEntry {
  kind: string // wide — "quote" | "delivery_note" | "return_note" is documented, not typed
  id: string
  quote_id: string
  number: string
  status: string
  total: string | null
  created_at: string
}
```

Why it fails: Downgrading `kind` to `string` breaks the discard discrimination. The routing code that switches on `entry.kind` (recent-activity.tsx) now must fall back to string comparison with a default that cannot be exhausted, a stray `"invoice"` kind renders silently under the wrong host, and there is no compile-time guarantee the three known kinds are all handled. The literal union is what makes the feed: a documented, exhaustible set of variants.

### §2 — Narrow discriminated unions by checking the discriminant with a `switch` or `if` on the literal tag so each branch is typed, rather than casting with `as`.

**Simple — right**
```ts
type PaymentEvent =
  | { kind: "confirmed"; amount: number }
  | { kind: "failed"; reason: string }

function describe(e: PaymentEvent): string {
  if (e.kind === "confirmed") {
    return `Charged ${e.amount}` // e is the confirmed variant
  }
  return `Failed: ${e.reason}` // e is the failed variant
}
```

**Simple — wrong** — violates: "narrow by checking the discriminant ... so each branch is typed, rather than casting with `as`"
```ts
type PaymentEvent =
  | { kind: "confirmed"; amount: number }
  | { kind: "failed"; reason: string }

function describe(e: PaymentEvent): string {
  // Discriminant check narrowed nothing — `as` forces the read.
  if ((e as { kind: string }).kind === "confirmed") {
    return `Charged ${(e as { amount: number }).amount}`
  }
  return `Failed: ${(e as { reason: string }).reason}`
}
```

Why it fails: Casting `e as { amount: number }` bypasses the discriminant entirely — TypeScript trusts the assertion and you get zero narrowing. A `PaymentEvent` that is actually the `failed` variant can be cast to `{ amount: number }` and read `amount` (undefined at runtime), because the `as` removed the safety TypeScript would otherwise prove. The `if (e.kind === "...")` form is free: the compiler narrows the union per branch, so the cast is both unnecessary and the thing that reintroduces the bug.

**Complex — right**
```ts
// ui/src/features/clients/components/recent-activity.tsx — ActivityRow
if (entry.kind === "delivery_note") {
  to = paths.warehouse.deliveryDetail(entry.id)
  navState = { ...clientBreadcrumbState, breadcrumbSection: "comercial" }
} else if (entry.kind === "return_note") {
  to = paths.warehouse.returnDetail(entry.id)
  navState = { ...clientBreadcrumbState, breadcrumbSection: "comercial" }
} else {
  // The literals are exhausted: the else only remains for "quote".
  to = `/quotes/${entry.quote_id}`
  navState = clientBreadcrumbState
}
```

Why it satisfies the rule: `entry.kind` is narrowed by each literal comparison. In the `delivery_note` branch TypeScript knows `kind` is that literal; in the `else`, because the union is `"quote" | "delivery_note" | "return_note"` and the two `return_note`/`delivery_note` lanes handled the other two, `entry.quote_id` is read with full confidence and no cast — the quote's `to` path is derived directly from the narrowed shape.

**Complex — wrong**
```ts
// Casting the discriminant instead of narrowing it.
if ((entry.kind as ClientActivityKind) === "delivery_note") {
  to = paths.warehouse.deliveryDetail(entry.id)
} else if ((entry.kind as ClientActivityKind) === "return_note") {
  to = paths.warehouse.returnDetail(entry.id)
} else {
  // Cast adds nothing — and the "as ClientActivityKind" already lied above.
  to = `/quotes/${entry.quote_id}`
}
```

Why it fails: Each `as ClientActivityKind` is a no-op cast that forces the comparison but contributes no narrowing; TypeScript already knows `entry.kind` is a `ClientActivityKind`, so the cast is pure noise. Worse, exposing `as` invites widening the source type to `string`, at which point the branches become stringly comparisons where a typo like `"return_note"` vs `"returnNote"` compiles fine and silently falls through to the else. The real narrowing comes from the literal discriminant check alone, not from asserting it.

### §3 — Add an exhaustiveness check in the `default` branch — `const _exhaustive: never = shape;` — to fail when a new union member is added.

**Simple — right**
```ts
type Status = "draft" | "sent" | "paid"

function badge(status: Status): string {
  switch (status) {
    case "draft":
      return "grey"
    case "sent":
      return "blue"
    case "paid":
      return "green"
    default:
      // Adding "cancelled" to Status will fail compilation right here.
      const _exhaustive: never = status
      return _exhaustive
  }
}
```

**Simple — wrong** — violates: "Add an exhaustiveness check in the `default` branch ... to fail when a new union member is added"
```ts
type Status = "draft" | "sent" | "paid" | "cancelled" // new member added later

function badge(status: Status): string {
  switch (status) {
    case "draft":
      return "grey"
    case "sent":
      return "blue"
    default:
      return "green" // "cancelled" and "paid" fall through silently
  }
}
```

Why it fails: The `default` returns a blanket fallback, so a newly added `"cancelled"` member compiles cleanly and renders as a green badge — wrong, and invisible to the type checker. `const _exhaustive: never = status` turns that into a compile error: since `status` has no possible value left after the handled cases, it is `never`, and any leftover member makes the assignment fail at build time. Exhaustiveness is the tripwire that makes union changes surface immediately.

**Complex — right**
```ts
// ui/src/features/clients/pages/detail.tsx:125 — TabValue narrowing
const TAB_VALUES = ["details", "quotes", "payments", "financial", "portal-access"] as const
type TabValue = (typeof TAB_VALUES)[number]

function isTabValue(v: string | null): v is TabValue {
  // Membership test is the exhaustive source of truth for the tab set.
  return v != null && (TAB_VALUES as readonly string[]).includes(v)
}
```

Why it satisfies the rule: `TabValue` is derived from `as const`, so the array literal is the single enumerating source. The guard encodes the exhaustive membership test (every value in `TAB_VALUES`), and any future tab added to the array widens the union automatically, keeping the route-to-badge mapping exhaustive without a hand-maintained secondary list. The exhaustiveness invariant lives in the derived type, not in an unchecked default.

**Complex — wrong**
```ts
function renderTabBadge(tab: string): "active" | "inactive" {
  switch (tab) {
    case "details":
      return "active"
    case "quotes":
      return "active"
    default:
      // No exhaustiveness check: a new tab is silently an inactive badge.
      return "inactive"
  }
}
```

Why it fails: `tab` is a plain `string`, so the `default` is not exhaustive — it is merely "anything I didn't name." When a `"payments"` tab is introduced, it is neither `"details"` nor `"quotes"` so it lands in `default` as `"inactive"`, and because the switch input was a wide `string`, TypeScript flags nothing. There is no `_exhaustive: never` and no closed union, so the omission is undetected until someone notices the payments tab always renders inactive. Deriving `TabValue` from `as const` and switching on the union (with a `never` default) closes this gap at compile time.

### §4 — Write user-defined type guards with a type predicate return type — `function isFish(x: Fish | Bird): x is Fish` — instead of returning a plain `boolean`.

**Simple — right**
```ts
interface Fish {
  swim(): void
}
interface Bird {
  fly(): void
}

function isFish(x: Fish | Bird): x is Fish {
  return "swim" in x
}

declare const pet: Fish | Bird
if (isFish(pet)) {
  pet.swim() // pet narrowed to Fish — the predicate teaches the compiler
}
```

**Simple — wrong** — violates: "with a type predicate return type — `x is Fish` — instead of returning a plain `boolean`"
```ts
function isFish(x: Fish | Bird): boolean {
  return "swim" in x
}

declare const pet: Fish | Bird
if (isFish(pet)) {
  pet.swim() // ERROR: isFish returned boolean, so pet is still Fish | Bird
}
```

Why it fails: A function typed `: boolean` performs (possibly) the correct runtime check but gives TypeScript no contract for it, so inside the `if` the value stays `Fish | Bird` and `pet.swim()` errors with "Property 'swim' does not exist on type 'Bird'". The type predicate `x is Fish` is the compiler contract that says "when this returns `true`, narrow the argument to `Fish`". Returning `boolean` discards that information and forces you to re-cast or re-branch.

**Complex — right**
```ts
// ui/src/features/clients/pages/detail.tsx:125 — isTabValue
const TAB_VALUES = ["details", "quotes", "payments", "financial", "portal-access"] as const
type TabValue = (typeof TAB_VALUES)[number]

function isTabValue(v: string | null): v is TabValue {
  return v != null && (TAB_VALUES as readonly string[]).includes(v)
}

// consumer: after the guard, v is TabValue — not string | null.
const tab: TabValue = isTabValue(rawSearchParam) ? rawSearchParam : DEFAULT_TAB
```

Why it satisfies the rule: `isTabValue` is a real user-defined type guard — the `v is TabValue` predicate narrows `string | null` to `TabValue` at the call site. The ternary reads the merged array of values, and the true-branch assignment to `const tab: TabValue` type-checks only because the predicate told the compiler the value is one of the four tab literals. No cast, no post-hoc narrowing — the guard is both the runtime check and the type contract.

**Complex — wrong**
```ts
function isTabValue(v: string | null): boolean {
  return v != null && (TAB_VALUES as readonly string[]).includes(v)
}

// Consumer gets NO narrowing even though the check is correct:
const tab = isTabValue(rawSearchParam) ? rawSearchParam : DEFAULT_TAB
//                rawSearchParam is still string | null here — not TabValue.
```

Why it fails: The function returns `boolean`, so the ternary's true-branch does not narrow `rawSearchParam` to `TabValue` — it is still `string | null`. Any later `paths.clients.detail(tab)` or `tab === "payments"` comparison loses type safety; a stray non-tab string passes the runtime check's unknown-flag and flows on as a widened string. Declaring the result `: v is TabValue` is a one-line change that turns the same runtime test into a compile-time narrowing contract.

### §5 — Narrow plain unions with `typeof`, `in`, `instanceof`, equality, and truthiness checks rather than casting with `as`.

**Simple — right**
```ts
function pad(value: string | number, n: number): string {
  if (typeof value === "number") return String(value).padStart(n, "0")
  return value.padEnd(n, "_")
}
```

**Simple — wrong** — violates: "narrow plain unions with `typeof`, `in`, `instanceof`, equality, and truthiness checks rather than casting with `as`"
```ts
function pad(value: string | number, n: number): string {
  // Casting away the union — no runtime narrowing, no safety.
  return String((value as any)).padStart(n, "0")
}
```

Why it fails: `(value as any)` erases the union and the `any` flows through `padStart`, switching off type checking entirely — a runtime `undefined` or object would throw unreported. TypeScript's real narrowing tools (`typeof value === "number"`, truthiness, `in`, `instanceof`, equality to a literal) are both cheaper and safer: they eliminate the unrepresentable states at runtime AND keep the compiler aware of the concrete type in each branch, so the branch logic is checked rather than asserted.

**Complex — right**
```ts
// ui/src/features/flowmap/pages/FlowMapPage.tsx:113 — isFlowNodeShape
function isFlowNodeShape(v: unknown): v is FlowNode {
  // typeof + null + structural checks, no `as` coercion of the payload.
  if (typeof v !== "object" || v === null) return false
  const o = v as Record<string, unknown> // narrow from unknown to object once
  return (
    typeof o.id === "string" &&
    typeof o.name === "string" &&
    typeof o.domain === "string" &&
    (o.kind === "stage" || o.kind === "tool" || o.kind === "entity")
  )
}

// consumer: after the guard, parsed JSON is a FlowNode.
const nodes = raw.nodes.filter(isFlowNodeShape)
```

Why it satisfies the rule: The guard narrows `unknown` (the result of `JSON.parse`) entirely with `typeof` and equality checks — one bounded `as Record<string, unknown>` to step from `unknown` to a lookupable object, then pure `typeof` predicates and a literal-equality check on `o.kind`. No `as FlowNode` anywhere near untrusted data. Because it returns a type predicate, the consumer `filter` yields a typed `FlowNode[]` even though the source was arbitrary JSON.

**Complex — wrong**
```ts
function isFlowNodeShape(v: unknown): v is FlowNode {
  // Forced the whole unknown to FlowNode — asserts the shape instead of proving it.
  return Boolean((v as FlowNode).id)
}
```

Why it fails: `(v as FlowNode)` is a type assertion that claims the arbitrary JSON is already a `FlowNode`; no runtime validation is performed beyond checking `.id` is truthy. An object with `id` but a `number`-typed `name` or an unknown `kind: "gateway"` passes the guard and flows downstream as `FlowNode`, where `.name.length` or a render on an invalid `kind` throws. Structural `typeof`/`in`/equality checks on the `unknown` payload are what actually prove the shape; `as` only pretends to, and covers it with a guess.

### §6 — Prefilter arrays with a `filter` callback typed as a type guard so the resulting array is narrowed to the predicate type.

**Simple — right**
```ts
const values: (number | null)[] = [1, null, 3, null]

// Predicate is a type guard — the result is number[], not (number|null)[].
const present: number[] = values.filter(isPresent)

function isPresent(x: number | null): x is number {
  return x !== null
}
```

**Simple — wrong** — violates: "an array `.filter` callback typed as a type guard so the resulting array is narrowed to the predicate type"
```ts
const values: (number | null)[] = [1, null, 3, null]

// Plain boolean predicate — filter removes nulls at runtime but the
// type of `present` is still (number | null)[].
const present = values.filter((x): boolean => x !== null)
```

Why it fails: `.filter`'s overload that returns a narrowed array only triggers when the callback is a *type guard* (`x is number`). With a `boolean` predicate, TypeScript types `present` as `(number | null)[]` — the nulls are gone at runtime but the type still says they may be there, so every `present.map(x => x * 2)` needs a null guard or a `!`. Annotating as `x is number` gives `.filter` the signal to produce `number[]`, turning the runtime removal into a typed one.

**Complex — right**
```ts
// ui/src/features/purchasing/pages/orders-list.tsx:138 — status filter guard
const visibleStatuses = ALL_STATUSES.filter(
  (s): s is PurchaseOrderStatus =>
    showFulfilled ? true : s !== FULFILLED_STATUS,
)

// ui/src/features/quotes/pages/quote-detail.tsx:1484 — non-null line guard
const activeLines = lines.filter((l): l is LocalLine => l !== null)
```

Why it satisfies the rule: Both `filter` callbacks return a type predicate. In orders-list, `ALL_STATUSES` (a wider union) is filtered down to `PurchaseOrderStatus[]`, so the status dropdown and any `s === FULFILLED_STATUS` comparisons are typed on the restricted set. In quote-detail, `lines` is `(LocalLine | null)[]`, and the `l is LocalLine` guard reduces it to `LocalLine[]` — so `activeLines.map(l => l.quantity)` needs no null forgiveness. One-annotation guard predicates make filtered data carry their narrowed type through the whole pipeline.

**Complex — wrong**
```ts
// predicate returns boolean: filters at runtime but keeps the wider type.
const activeLines = lines.filter((l) => l !== null)
// activeLines: LocalLine[]  ← still (LocalLine | null)[]? No — because the
// callback is a *plain* predicate, TS keeps the null and `.map(l => l.qty)` errors.

// workaround that hides the real fix: `!` at every read instead of a guard
const activeLines = lines.filter((l) => l !== null)
activeLines.forEach((l) => renderLine(l!.number)) // l! — assertion everywhere
```

Why it fails: Because the callback returns a bare boolean, `activeLines` is typed `(LocalLine | null)[]` even though runtime filtering removed the nulls. The developer then sprinkles `!` over every consumer (`l!.number`) — each a runtime-unchecked assertion that reintroduces exactly the null-vulnerability the filter was meant to remove, and any one of them can throw when the shape drifts. Declaring the predicate `(l): l is LocalLine => l !== null` (as quote-detail.tsx:1484 does) collapses all those `!` into a single typed predicate.

### §7 — Use `satisfies` to validate an object literal against a type while preserving its literal inferred types, instead of an annotation that widens them.

**Simple — right**
```ts
type Config = { mode: "light" | "dark"; a: number; b: number }
const config = { mode: "light", a: 1, b: 2 } satisfies Config
// config.mode stays "light" (literal) — switchable, exhaustible.
type Theme = typeof config["mode"] // "light" — not Config['mode']['0']
```

**Simple — wrong** — violates: "validate an object literal against a type ... instead of an annotation that widens them"
```ts
type Config = { mode: "light" | "dark"; a: number; b: number }
const config: Config = { mode: "light", a: 1, b: 2 }
// Annotation widens config.mode to "light" | "dark" — the literal is lost.
type Theme = typeof config["mode"] // "light" | "dark"
```

Why it fails: `const config: Config = {...}` checks the shape (good) but *widens* every literal property to its union, so `config.mode` is no longer the literal `"light"` — it is `"light" | "dark"`, and `typeof config["mode"]` no longer yields the concrete value. `satisfies` does the same shape validation yet keeps the literal: `config.mode` stays `"light"`, so an exhaustive `switch` on it stays closed and consumers reading `config.mode` get the exact value, not a widened union. The annotation trades away the literal that `satisfies` preserves.

**Complex — right**
```ts
// ui/src/features/insights/hooks.ts:283 — CachedBoardResults via satisfies
interface CachedBoardResults {
  result: ExecuteResult
  fingerprint: string
}

export function useExecuteBoard() {
  const qc = useQueryClient()
  const { tenantId, userId } = useInsightsIdentity()
  return useMutation<ExecuteResult, Error, { boardId: string; params?: ExecuteBoardParams; fingerprint?: string }>({
    mutationFn: ({ boardId, params }) => executeBoard(boardId, params),
    onSuccess: (data, vars) => {
      qc.setQueryData(boardResultsKey(tenantId, userId, vars.boardId), {
        result: data,
        fingerprint: vars.fingerprint ?? "", // literal "" — not null
      } satisfies CachedBoardResults)
    },
  })
}
```

Why it satisfies the rule: The object literal is validated against `CachedBoardResults` — so a typo (e.g. `fingperprint`) or a `string | null` `fingerprint` that doesn't satisfy `fingerprint: string` fails to compile — while `satisfies` still preserves the literal `""` and the concrete `result` shape. Downstream `useBoardResults` reads `result` and `fingerprint` with exactly the literal-truth they were written as; no widening to `string | null` or an abstracted `result` leaks into the consumer, keeping the cache value's types faithful to what was actually stored.

**Complex — wrong**
```ts
// Annotated assignment widens the cached payload's literals.
qc.setQueryData<CachedBoardResults>(
  boardResultsKey(tenantId, userId, vars.boardId),
  {
    result: data,
    fingerprint: vars.fingerprint ?? "",
  } as CachedBoardResults, // `as` asserts — or the annotation widens
)
```

Why it fails: Whether it is `as CachedBoardResults` or an annotation, this widens/asserts the shape instead of validating-with-preservation. With `as`, a payload that does not actually satisfy `CachedBoardResults` (e.g. `fingerprint` as a number) compiles anyway and lands corroded in the cache — `useBoardResults` then reads `fingerprint` expecting a string and gets silently-wrong data. With a plain annotation the literals widen, so the cache payload type is no longer the literal truth of what was written. `satisfies` is the only form that both rejects a shape mismatch and keeps the literals.
