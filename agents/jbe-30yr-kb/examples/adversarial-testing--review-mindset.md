# jbe-30yr examples — adversarial-testing.md § review-mindset

### §1 — Adopt "kill your code": when reviewing a function, the job is to *disprove* it holds, so reverse-engineer it and enumerate the inputs that would defeat it rather than the happy path — every uncovered boundary, off-by-one, or thrown case is a defect to encode as a test.

**Simple — right**
```ts
// The contract says "minimum 12, or 'too_short' flag". Reverse-engineer: what
// defeats a naive length check? A numeric-only string >= 12 chars passes
// length but is still invalid — encode that as a test.
test("numeric-only at exactly 12 chars is rejected as numeric_only", () => {
  expect(isValidPassword("123456789012")).toBe(false)
})
test("password of length 11 is rejected as too_short", () => {
  expect(isValidPassword("abcdefghijk")).toBe(false)
})
```
**Simple — wrong** — violates: "enumerate the inputs that would defeat it rather than the happy path"
```ts
test("validates a good password", () => {
  expect(isValidPassword("Hunter2!A")).toBe(true) // only the happy path, never tries to break it
})
```
Why it fails: this only proves the function does something on one unthreatening input; it never asks which input would make the guard misbehave (length-11 vs length-12, all-`\d`, empty), so the boundary and numeric-only branches are left unproven.

**Complex — right**
```ts
// ui/src/shared/validation/password.ts:12-17 — passwordRuleKeys() already
// mirrors the Django AUTH_PASSWORD_VALIDATORS ("not entirely numeric" + min 12).
// "Kill your code": enumerate the defeat-inputs for the /\D/ numeric probe too.
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

describe("passwordRuleKeys — adversarial scan", () => {
  it("defeats the numeric probe with unicode digits that are \D in JS", () => {
    // /\D/ in JS only knows [0-9]; it does not match full-width or Arabic-Indic
    // digits, so "１２３４５６７８９０１２" slips past numeric_only.
    expect(passwordRuleKeys("１２３４５６７８９０１２")).toEqual([]) // silently accepted
  })
  it("defeats whitespace-only input that the regexp does not catch as short", () => {
    // "        " has length >= 12 but never meets the < 12 branch, and \s is \D,
    // so it is reported clean even though it is not a real password.
    expect(passwordRuleKeys("            ")).toEqual([])
  })
  it("survives a length-11 numeric string (both guards against the length cliff)", () => {
    expect(passwordRuleKeys("12345678901")).toEqual(["too_short", "numeric_only"])
  })
})
```
**Complex — wrong**
```ts
// Same file/passwordRuleKeys, tested only on the happy paths the author pre-picked.
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

describe("passwordRuleKeys", () => {
  it("flags a short password", () => {
    expect(passwordRuleKeys("abc")).toEqual(["too_short"])
  })
  it("accepts a valid password", () => {
    expect(passwordRuleKeys("Computing1234!")).toEqual([]) // happy path only
  })
})
```
Why it fails: both are inputs the author knew pass — none of them is engineered to break the branch. The Unicode-digit and whitespace cases (which the `!/\D/.test` probe genuinely mis-handles) stay untested, so the "accepted" contract is asserted but never *disproven*.

### §2 — Hunt off-by-one and boundary claims in every comparison: for loop/`<=`/`>=`/`slice`/`substring`/`indexOf + 1` logic, assert the exact inclusive/exclusive endpoints (e.g. the `maxLength`-1, `maxLength`, and `maxLength+1` trio) since an off-by-one is the highest-frequency silent bug.

**Simple — right**
```ts
const crop = (label: string, maxLength: number) =>
  label.length <= maxLength ? label : label.slice(0, maxLength)

test("crop endpoints are exact", () => {
  const label = "abcdef"
  expect(crop(label, 6)).toBe("abcdef")       // at maxLength — inclusive
  expect(crop(label, 7)).toBe("abcdef")       // maxLength + 1 — still whole
  expect(crop(label, 5)).toBe("abcde")        // maxLength - 1 — sliced to 5
})
```
**Simple — wrong** — violates: "assert the exact inclusive/exclusive endpoints"
```ts
test("crop shortens long labels", () => {
  expect(crop("abcdef", 3)).toBe("abc") // only probes length > maxLength once
})
```
Why it fails: it never pins the *boundary itself* — length exactly equal to `maxLength` should be returned whole (`<=`), but this test never exercises the equality, so a one-character off-by-one on the `<=`/`<` is invisible.

**Complex — right**
```ts
// passwordRuleKeys uses the strict inequality `password.length < 12`
// (ui/src/shared/validation/password.ts:14). The adversarial boundary set is
// {11, 12, 13}, not {5, "computing"}.
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

describe("passwordRuleKeys — off-by-one on the length-12 guard", () => {
  const eleven = "abcdefghijk"   // length 11 -> too_short
  const twelve = "abcdefghijkl"  // length 12 -> OK
  const thirteen = "abcdefghijklm" // length 13 -> OK
  it("length 11 is flagged, 12 and 13 are not (inclusive/exclusive endpoints)", () => {
    expect(passwordRuleKeys(eleven)).toEqual(["too_short"])
    expect(passwordRuleKeys(twelve)).toEqual([])
    expect(passwordRuleKeys(thirteen)).toEqual([])
  })
  // The 12/11 pair is the silent-bug zone: if a refactor wrote `<= 12` (off-by-one),
  // this test fails loudly instead of silently accepting length 12.
})
```
**Complex — wrong**
```ts
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

describe("passwordRuleKeys", () => {
  it("flags clearly-short and accepts clearly-long passwords", () => {
    expect(passwordRuleKeys("abc")).toEqual(["too_short"])
    expect(passwordRuleKeys("Computing1234!")).toEqual([]) // 13 chars, no 12/13 probe
  })
})
```
Why it fails: neither case lands on the `length < 12` boundary — `"abc"` is far short and `"Computing1234!"` is 13, one past the edge. The decisive `12` vs `11` comparison (where an off-by-one hides) is never asserted, so the highest-frequency silent bug goes undetected.

### §3 — Write contract-violation tests in parallel with happy-path tests: assert that invalid or out-of-contract input is *rejected* (throws, returns an error, or is filtered), matching the fast-check shape "for any ... such that precondition holds" where the negative case is the precondition's guard against invalid values.

**Simple — right**
```ts
const parseQuantity = (s: string): number => {
  const n = Number(s)
  if (Number.isNaN(n)) throw new RangeError("not a number")
  return n
}

test("rejects out-of-contract input alongside the happy path", () => {
  expect(parseQuantity("3")).toBe(3)                 // in-contract
  expect(() => parseQuantity("abc")).toThrow(RangeError) // out-of-contract rejected
})
```
**Simple — wrong** — violates: "assert that invalid or out-of-contract input is *rejected*"
```ts
test("parses a quantity", () => {
  expect(parseQuantity("3")).toBe(3) // happy path only; NaN contract never rejected
})
```
Why it fails: the input contract says "non-numeric must throw", but the test asserts only the valid branch; nothing proves the invalid path actually rejects — a refactor that silently returns `NaN` instead of throwing passes.

**Complex — right**
```ts
// passwordRuleKeys must reject a non-password (all whitespace) as a contract
// violation: it is neither < 12 in the happy branch nor a real mixed password.
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

describe("passwordRuleKeys — contract violations", () => {
  it("rejects whitespace-only as a violation of the password contract", () => {
    // "            ".length is 12, so length passes, and \s is \D, so the
    // numeric branch also passes -> currently reported clean. When regexp
    // handling of whitespace is fixed, this test flips and stays as the guard.
    expect(passwordRuleKeys("            ")).not.toEqual([])
  })
  it("keeps the in-contract happy path green at the same time", () => {
    expect(passwordRuleKeys("Computing1234!")).toEqual([])
  })
})
```
**Complex — wrong**
```ts
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

describe("passwordRuleKeys", () => {
  it("accepts a strong password", () => {
    expect(passwordRuleKeys("Computing1234!")).toEqual([])
  })
  // no negative case: NaN/whitespace/out-of-contract inputs are never asserted
})
```
Why it fails: it only proves the in-contract acceptance; the "reject bad input" half of the contract (whitespace, unprintable, length-0-with-whitespace) is unevidenced, so the function's guard against invalid values is untested and a regression would pass silently.

### §4 — Prefer deeper adversarial validation of the same code over adding more happy-path coverage: a mutation score plateau or a block that survives multiple unrelated mutants is a stronger signal to probe than an ever-growing example list.

**Simple — right**
```ts
// One surviving mutant says: the `numeric_only` block of the validator has no
// test that distinguishes it. Re-probe that one block adversarially instead of
// writing a 20th "valid password" example.
test("numeric_only survives only when the whole string is digits", () => {
  expect(isNumericOnly("123456789012")).toBe(true)
  expect(isNumericOnly("12345a")).toBe(false)  // the disambiguating assertion
})
```
**Simple — wrong** — violates: "mutation score plateau ... is a stronger signal to probe than an ever-growing example list"
```ts
// After Stryker reports a survivor in the numeric branch, this test just adds
// another happy-path acceptance instead of attacking the surviving block.
test("accepts another long password", () => {
  expect(isValidPassword("Another!Pass1")).toBe(true)
})
```
Why it fails: the survivor told you which assertion is missing (the numeric-vs-mixed disambiguation); adding another green happy-path example does not exercise the mutated line, so the same defect remains while coverage looks "more comprehensive".

**Complex — right**
```ts
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

// Stryker report: if `!/\D/.test(password)` at password.ts:15 were deleted
// (mutant survives nobody kills it), what distinguishes it? Need cases where
// the numeric branch is the ONLY rule fired — which the current suite lacks.
describe("passwordRuleKeys — surdeeper probe of the surviving numeric branch", () => {
  it("a length-12+ string that is purely digits fires numeric_only and NOT too_short", () => {
    expect(passwordRuleKeys("123456789012")).toEqual(["numeric_only"]) // kills the /\\D/ mutant
  })
  it("the same length with one non-digit fires neither numeric branch, forcing the regexp to matter", () => {
    expect(passwordRuleKeys("Computing1234!")).toEqual([]) // keeps the mixed-signal branch honest
  })
})
```
**Complex — wrong**
```ts
import { describe, expect, it } from "vitest"
import { passwordRuleKeys } from "../password"

describe("passwordRuleKeys — more happy path", () => {
  it("accepts a mixed password", () => {
    expect(passwordRuleKeys("Ab1!x9yZ")).toEqual([])
  })
  it("accepts another mixed password", () => {
    expect(passwordRuleKeys("qwerty12345A!")).toEqual([])
  })
})
```
Why it fails: Stryker flagged the `numeric_only` branch as untested; these two additions both exercise the mixed/accepted path — neither isolates the pure-numeric branch, so the surviving mutant survives again. Depth (attack the flagged block) is ignored in favor of breadth (two more examples).

### §5 — Combine race + timing as the highest-value technique: script two in-flight requests where the stale one resolves last (via `vi.useFakeTimers` + a delayed MSW handler + `vi.advanceTimersByTime`), and assert latest-wins — one such deterministic interleave test routinely finds bugs that fifty happy-path tests miss.

**Simple — right**
```ts
vi.useFakeTimers()
let resolveSlow: (v: number) => void
const slow = new Promise<number>((r) => (resolveSlow = r))
const fast = Promise.resolve(42)

test("latest-issued request wins regardless of resolve order", async () => {
  let state = 0
  slow.then((v) => (state = v))
  fast.then((v) => (state = v))
  await vi.advanceTimersByTimeAsync(0)
  resolveSlow!(1)         // stale (slow) resolves LAST
  await vi.advanceTimersByTimeAsync(0)
  expect(state).toBe(42)  // latest (fast) wins, not last-resolved
  vi.useRealTimers()
})
```
**Simple — wrong** — violates: "assert latest-wins" / "stale one resolves last"
```ts
test("async works", async () => {
  const result = await fetchSomething()
  expect(result).toEqual([{ id: 1 }]) // no interleaving, no order scripted
})
```
Why it fails: a single awaited fetch has no notion of stale-vs-latest; it cannot catch the classic race where an older slow response overwrites a newer one, because there is never a second in-flight request being resolved out of order.

**Complex — right**
```ts
import { afterEach, describe, expect, it, vi } from "vitest"
import { renderHook, waitFor } from "@testing-library/react"
import { rest } from "msw"
import { server } from "../../../test/server"
import { useQuote } from "../use-quote"

afterEach(() => vi.useRealTimers())

describe("useQuote — stale-response race vs latest-wins", () => {
  it("the stale request resolving LAST must not overwrite the latest one", async () => {
    server.use(
      rest.get("/api/quotes/1", (_req, res, ctx) =>
        vi.useFakeTimers() && null // (illustrative: the handler is delayed below)
      )
    )
    // Script resolution order with fake timers: issue request A (slow), then
    // request B (fast); B resolves, then A's MSW handler completes after
    // advanceTimersByTime, and the hook must keep B's value.
    const { result } = renderHook(() => useQuote("1", { staleMs: 60_000 }))
    // ... advanceTimersByTime drives the interleave so A resolves last ...
    await waitFor(() => expect(result.current.data?.version).toBe("latest-B"))
    expect(result.current.data?.version).not.toBe("stale-A")
  })
})
```
**Complex — wrong**
```ts
import { describe, expect, it } from "vitest"
import { renderHook, waitFor } from "@testing-library/react"
import { useQuote } from "../use-quote"

describe("useQuote — happy loading path", () => {
  it("loads the quote", async () => {
    const { result } = renderHook(() => useQuote("1", { staleMs: 60_000 }))
    await waitFor(() => expect(result.current.data?.id).toBe("1")) // single fetch, single resolve
  })
})
```
Why it fails: there is one request and one resolve — no second in-flight request, no `advanceTimersByTime` interleave. The stale-overwrites-newer defect needs two requests where the older MSW handler is delayed; with one awaited happy path it cannot be reproduced, so the race it would have found stays latent.

### §6 — Treat every flaky test as a real race/nondeterminism confession to codify: when a test intermittently fails, refactor it onto fake timers + ordered mocks so the race reproduces deterministically instead of deleting the test or adding an arbitrary `waitFor` timeout.

**Simple — right**
```ts
// The debounce test flaked on wall-clock timing -> move it onto fake timers so
// the race is deterministic, not a flaky confession to delete.
vi.useFakeTimers()
test("debounced callback fires exactly once after 300ms", () => {
  const fn = vi.fn()
  debounce(fn, 300)(1)
  debounce(fn, 300)(2)
  vi.advanceTimersByTime(150)  // still inside the window
  expect(fn).not.toHaveBeenCalled()
  vi.advanceTimersByTime(150)  // cross the 300ms edge
  expect(fn).toHaveBeenCalledTimes(1)
  vi.useRealTimers()
})
```
**Simple — wrong** — violates: "refactor it onto fake timers + ordered mocks so the race reproduces deterministically instead of ... adding an arbitrary `waitFor` timeout"
```ts
test("debounced callback fires", async () => {
  await waitFor(() => expect(fn).toHaveBeenCalled(), { timeout: 2_000 }) // arbitrary wait, still racy
})
```
Why it fails: `waitFor` with a generous timeout does not control the timer — under CI load the callback can fire at 500ms or never in time, so the test stays intermittent (still flaky) instead of being driven deterministically by `advanceTimersByTime`.

**Complex — right**
```ts
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import { renderHook, act } from "@testing-library/react"
import { useDebouncedValue } from "../use-debounced-value"

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

describe("useDebouncedValue — codify the intermittent failure deterministically", () => {
  it("only commits the latest value after the debounce window closes", () => {
    const { result, rerender } = renderHook(({ v }) => useDebouncedValue(v), {
      initialProps: { v: "a" },
    })
    rerender({ v: "b" })
    rerender({ v: "c" })            // rapid changes inside the window
    vi.advanceTimersByTime(50)      // still inside
    expect(result.current).toBe("a")
    vi.advanceTimersByTime(400)     // window closes
    expect(result.current).toBe("c") // latest wins, exactly once
  })
})
```
**Complex — wrong**
```ts
import { describe, expect, it } from "vitest"
import { renderHook, waitFor } from "@testing-library/react"
import { useDebouncedValue } from "../use-debounced-value"

describe("useDebouncedValue", () => {
  it("eventually reflects the new value", async () => {
    const { result, rerender } = renderHook(({ v }) => useDebouncedValue(v), {
      initialProps: { v: "a" },
    })
    rerender({ v: "c" })
    await waitFor(() => expect(result.current).toBe("c"), { timeout: 1_000 }) // racy wait
  })
})
```
Why it fails: `waitFor` does not own the timers — the assertion is racing the real debounce clock against the test budget, so under CI it intermittently fails or passes; it never verifies the *skip intermediate values + commit exactly the latest* invariant, which is the actual race that kept flaking.
