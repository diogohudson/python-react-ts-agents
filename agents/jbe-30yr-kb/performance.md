# jbe-30yr knowledge base — performance
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Re-render catalog (the N+1 of React)
1. Split state, context, and slow subtrees so that a state update re-renders only the components that consume it, never every ancestor; never lift frequently-changing state to a large parent when a single value change re-renders the whole subtree.
2. Isolate stable, expensive UI inside memoized or stable-referenced components so parent re-renders do not force costly reconciliation; never write expensive components inline in a parent that re-renders often.
3. Let the browser yield between discrete interaction updates by deferring non-render-critical work until after the next frame; never run all background and UI work synchronously in one event callback.
4. Reduce DOM size so rendering work per update finishes quickly and scales sublinearly; never allow an unbounded, enormous DOM that makes every render and layout pass expensive.
5. Use content-visibility to lazily render off-screen elements so rendering work stays proportional to the visible viewport; never render off-screen DOM eagerly on every update when it is never near the viewport.
6. Keep event callbacks short so collective work never joins into a blocking long task other interactions wait behind; never do many small synchronous work items in a callback that together form a >50ms blocking long task.

Detection:
```bash
grep -rEn '^function [A-Z][A-Za-z]+\(|=> \{' src --include=*.tsx --include=*.jsx | head -50
grep -rEn 'content-visibility' src --include=*.css --include=*.tsx --include=*.jsx || echo "no content-visibility found"
grep -rEn '(onClick|onChange|onSubmit)=.*=>' src --include=*.tsx --include=*.jsx | head -30
grep -rEn 'setState\(|useState|useReducer' src --include=*.tsx --include=*.jsx | head -50
```

Examples: examples/performance--re-render-catalog.md (§1-6)

## Context splitting & premature memoization
1. Split context providers by fate — data that changes often vs data that is static — so consumers re-render only on their slice changing; never put frequently-updated state in one provider so every consumer re-renders on any unrelated change.
2. Measure and confirm a re-render or memoization cost before applying useMemo/memo/useCallback to a hot path; never add memoization speculatively everywhere without profiling, trading complexity for no measured gain.
3. Fix the root inefficiency (state placement, context split) before layering memoization to paper over the symptom; never wrap components in memo() to hide a state-placed-too-high design rather than moving the state down.

Detection:
```bash
grep -rEn 'createContext' src --include=*.tsx --include=*.ts
grep -rEn '(useMemo|useCallback|memo\()' src --include=*.tsx --include=*.jsx | head -50
grep -rEn 'export (default )?(function|const) [A-Z][A-Za-z]+ *[=(].*memo|memo\(' src --include=*.tsx --include=*.jsx
```

Examples: examples/performance--context-splitting-and-premature-memoization.md (§1-3)

## Code splitting (React.lazy/Suspense, manualChunks)
1. Split a large React app at the route level with lazy(() => import('./RouteComponent')) so the initial page ships only its own chunk; never ship one monolithic JavaScript bundle containing every route and third-party library on first page load.
2. Wrap each lazy component in a <Suspense fallback> that renders a useful loading state while the chunk fetches; never lazy-load a component with no Suspense fallback, leaving a blank or jarring gap during the fetch.
3. Share one Suspense boundary across multiple lazy components so they load with a single loading state; never give each lazy component its own boundary, causing staggered loading indicators one after another.
4. Wrap Suspense in an error boundary (getDerivedStateFromError/componentDidCatch) to render custom fallback UI when a lazy import fails; never let a failed lazy import (offline, stale versioned URL) crash the app with no recovery UI.
5. Split large components that render only on a specific user interaction (button click, modal open); never eagerly ship feature code a user may never trigger.
6. Use dynamic import() inline near the code path that needs it so the module is delivered on demand, not at startup; never statically import a heavy module at the top of a file and use it inside a function that runs rarely.
7. Split third-party dependencies into a separate vendor bundle so they can be cached (they change less often); never lazy-load third-party deps inside feature code, defeating caching because the supplier ships less stable boundaries.
8. Minimize the amount of script parsed and compiled at startup so the main thread is free to respond to input early; never deliver large startup payloads that keep the main thread busy parsing and raise interaction latency.

Detection:
```bash
grep -rEn 'lazy\(\(\) => import\(' src --include=*.tsx --include=*.jsx || echo "no React.lazy found — check for monolithic imports"
grep -rEn '<Suspense|ErrorBoundary|getDerivedStateFromError|componentDidCatch' src --include=*.tsx --include=*.jsx
grep -rEn 'import (.*) from' src --include=*.tsx --include=*.jsx | head -60
grep -rEn 'manualChunks|splitChunks' vite.config.* webpack.config.* 2>/dev/null || echo "no manual chunks config"
```

Examples: examples/performance--code-splitting.md (§1-8)

## Bundle & tree-shaking (no barrel files)
1. Use named imports (import { func } from ...) so bundlers can prune unused module exports; never use namespace imports (import * as utils) that pull in the entire module even when only one export is used.
2. Import directly from leaf modules instead of through a barrel index that re-exports everything; never import from a barrel file (index.ts) that re-exports every module, defeating tree-shaking.
3. Keep ES module syntax intact through the toolchain so bundlers know what to prune; never let Babel @babel/preset-env transpile modules to CommonJS so the bundler cannot statically prune unused exports.
4. Declare sideEffects:false (or a precise list of side-effectful files) in package.json so pure modules can be safely dropped; never leave the bundler to guess about side effects, forcing it to keep unused modules that might have side effects.
5. Verify tree-shaking results with bundle analysis tools (webpack-bundle-analyzer, source-map-explorer) after changes; never manually track unused code at scale instead of inspecting the emitted bundle.

Detection:
```bash
grep -rEn 'import \* as ' src --include=*.ts --include=*.tsx --include=*.js
grep -rEn "(index)(/|')|from ['\"].*/index['\"]" src --include=*.ts --include=*.tsx
grep -rEn '"sideEffects"' package.json || echo "sideEffects not declared"
grep -rEn 'preset-env|CommonJS|modules.*"cjs"' babel.config.* .babelrc 2>/dev/null || echo "no babel cjs transpile"
grep -rEn '\./index' src --include=*.ts --include=*.tsx | head -40
```

Examples: examples/performance--bundle-and-tree-shaking.md (§1-5)

## Images & fonts (srcset, lazy, font-display)
1. Set both width and height attributes (or aspect-ratio) on every <img> and <video> so the browser reserves space before load; never omit dimensions and rely only on CSS width:100%, causing text to shift down when the image loads.
2. Ensure every srcset candidate shares the same aspect ratio so the chosen source does not change layout; never serve srcset variants with differing aspect ratios that reflow the page depending on which is selected.
3. Describe candidate sources with width descriptors (600w, 1200w) and pair them with a sizes attribute expressing the rendered width; never write srcset width descriptors without a sizes attribute.
4. Use explicit x (DPR) descriptors only when the image renders at a fixed CSS width regardless of viewport; never use DPR descriptors for images whose rendered size varies with the viewport instead of width descriptors.
5. Serve sized-down sources appropriate to the display instead of one huge high-resolution image to every user; never ship a single large image source that is tiny on screen but costs full download bytes on small displays.
6. Set fetchpriority="high" on the likely LCP image and never lazy-load the LCP image; never lazy-load the LCP image or hide its src behind JS, delaying the LCP resource start and hurting LCP.
7. Preload the LCP image with <link rel="preload" fetchpriority="high" as="image" href=...> when it is only referenced from external CSS/JS; never discover the LCP resource late via JS libraries or CSS background images, forcing the browser to wait for scripts.
8. Self-host critical resources on the same origin as the HTML, or preconnect to a third-party image CDN origin; never host LCP-critical images on a different origin, adding DNS/TCP/TLS connection setup before the fetch can start.
9. Use font-display: optional for nice-to-have fonts and font-display: fallback + metric-override APIs for body text to minimize CLS; never use font-display: block (or default) for body text, keeping text invisible and later shifting layout when the font arrives.
10. Specify a closely-matching fallback font and tune size-adjust/ascent-override/descent-override so swap causes minimal shift; never rely on the default Times fallback, which poorly matches the web font and causes large layout shifts on swap.
11. Preload critical fonts with <link rel="preload"> so they meet first paint and no layout shifting occurs; never load critical fonts lazily after first paint so text is laid out twice with the fallback then the web font.

Detection:
```bash
grep -rEn '<img[^>]*src=' src --include=*.tsx --include=*.jsx | grep -vE '(width|height|aspect-ratio|loading="eager")' | head -40
grep -rEn 'srcset=' src --include=*.tsx --include=*.jsx | head -30
grep -rEn 'loading="lazy"|loading="eager"' src --include=*.tsx --include=*.jsx | head -30
grep -rEn '@font-face|font-display|src: url' src --include=*.css | head -20
grep -rEn 'fetchpriority|rel="preload"|rel="preconnect"' src --include=*.tsx --include=*.tsx --include=*.html | head -20
```

Examples: examples/performance--images-and-fonts.md (§1-11)

## Core Web Vitals (LCP/CLS) & long tasks
1. Target LCP of 2.5s or less, CLS of 0.1 or less, and INP of 200ms or less at the 75th percentile across mobile and desktop; never optimize for a single median page load instead of the 75th percentile on mobile.
2. Start the LCP resource load as early as possible and let the LCP element render as soon as its resource finishes; never delay the LCP resource start while other scripts/styles block it and the main thread stays busy.
3. Reserve space for late-loading ads, embeds, and iframes with min-height/aspect-ratio, and keep placeholders visible; never collapse reserved ad space when the server returns no ad, which causes as much CLS as inserting content.
4. Animate with transform (translate/scale) instead of properties that trigger re-layout (top, left, box-shadow, box-sizing); never animate top/left/box-shadow/box-sizing, which cause layout shifts even on their own layer.
5. Keep pages bfcache-eligible so back/forward navigations restore layout without repeated shifts; never block the bfcache (e.g. via listeners or unload handlers), making returning users re-experience layout shifts.
6. Yield to the main thread (setTimeout 0) and defer non-critical work until after the next frame inside event callbacks; never run long synchronous tasks that block the main thread from responding to other interactions.
7. Avoid layout thrashing by not interleaving style writes with reads of those styles in the same synchronous block; never update styles then immediately request their values in JS, forcing synchronous layout work.
8. Measure with the web-vitals library rather than raw APIs to handle background tabs, bfcache restores, and prerendered pages; never use raw LargestContentfulPaint/load/DOMContentLoaded events that do not reflect what users actually see.

Detection:
```bash
grep -rEn 'addEventListener\(.unload|pagehide|beforeunload' src --include=*.ts --include=*.tsx | head -20
grep -rEn '(style\.top|style\.left|\.animate\(|transition: *(top|left|box-shadow|box-sizing))' src --include=*.ts --include=*.tsx --include=*.css | head -30
grep -rEn 'getBoundingClientRect|offsetHeight|offsetWidth|clientHeight|clientWidth' src --include=*.ts --include=*.tsx | head -20
grep -rEn 'web-vitals|onLCP|onCLS|onINP' src package.json --include=*.ts --include=*.tsx
grep -rEn '@font-face|font-display: block' src --include=*.css | head -20
```

Examples: examples/performance--core-web-vitals-and-long-tasks.md (§1-8)

## Server-state caching (staleTime)
1. Set a staleTime per query that matches how volatile the underlying data is, so cached data is reused without refetching while fresh; never leave staleTime at the default 0 so every new query mount triggers a background refetch and loading flash.
2. Return cached data immediately on new mounts and only refetch in the background once data is actually stale; never block on a network fetch on every mount even when fresh cached data is available.
3. Set gcTime (cache retention) to control how long inactive queries stay in the cache before being evicted (default 5 minutes); never assume the cache retains unused query results indefinitely, leaking memory or serving stale data forever.
4. Choose stales/invalidations relative to how often the server state genuinely changes for that specific resource; never apply one global staleTime to queries whose data changes at very different rates.

Detection:
```bash
grep -rEn 'useQuery\(|useQuery\(' src --include=*.ts --include=*.tsx | head -40
grep -rEn 'staleTime|gcTime|refetchOnMount|refetchInterval' src --include=*.ts --include=*.tsx | head -40
grep -rEn 'invalidateQueries|QueryClient\(|defaultOptions' src --include=*.ts --include=*.tsx | head -30
grep -rEn "'use client'|QueryClientProvider|configureStore" src --include=*.ts --include=*.tsx | head -20
```

Examples: examples/performance--server-state-caching.md (§1-4)

## Sources
https://web.dev/articles/code-splitting-suspense
https://web.dev/articles/reduce-javascript-payloads-with-code-splitting
https://web.dev/articles/reduce-javascript-payloads-with-tree-shaking
https://web.dev/articles/optimize-lcp
https://web.dev/articles/lcp
https://web.dev/articles/optimize-cls
https://web.dev/articles/optimize-inp
https://web.dev/learn/images/responsive-images
https://web.dev/learn/images/descriptive
https://tanstack.com/query/latest/docs/framework/react/guides/caching
https://developer.chrome.com/blog/font-display
