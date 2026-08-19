# jbe-30yr knowledge base — adversarial testing
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Property-Based Testing: Invariants over Inputs (fast-check)

1. Express every property as "for any (x, y, ...) such that precondition holds, predicate is true" — map "any" to fast-check arbitraries (`fc.property`/`fc.asyncProperty`), "precondition" to `fc.pre`/`.filter`, and "predicate" to the invariant you assert; never assert one specific output value that holds for a single hand-picked input.
2. Assert invariants that link input and output for a whole class of inputs, using `throw`/`expect` on failure or returning `true`/`undefined` for success and `false` for failure; in Vitest, wrap the predicate in `fc.assert(fc.property(...))` so fast-check drives generation and shrinking.
3. Compose arbitraries instead of hand-writing raw values: `fc.nat()` for bounded naturals, `fc.option(arb)` for a value or `null`/`undefined`, and `fc.record({ ... })`/`fc.array(arb)` for structured inputs, so the generated domain matches the function's real contract.
4. Keep the property predicate pure with respect to its inputs — never mutate the passed-in values inside the predicate, and clone inputs first if mutation is unavoidable; fast-check's docs warn that "impacting the inputs might lead to bad shrinking and wrong display on error."
5. Prefer arbitrararies' built-in options (e.g. `fc.string({ minLength: 2 })`) over `.filter`/`fc.pre` heavy gating when you just need a constrained domain, because strict filtering rejects most values and the property stops exercising realistic cases.
6. Discard invalid generated values before asserting by calling `fc.pre(condition)` at the top of the predicate (`fc.pre(label.length <= maxLength)`), matching the "for any ... such that precondition holds" shape; a dropped value is not reported as a failure.
7. Assert an identity/no-op invariant wherever a transform is idempotent — for a `crop(label, maxLength)` function, require `crop(label, maxLength) === label` whenever `label.length <= maxLength`, so applying an operation to already-valid data is guaranteed a no-op.
8. Rely on shrinking to walk a failing input back to the smallest counterexample: fast-check "swill attempt to make sure this counterexample is as small as possible" (returning a 2–3-element failing array instead of the originally-generated dozens), and report that minimal case in the failure, not the raw generated blob.

Detection:
- `grep -rnE "(it|test)\(["'\''/]["'\''/]" ui/src --include=*.test.* | head -50` — example-based tests whose inputs are hard-coded literals instead of generated writes for an invariant.
- `grep -rn "fc.\|fast-check" ui/src --include=*.test.* | head -30` — whether fast-check is imported at all in the test suite (absent = no property coverage).
- `grep -rn "fc.pre\|\.filter(" ui/src --include=*.test.* | head -30` — heavy `.filter`/`fc.pre` gating that may discard most generated values.
- `grep -rn "fc.assert" ui/src --include=*.test.* | wc -l` — count of actual property assertions; near-zero means properties are declared but never executed.

Examples: examples/adversarial-testing--property-testing.md (§N = Nth rule above)

## Mutation Testing: Stryker & the Survival Signal

1. Treat a surviving mutant as evidence of a test weakness, not a false positive: Stryker "inserts changes into your code, then runs your tests against the changed code"; if a test fails the mutant is killed, if tests pass the mutant *survived*, and each survivor marks an assertion or edge case that is missing.
2. Install `@stryker-mutator/core` with `@stryker-mutator/vitest-runner` as dev dependencies and configure `"testRunner": "vitest"` in `stryker.config.json` so Stryker drives Vitest, keeping `vitest.related: true` when tests import sources directly.
3. Gate on the mutation score in CI exactly as you gate on unit-test pass rate: "the higher the percentage of mutants killed, the more effective your tests are" — a score far below target means the suite proves behavior poorly even when line coverage looks high.
4. Do not treat code coverage as a proxy for mutation score; Stryker's docs note "code coverage doesn't tell you everything about the effectiveness of your tests" — a test without assertions can execute every mutated line yet let the mutant survive.
5. When a mutant survives, inspect the specific surviving line and add a dedicated test/assertion that distinguishes the original behavior (e.g. the docs' example: no test checks the age-under-18 branch, so `return true` survives); the fix is a boundary assertion, not more coverage.
6. Exclude test and in-source-testing code from the mutator surface — put `// Stryker disable all` before `if (import.meta.vitest) { ... }` blocks so Stryker does not mutate your own test scaffolding and inflate noise.
7. Bail early and shrink runtime: rely on Stryker's forced `bail: 1`, `singleThread: true`, and disabled coverage (it uses its own `perTest` coverage analysis) rather than overriding those options, so a mutation run completes in CI time budgets.

Detection:
- `npx stryker run --config stryker.config.json` — run the mutation suite; scan the report's "survived" column; every surviving mutant is a concrete test gap to fix.
- `grep -rn "testRunner" stryker.config.* 2>/dev/null; grep -rn "vitest-runner" package.json` — confirm Stryker is wired to the Vitest runner and not the default `npm test`.
- `ls ui/stryker.config.* 2>/dev/null || grep -rn "stryker" ui/package.json` — repo present but no Stryker config/score gate = mutation testing absent.
- `grep -rn "mutationScore\|mutation score\|thresholds" stryker.config.* .github/workflows/*.yml 2>/dev/null` — score threshold enforced in CI vs. run-ad-hoc-only.

Examples: examples/adversarial-testing--mutation-testing.md (§N = Nth rule above)

## Input Fuzzing & Boundary Hunting

1. Deliberately feed the adversarial value set into every pure function and validator: `undefined`, `null`, `NaN`, `±Infinity`, `-0`, empty string `""`, whitespace-only string, and single/multi-byte unicode — assert the function neither throws unexpectedly nor returns an out-of-domain result.
2. Test the numeric clamps: for money/quantity/bounds, assert behavior at `-1`, `0`, `1`, and at the integer limits (the maximum representable safe integer, `Number.MAX_SAFE_INTEGER`, and beyond), i.e. `Math.abs(x) > Number.MAX_SAFE_INTEGER` sources of precision loss — never assume a validator handles an unclamped huge or negative number correctly.
3. Assert that string inputs survive whitespace/unicode normalization paths: leading/trailing whitespace preserved or trimmed by an explicit contract, and unicode that can collide under case-folding or NFC/NFD normalization, so a search/compare is not defeated by lookalike characters.
4. Treat embedded-unsafe text as data, not markup: whenever a value is rendered or emitted, the escaping boundary must neutralize XSS payload strings (e.g. `<script>`, `"><img src=x onerror=alert(1)>`, `javascript:` URLs) — assert the rendered output contains the literal text, not an executed handler.
5. Hunt date/time edges with fixed clock values under `vi.useFakeTimers`: assert behavior across a DST transition, an explicit timezone offset (not just UTC), a UTC offset boundary, and a leap day (Feb 29 in a leap year); a `toDateString`/`getTimezoneOffset`-dependent calculation must not silently shift a day.
6. Exercise array-shape edges on every array-consuming function: empty array, single-element array, sparse array (holes), and a large (hundreds/thousands of elements) array — assert no `index`-based assumption that empty or sparse input will work by accident.
7. Feed the exact boundary objects a state object must survive: deeply nested objects, cyclic references, and a huge object/JSON — assert serialization+deserialization round-trips and that a recursive walker does not stack-overflow on deep nesting.

Detection:
- `grep -rn "undefined\|NaN\|Infinity\|MAX_SAFE_INTEGER" ui/src --include=*.test.* | head -40` — how many tests actually probe the adversarial scalar set.
- `grep -rn "numberFormatter\|Intl.NumberFormat\|toFixed\|Money\|currency" ui/src --include=*.test.* -l | head` — numeric/currency code paths that need boundary coverage.
- `grep -rn "getTimezoneOffset\|Date(\|useFakeTimers\|setSystemTime\|leap\|DST\|Feb. 29" ui/src --include=*.test.* | head` — date/time code with timezone/DST edge coverage.
- `grep -rniE "\.map\(|\.filter\(|\.reduce\(" ui/src --include=*.test.* | head -20` — array-consuming functions whose empty/single/sparse edge behavior is untested.

Examples: examples/adversarial-testing--fuzzing-boundaries.md (§N = Nth rule above)

## Race & Async Adversarial

1. Test out-of-order async resolution explicitly: in a Vitest/MSW-backed test, resolve two in-flight requests out of declaration order and assert the UI ends in the state of the *latest-issued* request, not the last-resolved one — a "stale response" that overwrites newer data is the classic race defect this catches.
2. Assert idempotence of double-submit/double-click: fire the same submit/click twice (e.g. `userEvent.click` twice) and assert the mutation runs once, the record is not duplicated, and the second activation is disabled or no-ops — never trust that a single click handler is safe without testing the repeat.
3. Combine rapid state change with cancellation or timeout: under `vi.runAllTimers`/`vi.advanceTimersByTime`, mutate state, unmount, or re-fetch while a pending promise/timer is outstanding, and assert no post-unmount setState, leaked subscription, or orphan request escapes.
4. Run tests under React StrictMode so the double-invoke of renders/effects is exercised in the test environment too: StrictMode "always calls your rendering function twice" and runs "one extra setup+cleanup cycle for every effect," surfacing impure renders and missing cleanup that a single-invoke test hides.
5. Replace nondeterministic sleeps with fake timers to make races reproducible: drive debounce/throttle and delayed callbacks with `vi.useFakeTimers()` + `vi.advanceTimersByTime(ms)`/`vi.runAllTimers()` so timing-based behavior is deterministic instead of wall-clock flaky.
6. Always reset fake timers and mocks after each test (`afterEach(() => vi.useRealTimers())` / `vi.clearAllMocks()`): `vi.setSystemTime` values "will not automatically reset between different tests," so a leaked fake clock contaminates the next test's date/time assertions.
7. Time an intentionally-stale response against a newer one with delayed MSW handlers + advanceTimersByTime: have the first (slow) request resolve *after* the second (fast) one by advancing time, then assert the UI shows the fast/latest result — the "ranked best" technique for reproducing interleaved races deterministically.

Detection:
- `grep -rn "Promise.resolve\|Promise.all\|setTimeout\|new Promise" ui/src --include=*.test.* | head -40` — async paths whose resolution order is not scripted.
- `grep -rn "userEvent.click\|fireEvent.click\|double" ui/src --include=*.test.* | head -20` — click handlers without an idempotence (double-fire) test.
- `grep -rn "useFakeTimers\|advanceTimersByTime\|runAllTimers\|useRealTimers" ui/src --include=*.test.* | head -30` — whether timing races are faked deterministically at all.
- `grep -rn "StrictMode\|<StrictMode>" ui/src index.* main.* --include=*.tsx 2>/dev/null | head` — StrictMode-enabled tests exercising double-invoke surface bugs.
- `grep -rn "setState" ui/src --include=*.test.* | grep -i "unmount\|StrictMode" | head` — post-unmount setState / missing-cleanup coverage.

Examples: examples/adversarial-testing--race-async.md (§N = Nth rule above)

## Accessibility Adversarial

1. Drive interactions through the accessibility tree with `getByRole(role, { name: ... })` as the top-preference query — Testing Library: "`getByRole` is the most preferred query to use as it most closely resembles the user experience" — filtering by accessible name (label text, button content, `aria-label`) so you test what a screen-reader user actually encounters, not the DOM structure.
2. Test the full keyboard-only path for every interactive control: assert focus reaches each element in tab order, activation happens via `Enter`/`Space` on buttons and via arrow keys on selects/comboboxes/radiogroups, and focus is not trapped or dropped — never test an interactive control through a `mouse` click without its keyboard twin.
3. Assert the screen-reader flow end-to-end for its most common route: announce the page/landmark, navigate into the primary action, read the result, and receive error/status feedback via live regions (`role="status"`/`alert`) — a missing announcement, not just a visible DOM change, is the a11y defect.
4. Assert the layout at a 320px-wide viewport: the primary action, nav, and forms must remain reachable and usable without horizontal scrolling or hidden controls — the WCAG target that a desktop-authored grid commonly fails.
5. Respect `prefers-reduced-motion`: assert animations/carousels/transitions are disabled or reduced when `matchMedia('(prefers-reduced-motion: reduce)')` is true, and factor this as a testable branch rather than an untested CSS-only decoration.
6. Test every user-facing string through the i18n pipeline so a missed key fails the test instead of leaking a raw key into the DOM: assert no literal key or `undefined` renders, and cover extreme locales — RTL text, long translated labels that must not overflow, and plural/date/number formatting with an explicit locale.
7. Keep tests on the accessible contract so they survive refactors: prefer role/label/text queries over classes, ids, or `data-testid`, reserving `getByTestId` for what "can't match by role or text"; a role/name query keeps working when markup changes but the accessible experience stays the same.

Detection:
- `grep -rnE "getBy(TestId|ClassName|Title|AltText)" ui/src --include=*.test.* | head -30` — non-accessible queries where `getByRole`/`getByLabelText` should be preferred.
- `grep -rn "getByRole" ui/src --include=*.test.* | grep -v "name:" | head -20` — `getByRole` without filtering by accessible `name`, so ambiguous elements are not disambiguated the way a user disambiguates.
- `grep -rn "prefers-reduced-motion\|reduce" ui/src --include=*.test.ts* | head` — reduced-motion behavior asserted vs. untested.
- `grep -rn "320\|width: 320\|viewport" ui/src --include=*.test.* | head` — narrow-viewport layout coverage.
- `grep -rn "i18n\|useTranslation\|t(["'\''/]["'\''/]" ui/src --include=*.test.ts* | head -20` — user-facing strings asserted through i18n vs. hard-coded literals in tests.

Examples: examples/adversarial-testing--a11y.md (§N = Nth rule above)

## Adversarial Review Mindset

1. Adopt "kill your code": when reviewing a function, the job is to *disprove* it holds, so reverse-engineer it and enumerate the inputs that would defeat it rather than the happy path — every uncovered boundary, off-by-one, or thrown case is a defect to encode as a test.
2. Hunt off-by-one and boundary claims in every comparison: for loop/`<=`/`>=`/`slice`/`substring`/`indexOf + 1` logic, assert the exact inclusive/exclusive endpoints (e.g. the `maxLength`-1, `maxLength`, and `maxLength+1` trio) since an off-by-one is the highest-frequency silent bug.
3. Write contract-violation tests in parallel with happy-path tests: assert that invalid or out-of-contract input is *rejected* (throws, returns an error, or is filtered), matching the fast-check shape "for any ... such that precondition holds" where the negative case is the precondition's guard against invalid values.
4. Prefer deeper adversarial validation of the same code over adding more happy-path coverage: a mutation score plateau or a block that survives multiple unrelated mutants is a stronger signal to probe than an ever-growing example list.
5. Combine race + timing as the highest-value technique: script two in-flight requests where the stale one resolves last (via `vi.useFakeTimers` + a delayed MSW handler + `vi.advanceTimersByTime`), and assert latest-wins — one such deterministic interleave test routinely finds bugs that fifty happy-path tests miss.
6. Treat every flaky test as a real race/nondeterminism confession to codify: when a test intermittently fails, refactor it onto fake timers + ordered mocks so the race reproduces deterministically instead of deleting the test or adding an arbitrary `waitFor` timeout.

Detection:
- `grep -rnE "<=|>=|slice\(|substring\(|indexOf\([^)]*\)\s*\+\s*1" ui/src --include=*.tsx --include=*.ts | head -40` — comparison/slicing sites that need off-by-one boundary tests.
- `grep -rnE "expect\([^)]*\)\.toThrow|assert\.throws|rejects" ui/src --include=*.test.* | head -20` — whether invalid-input contract violations are actually asserted.
- `grep -rnE "maxLength|MAX_|length \+\s*1|length - 1|- 1\s*;|<=|>=|===" ui/src --include=*.tsx --include=*.ts | head -40` — boundary arithmetic to probe with the `N`, `N+1`, `N-1` triad.
- `grep -rn "waitFor" ui/src --include=*.test.* | head -30` — non-deterministic waits that should be replaced by fake-timer-interleaved assertions.

Examples: examples/adversarial-testing--review-mindset.md (§N = Nth rule above)

## Sources
- https://fast-check.dev/docs/introduction/what-is-property-based-testing/
- https://fast-check.dev/docs/core-blocks/properties
- https://stryker-mutator.io/docs/
- https://stryker-mutator.io/docs/stryker-js/vitest-runner/
- https://testing-library.com/docs/queries/about/
- https://testing-library.com/docs/queries/byrole/
- https://vitest.dev/guide/mocking
- https://vitest.dev/guide/mocking/timers
- https://react.dev/reference/react/StrictMode
- https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number/MAX_SAFE_INTEGER
