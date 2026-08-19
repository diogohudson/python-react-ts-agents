# jbe-30yr knowledge base — vite
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## defineConfig & plugins (@vitejs/plugin-react v6)
1. Import { defineConfig } from 'vite' and pass it a config object (or function) so your vite.config file gets full type inference; never export a bare plain object.
2. Export a function from defineConfig — `defineConfig((env) => ({}))` — when config must branch on build context, reading `env.command` ('serve'|'build') and `env.mode` to return dev- vs production-specific config; never hard-code one config that misapplies production-only settings during `vite dev` or vice versa.
3. Make that config function async inside defineConfig when it must await values (e.g. `loadEnv`) before returning the config object; never read config-time .env values synchronously that only exist after an async load.
4. Register React support by listing the plugin first: `plugins: [react()]` where `react` is `import react from '@vitejs/plugin-react'`; never omit it so .jsx/.tsx Fast Refresh and the automatic JSX runtime silently never engage.
5. Tune the React plugin via options only when needed — `react({ include })` for .mdx, `react({ exclude: [/node_modules/] })` to drop files, `react({ jsxRuntime: 'classic' })` to opt out of the automatic runtime; never add a duplicate/competing JSX transform plugin that fights @vitejs/plugin-react over which instruments .tsx files.
6. Keep component modules to only-export-components so React Fast Refresh hot-updates without a full page reload (enforced by eslint-plugin-react-refresh or the oxlint only-export-components rule); never mix non-component exports into a component file, which forces a reload on every edit.
7. Use the function-form config with `satisfies UserConfig` (`import type { UserConfig } from 'vite'`) as a type-safe alternative to defineConfig; never ignore config typings and import an untyped object so invalid option names slip past compile.

Detection:
```bash
grep -rn "defineConfig" vite.config.ts && grep -n "startswith\|plugins:" vite.config.ts
grep -rn "@vitejs/plugin-react" package.json vite.config.ts
# flag empty config or missing react() registration:
grep -cL "react()" vite.config.ts && grep -rniE "jsxRuntime|createElement|React.createElement" src | head
```

Examples: examples/vite--defineconfig-plugins.md (§1 = no defineConfig, §2 = no conditional config, §3 = sync env read, §4 = missing react plugin, §5 = competing JSX transform, §6 = mixed exports in component, §7 = untyped config)

## resolve.alias
1. Alias to file-system paths with ABSOLUTE paths, e.g. `resolve.alias: { '@': fileURLToPath(new URL('./src', import.meta.url)) }`, since relative alias values are used verbatim and never resolved against the project root; never use a relative string like `'@': './src'`.
2. When both object and array alias forms could match, remember resolve.alias is first-rule-wins — order your rules so the most specific find is declared first; never let a broad alias shadow a more specific import path.
3. For pattern aliases use the array form with RegExp finds, e.g. `{ find: /^(.*)\.js$/, replacement: '$1.alias' }`, where regex captures become $1-style replacement tokens; never try to capture path segments in the object/string form, which has no regex replacement support.
4. Keep alias keys stable and registered in a single place so both Vite (resolve.alias) and your tsconfig paths consume the same '@' convention during build and typecheck; never define '@' in resolve.alias while forgetting the matching tsconfig paths, which breaks `tsc -b` and IDE jumps.

Detection:
```bash
grep -rn "resolve.alias\|alias:" vite.config.ts
grep -rn '"paths"' tsconfig*.json
# flag relative alias targets:
grep -nE "alias:.*:'\./'" vite.config.ts
```

Examples: examples/vite--resolve-alias.md (§1 = relative alias, §2 = wrong alias order, §3 = regex in object form, §4 = tsconfig paths missing)

## server.proxy
1. Map backend routes under server.proxy as `{ key: targetOrOptions }`, e.g. `'/api': { target: 'http://localhost:4000', changeOrigin: true }`, so dev requests hit the API while origin-relative URLs stay in code; never hard-code an absolute backend URL into client fetch calls.
2. Prefix proxy keys with your configured `base` whenever base is not root, because proxy keys match the request path the client actually sends; never leave keys at '/foo' while base is '/app/…' so incoming '/app/foo' paths pass through unproxied.
3. Use a RegExp key (leading ^) when one proxy must cascade across many paths, and rewrite the matched prefix with a `rewrite` callback, e.g. `rewrite: (path) => path.replace(/^\/api/, '')`; never duplicate near-identical proxy entries per route.
4. Set `changeOrigin: true` for cross-host proxy targets so the Host header is rewritten to the target and the backend sees a valid origin; never proxy to a remote target without it.
5. Enable WebSocket proxying with `ws: true` (and consider `rewriteWsOrigin`) when your dev flow needs socket.io-style connections through server.proxy; never expect WebSocket traffic to proxy through it while ws is off.
6. Reach the underlying proxy instance (http-proxy-3) via the `configure` callback only when declarative options are insufficient; never write a custom middleware plugin via configureServer for what server.proxy already expresses declaratively.

Detection:
```bash
grep -n "server.proxy\|proxy:" vite.config.ts
grep -rnE "fetch\(['\"]https?://|axios\.[a-z]+\(['\"]https?://" --include=*.ts --include=*.tsx src | head
# missing changeOrigin on cross-host targets:
grep -n "changeOrigin" vite.config.ts
```

Examples: examples/vite--server-proxy.md (§1 = hard-coded backend URL, §2 = base prefix mismatch, §3 = duplicated proxy entries, §4 = no changeOrigin, §5 = ws off, §6 = custom configureServer middleware)

## build (rolldownOptions.manualChunks, minify, sourcemaps, chunkSizeWarningLimit, assetsInlineLimit)
1. Set raw Rolldown bundle options under `build.rolldownOptions` (merged with Vite's internal Rolldown options), e.g. `build.rolldownOptions.output.postBanner`; never pass Rolldown-only output options at the top level of `build`, which Vite ignores.
2. For manual chunking in Vite 8 use the FUNCTION form of `build.rolldownOptions.output.manualChunks` — `(moduleId, meta) => 'chunk-name'` — because the Rollup object form is unsupported in Rolldown; never write `{ vendor: ['react', 'react-dom'] }` to it.
3. Prefer `build.rolldownOptions.output.codeSplitting` groups over manualChunks going forward, since Rolldown marks manualChunks for migration-era use and ignores it whenever codeSplitting is also present; never specify both.
4. Leave `build.minify` at its default 'oxc' for speedy client builds; never select the deprecated 'esbuild' minifier and lose the ~30-90x faster Oxc minification.
5. Enable `build.sourcemap` only as needed — `true` for separate .map files, `'inline'` for data-URI maps, `'hidden'` for maps that suppress source-map comments; never ship source maps to production by default and expose original source.
6. Raise `build.chunkSizeWarningLimit` (default 500 kB) only to silence legitimate large vendors you intentionally split, never to hide an accidental megabyte import; never bump it past default to mask an oversized chunk instead of code-splitting.
7. Keep `build.assetsInlineLimit` at its 4096-byte default (0 disables inlining) so small assets inline as base64 and larger ones stay as files, using the callback to force specific assets in or out; never set a huge limit that embeds every logo/image base64 into JS.

Detection:
```bash
grep -nE "build.minify|build.sourcemap|chunkSizeWarningLimit|assetsInlineLimit|rolldownOptions|manualChunks" vite.config.ts
# manualChunks object-form (unsupported in Rolldown):
grep -nE "manualChunks: \{" vite.config.ts
```

Examples: examples/vite--build-rolldown.md (§1 = top-level Rolldown opts, §2 = object-form manualChunks, §3 = manualChunks + codeSplitting, §4 = esbuild minify, §5 = prod sourcemaps, §6 = inflated chunkSizeWarningLimit, §7 = huge assetsInlineLimit)

## Deps optimization (optimizeDeps)
1. Rely on automatic discovery for pre-bundling during dev (crawling .html entries, ignoring node_modules/outDir), touching optimizeDeps only when a dependency misbehaves; never hand-maintain a long include list duplicating what the scanner already detects.
2. Add ESM deps not linked inside node_modules (or deep-import CJS) to optimizeDeps.include so they pre-bundle too, using `include: ['esm-dep > cjs-dep']` for nested CJS; never exclude a CJS dependency from optimization.
3. Add linked/monorepo packages to optimizeDeps.include when they live outside node_modules, since they are NOT pre-bundled by default; never expect a workspace-symlinked package to pre-bundle automatically.
4. Force a clean re-optimization with `optimizeDeps.force: true` instead of deleting caches when you change dep versions or optimization config; never trust a stale pre-bundled dep cache after a version change.
5. Set `optimizeDeps.noDiscovery: true` with a fully specified include when you want ONLY the listed deps optimized; never combine noDiscovery: true with an empty include.
6. Remember dep pre-bundling during BUILD was removed in Vite 5.1+ — optimizeDeps config now affects the dev server only; never tune it expecting a change to the production bundle.

Detection:
```bash
grep -n "optimizeDeps" vite.config.ts
grep -rnE "from ['\"]node:[a-z'-]+['\"]" src | head
# linked workspace deps not in include:
cat package.json | grep -E '"dependencies"' && grep -n "include:" vite.config.ts
```

Examples: examples/vite--optimizedeps.md (§1 = duplicate include, §2 = excluded CJS, §3 = symlinked pkg missing, §4 = stale cache after bump, §5 = noDiscovery with empty include, §6 = tuning for build)

## Dev server & HMR
1. Keep the dev server on native ESM so HMR can push per-module updates (React Fast Refresh, Vue SFCs) without a full page reload, often reflecting in under 50ms; never bundle dev output into monolithic chunks that forfeit per-module HMR.
2. Edit only when HMR cannot reuse state — Vite applies HMR and reloads only when a changed module cannot be hot-updated; never rely on a full page reload to see every edit, losing app state a targeted HMR update would preserve.
3. Point `server.port` (default 5173) knowing Vite auto-selects the next free port when 5173 is taken; never assume the configured port is the real listening port and wire clients to it unconditionally.
4. Close against a restricted CORS origin — set `server.cors` to an explicit allowlist (default permits localhost/127.0.0.1/::1); never set `server.cors: true` so any website can fetch from your dev server and download your source.
5. Configure the HMR/WebSocket transport via `server.ws` (protocol/host/port/timeout/clientPort) or `server.hmr: false` to disable the overlay, since the old hmr ws fields are deprecated; never tweak deprecated `server.hmr.protocol/host/port` fields.
6. When edits come from outside the native watcher (e.g. some WSL/networked editors) tune `server.watch` with chokidar options, using `usePolling` only as a last resort because it raises CPU; never leave watching untouched while external-file edits never trigger HMR.

Detection:
```bash
grep -nE "server:(.*port|.*cors|.*hmr|.*ws|.*watch)" vite.config.ts
grep -rnE "server.cors: *true|hmr:\s*\{|hmr\.protocol|hmr\.host" vite.config.ts 2>/dev/null
```

Examples: examples/vite--dev-server-hmr.md (§1 = monolithic dev output, §2 = forced full reloads, §3 = hard-coded port assumption, §4 = cors true, §5 = deprecated hmr fields, §6 = watch not tuned for external editor)

## Env vars (VITE_ prefix, no secrets, mode)
1. Prefix every env var you want in client code with `VITE_` (default envPrefix) so it is statically exposed via `import.meta.env` after bundling; never expect an unprefixed variable to appear in import.meta.env.
2. Never put secrets (API keys, tokens) in VITE_* variables — they are inlined into the shipped bundle; serve secrets from a backend or serverless edge function; never ship a real API key as VITE_API_KEY.
3. Read env as strings and coerce types yourself, since import.meta.env values are always strings even if the .env file wrote a number or boolean; never use a VITE_ number/boolean directly in arithmetic/conditionals without converting.
4. Layer .env files for precedence (already-present process env wins, then .env.[mode]/[mode].local, then .env/.env.local) and gitignore the *.local ones that may carry secrets; never check .env.local into git or rely on it overriding a mode file or existing process env.
5. Restart the dev server after editing any .env* file, since env changes are not hot-reloaded into a running Vite process; never edit .env and expect import.meta.env to update without a restart.
6. Choose deployment config with mode via `vite build --mode <name>`, which loads .env.<name> and sets import.meta.env.MODE to the flag, while PROD still tracks NODE_ENV; never confuse mode with NODE_ENV.
7. Swap per-build public values by referencing them in index.html as `%VITE_SOME_KEY%` / `%MODE%`, which Vite replaces at transform time (unset names are left untouched); never hard-code a public constant in HTML that then disagrees with its import.meta.env counterpart after a --mode switch.

Detection:
```bash
grep -rnE "VITE_|import\.meta\.env" src | head -40
# unprefixed envs leaking into client code:
grep -rniE "process\.env|DB_|SECRET|API_KEY|TOKEN" --include=*.ts --include=*.tsx src | grep -v VITE_ | head
grep -rn "import.meta.env" .env .env.local index.html 2>/dev/null
```

Examples: examples/vite--env-vars-mod.md (§1 = unprefixed var in client, §2 = real key as VITE_API_KEY, §3 = string used as number, §4 = .env.local committed, §5 = no restart after .env edit, §6 = mode vs NODE_ENV confusion, §7 = HTML constant vs import.meta.env drift)

## Transpile-only build + separate tsc typecheck (tsconfig project references)
1. Treat the Vite build as transpile-only (Oxc transformer) and run a separate type-check step — set the build script to `tsc -b && vite build` so type errors fail the build before bundling; never assume `vite build` catches type errors.
2. Run `tsc --noEmit` (optionally --watch) in a second process during development to surface type errors without blocking the fast dev server; never rely on the dev server alone to report type errors.
3. Turn on `isolatedModules: true` so the per-file Oxc transformer never chokes on features like const enum or implicit type-only imports; never leave it off and write const-enum/implicit type imports.
4. Set `verbatimModuleSyntax: true` and import types with `import type { … }` to keep type-only syntax explicit; never import a type without the `type` keyword so the bundler treats it as a runtime export.
5. Include `types: ["vite/client"]` in the app tsconfig (or a `/// <reference types="vite/client" />`) so asset imports, import.meta.env, and the HMR API are typed, and keep skipLibCheck: true per the starter template; never leave Vite globals untyped so tsc errors on import.meta.env / .css / .svg.
6. Split configs via project references — a root tsconfig.json with `files: []` and references to tsconfig.app.json (src) and tsconfig.node.json (vite.config.ts), then drive both with `tsc -b`; never collapse app sources and vite.config.ts into one tsconfig so node vs DOM libs conflict.
7. Give tsconfig.node.json `module: 'nodenext'`, `types: ['node']`, and include only vite.config.ts so the config file checks under Node resolution separate from DOM app code; never use browser/DOM globals or bundler resolution inside vite.config.ts's own tsconfig.

Detection:
```bash
grep -nE '"build"|"scripts"' package.json
grep -rn "false" tsconfig*.json | grep -iE "isolatedModules|verbatimModuleSyntax|noEmit"
# missing vite/client types:
grep -nE "types|vite/client" tsconfig*.json
grep -rniE "const enum|import \{[a-z, ]+from" --include=*.ts src | grep -v "import type" | head
```

Examples: examples/vite--typescript-transpile-tsc.md (§1 = vite build assumed typechecking, §2 = no tsc --noEmit watch, §3 = isolatedModules off with const enum, §4 = non-type import of a type, §5 = vite/client missing, §6 = single tsconfig for app+node, §7 = node tsconfig using browser resolution)

## Sources
https://vite.dev/config/
https://vite.dev/config/shared-options
https://vite.dev/config/server-options
https://vite.dev/config/build-options
https://vite.dev/config/dep-optimization-options
https://vite.dev/guide/env-and-mode
https://vite.dev/guide/features
https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react/README.md
https://rolldown.rs/reference/OutputOptions.manualChunks
https://raw.githubusercontent.com/vitejs/vite/main/packages/create-vite/template-react-ts/package.json
https://raw.githubusercontent.com/vitejs/vite/main/packages/create-vite/template-react-ts/tsconfig.json
https://raw.githubusercontent.com/vitejs/vite/main/packages/create-vite/template-react-ts/tsconfig.app.json
https://raw.githubusercontent.com/vitejs/vite/main/packages/create-vite/template-react-ts/tsconfig.node.json
