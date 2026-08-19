# jbe-30yr knowledge base — architecture
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Feature Co-location (components/hooks/api/types per feature)

Group the files a feature needs (components, hooks, api, types, utils) inside a single feature folder so related code ships and reads together.

Only create the subfolders a feature actually needs (api, components, hooks, stores, types, utils) rather than scaffolding all of them for every feature.

Import files inside a feature directly by path instead of re-exporting them through barrel/index files, which hinder Vite tree-shaking.

Keep cross-feature imports out by composing independent features at the application level rather than importing one feature's code from another.

Enforce a unidirectional flow (shared -> features -> app) where shared parts are importable anywhere but features may only import from shared code.

Enforce the co-location and import-boundary rules with ESLint import/no-restricted-paths rather than relying on convention.

Detection:
- `find src/features -name index.ts` — barrel files that defeat Vite tree-shaking.
- `grep -rn "export \* from" src/features --include=index.ts`
- `grep -rEn "^import .* from ['\"].*(\.\./))*[a-z-]+/(components|hooks|types|api)" src/features --include=*.ts*` — cross-feature imports breaking the boundary.
- Check `.eslintrc`/`eslint.config` for an `import/no-restricted-paths` `zones` rule — absent means the boundary is unenforced.
Examples: examples/architecture--feature-co-location.md (§N = Nth rule above)

## Component Boundaries (extract at semantic boundary)

Associate component state with position in the UI tree, so state is preserved when the same component type renders at the same position across renders.

Reset a component's state by changing the key, giving it an explicit identity that overrides position-based matching.

Declare component definitions at the top level of a module, never nested inside another component's body.

Give every rendered array item a stable, unique key from the data (such as a database ID), not the array index.

Use keys to force a fresh mount and reset loading/internal state when a value's identity changes, e.g. key={image.src} to recreate an image.

Detection:
- `grep -rEn "key=\{index\}|key=\{Math\.random" src --include=*.tsx` — unstable array keys.
- `grep -rEn "\{([a-zA-Z]+)\.map\(" src --include=*.tsx` then inspect each for stable keys.
- `rg -n "^function [A-Z]\w*\([^)]*\)\s*\{" src --include=*.tsx` followed by nested `function` definitions inside a component body.
Examples: examples/architecture--component-boundaries.md (§N = Nth rule above)

## Feature Structure

Model the source tree as app/ + features/ + shared/, with shared components, hooks, lib, types and utils reused across features (from bulletproof-react).

Keep the bulk of feature logic inside the features folder so feature-specific code does not leak into the shared/global namespace.

Pull out a top-level shared api/ module only when many features genuinely reuse the same API calls.

Compose distinct features at the application/route level through the router instead of wiring them together inside feature code.

Detection:
- `ls src/` — verify a shared/ (or app/ + features/) split exists rather than a flat pile.
- `find src/features -type d -maxdepth 1` — confirm features are top-level folders, not all in src/components.
- `grep -rEn "from ['\"](\.\./(\.\./)*)?(features/[a-z-]+)/" src --include=*.ts* | grep -vE "shared"` — cross-feature imports that should be composed at app/route level.
- `grep -rEn "from ['\"]\.\./\.\./\.\./\.\./api" src/features --include=*.ts*` — feature reaching into a far global api/.
Examples: examples/architecture--feature-structure.md (§N = Nth rule above)

## Error Resilience (error boundaries per route, retry)

Implement error boundaries as class components defining static getDerivedStateFromError plus an optional componentDidCatch for logging side effects.

Place an error boundary per route or per meaningful screen so a failure in one view leaves the rest of the app usable.

Choose boundary granularity at a semantic level, e.g. wrap a message list and wrap each message, but do not wrap every tiny leaf like an avatar.

Keep error handling out of the boundary for event handlers and asynchronous code, which error boundaries do not catch.

Combine TanStack Query's QueryErrorResetBoundary with an error boundary so users can reset errors and retry without a full page reload.

Let query fails retry with exponential backoff (default 3 attempts starting at ~1000ms, doubling up to 30s), and read the real result only from the error property after the final attempt.

For continuous background refreshing (refetchInterval), disable built-in retries (retry: false) and implement a polling strategy instead.

Detection:
- `grep -rEn "getDerivedStateFromError" src --include=*.tsx` — confirm every error boundary is a class component.
- `grep -rEn "<ErrorBoundary" src --include=*.tsx | wc -l` — flag apps with a single boundary wrapping the whole tree.
- `grep -rEn "componentDidCatch|getDerivedStateFromError" src/app --include=*.tsx` — boundary coverage per route/screen.
- `grep -rEn "retry:" src --include=*.ts*` — audit TanStack Query retry config on refetchInterval queries.
Examples: examples/architecture--error-resilience.md (§N = Nth rule above)

## API Layer (typed fetch, zod validation at boundary)

Define every API response as a zod schema and validate data with .parse() or .safeParse() at the boundary where it enters the app.

Derive API TypeScript types from the zod schema with z.infer (output) and z.input (input) so the schema is the single source of truth for the type.

Use zod's dual role as both runtime validator and compile-time type so the parsed, validated result is guaranteed type-safe before it is consumed.

Keep `.safeParse()` as the default for boundary handling because it returns a discriminated union (success/data vs error) you can handle without try/catch.

Validate and parse every response at the fetch boundary so components above only ever receive already-validated, typed data.

Detection:
- `grep -rEn "\.json\(\) as [A-Z]" src --include=*.ts*` — casting responses to a type without runtime validation.
- `grep -rEn "fetch\(" src --include=*.ts*` then inspect each call site for a zod `.parse`/`.safeParse` right after.
- `grep -rEn "interface [A-Z].*\{[\s\S]*\}" src/features/*/api` — hand-written interfaces that can drift from an existing zod schema.

Examples: examples/architecture--api-layer.md (§N = Nth rule above)

## Progressive Enhancement

Build for content and basic functionality first so every user can access it regardless of browser features or connection speed, then layer on enhanced behavior.

Rely on native elements and URLs (anchors, forms, links) for baseline behavior, then enhance them with client-side behavior when JavaScript arrives.

Enhance iteratively rather than building the same feature two independent ways for JS and non-JS users.

Treat the potential absence of JavaScript (until it loads) as the default, since it is not guaranteed at first paint.

Detection:
- `grep -rEn "onClick=.*\.preventDefault\(\)|e\.preventDefault\(\)" src --include=*.tsx` — JS-only actions where a native form/anchor baseline should exist first.
- `grep -rEn "<button[^>]*onClick" src --include=*.tsx` — interactions that skip native form submission.
- `grep -rEn "<a href=\"?['\"#]" src --include=*.tsx` — anchors doing client-side routing with no non-JS fallback.

Examples: examples/architecture--progressive-enhancement.md (§N = Nth rule above)

## Data Flow

Treat the server as the source of truth and invalidate affected query keys after a mutation so TanStack Query refetches fresh data in the background.

Match queries to invalidate by prefix (queryKey: ['todos']), exact key (exact: true), or an inspect each Query predicate.

Keep server state in the TanStack Query cache and leave client stores for genuinely synchronous UI state like themeMode or sidebarStatus.

Poll the query cache (useQuery) as the single reading path for server data instead of copying query results into local useState/reducers.

Render loading UI via a Suspense boundary and rejection/errors via the nearest error boundary when reading async values, rather than try/catch.

Cache and reuse the same promise instance when loading data with the use hook so re-renders do not re-suspend.

Detection:
- `grep -rEn "invalidateQueries\(" src --include=*.ts* | head -30` — check mutation handlers call invalidate after writing.
- `grep -rEn "\.mutate\([^;]*\).*setState|setState.*mutate" src --include=*.tsx` — imperatively patching cache-data into local state.
- `grep -rEn "useState\(.*data|useReducer\(.*query|set.*Data\(.*mutation" src --include=*.tsx` — duplicating query results into client state.
- `grep -rEn "new Promise|fetch\(url\)" src --include=*.tsx` inside render — re-suspending on every re-render.

Examples: examples/architecture--data-flow.md (§N = Nth rule above)

## Sources
https://github.com/alan2207/bulletproof-react/blob/main/docs/project-structure.md
https://react.dev/learn/preserving-and-resetting-state
https://react.dev/learn/rendering-lists
https://react.dev/reference/react/Component#catching-rendering-errors-with-an-error-boundary
https://react.dev/reference/react/use#fetching-data
https://tanstack.com/query/latest/docs/framework/react/reference/QueryErrorResetBoundary
https://tanstack.com/query/latest/docs/framework/react/guides/query-retries
https://tanstack.com/query/latest/docs/framework/react/guides/query-invalidation
https://tanstack.com/query/latest/docs/framework/react/guides/does-this-replace-client-state
https://github.com/colinhacks/zod
https://stevekinney.com/courses/react-typescript/data-fetching-and-runtime-validation
https://github.com/remix-run/react-router/blob/main/docs/explanation/progressive-enhancement.md
https://beta.reactrouter.com/7.7.1/how-to/error-boundary#add-a-root-error-boundary
