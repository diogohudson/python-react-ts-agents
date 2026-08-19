# jbe-30yr knowledge base — Frontend flakiness catalog — React 19 vs 18, Vite 8, TypeScript 7, Tailwind 4, TanStack Query v5, stale closures, StrictMode double-invoke (gotchas)
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## React 19: forwardRef deprecation and ref-as-prop

1. In React 19, receive ref as a normal prop and forward it directly — do not wrap the component in forwardRef.
2. Treat forwardRef as deprecated and plan removal — it is no longer necessary as of React 19.
3. Expose only a limited imperative surface with useImperativeHandle instead of leaking the whole DOM node via ref.
4. Forward ref through multiple intermediate components as an ordinary prop, since it is not special anymore in React 19.

Detection:
```bash
grep -rn "forwardRef(" --include="*.tsx" --include="*.ts" src/
grep -rn "displayName" --include="*.tsx" --include="*.ts" src/
grep -rnE "useRef<[^>]+>" --include="*.tsx" src/ | grep -v "useImperativeHandle"
```

Examples: examples/gotchas--react19-forwardref-ref-as-prop.md (§N = Nth rule above)

## React StrictMode double-invoke (dev + tests)

1. Write render functions, useState/useReducer initializers, and updaters as pure functions, because StrictMode invokes them twice to surface impurities.
2. Expect and tolerate render functions being called twice in development; keep logic idempotent so the discarded second result is harmless.
3. In tests using StrictMode, let effects mount/unmount/mount-then-remount once extra and write act/assertions that are robust to that extra cycle.
4. Verify StrictMode is actually in effect by placing it at the render root, not inside the RTL wrapper option where React 19 may ignore it.
5. Do not rely on the second-invoked initializer result for counters or IDs used by assertions; restore double-invocation in StrictMode is intentional.

Detection:
```bash
grep -rn "React.StrictMode" --include="*.tsx" --include="*.tsx"
grep -rnE "useState\([^)]*\(\)" --include="*.tsx" --include="*.ts" src/ | grep -v "useState()"
grep -rnE "render\(<React.StrictMode>" --include="*.test.tsx" --include="*.test.ts"
grep -rnE "^(let|const) .*count" --include="*.test.tsx" | grep "="
```

Examples: examples/gotchas--react-strictmode-double-invoke.md (§N = Nth rule above)

## React 19 hooks: useActionState and useEffectEvent gotchas

1. Only call effect functions defined via useEffectEvent from inside an effect or event handler — they cannot be read from other effects or called during render.
2. Read stable latest state from inside effects by capturing it through a useEffectEvent wrapper, avoiding the stale-closure re-registration churn.
3. Use useActionState to receive the pending flag and latest result from an action, and pass extra arguments after the previous-state parameter in the reducer.
4. Check for React 19.2 before relying on useEffectEvent stability; earlier 19.x releases may expose different enforcement of the effect-only rule.

Detection:
```bash
grep -rn "useEffectEvent" --include="*.tsx" --include="*.ts" src/
grep -rn "useActionState" --include="*.tsx" --include="*.ts" src/
grep -rnE "onSuccess|onError|pending.*useState" --include="*.tsx" src/
```

Examples: examples/gotchas--react19-new-hooks.md (§N = Nth rule above)

## Vite 8: Rolldown replaces Rollup + esbuild (config gotchas)

1. Rename build.rollupOptions to build.rolldownOptions and worker.rollupOptions to worker.rolldownOptions when migrating to Vite 8.
2. Map optimizeDeps.esbuildOptions to optimizeDeps.rolldownOptions and the esbuild transform option to oxc; esbuild keys are only auto-converted and deprecated.
3. Use function-not-object manualChunks; the object form of build.rolldownOptions output.manualChunks is removed in favor of Rolldown codeSplitting.
4. Ensure bundled JS still matches your target when dropping esbuild: Oxc handles transforms/minification and build.minify:'esbuild' now requires esbuild as a devDependency.
5. Re-verify default browser targets after upgrade (now Chrome/Edge 111, Firefox 114, Safari 16.4) and set build.target explicitly if end users lag behind.
6. Switch CSS minification concerns to Lightning CSS (the new default) or opt back to build.cssMinify:'esbuild' with esbuild added as a devDependency.
7. Retain explicit moduleType:'js' in plugin load/transform hooks that return JavaScript, since Vite 8 no longer guesses the module format the same way.
8. Do not rely on the old CJS default-import interop or the /module/id format-sniffing heuristic; opt in via legacy.inconsistentCjsInterop and resolve.mainFields order if you need parity.

Detection:
```bash
grep -rnE "rollupOptions|esbuildOptions|cssMinify|moduleType" vite.config.*
grep -rnE "manualChunks" vite.config.*
grep -rnE "esbuild" package.json
npx vite --version
```

Examples: examples/gotchas--vite8-rolldown.md (§N = Nth rule above)

## TypeScript 6→7 (Project Corsa) is NOT a drop-in

1. Treat TypeScript 7 (the Go-native tsgo compiler from Project Corsa) as behaviorally close but NOT fully drop-in from 6.
2. Audit tsconfig before 7: drop deprecated options such as target:'es5', moduleResolution:'node'/'classic', out, and charset, which TS 6 deprecates and 7 removes.
3. Prepare for strict mode becoming default in TS 7 by making strict:true explicit and fixing newly-surfaced type errors before you hit the upgrade.
4. Replace custom transformers, Compiler-API plugins, ts-morph, ttypescript, and LanguageServicePlugin usage before 7 — the Go compiler exposes a different programmatic API.
5. Disable or re-test tsserver-wrapping tooling (typescript-language-server, ts-loader, fork-ts-checker, Angular ngc) against tsgo during the TS 6 bridge period.
6. Run npx tsgo --noEmit early and often to surface behavioral diffs before the TS 7.0 stable release.

Detection:
```bash
grep -rnE "ts-morph|ttypescript|ts-loader|fork-ts-checker|LanguageServicePlugin" . --include="*.json" --include="*.ts" --include="*.js"
grep -nE '"typescript"|tsgo|tsc' package.json
cat tsconfig.json | grep -vE '^\s*//' | grep -E "target|moduleResolution|strict|out"
npx tsgo --noEmit
```

Examples: examples/gotchas--typescript7-corsa.md (§N = Nth rule above)

## Tailwind 4: CSS-first config, oklch colors, bg-linear renames

1. Configure Tailwind 4 in CSS using @theme instead of a tailwind.config.js; the JavaScript config file is optional and legacy in v4.
2. Define colors and spacing via CSS variables inside @theme so utilities are generated from them, not from a JS config object.
3. Express color tokens as oklch(…)/oklab free-form values in v4 and read them back as raw hwb/oklch, not expecting the old R/GB/HSL hex-resolved values.
4. Use the renamed gradient utility bg-linear-to-r (formerly bg-gradient-to-r) for linear gradients in v4.
5. Re-verify postcss/plugin wiring on upgrade — v4 ships an import that may bypass the old PostCSS plugin path in some build setups.

Detection:
```bash
grep -rn "bg-gradient-to-\|bg-linear-to-" --include="*.html" --include="*.tsx" --include="*.jsx"
grep -rn "tailwind.config" --include="*.js" --include="*.ts" --include="*.cjs" --include="package.json"
grep -rnE "#[0-9a-fA-F]{6}" --include="*.css" --include="*.js" --include="*.ts"
grep -rn "postcss" --include="*.js" --include="*.ts" --include="package.json" .
```

Examples: examples/gotchas--tailwind4-css-first.md (§N = Nth rule above)

## TanStack Query v5 renames and removals

1. Rename cacheTime to gcTime in query/queryClient options, meaning garbage-collection time, in TanStack Query v5.
2. Match on the renamed loading-state field (now pending/status:'pending') instead of the removed isLoading-by-query variant in v5.
3. Merge keepPreviousData behavior into placeholderData (placeholderData: keepPreviousData) rather than the removed keepPreviousData option.
4. Always call useQuery/useInfiniteQuery with a single object argument — the positional/overload forms were removed in v5.
5. Move side-effect logic out of onSuccess/onError/onSettled (removed from useQuery) into mutations or effect-based subscriptions, and use queryClient.setQueryDefaults when you need attached defaults.
6. Use queryOptions to share a single type-safe query definition between useQuery and queryClient.prefetchQuery/guarantees.

Detection:
```bash
grep -rn "cacheTime" --include="*.tsx" --include="*.ts" src/
grep -rn "keepPreviousData" --include="*.tsx" --include="*.ts" src/
grep -rnE "onSuccess|onError|onSettled" --include="*.tsx" --include="*.ts" src/
grep -rnE "useQuery\(" --include="*.tsx" --include="*.ts" src/ | grep -vE "useQuery\(\{"
```

Examples: examples/gotchas--tanstack-query-v5-renames.md (§N = Nth rule above)

## Stale closures in React effects and handlers

1. Read fresh state inside effects/handlers via refs or React 19's useEffectEvent instead of cloning the value into the closure and expecting it to stay live.
2. Prefer removing the variable from the dependency array and reading it through a stable effect event, over re-running the effect to freshen the closure.
3. Verify dependency arrays are complete and stable when a hook re-invokes so timers/pollers/subscriptions read the latest value.

Detection:
```bash
grep -rnE "setInterval|setTimeout|addEventListener" --include="*.tsx" --include="*.ts" src/ | grep -v "clearInterval"
grep -rn "useEffect(" --include="*.tsx" --include="*.ts" src/ --context=8 | grep -A8 "\[\]" 
grep -rnE "useCallback" --include="*.tsx" --include="*.ts" src/
```

Examples: examples/gotchas--stale-closures.md (§N = Nth rule above)

## Sources
https://react.dev/reference/react/forwardRef
https://react.dev/reference/react/useImperativeHandle
https://react.dev/reference/react/useActionState
https://react.dev/reference/react/useEffectEvent
https://react.dev/blog/2024/04/25/react-19
https://react.dev/blog/2024/12/05/react-19
https://github.com/facebook/react/pull/26557
https://github.com/react/react/issues/34818
https://github.com/testing-library/react-testing-library/issues/1388
https://vite.dev/guide/migration
https://dev.to/pockit_tools/typescript-7-and-project-corsa-everything-you-need-to-know-about-the-10x-faster-go-rewrite-4kn2
https://github.com/tailwindlabs/tailwindcss/discussions/16803
https://tailwindcolor.tools/guides/tailwind-v4-color-system
https://tanstack.com/blog/announcing-tanstack-query-v5
