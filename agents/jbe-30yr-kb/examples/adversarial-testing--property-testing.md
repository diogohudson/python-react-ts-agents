# jbe-30yr examples — adversarial-testing.md § property-testing

Section: "Property-Based Testing: Invariants over Inputs (fast-check)"

Real code referenced below (read before trusting the Complex examples):
- `ui/src/shared/lib/format.ts` — `stripDecimalZeros` (lines 11-18)
- `ui/src/shared/utils/format-value.ts` — `formatValue` (lines 9-38)

---

### §1 — Express every property as "for any (x, y, ...) such that precondition holds, predicate is true"
**Simple — right**
```ts
import { fc } from "vitest"

// Property: for any non-negative integer n, stripDecimalZeros on `${n}.000`
// equals `${n}` — an invariant holding over the whole class, not one sample.
fc.assert(
  fc.property(fc.nat(), (n) => {
    fc.pre(n >= 0)                                    // precondition
    return stripDecimalZeros(`${n}.000`) === `${n}`   // predicate
  }),
)
```
**Simple — wrong** — violates: "never assert one specific output value that holds for a single hand-picked input"
```ts
it("strips zeros", () => {
  expect(stripDecimalZeros("10.000")).toBe("10") // one fixed input, one fixed output
})
```
Why it fails: §1 requires the predicate to quantify over "any" input. This hard-codes `"10.000" → "10"`; it proves nothing about `"5.000"`, `"1234.500"`, or `"0.25"`. One concrete assertion is not a property — the invariant is never stated.

**Complex — right**
```ts
// ui/src/shared/lib/format.ts:11-18 defines stripDecimalZeros. Property: the
// whole class of "N.000" inputs collapses onto the integer part, so padding to
// never re-introduces decimals is a no-op. tanStack/React irrelevant — pure fn.
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

fc.assert(
  fc.property(fc.nat(), (n) => {
    fc.pre(n <= Number.MAX_SAFE_INTEGER)               // precondition guards domain
    const out = stripDecimalZeros(`${n}.000`)
    return !out.includes(".") && out === String(n)       // predicate over all n
  }),
)
```
**Complex — wrong**
```ts
const CASES = [
  ["10.000", "10"],
  ["123.500", "123.5"],
] as const

it.each(CASES)("%s -> %s", (input, expected) => {
  expect(stripDecimalZeros(input)).toBe(expected)
})
```
Why it fails: §1's "for any" is encoded as a closed list of two literals. It never asserts the invariant "decimals collapse to the integer part for every non-negative n"; a future regression that breaks `"999999999.000"` while keeping both fixtures green passes silently. The precondition `n >= 0` also never appears, so `-5` gets a `.`-free path assumed but unproven.

---

### §2 — Assert invariants linking input and output, wrapping the predicate in `fc.assert`
**Simple — right**
```ts
import { fc } from "vitest"

// Invariant: length is preserved by mapping chars to upper—no char lost or added.
fc.assert(
  fc.property(fc.string(), (s) => {
    return s.toUpperCase().length === s.length
  }),
)
```
**Simple — wrong** — violates: "wrap the predicate in `fc.assert` so fast-check drives generation and shrinking"
```ts
fc.property(fc.string(), (s) => s.toUpperCase().length === s.length) // declared, never run
```
Why it fails: §2 requires the predicate to be *executed*. `fc.property(...)` only builds the property object; without `fc.assert(...)` no generation, no shrinking, and no failure report ever happens — the test silently passes by running zero cases.

**Complex — right**
```ts
// formatValue (ui/src/shared/utils/format-value.ts:9-38). Invariant linking
// input and output: for any value and any format string, output is never the
// raw input resurrected — it always went through Intl.
import { fc } from "vitest"
import { formatValue, type ValueFormat } from "@/shared/utils/format-value"

const formats: ValueFormat[] = ["integer", "currency", "percentage", "decimal", "days"]

fc.assert(
  fc.property(fc.nat({ maxNumber: 1_000_000 }), fc.constantFrom(...formats), (n, format) => {
    const out = formatValue(n, format, "en-US")
    return typeof out === "string" && out.length > 0      // output shaped by format
  }),
)
```
**Complex — wrong**
```ts
it("formats an integer", () => {
  expect(formatValue(1234, "integer", "en-US")).toBe("1,234")
})
```
Why it fails: §2 demands an *invariant linking input and output for a whole class of inputs*. This isolates a single `(1234, "integer")` pair; the currency/percentage/decimal/days branches — and every other magnitude — stay unasserted. The wrapping `fc.assert` that drives generation is absent, so nothing shrinks a failing magnitude to its minimal counterexample.

---

### §3 — Compose arbitraries (`fc.nat`, `fc.option`, `fc.record`, `fc.array`) so the domain matches the real contract
**Simple — right**
```ts
import { fc } from "vitest"

// Contract: a row is {id, qty?, price}; qty is optional → fc.option(fc.nat()).
const rowArb = fc.record({
  id: fc.string(),
  qty: fc.option(fc.nat()),
  price: fc.nat(),
})

fc.assert(
  fc.property(fc.array(rowArb), (rows) => {
    return rows.every((r) => (r.qty ?? 0) >= 0)
  }),
)
```
**Simple — wrong** — violates: "Compose arbitraries instead of hand-writing raw values"
```ts
fc.assert(
  fc.property(fc.any(), fc.any(), (id, qty) => {
    return (qty ?? 0) >= 0
  }),
)
```
Why it fails: §3 forbids raw/loose values. `fc.any()` generates arbitrary structures — objects, arrays, booleans — that are not in the `{qty: number, price: number}` contract, so the predicate is exercised against inputs the real function never receives. The domain "any" diverges from the contract.

**Complex — right**
```ts
// formatValue's real contract is (value: number, format: ValueFormat, locale: string).
// Compose a record that matches it: a bounded natural + a real format + a real locale.
import { fc } from "vitest"
import { formatValue, type ValueFormat } from "@/shared/utils/format-value"

const localeArb = fc.constantFrom("en-US", "pt-BR", "es-US", "de-DE")
const formatArb = fc.constantFrom<ValueFormat>("integer", "currency", "percentage", "decimal", "days")
const valueArb = fc.option(fc.nat({ maxNumber: 1_000_000 })) // undefined allowed → real UI never passes out-of-domain

const callArb = fc.record({ value: valueArb, format: formatArb, locale: localeArb })

fc.assert(
  fc.property(callArb, ({ value, format, locale }) => {
    const out = formatValue(value ?? 0, format, locale)
    return /[0-9]/.test(out) // formats always emit at least one digit
  }),
)
```
**Complex — wrong**
```ts
fc.assert(
  fc.property(fc.float(), fc.constantFrom("integer", "currency"), (value, format) => {
    return formatValue(value, format, "en-US").length > 0
  }),
)
```
Why it fails: §3 composes arbitraries to match the real contract — here the domain over-generates (`fc.float()` can be `NaN`, `Infinity`, negatives — outside how UI code calls `formatValue`) and under-covers (`percentage`, `decimal`, `days`, `pt-BR`, `es-US` unreachable). The generated domain does not match `format-value.ts`'s contract of locale-aware labels, so the assertion passes but proves the wrong input space.

---

### §4 — Keep the property predicate pure: never mutate the passed-in values, clone inputs first
**Simple — right**
```ts
import { fc } from "vitest"

// Predicate does not mutate arr; it maps to a new array.
fc.assert(
  fc.property(fc.array(fc.integer()), (arr) => {
    const snapshot = [...arr]
    const doubled = arr.map((n) => n * 2)
    return arr.length === snapshot.length && arr.every((v, i) => v === snapshot[i])
  }),
)
```
**Simple — wrong** — violates: "never mutate the passed-in values inside the predicate" (fast-check: "impacting the inputs might lead to bad shrinking and wrong display on error")
```ts
fc.assert(
  fc.property(fc.array(fc.integer()), (arr, cb: (a: number[]) => number[]) => {
    cb.call(null, arr)   // suppose callback sorts in place
    return arr.length >= 0 // trivially true AFTER the mutation
  }),
)
```
Why it fails: §4 forbids mutating the generated input. Here the input array is sorted in place, so later shrinking replays steps against an already-mutated value, the counterexample shown in the failure is wrong, and the predicate can't be trusted. Generated values must be treated as immutable.

**Complex — right**
```ts
// formatValue must not mutate or retain a mutated input. Property: passing the
// same number twice yields byte-identical output (pure, no side effects).
import { fc } from "vitest"
import { formatValue } from "@/shared/utils/format-value"

fc.assert(
  fc.property(fc.nat({ maxNumber: 1_000_000 }), (n) => {
    const first = formatValue(n, "currency", "en-US")
    const second = formatValue(n, "currency", "en-US")
    return first === second
  }),
)
```
**Complex — wrong**
```ts
let sideEffects = 0
fc.assert(
  fc.property(fc.nat({ maxNumber: 1_000_000 }), (n) => {
    sideEffects += 1 // predicate is NOT pure — mutates outer state
    return formatValue(n, "integer", "en-US") === formatValue(n, "integer", "en-US")
  }),
)
```
Why it fails: §4 requires the predicate to be pure with respect to its inputs and surroundings. Mutating an outer counter (`sideEffects`) and re-reading it is impure: under shrinking the same generated `n` may be visited multiple times, the ordering of generation is no longer an identity property, and a failure can no longer be attributed deterministically to one input. Predicates must be side-effect-free.

---

### §5 — Prefer built-in arbitrary options (e.g. `fc.string({ minLength: 2 })`) over heavy `.filter`/`fc.pre` gating
**Simple — right**
```ts
import { fc } from "vitest"

// Constrained domain via the arbitrary's own option, not by rejecting most draws.
fc.assert(
  fc.property(fc.string({ minLength: 2, maxLength: 8 }), (s) => {
    return s.length >= 2
  }),
)
```
**Simple — wrong** — violates: "strict filtering rejects most values and the property stops exercising realistic cases"
```ts
fc.assert(
  fc.property(fc.string(), (s) => {
    fc.pre(s.length >= 2 && s.length <= 8 && /^[a-z]+$/.test(s))
    return s.length >= 2
  }),
)
```
Why it fails: §5 warns that `.filter`/`fc.pre` accept the *fraction* of draws passing the gate. For a Unicode `fc.string()`, requiring `[a-z]{2,8}` rejects the overwhelming majority of values, so generation thrashes, shrinking is starved, and the property effectively tests only the rare survivors — the opposite of a realistic domain.

**Complex — right**
```ts
// stripDecimalZeros (format.ts:11-18) is only exercised on decimal strings.
// Constrain the arbitrary via its OWN option so every draw is a legal input.
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

// "N.DDDD" shape: integer digits + "." + 1-4 decimals.
const decimalStringArb = fc
  .nat({ maxNumber: 1_000_000 })
  .chain((n) => fc.tuple(fc.constant(n), fc.stringOf(fc.constantFrom("0", "1", "5"), { minLength: 1, maxLength: 4 })))
  .map(([n, d]) => `${n}.${d}`)

fc.assert(
  fc.property(decimalStringArb, (input) => {
    return stripDecimalZeros(input) !== input || !input.includes(".") // strip always collapses trailing zeros
  }),
)
```
**Complex — wrong**
```ts
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

fc.assert(
  fc.property(fc.string(), (input) => {
    fc.pre(/^\d+(\.\d+)?$/.test(input)) // heavy gate: most strings rejected
    return typeof stripDecimalZeros(input) === "string"
  }),
)
```
Why it fails: §5 is violated because the whole `fc.string()` domain is drawn and then almost entirely discarded by the `/^\d+(\.\d+)?$/` `fc.pre` gate — the property spends its generation budget rejecting non-numeric strings instead of building numeric ones, exactly the heavy-gating the rule warns starves realistic cases. The `minLength`/`maxLength`-style option approach (right version) bakes the constraint into the arbitrary.

---

### §6 — Discard invalid generated values before asserting via `fc.pre(condition)` at the top of the predicate
**Simple — right**
```ts
import { fc } from "vitest"

// Drop inputs over the label cap before asserting the truncation invariant.
fc.assert(
  fc.property(fc.string(), (label) => {
    fc.pre(label.length <= 12) // precondition guard; dropped values never count as failures
    return truncate(label, 12) === label
  }),
)
```
**Simple — wrong** — violates: "a dropped value is not reported as a failure" — asserting on values that should be discarded
```ts
fc.assert(
  fc.property(fc.string(), (label) => {
    // no fc.pre: a 100-char label flows into the predicate and fails the assert
    return truncate(label, 12).length <= 12
  }),
)
```
Why it fails: §6 puts the precondition at the *top* of the predicate. Without `fc.pre`, generated values outside the guard reach the assertion path and get mislabeled as counterexamples, inflating the failure report; worse, a property that only holds "for any ... such that label.length <= 12" is being asserted over the whole string domain.

**Complex — right**
```ts
// stripDecimalZeros treats null/undefined as "0" and otherwise expects a decimal
// string. Guard the precondition so only in-contract inputs are asserted.
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

fc.assert(
  fc.property(fc.option(fc.stringOf(fc.constantFrom("0", "1", "9"), { minLength: 1, maxLength: 8 })), (v) => {
    // precondition: either absent (→ "0") or a digits-only string with no spurious dot
    fc.pre(v == null || /^\d+$/.test(v))
    const out = stripDecimalZeros(v)
    return /^\d+(\.\d+)?$/.test(out) // result is always a legal decimal string
  }),
)
```
**Complex — wrong**
```ts
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

fc.assert(
  fc.property(fc.option(fc.string()), (v) => {
    // no fc.pre: a string like "12..5" or "abc" reaches the assert and fails it,
    // even though such input is out of the function's contract.
    const out = stripDecimalZeros(v)
    return typeof out === "string"
  }),
)
```
Why it fails: §6 requires `fc.pre` to *discard* out-of-contract draws before the predicate. Here `fc.option(fc.string())` yields junk like `".."` or `"7-2"` with no guard, so the predicate asserts over inputs `stripDecimalZeros` is never sent in real UI (`format.ts:11` split-on-`.` assumes at most one decimal point). Lacking the discard, failures become noise about invalid input instead of real invariant violations.

---

### §7 — Assert an identity/no-op invariant wherever a transform is idempotent
**Simple — right**
```ts
import { fc } from "vitest"

// crop is idempotent on already-valid data: applying it again is a no-op.
fc.assert(
  fc.property(fc.string({ maxLength: 12 }), (label) => {
    return crop(crop(label, 12), 12) === crop(label, 12)
  }),
)
```
**Simple — wrong** — violates: "apply an operation to already-valid data is guaranteed a no-op" is never stated
```ts
const long = "x".repeat(50)
it("crops long labels", () => {
  expect(crop(long, 12).length).toBeLessThanOrEqual(12)
})
```
Why it fails: §7 is about the *idempotent/no-op* case on already-valid data. This test only proves long input gets cut; it never asserts that `crop(label, 12) === label` when `label.length <= 12`. The whole class of valid inputs where the operation must do nothing is untested.

**Complex — right**
```ts
// stripDecimalZeros should be a no-op on already-clean decimals (no trailing
// zeros). Property: for any decimal that already ends in a non-zero digit, the
// function returns the input unchanged.
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

// decimals that terminate in a non-zero digit → clean already.
const cleanDecimalArb = fc
  .nat({ maxNumber: 100_000 })
  .chain((n) =>
    fc.tuple(
      fc.constant(n),
      fc.stringOf(fc.constantFrom("0", "1", "2", "3", "4", "5", "6", "7", "8", "9"), { minLength: 1, maxLength: 3 }),
    ),
  )
  .map(([n, d]) => `${n}.${d}`)
  .filter((s) => !s.endsWith("0")) // no trailing zero → already canonical

fc.assert(
  fc.property(cleanDecimalArb, (input) => {
    return stripDecimalZeros(input) === input
  }),
)
```
**Complex — wrong**
```ts
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

it("parses decimal strings", () => {
  expect(stripDecimalZeros("10.500")).toBe("10.5")
  expect(stripDecimalZeros("10.125")).toBe("10.125")
})
```
Why it fails: §7 demands the no-op invariant "applying an operation to already-valid data is a no-op." Both fixtures here mutate `"10.500"` (a dirty input) and re-emit `"10.125"` unchanged — but none feeds an *already-clean* value and asserts the output equals its own input. The idempotence of the transform over clean decimals is the property the rule names, and it is absent.

---

### §8 — Rely on shrinking to walk a failing input back to the smallest counterexample
**Simple — right**
```ts
import { fc } from "vitest"

// If property fails, fast-check reports the shrunk minimal case, not the blob.
fc.assert(
  fc.property(fc.array(fc.integer({ min: 0 })), (arr) => {
    return arr.reduce((a, b) => a + b, 0) >= 0 // fails for the single-element [0] → shrinks to [] or [0]
  }),
)
```
**Simple — wrong** — violates: "report that minimal case in the failure, not the raw generated blob"
```ts
fc.assert(
  fc.property(fc.array(fc.integer()), (arr) => {
    // consumes arr via mutation + logs the raw array... but never lets shrink run
    return arr.length !== 0
  }),
  // NO second arg / no reliance on shrink output; reads report that shows 3-element [.., .., ..]
)
```
Why it fails: §8 is about *reporting the shrunk minimal counterexample*. When the predicate hides the failure (mutates/consumes the array so fast-check's shrink loop can't reduce it, or the error is swallowed), the failure surfaces as the full originally-generated array instead of the minimal `[]`/`[0]`. The test must let fast-check shrink and surface the smallest case.

**Complex — right**
```ts
// A real failure: stripDecimalZeros on "0." should be "0" but the split-"." logic
// (format.ts:13-17) treats "0." as two parts with an empty decimal → returns "0."
// leaving a trailing dot. fast-check shrinks a big dirty array of such strings.
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

// Generator for the "N." trailing-dot shape that trips format.ts:13-17. When it
// fails, fast-check's shrinker must reduce the report down to the minimal case.
const danglingDotArb = fc
  .nat({ maxNumber: 1000 })
  .chain((n) => fc.constant<`${number}.`>(`${n}.`)) // e.g. "0.", "7." — always ends in a dot

fc.assert(
  fc.property(danglingDotArb, (input) => {
    return stripDecimalZeros(input) === String(input.split(".")[0]) // expects "N." → "N"
  }),
) // failure report shows the shrunken minimal input (a single "0."), not a raw generated blob
```
**Complex — wrong**
```ts
// Wrong: asserts on ONE literal "0." failing input and dumps it as-is — no shrink.
import { fc } from "vitest"
import { stripDecimalZeros } from "@/shared/lib/format"

fc.assert(
  fc.property(fc.constant("0."), (s) => {
    return stripDecimalZeros(s) === "0"
  }),
)
```
Why it fails: §8 names shrinking as the mechanism to produce the minimal counterexample. This wrong example pins a single `fc.constant("0.")` — there is nothing to shrink, so the failure never walks back from a big input to its 1–2 element essence, and the generated-vs-minimal distinction the rule demands (2–3 element array vs. raw dozens) is never exercised. A property run over a large input class must let `Shrinker` reduce the failing case for the report.
