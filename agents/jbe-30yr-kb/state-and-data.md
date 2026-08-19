# jbe-30yr knowledge base — state and data — React frontend data & state management: TanStack Query 5 (server state) vs React Router 7 data mode vs zustand (client state)
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Server vs Client State Ownership

1. Model server state (data fetched from an API) with TanStack Query, deriving it through queries keyed to the API resource; never copy API responses into a zustand store and hydrate it manually after every fetch.
2. Keep server data in the query cache and let Query own fetches, retries, refetch and deduplication; do not hand-roll fetch + loading + error state in each component, which Query already provides.
3. Reserve zustand for client-only UI and auth state that must be shared cross-component but is not pulled from a remote API; never store data that originates from the server as the single source of truth in a client store.
4. Let the router await loaders and store loader results before a route renders, exposing them via useLoaderData; never fetch route data imperatively inside useEffect after the component has already mounted.
5. Treat loader data as owned by the router and keep server reads in loaders, mutations carried by route actions; never scatter fetch calls across components instead of colocating them in loaders/actions.
6. Choose Data Mode (createBrowserRouter + RouterProvider) when you want built-in loaders, actions, and pending states; do not use declarative BrowserRouter and manually manage data fetching and pending UI it would provide.

Detection:
```bash
# API responses copied into a zustand store (server state owned by a client store)
grep -rnE "useState|set\(|\.\.\.data|axios|fetch\(" src --include=*.tsx -l | xargs grep -lE "create\(|zustand" 2>/dev/null
# Hand-rolled fetch/loading/error state in components instead of useQuery
grep -rnE "const \[loading|const \[error|useEffect\(.*fetch|axios.get|fetch\(" src --include=*.tsx
# Route data fetched imperatively in effect rather than a loader
grep -rnE "useEffect" src --include=*.tsx | grep -iE "fetch|axios|query|data"
# Declarative BrowserRouter used while handlers/loaders expected
grep -rnE "<BrowserRouter>|BrowserRouter" src --include=*.tsx
```

Examples: examples/state-and-data--server-vs-client-state.md (§1 = Nth rule above)

## queryKey Design for Caching & Invalidation

1. Make query keys globally unique because they uniquely describe the data they fetch and are used as the cache key; never reuse a short key like ['todos'] for two unrelated lists, causing cache collisions.
2. Order query keys entity-first then filters, e.g. ['todos', { type: 'done' }], so invalidation by prefix works reliably; never place volatile filter params before the stable entity segment of the key.
3. Include every variable your queryFn depends on in the key so cache entries stay independent and refetch on change; never leave a prop like todoId out of the key while the queryFn reads it, sharing stale cache entries across items.
4. Rely on deterministic key hashing so object property order is ignored; only array item order changes identity — never assume ['todos',{a},{b}] differs from ['todos',{b},{a}], equal keys collide under hashing.
5. Change the key to create a new cache entry instead of forcing the same key to hold multiple datasets; never mutate a single key to store filtered vs unfiltered results, causing data races and cross-talk.
6. Prefetch catalog-level data and trigger invalidations by query-key prefix after mutations; never invalidate broadly with no prefix or refetch by reloading the page.

Detection:
```bash
# Duplicate/short query keys reused across hooks
grep -rnE "queryKey: \[|useQuery\(\[" src --include=*.tsx
# Volatile param first in key or key missing queryFn dependencies
grep -rnE "queryKey: \[[a-zA-Z]*\{|queryKey: \[[^]]*,[^]]*,[^]]*\]" src --include=*.tsx
# Broad/empty invalidation or window.location.reload to refetch
grep -rnE "invalidateQueries\(\{|\.reload\(\):|location\.reload" src --include=*.tsx
# Manual page reload as a refetch mechanism
grep -rnE "reload\(\)|window\.location\.href =" src --include=*.tsx
```

Examples: examples/state-and-data--query-key-design.md (§1 = Nth rule above)

## staleTime vs gcTime and Defaults

1. Know the defaults: staleTime is 0 (stale immediately after fetch) and gcTime is 5 minutes for inactive queries; never assume data stays fresh or is garbage-collected promptly without configuring any option.
2. Set staleTime per query to the expected unchanged-duration of the data to avoid redundant background refetches; never leave staleTime at 0 globally and refetch identical data on every remount/focus.
3. Remember stale queries refetch in the background on mount, window focus, and network reconnect by default; never expect a fresh query to fire a single fetch and then stay quiet across focus/reconnect.
4. Configure gcTime only for data that should be evicted sooner, since it governs how long inactive queries stay cached; never treat gcTime like freshness — gcTime controls memory eviction, not staleness.
5. Use placeholderData: keepPreviousData to keep the old value visible (isPlaceholderData true) while a new key/refetch resolves; never manually cache the previous page slice instead of using Query's placeholderData for pagination/filter changes.
6. Update to the v5 rename: keepPreviousData is now the placeholderData value, and cacheTime is now gcTime; never write keepPreviousData: true or cacheTime in v5 — both are invalid under the migration.

Detection:
```bash
# v4 names still in use under v5 (invalid)
grep -rnE "cacheTime|keepPreviousData: true|keepPreviousData" src --include=*.tsx
# No staleTime configured while refetch config assumed (find queries without options)
grep -rnE "useQuery\(['\"]" src --include=*.tsx
# Manual previous-page caching (sign of missing placeholderData)
grep -rnE "previousPage|prevPage|storedPage|lastPage" src --include=*.tsx
# gcTime treated as freshness (eviction vs staleness confusion)
grep -rnE "refreshInterval|staleTime.*gcTime|gcTime.*staleTime" src --include=*.tsx
```

Examples: examples/state-and-data--staletime-gctime.md (§1 = Nth rule above)

## isPending, isFetching and status Axes

1. Distinguish status (about data: pending/error/success) from fetchStatus (about the queryFn: idle/fetching/paused); never treat a success query doing a background refetch as 'loading' — status and fetchStatus are orthogonal axes.
2. Use isPending (no data yet) for hard-loading UI and isFetching (any active fetch, including refetch) for subtle spinners; never show a full-page loader whenever isFetching is true even though cached data is on screen.
3. Use isRefetching when the fetch is happening with existing data, and isPlaceholderData to signal placeholder-age data; never conflate isFetching and isRefetching, or mislabel keepPreviousData as current data.
4. Write the v5 renames: status 'loading' → 'pending', useQuery isLoading → isPending; mutation isLoading → isPending; never continue to branch on status === 'loading' or isLoading after upgrading to v5.
5. Narrow data via TypeScript by checking isPending/isError before using the data value; never access data while status is pending without a guard, leaving it potentially undefined.

Detection:
```bash
# v5-renamed flags/branches still on old names
grep -rnE "isLoading|status === ['\"]loading|\.status.{0,3}['\"]loading" src --include=*.tsx
# Full-page loader gated on isFetching alone
grep -rnE "isFetching.*loading|loading.*isFetching|isFetching &&.*Loader|{isFetching" src --include=*.tsx
# data used without a pending/error guard (potential undefined)
grep -rnE "\.data\.|data\.[a-zA-Z]" src --include=*.tsx | grep -vE "isPending|isError|isLoading|isSuccess"
```

Examples: examples/state-and-data--query-status-flags.md (§1 = Nth rule above)

## Dependent Queries via enabled

1. Gate a query on a prerequisite value with enabled: !!requiredValue so it does not run until the dependency is set; never fetch with an undefined id because the parent query hasn't resolved, or conditionally call a hook.
2. Derive the dependent query key from the prior result (e.g. ['projects', userId]) so changing it refetches cleanly; never hard-code the dependent key without the parent's id, reusing one cache entry for many parents.
3. When disabled, expect status 'pending' with fetchStatus 'idle' — gate rendering on fetchStatus/idle to avoid a spinner; never render 'loading' forever for a gated query and misread isPending as an active fetch.
4. Prefer a combined endpoint to avoid request-waterfalling; reach for dependent queries only when the API cannot merge them — never chain N serial queries where a single parallel call (e.g. getProjectsByUserEmail) would suffice and is faster.
5. Use useQueries with a mapped queries array for a dynamic set of dependent sub-queries; never write a fixed number of hand-rolled useQuery calls for a variable-length list of ids.

Detection:
```bash
# useQuery without an enabled guard on a dependency-derived id
grep -rnE "useQuery|useQueryAsync" src --include=*.tsx | grep -vE "enabled"
# Conditional hook call (rules-of-hooks violation for gating)
grep -rnE "if \(.*\).*useQuery|useQuery.*if \(|&& use[A-Z]" src --include=*.tsx
# Serial chains of queries on prior results without combined endpoint
grep -rnE "\.data\?\.|\\?\.[a-zA-Z]+\.id" src --include=*.tsx
# Hard-coded dependent key that omits the parent id
grep -rnE "queryKey: \[['\"][a-zA-Z]*['\"]\]" src --include=*.tsx
```

Examples: examples/state-and-data--dependent-queries-enabled.md (§1 = Nth rule above)

## Mutations, Optimistic Updates & Rollback

1. Trigger write side-effects through useMutation mutate/mutateAsync and reset state with reset(); never use useQuery for POST/PUT/DELETE or call mutateAsync without handling pending/error.
2. In onMutate, cancel matching in-flight queries first (cancelQueries) to prevent a refetch overwriting your optimistic write; never write optimistically while an old response for the same key is still in flight, then be clobbered.
3. Snapshot previous cache data in onMutate (getQueryData) and return it as context for the rollback; never fail to capture the old state so an error leaves the cache permanently wrong.
4. Roll back the optimistic snapshot in onError via setQueryData with the captured context; never leave the optimistic value in the cache after the mutation fails.
5. Write the v5 signature: onMutate result is the third argument (previously context) to onSuccess/onError/onSettled; never read the onMutate return from the old 'context' parameter position after upgrading to v5.
6. Invalidate related queries after a successful mutation so server-derived list data refetches; never only update local state and skip invalidateQueries, leaving lists out of sync.

Detection:
```bash
# useQuery used for a write operation
grep -rnE "useQuery.*(post|POST|put|PUT|delete|DELETE|create|update)" src --include=*.tsx -i
# Optimistic write without cancelQueries in onMutate
grep -rnE "onMutate" src --include=*.tsx | grep -vE "cancelQueries"
# onError without setQueryData rollback
grep -rnE "onMutate" src --include=*.tsx | xargs -I{} sh -c 'grep -nL "setQueryData" {}'
# v4 onMutate context param position or missing invalidateQueries after mutation
grep -rnE "useMutation" src --include=*.tsx | grep -vE "invalidateQueries"
```

Examples: examples/state-and-data--mutations-and-optimistic.md (§1 = Nth rule above)

## Prefetching & Invalidation

1. Warm the cache before a component mounts with queryClient.prefetchQuery for the target queryKey; never let the first render hard-load instead of prefetching data users will likely need next.
2. After any mutation, call queryClient.invalidateQueries({ queryKey: ['entity'] }) so mounted matches refetch in the background; never force a full page reload or refetch the entire app when a single entity changed.
3. Target invalidation by key prefix, exact match, or predicate; use active observers to control refetch eagerness — never use a bare invalidateQueries() with no predicate that marks everything in the cache stale.
4. Remove the query when dropping data entirely via queryClient.removeQueries (the v5-replaced 'remove' method); never call the removed query.remove() method that no longer exists in v5.

Detection:
```bash
# prefetchQuery used (see which areas warm; identify unmounted prefetch targets)
grep -rnE "prefetchQuery" src --include=*.tsx
# Bare invalidateQueries with no target
grep -rnE "invalidateQueries\(\)|invalidateQueries\(\{\s*\}" src --include=*.tsx
# v4 query.remove() no longer valid in v5
grep -rnE "\.remove\(\)|remove!?:|query\.remove" src --include=*.tsx
# Full reload instead of targeted invalidation
grep -rnE "reload\(\)|window\.location" src --include=*.tsx
```

Examples: examples/state-and-data--prefetch-invalidate.md (§1 = Nth rule above)

## React Router 7 Data Mode Routing

1. Enable data APIs by creating a router object with createBrowserRouter and rendering it via RouterProvider; never expect loaders/actions to work under a plain declarative BrowserRouter, which has no data APIs.
2. Configure routes as data objects (path + loader + Component) rather than only JSX <Route> elements; never define routes purely as JSX then wonder why loader/action/errorElement have no effect.
3. Let RouterProvider bridge the data router to React history, navigation state, and hook context; never create the router object but omit mounting RouterProvider, so hooks return nothing.
4. Await loaders before rendering so the route renders only after its data is read into router state; never render the component immediately while loader data is still missing, forcing manual gating.
5. Pick Data Mode for control over bundling/data while still getting loaders, actions and pending states; stay Declarative for simplest routing — never apply Data Mode patterns to a tiny app that needs nothing but URL matching.

Detection:
```bash
# Declarative BrowserRouter while using data hooks/APIs
grep -rnE "<BrowserRouter>|<Routes>|<Route" src --include=*.tsx | grep -vE "createBrowserRouter|RouterProvider"
# createBrowserRouter created but RouterProvider not rendered
grep -rlE "createBrowserRouter" src --include=*.tsx | xargs grep -L "RouterProvider" 2>/dev/null
# Loaders/actions expected under a JSX-only route config
grep -rnE "<Route[^>]*loader=|loader=|action=" src --include=*.tsx
```

Examples: examples/state-and-data--router-data-mode.md (§1 = Nth rule above)

## Loaders, Actions & Route Data

1. Define a loader per route to read/fetch its data and return it; Read loader data in the component with useLoaderData; never fetch route data inside the component instead of declaring a loader on the route object.
2. Read loader arguments (params, request, context) from the single destructured args object; type useLoaderData from the loader's return; never guess at loader params without destructuring the args object or hand-type useLoaderData.
3. Define an action for mutations (POST/PUT/DELETE), reading form data from request.formData(); never handle writes in a loader, which should only read, or parse form data manually outside the action.
4. Read the action's returned value with useActionData; it is undefined until an action has submitted — never access useActionData on first render expecting prior submission data.
5. Let the router auto-revalidate page loaders after an action completes instead of manually refetching; never manually re-fetch after each action and race the router's own revalidation.
6. Submit declaratively with <Form method=...> (adds history entry) or imperatively with useSubmit; useFetcher submits without navigation — never use <Form> for in-place updates when fetcher.Form would avoid adding a history entry.

Detection:
```bash
# No loader declared but useLoaderData used (or component fetches route data)
grep -rnE "useLoaderData" src --include=*.tsx | xargs grep -lE "useEffect|fetch" 2>/dev/null
# Write op placed in a loader instead of an action
grep -rnE "loader.*(post|POST|put|PUT|delete|DELETE)" src --include=*.tsx -i
# <Form> used without method (defaults GET) for a mutation
grep -rnE "<Form[^>]*>" src --include=*.tsx | grep -vE "method=|method ="
# Manually refetching after an action instead of replaying revalidation
grep -rnE "useActionData|useSubmit" src --include=*.tsx | grep -iE "refetch|fetch|reload"
```

Examples: examples/state-and-data--loaders-actions.md (§1 = Nth rule above)

## Search Params, Error Boundaries & Lazy

1. Read/write the query string with useSearchParams, backed by the URL like a URL-shaped useState; never mirror filter/sort state in a component or store instead of the URL where it belongs and stays shareable.
2. Set errorElement on a route so loader/action/render errors render a scoped error UI via useRouteError; never let a loader/action throw crash the tree with no route-level errorElement to catch it.
3. Use route.lazy to defer loading a route's loader/Component/errorElement/action until that route is matched; never import every route statically at startup, bloating the initial bundle.
4. Track navigation pending state with useNavigation rather than rendering around Suspense for loader loading; never use React.lazy/Suspense for route-definition loading, which route.lazy manages internally outside the render step.
5. Scope errorElements per route so a child failure renders near the failure instead of wiping the whole layout; never give errors only at the root, replacing the entire page on any child failure.

Detection:
```bash
# Filter/sort mirrored in state/store instead of URL
grep -rnE "useState.*(filter|sort|search)|create\(.*(filter|sort)" src --include=*.tsx
# No errorElement declared on routes with loaders/actions
grep -rnE "loader:|action:" src --include=*.tsx | grep -vE "errorElement"
# Route.lazy not used while heavy route modules imported statically
grep -rnE "import.* from ['\"].*routes|import\(|from './routes" src --include=*.tsx
# Suspense/useNavigation misuse for loader pending state
grep -rnE "Suspense|React\.lazy" src --include=*.tsx
```

Examples: examples/state-and-data--search-params-errors.md (§1 = Nth rule above)

## zustand: When to Use & Selectors

1. Use zustand for global client state shared across components when React Context/prop drilling would be clumsy; never drill props through many levels for state that many unrelated branches read.
2. Create stores via create() using set/get, reading slices with a per-hook selector function; never call the store hook without a selector and read the whole store, subscribing to every change.
3. Keep zustand for cross-component/global state; don't bank route data or transient per-component UI in it — never put component-local UI state or router-owned route data into a global store.
4. Wrap object/array selectors in useShallow (import { useShallow } from 'zustand/react/shallow') to compare by shallow equality; never return a fresh object/array (e.g. Object.keys) from a selector, causing re-renders on every update via Object.is.
5. Prefer multiple primitive selectors for individual independent fields; reach for useShallow when a selector derives a new collection — never wrap every selector in useShallow or merge independent primitives into one recreated object.
6. Use plain selectors for primitives since equality is strict; useShallow is only for object/array outputs — never apply useShallow (or not) regardless of whether the selected value is a primitive or a derived collection.

Detection:
```bash
# Store hook called with no selector (subscribes to whole store)
grep -rnE "use.*Store\(\)" src --include=*.tsx
# Selector returns a fresh object/array without useShallow
grep -rnE "selector.{0,40}(=>|\{)[^}]*\{\s|Object\.keys|\.filter\(|\.map\(" src --include=*.tsx | grep -vE "useShallow"
# useShallow applied where it is unnecessary or absent where needed
grep -rnE "useShallow\(" src --include=*.tsx
# Prop drilling through many levels for shared client state
grep -rnE "props\.|{[^}]*on[A-Z]" src --include=*.tsx | grep -E "deep|nested|Level|Row|Cell"
```

Examples: examples/state-and-data--zustand-usage.md (§1 = Nth rule above)

## Sources
https://tanstack.com/query/latest/docs/framework/react/guides/important-defaults
https://tanstack.com/query/latest/docs/framework/react/guides/queries
https://tanstack.com/query/latest/docs/framework/react/guides/query-keys
https://tanstack.com/query/latest/docs/framework/react/guides/caching
https://tanstack.com/query/latest/docs/framework/react/guides/dependent-queries
https://tanstack.com/query/latest/docs/framework/react/guides/mutations
https://tanstack.com/query/v5/docs/framework/react/guides/migrating-to-v5
https://reactrouter.com/7.10.0/start/modes
https://reactrouter.com/7.14.2/start/data/data-loading
https://reactrouter.com/7.10.0/start/data/using-a-router
https://reactrouter.com/7.10.0/start/data/actions
https://github.com/remix-run/react-router/pull/10045
https://zustand.docs.pmnd.rs/learn/index
https://zustand.docs.pmnd.rs/learn/guides/prevent-rerenders-with-use-shallow
https://zustand.docs.pmnd.rs/reference/hooks/use-shallow
