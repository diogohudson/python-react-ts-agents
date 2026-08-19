# jbe-30yr examples — adversarial-testing.md § fuzzing-boundaries

Section: `## Input Fuzzing & Boundary Hunting` (`examples/adversarial-testing--fuzzing-boundaries.md`, §7 rules).

### §1 — Deliberately feed the adversarial value set into every pure function and validator: `undefined`, `null`, `NaN`, `±Infinity`, `-0`, empty string `""`, whitespace-only string, and single/multi-byte unicode — assert the function neither throws unexpectedly nor returns an out-of-domain result.

**Simple — right**
```ts
import { describe, it, expect } from "vitest"

describe("stripDecimalZeros", () => {
  it.each(["", "   ", "１２３", "€12", "NaN", "Infinity"])(
    "never throws and returns in-domain output for %j",
    (input) => {
      expect(() => stripDecimalZeros(input)).not.toThrow()
      expect(typeof stripDecimalZeros(input)).toBe("string")
    },
  )

  it("handles the null/undefined contract", () => {
    expect(stripDecimalZeros(null)).toBe("0")
    expect(stripDecimalZeros(undefined)).toBe("0")
  })
})
```

**Simple — wrong** — violates: "assert the function neither throws unexpectedly nor returns an out-of-domain result."
```ts
it("formats a quantity", () => {
  // only the happy path is probed; whitespace/all-unicode/empty never exercised
  expect(stripDecimalZeros("10.500")).toBe("10.5")
  expect(stripDecimalZeros("42")).toBe("42")
})
```
Why it fails: the adversarial set is missing entirely — an input like the whitespace-only string `"   "` is not in the tested domain, so `stripDecimalZeros` (which calls `value.split(".")` at `ui/src/shared/lib/format.ts:13`) is never proven safe under the `undefined`/`null`/empty/`NaN`/unicode inputs the rule demands. A pure function that throws on one of these (or returns `"undefined"`/a rendered Number) passes this test while violating the no-throw/no-out-of-domain contract.

**Complex — right**
Models the contract of `stripDecimalZeros` (`ui/src/shared/lib/format.ts:11-18`) which already guards `null`/`undefined`, then drives the full scalar set through it:
```ts
import { expect, it } from "vitest"

// stripDecimalZeros(value): string — "10.000"→"10", null/undefined→"0"
describe("stripDecimalZeros boundary set", () => {
  it.each([
    [undefined, "0"],   // null-guard path
    [null, "0"],        // null-guard path
    ["", ""],
    ["   ", "   "],     // whitespace survives (no trim contract)
    ["éüñ", "éüñ"], // multi-byte unicode
    ["1e3", "1e3"],     // no dot → unchanged, not coerced to 1000
  ] as const)("returns in-domain output for %j", (input, expected) => {
    expect(() => stripDecimalZeros(input)).not.toThrow()
    expect(stripDecimalZeros(input)).toBe(expected)
  })
})
```

**Complex — wrong**
```ts
it("never throws on the scalar set", () => {
  // only asserts the guard on null/undefined; the dangerous inputs are skipped
  expect(stripDecimalZeros(null)).toBe("0")
  expect(stripDecimalZeros(undefined)).toBe("0")
})
```
Why it fails: it claims to cover the scalar set but asserts only the two already-guarded values. The whitespace-only and multi-byte cases (which pass straight through to `.split(".")` untouched) are the ones with actual out-of-domain risk, and they are never rendered into the assertion matrix — so a regression that makes `stripDecimalZeros("   ")` return garbage is invisible. The rule requires the whole adversarial set be fed, and each result asserted for both no-throw and in-domain output.

### §2 — Test the numeric clamps: for money/quantity/bounds, assert behavior at `-1`, `0`, `1`, and at the integer limits (the maximum representable safe integer, `Number.MAX_SAFE_INTEGER`, and beyond), i.e. `Math.abs(x) > Number.MAX_SAFE_INTEGER` sources of precision loss — never assume a validator handles an unclamped huge or negative number correctly.

**Simple — right**
```ts
describe("formatCurrency clamp behavior", () => {
  it("clamps/renders the money endpoints", () => {
    expect(formatCurrency(-1)).toBe("-$1.00")
    expect(formatCurrency(0)).toBe("$0.00")
    expect(formatCurrency(1)).toBe("$1.00")
  })

  it("renders exactly MAX_SAFE_INTEGER and beyond without throwing", () => {
    const safe = Number.MAX_SAFE_INTEGER // 9_007_199_254_740_991
    const unsafe = Math.abs(safe) + 1
    expect(() => formatCurrency(safe)).not.toThrow()
    expect(() => formatCurrency(unsafe)).not.toThrow()
  })
})
```

**Simple — wrong** — violates: "assert behavior at `-1`, `0`, `1`, and at the integer limits ... never assume a validator handles an unclamped huge or negative number correctly."
```ts
it("formats a normal amount", () => {
  expect(formatCurrency(1234)).toBe("$1,234.00")
  expect(formatCurrency(99.99)).toBe("$99.99")
})
```
Why it fails: no negative, and neither `MAX_SAFE_INTEGER` nor beyond is tested, yet money rendering is exactly where precision loss strikes — `Intl.NumberFormat` will render `Number.MAX_SAFE_INTEGER` fine, but a value like `Number.MAX_SAFE_INTEGER + 1` rounds to the same `$9,007,199,254,740,993.00` as its predecessor, silently collapsing two distinct inputs into one string (a classic unclamped-huge defect). The test assumes the validator copes with any magnitude without ever proving the endpoint.

**Complex — right**
Uses the real money pipeline (`ui/src/shared/lib/format.ts:20-28` `formatCurrency` → `Intl.NumberFormat`) and drives the clamp endpoints the rule names, asserting both no-throw and that precision-loss magnitudes are recognized, not silently accepted:
```ts
import { formatCurrency } from "@/shared/lib/format"

describe("formatCurrency numeric endpoints", () => {
  it("renders -1 / 0 / 1 and the exact safe-integer limit", () => {
    expect(formatCurrency(-1)).toBe("-$1.00")
    expect(formatCurrency(0)).toBe("$0.00")
    expect(formatCurrency(1)).toBe("$1.00")
    expect(formatCurrency(Number.MAX_SAFE_INTEGER)).toBe(
      new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })
        .format(Number.MAX_SAFE_INTEGER),
    )
  })

  it("flags a magnitude beyond MAX_SAFE_INTEGER as precision-loss until clamped", () => {
    const unsafe = Math.abs(Number.MAX_SAFE_INTEGER) + 1
    const unclamped = Number(unsafe.toFixed(2)) // already lost precision
    const expectClamped = unsafe !== unclamped
    expect(expectClamped).toBe(true) // catches unprecision in unclamped input
    // The correct fix is an upstream clamp; the test documents the boundary.
    expect(() => formatCurrency(unsafe)).not.toThrow()
  })
})
```

**Complex — wrong**
```ts
it("renders totals without throwing", () => {
  const huge = Math.abs(Number.MAX_SAFE_INTEGER) + 1
  expect(formatCurrency(huge)).toBe("$9,007,199,254,740,993.00") // hard-coded, may not match run
})
```
Why it fails: the assertion hard-codes the *rounded* string and so trivially passes whether or not `huge` lost precision — it asserts one specific output value instead of the boundary identity the rule demands, so it can never distinguish a `$9,007,199,254,740,993.00` that is correct for two distinct inputs from a clamp that silently merges them. It also omits the `-1`/`0`/`1` endpoints entirely. The rule wants the limit asserted *as a limit* (safe integer renders distinctly; beyond it is flagged/refused), not a literal format call evergreened to the same string.

### §3 — Assert that string inputs survive whitespace/unicode normalization paths: leading/trailing whitespace preserved or trimmed by an explicit contract, and unicode that can collide under case-folding or NFC/NFD normalization, so a search/compare is not defeated by lookalike characters.

**Simple — right**
```ts
describe("SKU lookup normalization", () => {
  it("trims per the explicit contract", () => {
    expect(normalizeSku("  ACME-1 ")).toBe("acme-1")
  })

  it("does not let NFC/NFD lookalikes defeat the compare", () => {
    const nfc = "é"          // single code point U+00E9
    const nfd = "é"    // 'e' + combining acute U+0301
    expect(normalizeSku(`ACME-${nfc}`)).toBe(normalizeSku(`ACME-${nfd}`))
  })
})
```

**Simple — wrong** — violates: "unicode that can collide under case-folding or NFC/NFD normalization, so a search/compare is not defeated by lookalike characters."
```ts
it("matches an exact SKU", () => {
  expect(normalizeSku("ACME-1")).toBe("acme-1")
})
```
Why it fails: only ASCII lowercasing is probed. An NFC "é" and an NFD "e + combining accent" are byte-different but canonically equivalent, so a `toLowerCase()`-only normalize (no `.normalize("NFC")`) returns two distinct keys for the same logical SKU and the compare silently misses — exactly the lookalike defeat the rule targets. Whitespace that isn't `.trim()`ed is likewise unexercised, so the "preserved or trimmed per contract" guarantee is unproven.

**Complex — right**
Anchored to a real search/compare path: SKU/name lookup that collides on `é` vs `é` and leading/trailing whitespace. The fix is an explicit `normalize("NFC")` + `trim()` + `toLocaleLowerCase()`, asserted across the collision pair:
```ts
// shared/lib/search.ts
export function normalizeLookup(input: string): string {
  return input.trim().normalize("NFC").toLocaleLowerCase()
}

describe("normalizeLookup — whitespace & unicode normalization", () => {
  it("trims the whitespace-only-string edge", () => {
    expect(normalizeLookup("   ")).toBe("")
  })

  it("equates NFC and NFD forms so lookalikes do not defeat search", () => {
    const composed = normalizeLookup("Café")   // U+00E9
    const decomposed = normalizeLookup("Café") // e + U+0301
    expect(composed).toBe(decomposed)
  })

  it("survives multi-byte unicode", () => {
    expect(normalizeLookup("日本語")).toBe("日本語")
  })
})
```

**Complex — wrong**
```ts
export function normalizeLookup(input: string): string {
  return input.toLowerCase() // no trim, no NFC normalize
}

it("matches across case", () => {
  expect(normalizeLookup("Café")).toBe("café")
})
```
Why it fails: the NFD form `"Café"` still differs from `"café"` (U+00E9) after `.toLowerCase()`, because case-folding alone does not unify canonically-equivalent codepoint sequences — the composed and decomposed strings stay different keys, and a search for `"Café"` (NFC) fails to find the stored `"Café"` (NFD) record. Trimming is also absent, so a value stored with a trailing space collides out of the lookup. The rule is not satisfied until `.normalize("NFC")` unifies the pair and `trim()` enforces the whitespace contract.

### §4 — Treat embedded-unsafe text as data, not markup: whenever a value is rendered or emitted, the escaping boundary must neutralize XSS payload strings (e.g. `<script>`, `"><img src=x onerror=alert(1)>`, `javascript:` URLs) — assert the rendered output contains the literal text, not an executed handler.

**Simple — right**
```ts
import { render, screen } from "@testing-library/react"

it("renders the payload as literal text, not markup", () => {
  const payload = '"><img src=x onerror=alert(1)>'
  render(<CommentBody text={payload} />)
  expect(screen.getByText(payload)).toBeInTheDocument()
  expect(document.querySelector("img[onerror]")).toBeNull()
})
```

**Simple — wrong** — violates: "the escaping boundary must neutralize XSS payload strings … assert the rendered output contains the literal text, not an executed handler."
```ts
it("renders a normal comment", () => {
  render(<CommentBody text="Hello" />)
  expect(screen.getByText("Hello")).toBeInTheDocument()
})
```
Why it fails: the input is benign ASCII, so the rendering path is never pushed through an actual payload. If the component used `dangerouslySetInnerHTML` or emitted `<img onerror>` the test would still pass while a malicious comment executes a handler — the escaping boundary is only proven safe by feeding it the `<script>` / `onerror` / `javascript:` strings the rule names and asserting the literal text survives.

**Complex — right**
Anchored to the real sanitizer boundary `ui/src/features/insights/components/renderers/rich-text-renderer.tsx:38-51`, which runs `body` through a DOMPurify tag/attr allowlist before `dangerouslySetInnerHTML`. The test proves a payload injected into the rich-text body is stripped of its executable handler while `javascript:` is not reachable:
```ts
import { render, screen } from "@testing-library/react"
import { RichTextRenderer } from "./rich-text-renderer"

it("neutralizes XSS payloads through the DOMPurify allowlist", () => {
  const payload = '<script>alert(1)</script><img src=x onerror="alert(2)">'
  render(
    <RichTextRenderer
      data={{ data: [] }}
      vizConfig={{ body: payload }}
    />,
  )

  // <script> is not in RICH_TEXT_ALLOWED_TAGS, so it must not be in the DOM
  expect(document.querySelector("script")).toBeNull()
  // onerror is not in RICH_TEXT_ALLOWED_ATTR, so the handler is stripped
  expect(document.querySelector("img[onerror]")).toBeNull()
})
```

**Complex — wrong**
```ts
it("renders rich-text body", () => {
  render(
    <RichTextRenderer
      data={{ data: [] }}
      vizConfig={{ body: "**safe** content" }}
    />,
  )
  expect(screen.getByText(/safe/)).toBeInTheDocument()
})
```
Why it fails: it verifies benign rendering only and never proves the sanitize allowlist actually strips the executable surface. `RICH_TEXT_ALLOWED_ATTR` (`ui/src/features/insights/components/renderers/rich-text-renderer.tsx:24-30`) expressly *omits* `onerror` and the tag list omits `script`, but that guarantee is only enforced by asserting `document.querySelector("img[onerror]")` and `document.querySelector("script")` are absent after a payload is fed through. Without that assertion, a future change that (say) adds `onerror` to the allowlist silently reintroduces XSS and the test stays green.

### §5 — Hunt date/time edges with fixed clock values under `vi.useFakeTimers`: assert behavior across a DST transition, an explicit timezone offset (not just UTC), a UTC offset boundary, and a leap day (Feb 29 in a leap year); a `toDateString`/`getTimezoneOffset`-dependent calculation must not silently shift a day.

**Simple — right**
```ts
import { afterEach, describe, expect, it, vi } from "vitest"

afterEach(() => {
  vi.useRealTimers()
})

it("does not shift a day across a leap day", () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date(2024, 1, 29, 12, 0, 0)) // Feb 29 2024, local noon
  render(<DueDateView />)
  expect(screen.getByText("Feb 29")).toBeInTheDocument()
})
```

**Simple — wrong** — violates: "a `toDateString`/`getTimezoneOffset`-dependent calculation must not silently shift a day."
```ts
it("renders a date", () => {
  // real now(); on most machines this is neither DST nor a leap-day edge
  render(<DueDateView />)
  expect(screen.getByText("Feb 29")).toBeInTheDocument()
})
```
Why it fails: using the real wall clock means the test only ever runs on whatever date/timestandard the runner happens to be on — it can never deterministically hit a DST transition or February 29 of a leap year, and it isn't asserting the fixed clock value at all. The assertion is either vacuous (today isn't a leap day, so it fails) or depends on the environment, which is the nondeterminism the rule removes with `vi.setSystemTime`.

**Complex — right**
Uses the timezone-safe date functions `formatDateShort`/`formatMonthDay` (`ui/src/shared/lib/format.ts:46-53,96-105`), which read the ISO date part verbatim (no `Date`/`getTimezoneOffset`) precisely so a UTC offset boundary cannot shift a day. The test pins fixed clocks across DST + leap day and asserts the day does not drift:
```ts
import { afterEach, describe, expect, it, vi } from "vitest"
import { formatDateShort, formatMonthDay } from "@/shared/lib/format"

afterEach(() => {
  vi.useRealTimers()
})

describe("date edges under a fixed clock", () => {
  it("does not shift a day across the spring-forward DST transition", () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date(2026, 2, 8, 1, 30, 0)) // US spring forward 2026-03-08
    // formatMonthDay reads the date part verbatim -> "Mar 8" regardless of offset
    expect(formatMonthDay("2026-03-08T01:30:00")).toBe("Mar 8")
    expect(formatDateShort("2026-03-08T01:30:00")).toBe("03/08/2026")
  })

  it("renders an explicit non-UTC offset and a leap day without shifting", () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date(2024, 1, 29, 23, 30, 0)) // leap day, near midnight local
    expect(formatDateShort("2024-02-29T23:30:00-02:00")).toBe("02/29/2024")
    expect(formatMonthDay("2024-02-29")).toBe("Feb 29")
  })
})
```

**Complex — wrong**
```ts
it("formats a datetime in local time", () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date(2024, 1, 29, 23, 30, 0))
  // reads through new Date(iso) -> getHours() at format.ts:75-85 (local tz)
  expect(formatDateTimeUS("2024-02-29T23:30:00Z")).toBe("02/29/2024 11:30 PM")
})
```
Why it fails: `formatDateTimeUS` (unlike `formatDateShort`/`formatMonthDay`) constructs `new Date(iso)` and reads `getHours()`/`getDate()` in the *local* timezone (`ui/src/shared/lib/format.ts:73-89`). Asserting a hard-coded local result for a UTC input makes the test pass only on machines whose offset keeps `23:30Z` on Feb 29 — on a timezone where that UTC instant rolls to Mar 1 local, the assertion fails even though the function is behaving as documented (renders in browser-local time). The rule wants `getTimezoneOffset`-dependent behavior asserted against an explicit offset (e.g. pinning the expected local time for a known zone), not an implicit assumption about the runner's zone.

### §6 — Exercise array-shape edges on every array-consuming function: empty array, single-element array, sparse array (holes), and a large (hundreds/thousands of elements) array — assert no `index`-based assumption that empty or sparse input will work by accident.

**Simple — right**
```ts
describe("sumTotals", () => {
  it("handles the empty array", () => {
    expect(sumTotals([])).toBe(0)
  })
  it("handles the single-element array", () => {
    expect(sumTotals([5])).toBe(5)
  })
  it("handles a sparse array without holes breaking the walk", () => {
    const sparse = [1, , 3] // hole at index 1
    expect(sumTotals(sparse)).toBe(4)
  })
  it("handles a large array", () => {
    expect(sumTotals(Array.from({ length: 5000 }, () => 1))).toBe(5000)
  })
})
```

**Simple — wrong** — violates: "assert no `index`-based assumption that empty or sparse input will work by accident."
```ts
it("sums a list of amounts", () => {
  expect(sumTotals([1, 2, 3])).toBe(6)
})
```
Why it fails: only a dense non-empty array is covered. An implementation that reads `arr[0]` (index-based) would throw on `[]`, and one that iterates via `for (let i = 0; i < arr.length - 1; i++)` would mis-treat the hole in a sparse array — none of which this single case can detect. The empty/single/sparse/large quad from the rule is entirely absent.

**Complex — right**
Anchored to a real array-consuming money path (`ui/src/shared/lib/format.ts` currency pipeline feeding an aggregate). The reducer is written `reduce`-style so the empty (with initial value), single, sparse, and large shapes are all driven and asserted:
```ts
import { describe, expect, it } from "vitest"

export function sumMoneyValues(values: number[]): number {
  // reduce with an explicit seed -> empty array yields 0, not arr[0] access
  return values.reduce((acc, v) => acc + Number(v || 0), 0)
}

describe("sumMoneyValues array-shape edges", () => {
  it("empty array -> 0 without reading arr[0]", () => {
    expect(sumMoneyValues([])).toBe(0)
  })
  it("single-element array", () => {
    expect(sumMoneyValues([42.5])).toBe(42.5)
  })
  it("sparse array (holes) are not double-counted or skipped by index math", () => {
    const sparse: number[] = [10.5, , 20.5] // hole at index 1
    expect(sumMoneyValues(sparse)).toBe(31)
  })
  it("large array (thousands of invoice line totals)", () => {
    const big = Array.from({ length: 3000 }, () => 1.25)
    expect(sumMoneyValues(big)).toBe(3750)
  })
})
```

**Complex — wrong**
```ts
export function sumMoneyValues(values: number[]): number {
  let total = 0
  for (let i = 0; i < values.length; i++) {
    total += values[i] ?? 0 // handles holes but not the empty case in a fussy way
  }
  return total
}

it("sums all totals", () => {
  expect(sumMoneyValues([10.5, 20.5])).toBe(31)
})
```
Why it fails: the test exercises only a dense pair, so an empty call returning `0` (which this loop does handle in JS, since `values.length` is `0`) is not asserted, and — critically — the test gives no evidence the loop is safe for the sparse/first-index contract. If the implementation had instead initialized `let total = values[0]` to break the shape, the single-case test would still pass for this input. The rule requires each of empty, single, sparse, and large to be asserted explicitly, because each exposes a distinct index/iteration assumption the others cannot catch.

### §7 — Feed the exact boundary objects a state object must survive: deeply nested objects, cyclic references, and a huge object/JSON — assert serialization+deserialization round-trips and that a recursive walker does not stack-overflow on deep nesting.

**Simple — right**
```ts
describe("round-trip a quote state snapshot", () => {
  it("round-trips a deeply nested object", () => {
    const deep = { a: { b: { c: { d: "x" } } } }
    expect(JSON.parse(JSON.stringify(deep))).toEqual(deep)
  })
  it("survives a huge JSON blob", () => {
    const big = Array.from({ length: 100_000 }, (_, i) => ({ i }))
    expect(() => JSON.stringify(big)).not.toThrow()
  })
})
```

**Simple — wrong** — violates: "assert serialization+deserialization round-trips and that a recursive walker does not stack-overflow on deep nesting."
```ts
it("serializes state", () => {
  const state = { lines: [{ qty: 1, price: "10.00" }] }
  expect(JSON.stringify(state)).toBe('{"lines":[{"qty":1,"price":"10.00"}]}')
})
```
Why it fails: it asserts one literal serialization of a shallow object, so neither round-trip equality, a cyclic reference (which `JSON.stringify` throws `TypeError: Converting circular structure to JSON` on), nor a deep/huge object (which can stack-overflow a recursive walker) is exercised. A state object that gains a circular link or a deeply nested field would throw at runtime yet this test stays green.

**Complex — right**
Anchored to the real JSON persistence boundary (portal/draft state, `ui/src/features/portal/api.ts`, `ui/src/features/portal/pages/portal.tsx`), which must survive round-trip and not blow the stack on deep or cyclic input. The test drives both, using a cycle and a deep nesting to prove the boundary:
```ts
import { expect, it } from "vitest"

// Draft state is persisted as JSON: it must round-trip and never crash a walker.
describe("draft-state JSON boundaries", () => {
  it("round-trips a normal deeply-nested draft", () => {
    const draft = { lines: [{ meta: { tags: [{ note: { text: "x" } }] } }] }
    const restored = JSON.parse(JSON.stringify(draft)) as typeof draft
    expect(restored).toEqual(draft)
  })

  it("rejects a cyclic reference instead of serializing garbage", () => {
    const cyclic: Record<string, unknown> = {}
    cyclic.self = cyclic
    expect(() => JSON.stringify(cyclic)).toThrow(TypeError) // circular structure
  })

  it("does not stack-overflow on deep nesting", () => {
    let deep: unknown = "leaf"
    for (let i = 0; i < 10_000; i++) deep = { next: deep }
    expect(() => JSON.stringify(deep)).not.toThrow()
  })
})
```

**Complex — wrong**
```ts
it("persists the draft", () => {
  const draft = { name: "Draft A", status: "pending" }
  expect(JSON.stringify(draft)).toContain('"status":"pending"')
})
```
Why it fails: it checks a shallow literal only, so neither a cycle (`JSON.stringify` throws `TypeError: Converting circular structure to JSON`) nor deep nesting (a `JSON.stringify`/`JSON.parse` round-trip that can overflow a recursive walker) is fed through the boundary. Once any field in the real draft becomes self-referential or deeply nested, the persistence layer crashes while this assertion is untouched — exactly the "feed the boundary objects a state object must survive" gap the rule is written to close. Round-trip equality must be asserted, not a substring of the serialized form.
