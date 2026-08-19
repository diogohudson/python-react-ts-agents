# jbe-30yr examples — adversarial-testing.md § mutation-testing

## Context

These examples are written against the quotery.io UI stack (React 19.2, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next). The threshold-gating rule anchors to `ui/vitest.config.ts` and `ui/package.json`. The repo does **not** currently ship a `stryker.config.json` or a `@stryker-mutator/vitest-runner` dependency, so the run/config examples are written the way a correct Stryker+Vitest setup reads, and the "surviving mutant ⇒ missing boundary test" rule uses a representative validator that mirrors quotery's money formatting paths.

The thread that ties all seven rules together: mutants are **not failures of the tool but signals about the suite**. A surviving mutant is, by definition, one your assertions cannot distinguish from the real code — so every § is about either (a) wiring Stryker to the right runner and CI gate so survivors are *visible*, or (b) reacting to a survivor by adding the specific boundary assertion that kills it.

### §1 — A surviving mutant is evidence of a test weakness, not a false positive.

**Simple — right**
```tsx
// A mutant like `>=` → `>` survives because a test asserting only the happy path
// cannot distinguish the two. Each survivor is a checklist item, not a nuisance.
describe("invoiceTotal", () => {
  it("applies the markup fee only once the subtotal crosses the threshold", () => {
    expect(invoiceTotal({ subtotal: 25, feeThreshold: 25 })).toBe(26) // 25 ≥ 25 ⇒ +1
    expect(invoiceTotal({ subtotal: 24, feeThreshold: 25 })).toBe(24) // 24 < 25 ⇒ +0
  })
})
```
**Simple — wrong** — violates: "Treat a surviving mutant as evidence of a test weakness, not a false positive"
```tsx
describe("invoiceTotal", () => {
  // Reviewer's instinct: "the mutant on `>=` changing behavior on one boundary value
  // must be a false positive, the boundary is an edge case nobody will hit."
  it("adds the markup fee on a normal subtotal", () => {
    expect(invoiceTotal({ subtotal: 100, feeThreshold: 25 })).toBe(101)
  })
})
```
Why it fails: Stryker "inserts changes into your code, then runs your tests against the changed code." Changing `>=` to `>` makes the whole function behave identically for every input the test feeds it except `subtotal === 25`. The happy-path test (`subtotal: 100`) never exercises that exact boundary, so the mutant survives — and *survival is the failure*, meaning the suite lacks the assertion that distinguishes the two behaviors. Dismissing it as a false positive closes the only evidence trail the run emits.

**Complex — right**
```tsx
import { describe, it, expect } from "vitest"
import { moneyWithCarryFee } from "../lib/quote-price"
// The money/carry-fee path in quotery mirrors a threshold guard: mutate the
// `>` boundary and no existing happy-path test can catch it.
describe("moneyWithCarryFee(summary)", () => {
  it("kills the threshold mutant on the boundary value", () => {
    expect(moneyWithCarryFee({ subtotalCents: 2500, carryFeeBps: 100, freeAtCents: 2500 }))
      .toEqual({ subtotal: 2500, fee: 25, total: 2525 }) // 2500 ≥ 2500 ⇒ fee applies
  })
  it("and on just below, where the fee must NOT apply", () => {
    expect(moneyWithCarryFee({ subtotalCents: 2499, carryFeeBps: 100, freeAtCents: 2500 }))
      .toEqual({ subtotal: 2499, fee: 0, total: 2499 }) // 2499 < 2500 ⇒ no fee
  })
})
```
**Complex — wrong**
```tsx
import { describe, it, expect } from "vitest"
import { moneyWithCarryFee } from "../lib/quote-price"

describe("moneyWithCarryFee(summary)", () => {
  it("totals a typical order", () => {
    expect(moneyWithCarryFee({ subtotalCents: 100_000, carryFeeBps: 100, freeAtCents: 2500 }))
      .toEqual({ subtotal: 100_000, fee: 1000, total: 101_000 })
  })
  it("handles a zero subtotal", () => {
    expect(moneyWithCarryFee({ subtotalCents: 0, carryFeeBps: 100, freeAtCents: 2500 }))
      .toEqual({ subtotal: 0, fee: 0, total: 0 })
  })
})
```
Why it fails: Both tests sit far from `freeAtCents` (2500), so the `>=`→`>` mutant shifts nothing the suite can observe. Coverage is high — both branches of the `>=` run — yet the mutant survives. The survivor is precise evidence of a missing assertion at the exact `2500` boundary; the response is to add the boundary pair (at and just below), never to relabel the survivor.

### §2 — Wire `@stryker-mutator/core` to the `vitest` test runner, keeping `vitest.related: true`.

**Simple — right**
```bash
npm install --save-dev @stryker-mutator/core @stryker-mutator/vitest-runner
```
```json
// stryker.config.json
{
  "$schema": "./node_modules/@stryker-mutator/core/schema/stryker-schema.json",
  "testRunner": "vitest",
  "coverageAnalysis": "perTest",
  "mutate": ["src/**/*.{ts,tsx}", "!src/**/*.test.{ts,tsx}"],
  "reporters": ["clear-text", "html", "dashboard"],
  "thresholds": { "high": 80, "low": 60 }
}
```
**Simple — wrong** — violates: "Install `@stryker-mutator/core` with `@stryker-mutator/vitest-runner` as dev dependencies and configure `"testRunner": "vitest"` in `stryker.config.json` so Stryker drives Vitest"
```bash
npm install --save-dev @stryker-mutator/core
```
```json
{
  "$schema": "./node_modules/@stryker-mutator/core/schema/stryker-schema.json",
  "mutate": ["src/**/*.{ts,tsx}"],
  "reporters": ["clear-text"]
}
```
Why it fails: No `testRunner` is set, so Stryker falls back to running your suite with the default `npm test` command. Quotery's suite is a Vitest jsdom setup (`ui/vitest.config.ts` uses `@vitejs/plugin-react` + jsdom + a `setupFiles` locale prelude); driving it through the npm-test fallback ignores that config, can't attribute mutations per-test, and often fails to even boot the jsdom environment. The runner + runner package are a matched pair — install both and declare `"testRunner": "vitest"`.

**Complex — right**
```json
{
  "$schema": "./node_modules/@stryker-mutator/core/schema/stryker-schema.json",
  "packageManager": "npm",
  "testRunner": "vitest",
  "coverageAnalysis": "perTest",
  "vitest": { "configFile": "./vitest.config.ts", "related": true },
  "mutate": [
    "src/lib/**/*.ts",
    "src/features/**/*.{ts,tsx}",
    "!src/features/**/*.test.{ts,tsx}"
  ],
  "reporters": ["clear-text", "html"],
  "thresholds": { "high": 85, "low": 70 },
  "timeoutMs": 60000
}
```
```bash
# package.json scripts
"scripts": {
  "test": "vitest run",
  "test:mutation": "stryker run --config stryker.config.json"
}
```
**Complex — wrong**
```json
{
  "$schema": "./node_modules/@stryker-mutator/core/schema/stryker-schema.json",
  "testRunner": "vitest",
  "mutate": ["src/lib/**/*.ts"],
  "reporters": ["clear-text"]
}
```
```bash
# package.json scripts
"test:mutation": "stryker run"
```
Why it fails: `vitest.related: true` is dropped. With a Vitest `setupFiles` locale/global prelude (as in `ui/vitest.config.ts`), the config-derived related-files mode is what tells Vitest to run only the tests touched by a mutation — without it Stryker runs the full suite per mutant, and because tests import sources directly (the `@/` alias to `src`), the run either misses affected relationships or rebuilds the whole surface per mutant, blowing the CI time budget §7 protects.

### §3 — Gate on the mutation score in CI exactly as you gate on unit-test pass rate.

**Simple — right**
```yaml
# .github/workflows/ci.yml (mutation job, UI)
- name: Run mutation tests
  run: npm run test:mutation
- name: Fail on score below threshold
  run: npx stryker run --config stryker.config.json --thresholds high:80,low:60
```
**Simple — wrong** — violates: "Gate on the mutation score in CI exactly as you gate on unit-test pass rate"
```yaml
# .github/workflows/ci.yml
- name: Mutation tests (informational only)
  run: npm run test:mutation || true   # best-effort; never blocks the pipeline
```
Why it fails: `|| true` makes the mutation job cosmetic — it *reports* a score but the pipeline stays green regardless of survivors. The whole point of §1's signal is that a low score means the suite "proves behavior poorly even when line coverage looks high"; that verdict is useless unless a low score turns the build red exactly the way a failing unit test does. An informational-only mutation job is gating on nothing.

**Complex — right**
```yaml
# .github/workflows/ci.yml — mutation gate for the UI shard
mutation:
  runs-on: ubuntu-latest
  needs: unit          # only pay for a mutation run when unit tests already pass
  concurrency:
    group: ui-mutation-${{ github.ref }}
    cancel-in-progress: true    # survivors win the job, are surfaced in the summary
  steps:
    - uses: actions/checkout@v4
    - uses: actions/setup-node@v4
      with: { node-version: 22, cache: npm, cache-dependency-path: ui/package-lock.json }
    - run: npm ci --prefix ui
    - run: npm run test:mutation --prefix ui
```
```json
// stryker.config.json — the threshold is the gate; a run is green iff high is met.
{ "thresholds": { "high": 80, "low": 60 } }
```
**Complex — wrong**
```yaml
# .github/workflows/ci.yml — a mutation job that never runs, or gates on nothing
steps:
  - uses: actions/checkout@v4
  - run: npm ci --prefix ui
  - run: echo "mutation testing is too slow for CI, run it locally when convenient"
  - run: npm run test:mutation --prefix ui || true
```
Why it fails: Either the job is gated off (never executes) or it swallows failures with `|| true`. In both cases the CI signal is identical to having no mutation testing at all: survivors never block a merge. The rule is explicit that the gate must bind — a score below the configured `high` threshold has to fail `stryker run` (exit non-zero) so the pipeline fails exactly as a red unit-test job does.

### §4 — Do not treat code coverage as a proxy for mutation score.

**Simple — right**
```tsx
// full line coverage is not enough: a real assertion (a value the test reads)
// is what kills mutants. Boundary assertion here is the kill.
describe("clientDisplayName", () => {
  it("prefers the trading name over the legal name", () => {
    expect(clientDisplayName({ legalName: "Acme S.A.", tradingName: "Acme" }))
      .toBe("Acme")
  })
})
```
**Simple — wrong** — violates: "Do not treat code coverage as a proxy for mutation score; code coverage doesn't tell you everything about the effectiveness of your tests"
```tsx
describe("clientDisplayName", () => {
  it("executes the display-name computation", () => {
    clientDisplayName({ legalName: "Acme S.A.", tradingName: "Acme" })
    // calls the function, executes every line ... and asserts nothing
  })
})
```
Why it fails: This test drives the entire `clientDisplayName` function — coverage reports 100% of its lines executed. But it asserts nothing, so under mutation the body can be replaced (`tradingName ?? legalName` → `legalName`) and the test still passes because it never reads the result. Coverage says "every line ran"; mutation says "no behavior was proven." The docs' warning is the rule: a test without assertions lets the mutant survive no matter how much it executes.

**Complex — right**
```tsx
import { describe, it, expect } from "vitest"
import { clientDisplayName } from "../lib/client"

describe("clientDisplayName(client)", () => {
  it("kills the precedence-swap mutant by asserting the winning field", () => {
    const { tradingName, legalName } = {
      tradingName: "Varejo São Paulo",
      legalName: "Varejo Distribuidora S.A.",
    }
    expect(clientDisplayName({ tradingName, legalName })).toBe(tradingName)
  })
  it("and keeps the assertion meaningful when only the legal name exists", () => {
    expect(clientDisplayName({ legalName: "Varejo Distribuidora S.A." }))
      .toBe("Varejo Distribuidora S.A.")
  })
})
```
**Complex — wrong**
```tsx
import { describe, it } from "vitest"
import { clientDisplayName } from "../lib/client"

describe("clientDisplayName(client)", () => {
  it("covers the display-name path", () => {
    const result = clientDisplayName({
      tradingName: "Varejo São Paulo",
      legalName: "Varejo Distribuidora S.A.",
    })
    void result // reachable, executed — but no `expect`, so nothing observable
  })
})
```
Why it fails: Every branch is traversed (both fields present, `tradingName` chosen) so a coverage dashboard turns green. But the function's return value is discarded (`void result`). A mutant that flips which field wins, or inlines a constant, survives — the suite's byte-for-byte behavior is indistinguishable from the mutant's. The response to any coverage-vs-kill gap is a real `expect` on the sampled result, precisely the assertion §4 says coverage silently lacks.

### §5 — Inspect the surviving line and add the dedicated boundary assertion that distinguishes original behavior.

**Simple — right**
```tsx
// A surviving mutant on the age branch is the doc's canonical example:
// no test checks the under-18 path, so `return true` survives.
describe("isAdult", () => {
  it("allows 18 and over", () => {
    expect(isAdult({ age: 18 })).toBe(true) // ≥ 18 ⇒ adult
    expect(isAdult({ age: 25 })).toBe(true)
  })
  it("blocks under 18 — the assertion that kills the `return true` mutant", () => {
    expect(isAdult({ age: 17 })).toBe(false)
  })
})
```
**Simple — wrong** — violates: "When a mutant survives, inspect the specific surviving line and add a dedicated test/assertion that distinguishes the original behavior"
```tsx
describe("isAdult", () => {
  it("handles adult ages", () => {
    expect(isAdult({ age: 18 })).toBe(true)
    expect(isAdult({ age: 40 })).toBe(true)
  })
})
```
Why it fails: The age-under-18 branch only exists in the *other* half of `age >= 18`. Because no test reaches `age: 17`, a mutant that replaces the whole check with `return true` survives — every executed test still returns `true`. The fix the rule prescribes is not "add coverage" but a **boundary assertion**: one test that takes `age` below the threshold and asserts `false`, so the original branch's existence becomes observable.

**Complex — right**
```tsx
import { describe, it, expect } from "vitest"
import { lineTotalClamped } from "../lib/quote-price"

describe("lineTotalClamped({ qty, unitPriceCents })", () => {
  it("clamps quantity at zero (kills the `qty > 0` → `qty >= 0` survivor)", () => {
    expect(lineTotalClamped({ qty: 0, unitPriceCents: 100_00 })).toBe(0)
  })
  it("and asserts the exact money boundary below the clamp", () => {
    expect(lineTotalClamped({ qty: -1, unitPriceCents: 100_00 })).toBe(0) // -1 also clamped
  })
})
```
**Complex — wrong**
```tsx
import { describe, it, expect } from "vitest"
import { lineTotalClamped } from "../lib/quote-price"

describe("lineTotalClamped({ qty, unitPriceCents })", () => {
  it("computes a normal line total", () => {
    expect(lineTotalClamped({ qty: 3, unitPriceCents: 100_00 })).toBe(300_00)
  })
})
```
Why it fails: The Stryker report surfaces a surviving mutant on the division/qty-clamp line — e.g. `if (qty < 0) qty = 0` removed, or `qty > 0` mutated to `qty >= 0`. The existing test only feeds `qty: 3`, so the whole guard is dead code from the suite's point of view and both mutations survive. Per the rule, go to the **specific surviving line** named in the report and add the exact assertion the mutant erases: a zero/negative `qty` must still produce a valid money total. The kill is a boundary pair, not a fifth happy-path case.

### §6 — Exclude test and in-source-testing scaffolding from the mutator surface.

**Simple — right**
```ts
// In-source test guard: Stryker must NOT mutate the assertion rig itself.
export function clampQty(qty: number) {
  return Math.max(0, qty)
}

// Stryker disable all
if (import.meta.vitest) {
  const { it, expect } = import.meta.vitest
  it("clamps negatives", () => {
    expect(clampQty(-1)).toBe(0)
  })
}
// Stryker enable all
```
**Simple — wrong** — violates: "Exclude test and in-source-testing code from the mutator surface — put `// Stryker disable all` before `if (import.meta.vitest)` blocks"
```ts
export function clampQty(qty: number) {
  return Math.max(0, qty)
}

if (import.meta.vitest) {
  const { it, expect } = import.meta.vitest
  it("clamps negatives", () => {
    expect(clampQty(-1)).toBe(0)   // Stryker mutates THIS expect/import block
  })
}
```
Why it fails: The `if (import.meta.vitest) { ... }` block *is* the test harness, sitting inside `src/`. Without the disable directive, Stryker treats `import.meta.vitest` and its `it`/`expect` plumbing as production surface and mutates it (string literals flipped, `expect(a).toBe(b)` → `toBe(_)`), producing survivors that are pure scaffolding noise — not evidence about the app. The directive fences your own test rig so survivors mean something.

**Complex — right**
```ts
// src/lib/quote-price.ts
export function carryFee(totalCents: number, bps = 100) {
  return Math.round((totalCents * bps) / 10_000)
}

// Stryker disable all
if (import.meta.vitest) {
  const { describe, it, expect } = import.meta.vitest
  describe("carryFee (in-source)", () => {
    it("rounds to whole cents", () => {
      expect(carryFee(1234, 100)).toBe(12)
    })
  })
}
// Stryker enable all
```
```json
{
  "testRunner": "vitest",
  "mutate": ["src/**/*.{ts,tsx}", "!src/**/*.test.{ts,tsx}"]
}
```
**Complex — wrong**
```ts
// src/lib/quote-price.ts — the disable fence is missing
export function carryFee(totalCents: number, bps = 100) {
  return Math.round((totalCents * bps) / 10_000)
}

if (import.meta.vitest) {
  const { describe, it, expect } = import.meta.vitest
  it("rounds", () => { expect(carryFee(1234, 100)).toBe(12) })
}
```
Why it fails: Repo-global `vitest.related: true` means the in-source `it`/`expect` block is part of the same source graph Stryker mutates; the `mutate` glob `"!src/**/*.test.{ts,tsx}"` cannot exclude it because it lives inside a production `.ts` file, not a `.test.ts`. Without the directive the scaffold (`carryFee(1234, 100)` ⇒ `carryFee(_ , 100)`, literal `Math.round` ⇒ `Math.floor`) is reported as surviving "mutants" every run. The rule's escape hatch is exactly the `// Stryker disable all` fence before each `import.meta.vitest` block.

### §7 — Bail early and shrink runtime so a mutation run completes in CI time budgets.

**Simple — right**
```json
{
  "testRunner": "vitest",
  "coverageAnalysis": "perTest",   // Stryker's own per-test analysis; do NOT enable extra coverage
  "mutate": ["src/lib/**/*.ts", "src/features/quote/**/*.{ts,tsx}"]
}
```
**Simple — wrong** — violates: "Rely on Stryker's forced `bail: 1`, `singleThread: true`, and disabled coverage … rather than overriding those options"
```json
{
  "testRunner": "vitest",
  "coverageAnalysis": "all",
  "concurrency": 4,
  "bail": 8
}
```
Why it fails: `bail: 1` and `singleThread: true` are there to stop the first failing mutant's cascade early and keep runs deterministic; overriding `bail` to 8 keeps mutating after survivors already proved a weak spot, and forcing a coverage mode on top of Stryker's own `perTest` analysis doubles the instrumentation cost. Each override extends wall-clock time past the CI budget the rule exists to honor, so a legitimately weak suite becomes a time-out instead of a red check.

**Complex — right**
```json
{
  "$schema": "./node_modules/@stryker-mutator/core/schema/stryker-schema.json",
  "packageManager": "npm",
  "testRunner": "vitest",
  "vitest": { "configFile": "./vitest.config.ts", "related": true },
  "coverageAnalysis": "perTest",
  "mutate": [
    "src/lib/**/*.ts",
    "src/features/quote/**/*.{ts,tsx}",
    "!src/features/quote/**/*.test.{ts,tsx}"
  ],
  "maxConcurrentTestRunners": 2,
  "reporters": ["clear-text", "html"],
  "thresholds": { "high": 80, "low": 60 },
  "timeoutMs": 45000
}
```
```bash
# package.json — keep the mutation run out of the default unit-tests path budget
"test": "vitest run",
"test:mutation": "stryker run --config stryker.config.json"
```
**Complex — wrong**
```json
{
  "$schema": "./node_modules/@stryker-mutator/core/schema/stryker-schema.json",
  "testRunner": "vitest",
  "vitest": { "configFile": "./vitest.config.ts" },
  "coverageAnalysis": "all",
  "mutate": [
    "src/lib/**/*.ts",
    "src/features/quote/**/*.{ts,tsx}",
    "src/features/insights/**/*.{ts,tsx}",   // wide net: every feature, every run
    "!src/features/**/*.test.{ts,tsx}"
  ]
}
```
Why it fails: The config asks Stryker to cover every insights/quote surface with `coverageAnalysis: "all"` (re-instrumenting what its own per-test mode already handles) and no `bail` cut-off. On a CI budget measured in minutes, that combination lets a single weak file balloon the run — mutants queue far beyond the job's timeout, and `stryker run` gets killed by the runner instead of returning a threshold verdict. The rule's defaults (`bail: 1`, `singleThread: true`, `perTest` coverage) exist so even a weak suite *finishes and reports*, which is what makes gating possible.
