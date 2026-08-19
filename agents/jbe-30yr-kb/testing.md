# jbe-30yr knowledge base — testing
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Query Priority — Accessible-by-default assertions

1. Reach for getByRole as your top choice for nearly every assertion, using the `name` option to filter by accessible name; if getByRole does not reach the element, the markup is the problem, not the test.
2. Query in this fixed priority order — getByRole, then getByLabelText, then getByPlaceholderText, then getByText, then getByDisplayValue, then getByAltText/getByTitle, and getByTestId last.
3. Query every element exposed in the accessibility tree with getByRole, and treat a missing role match as a signal that your UI is inaccessible rather than as a reason to switch query tools.
4. Reserve getByTestId for cases where you cannot match by role or text, or where the text is dynamic and meaningless; never use test IDs as a generic escape hatch.
5. Use getByLabelText for form fields rather than getByPlaceholderText, since a placeholder is not a substitute for a label.

Detection:
```bash
grep -rnE "getByTestId|querySelector|container\.innerHTML" src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rnE "getByPlaceholderText" src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rnE "getByRole" src/ --include="*.test.tsx" --include="*.spec.tsx" | wc -l
```

Examples: examples/testing--query-priority.md (§5 = Nth rule above)

## userEvent over fireEvent for interaction realism

1. Dispatch user-like interactions with userEvent so the test relies on real browser event sequences (focus, selection, visibility side effects) rather than your assumptions.
2. Call userEvent.setup() before rendering to get a configured instance that shares a single input-device state across all interactions.
3. Use the setup instance's async convenience APIs — click, type, clear, selectOptions, keyboard, upload — for interactions instead of composing low-level event sequences by hand.
4. Keep fireEvent only for interactions user-event has not yet implemented, and treat its single low-level event dispatch as a deliberate sacrifice of realism, never your default.

Detection:
```bash
grep -rnE "fireEvent\." src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rnE "userEvent\.(click|type|clear|keyboard)" src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rnE "userEvent\.setup" src/ --include="*.test.tsx" --include="*.spec.tsx" | wc -l
```

Examples: examples/testing--userevent-vs-fireevent.md (§4 = Nth rule above)

## Async propagation — findBy and waitFor

1. Use findBy* queries when an element should appear asynchronously, since findBy is getBy composed with waitFor.
2. Write waitFor callbacks so they throw on failure (e.g. throw or expect.assertions), because only a throwing callback is retried.
3. Keep async assertions inside a single waitFor rather than splitting state assertions across the callback and after it, so the outer call cannot race the update.
4. Rely on waitFor defaults of 50ms interval and 1000ms timeout, overriding only when a slower or faster poll is genuinely required.
5. Use waitForElementToBeRemoved to assert removal of an element or list, passing a callback that returns the element(s).

Detection:
```bash
grep -rnE "findBy|findAllBy" src/ --include="*.test.tsx" --include="*.spec.tsx" | grep -vE "getBy" | wc -l
grep -rnE "waitFor\(" src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rnE "waitForElementToBeRemoved" src/ --include="*.test.tsx" --include="*.spec.tsx"
```

Examples: examples/testing--async-find-waitfor.md (§5 = Nth rule above)

## State spectrum — loading/error/empty/edge

1. Assert eagerly-expected presence synchronously with getBy for matches and queryBy for non-matches; do not await a findBy when the element is already on screen.
2. Assert loading states with queryBy returning null for the unavailable data and getBy for the always-present loader or skeleton.
3. Assert error and empty states with getByText/getByRole against the visible message once it renders, never by expecting an empty NodeList from container.querySelector.
4. Cover loading, error, and empty states as separate assertions from the success path; never leave them untested in favour of the happy path alone.

Detection:
```bash
grep -rnE "queryBy" src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rnE "querySelectorAll|querySelector" src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rlnE "loading|error|empty|skeleton" src/ --include="*.test.tsx" --include="*.spec.tsx" | wc -l
```

Examples: examples/testing--state-spectrum.md (§4 = Nth rule above)

## Accessibility assertions with jest-dom

1. Assert presence with toBeInTheDocument() and visibility with toBeVisible(), which checks display/visibility/opacity/hidden and the visible ancestor chain.
2. Assert semantics with toHaveAccessibleName, toHaveAccessibleDescription, toHaveRole, and toHaveFocus rather than raw markup or aria attributes.
3. Prefer toBeDisabled and toBeEnabled over negations, since they resolve the state from the user's perspective including disabled parent fieldsets.
4. Assert form values with toHaveValue / toHaveDisplayValue and validity with toBeRequired/toBeInvalid/toBeValid instead of reading input.value.
5. Set up the matchers once in a setup file by importing '@testing-library/jest-dom/vitest' and registering that file in vitest setupFiles, never importing ad hoc per test file.

Detection:
```bash
grep -rnE "jest-dom/vitest" --include="*.ts" --include="*.tsx" src/ vitest.config.*
grep -rnE "toBeInTheDocument|toBeVisible|toHaveAccessibleName|toBeDisabled" src/ --include="*.test.tsx" --include="*.spec.tsx" | wc -l
grep -rnE "innerHTML|aria-label" src/ --include="*.test.tsx" --include="*.spec.tsx"
```

Examples: examples/testing--a11y-assertions.md (§5 = Nth rule above)

## Mocking — vi.fn, vi.mock, vi.useFakeTimers

1. Create behavior stubs with vi.fn() and return values with .mockResolvedValue/.mockImplementation, then reset them between tests so implementations and call history do not leak.
2. Mock whole modules with vi.mock factory functions, remembering vi.mock is hoisted above imports.
3. Partially mock a module by importing the original inside the factory with await importOriginal() and overriding only the target export.
4. Spy on existing exports or objects with vi.spyOn(obj, 'method').mockImplementation(...) to assert calls on real code paths instead of rebuilding the object.
5. Enable fake time with vi.useFakeTimers() and restore with vi.useRealTimers(), pinning dates via vi.setSystemTime, and never leave fake timers or a mocked Date active across the file.

Detection:
```bash
grep -rnE "vi\.mock|vi\.fn|vi\.spyOn" src/ --include="*.test.ts" --include="*.test.tsx" --include="*.spec.ts"
grep -rnE "vi\.useFakeTimers" -l src/ --include="*.test.ts" | xargs grep -L "useRealTimers"
grep -rnE "importOriginal" src/ --include="*.test.ts" --include="*.spec.ts"
```

Examples: examples/testing--mocking.md (§5 = Nth rule above)

## Fake timers + userEvent + delay

1. When combining fake timers with userEvent, pass advanceTimers to userEvent.setup({advanceTimers: vi.advanceTimersByTime}) so the event delays advance; do not use delay:null as a workaround.
2. Tune the inter-event pacing with the delay option (default 0) to let other async code run between typed characters.
3. When asserting on states updated asynchronously from interaction, wrap the assertion in waitFor/findBy rather than assuming the interaction flushed synchronously.
4. Restore real timers after each test so subsequent tests and cleanup run on real timing; never call vi.useFakeTimers without a matching teardown.

Detection:
```bash
grep -rnE "advanceTimers|delay:\s*null" src/ --include="*.test.tsx" --include="*.spec.tsx"
grep -rnE "useFakeTimers" -l src/ --include="*.test.tsx" | xargs grep -L "useRealTimers"
grep -rnE "userEvent\.setup\(" src/ --include="*.test.tsx" --include="*.spec.tsx"
```

Examples: examples/testing--fake-timers-userevent.md (§4 = Nth rule above)

## Network mocking with MSW

1. Intercept fetch/XHR in node-based Vitest tests with setupServer from 'msw/node' and spread shared request handlers into it, never stubbing at the wrapper/axios layer.
2. Define handlers with http.get/http.post returning HttpResponse.json(), and reuse the same handlers array across server and worker setups.
3. Wire the server lifecycle in a setup file — beforeAll server.listen(), afterEach server.resetHandlers(), afterAll server.close() — so per-test handler overrides never leak into the next test.
4. Mock GraphQL through the graphql namespace and WebSocket/SSE via the ws/sse namespaces rather than hand-rolling responses as HTTP JSON fixtures.

Detection:
```bash
grep -rnE "setupServer" src/ --include="*.test.ts" --include="*.spec.ts" --include="*.setup.ts"
grep -rnE "axios.*mock|fetch\s*=\s*vi" src/ --include="*.test.ts" --include="*.spec.ts"
grep -rnE "server\.resetHandlers|server\.listen|server\.close" --include="*.setup.ts" --include="*.ts" src/ test*/ 
```

Examples: examples/testing--network-mocking-msw.md (§4 = Nth rule above)

## Testing custom hooks with renderHook

1. Exercise custom hooks with renderHook and read the latest committed value via result.current, never a snapshot taken before React committed an update.
2. Pass props to the hook on first render via the initialProps option and update them later with rerender(props) so rerender behaviour is covered.
3. Provide providers/context through the wrapper option so the hook executes inside the same provider tree as the app.
4. Tear down side effects with unmount() when asserting cleanup or heap behaviour.
5. Prefer testing hooks indirectly through a component with render unless you are publishing the hook standalone.

Detection:
```bash
grep -rnE "renderHook" src/ --include="*.test.ts" --include="*.spec.tsx" --include="*.test.tsx"
grep -rnE "renderHook" -L src/ --include="*.test.tsx" | grep -E "use[A-Z].*test" 2>/dev/null
grep -rnE "rerender|initialProps|\.unmount\(" src/ --include="*.test.tsx" --include="*.spec.tsx"
```

Examples: examples/testing--renderhook.md (§5 = Nth rule above)

## Sources

https://testing-library.com/docs/queries/about/
https://testing-library.com/docs/user-event/intro/
https://testing-library.com/docs/user-event/setup/
https://testing-library.com/docs/user-event/options/
https://testing-library.com/docs/dom-testing-library/api-async/
https://testing-library.com/docs/react-testing-library/cheatsheet/
https://testing-library.com/docs/react-testing-library/api/
https://github.com/testing-library/jest-dom
https://vitest.dev/guide/mocking
https://mswjs.io/docs/getting-started
