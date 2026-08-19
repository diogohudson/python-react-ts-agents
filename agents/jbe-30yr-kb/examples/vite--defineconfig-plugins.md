# jbe-30yr examples — vite.md § defineconfig-plugins

### §1 — Import { defineConfig } from 'vite' and pass it a config object (or function); never export a bare plain object
**Simple — right**
```ts
// vite.config.ts
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [react()],
});
```
**Simple — wrong** — violates: "never export a bare plain object"
```ts
// vite.config.ts
import react from "@vitejs/plugin-react";

export default {
  plugins: [react()],
};
```
Why it fails: Vite accepts the object (it merges the export in), but you lose all type inference on option names. `plugins: [react()]` types fine, yet `resolve: { aliasse: ... }` or `server.port = "5173"` will not be caught — `vite.config.ts` compiles as an untyped anonymous literal, so a misspelled or wrongly-typed option silently ships to the bundler instead of failing `tsc`/`vite build`. Wrapping in `defineConfig` gives the `UserConfig` generic so every key is checked against Vite's schema.

**Complex — right**
```ts
// ui/vite.config.ts — real project (quotery.io/ui)
import path from "node:path";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  define: {
    "process.env.NODE_ENV": JSON.stringify(process.env.NODE_ENV ?? "development"),
  },
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: { "@": path.resolve(__dirname, "./src") },
  },
  // ...build.rolldownOptions codeSplitting groups...
});
```
**Complex — wrong**
```ts
// ui/vite.config.ts
import path from "node:path";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default {
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: { "@": path.resolve(__dirname, "./src") },
  },
  server: {
    strictPort: "true", // string, not boolean — no error, silently coerced
  },
};
```
Why it fails: The `define` and `server` keys are now untyped literals. `strictPort: "true"` (a string) would normally be a compile error under `defineConfig`, but here it is indistinguishable from a valid object, so the wrong type passes straight through and Vite coerces it at runtime. The project's typed config at `ui/vite.config.ts:2` uses `defineConfig`; dropping it removes exactly the schema safety the rule mandates.

### §2 — Export a function from defineConfig — `defineConfig((env) => ({}))` — when config must branch on build context via env.command ('serve'|'build') and env.mode
**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig((env) => ({
  plugins: [react()],
  build: env.command === "build"
    ? { sourcemap: false }
    : { sourcemap: true }, // dev gets maps, prod does not
}));
```
**Simple — wrong** — violates: "never hard-code one config that misapplies production-only settings during `vite dev` or vice versa"
```ts
import { defineConfig } from "vite";

export default defineConfig({
  build: { sourcemap: false }, // same setting for dev and build
});
```
Why it fails: A single static config cannot see `env.command`, so whatever you pick applies to both `vite dev` and `vite build`. Setting `sourcemap: false` strips maps from dev (frustrating debugging); setting `sourcemap: true` at build metadata leaks maps into prod — exactly the cross-contamination the rule forbids. The function form lets the same file express both, branching on the `env` argument Vite passes in.

**Complex — right**
```ts
// landing_page/vite.config.ts — real project pattern (branches on mode to gate a build-only analyzer)
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import { visualizer } from "rollup-plugin-visualizer";

export default defineConfig((env) => ({
  plugins: [
    react(),
    tailwindcss(),
    env.command === "build" && env.mode === "analyze" &&
      visualizer({ filename: "dist/stats.html", gzipSize: true, template: "treemap" }),
  ].filter(Boolean),
  build: {
    chunkSizeWarningLimit: env.command === "build" ? 400 : 500,
  },
}));
```
**Complex — wrong**
```ts
// landing_page/vite.config.ts
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [react(), tailwindcss(), visualizer({ template: "treemap" })],
  build: { chunkSizeWarningLimit: 400 },
});
```
Why it fails: This static config always loads the bundle analyzer and always lowers the chunk-charge warning, even during `vite dev`. The real config at `landing_page/vite.config.ts:11` gates the analyzer behind `ANALYZE === "1"` and is careful to ship it conditionally so "dev servers and regular CI builds don't pay for it." Baking the analyzer in unconditionally makes every dev startup pay the analysis cost — the same misapplication of a build-only concern the `(env) => ({})` branch form exists to solve.

### §3 — Make the config function async inside defineConfig when it must await values (e.g. loadEnv); never read config-time .env values synchronously that only exist after an async load
**Simple — right**
```ts
import { defineConfig, loadEnv } from "vite";

export default defineConfig(async ({ mode }) => {
  const env = loadEnv(mode, process.cwd(), ""); // async-aware, reads mode files
  return {
    define: { __API_URL__: JSON.stringify(env.VITE_API_URL) },
    plugins: [react()],
  };
});
```
**Simple — wrong** — violates: "never read config-time .env values synchronously that only exist after an async load"
```ts
import { defineConfig } from "vite";

const apiUrl = process.env.VITE_API_URL; // read before any async env loading
export default defineConfig({
  define: { __API_URL__: JSON.stringify(apiUrl) },
  plugins: [react()],
});
```
Why it fails: `process.env` at config evaluation is only the ambient shell environment — it has not yet read `.env`, `.env.local`, or `.env.<mode>`. So `apiUrl` is `undefined` (or a stale shell value) and the baked `__API_URL__` is wrong at runtime. Because the value is captured at import/parse time, restarting with a different `--mode` will not surface the correct value; only `loadEnv(mode, ...)` awaited inside an async config reads the right layered files for the active mode.

**Complex — right**
```ts
// representative (React 19 / Vite 8 / TS 6) — loads mode-aware env before returning config
import path from "node:path";
import { defineConfig, loadEnv } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig(async ({ mode }) => {
  const env = loadEnv(mode, process.cwd(), "");
  return {
    plugins: [react()],
    define: {
      __APP_ENV__: JSON.stringify(env.VITE_APP_ENV ?? "development"),
    },
    resolve: {
      alias: { "@": path.resolve(__dirname, "./src") },
    },
  };
});
```
**Complex — wrong**
```ts
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

const apiEnv = process.env.VITE_APP_ENV; // captured before async load

export default defineConfig({
  plugins: [react()],
  define: { __APP_ENV__: JSON.stringify(apiEnv) },
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
});
```
Why it fails: `VITE_APP_ENV` is read from the ambient process environment at module scope, before Vite's async env-loading runs, so `__APP_ENV__` is either `"undefined"` or a shell-provided value rather than the `.env.<mode>` value the developer expects. The `define` constant is frozen at startup, so switching `--mode` at a later run still reuses the stale captured string. Only the async `loadEnv` form sees the correctly-layered values.

### §4 — Register React support by listing the plugin first: `plugins: [react()]` where react is `import react from '@vitejs/plugin-react'`; never omit it
**Simple — right**
```ts
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()], // .jsx/.tsx Fast Refresh + automatic JSX runtime engage
});
```
**Simple — wrong** — violates: "never omit it so .jsx/.tsx Fast Refresh and the automatic JSX runtime silently never engage"
```ts
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [], // react() missing
});
```
Why it fails: With no `@vitejs/plugin-react` registered, Vite treats `.tsx` files as plain TypeScript. The automatic JSX runtime is never injected, so files that use the new JSX transform fail to compile at build time, and during dev there is no Fast Refresh — every edit to a `.tsx` file forces a full page reload that loses component state. The failure is silent at authoring time: the app appears to build only because no JSX-using source is exercised, then falls apart the moment a component uses JSX or relies on HMR.

**Complex — right**
```ts
// ui/vite.config.ts — real project (quotery.io/ui), react first in the plugins array
import path from "node:path";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  define: {
    "process.env.NODE_ENV": JSON.stringify(process.env.NODE_ENV ?? "development"),
  },
  plugins: [react(), tailwindcss()], // react() listed first (ui/vite.config.ts:12)
  resolve: {
    alias: { "@": path.resolve(__dirname, "./src") },
  },
});
```
**Complex — wrong**
```ts
// ui/vite.config.ts
import path from "node:path";
import { defineConfig } from "vitest/config";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [tailwindcss()], // react() omitted
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
});
```
Why it fails: This repo builds hundreds of `.tsx` component files (React 19, TanStack Query hooks, Radix UI) that rely on the automatic JSX runtime. Removing `react()` from `ui/vite.config.ts` means `vite build` has no JSX-transform plugin for `.tsx` entry points, so components stop compiling, and dev loses Fast Refresh — a full page reload on every edit across the app. The project deliberately registers `react()` first (ui/vite.config.ts:12) so transform + HMR are always engaged.

### §5 — Tune the React plugin via options only when needed — `react({ include })`, `react({ exclude })`, `react({ jsxRuntime: 'classic' })` — never add a duplicate/competing JSX transform plugin that fights @vitejs/plugin-react
**Simple — right**
```ts
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [
    react({ exclude: [/node_modules/] }), // drop node_modules via options, not a second plugin
  ],
});
```
**Simple — wrong** — violates: "never add a duplicate/competing JSX transform plugin that fights @vitejs/plugin-react over which instruments .tsx files"
```ts
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import { esbuildPlugin } from "esbuild-transform";

export default defineConfig({
  plugins: [react(), esbuildPlugin({ loader: "tsx", jsx: "automatic" })],
});
```
Why it fails: Two plugins both want to instrument `.tsx` files. Order is not guaranteed to be deterministic for transforms, so `@vitejs/plugin-react` and the extra esbuild transform race over the same modules — you get duplicate JSX transforms, doubled cost, and intermittent Fast Refresh breakage because the added plugin produces output `react()` did not expect. Functions that `react()` already supports (`exclude`, `include`, `jsxRuntime`) should be configured on the single plugin, not re-implemented as a competing plugin.

**Complex — right**
```ts
// representative (React 19 / Vite 8 / index-md` → .mdx with the react plugin's include option)
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import mdx from "@mdx-js/rollup";

export default defineConfig({
  plugins: [
    mdx({ jsx: true }),
    react({ include: [/\.mdx$/, /\.tsx$/] }), // one JSX instrumenter; mdx handled by its own plugin
  ],
});
```
**Complex — wrong**
```ts
// representative — a second JSX transform added alongside @vitejs/plugin-react
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import { transformJsx } from "@plugin/jsx-babel";

export default defineConfig({
  plugins: [react(), transformJsx({ jsxRuntime: "automatic" })],
});
```
Why it fails: Both `@vitejs/plugin-react` and `transformJsx` claim `.tsx` and independently inject the automatic runtime. Vite applies transforms in plugin order but there is no documented guarantee that a later transform is skipped, so `.tsx` sources get transformed twice — duplicated `jsx()` runtime imports and, in dev, HMR state corruption because the module graph no longer matches what `react()`'s Fast Refresh wrapper expects. Routing everything through `react({ include/exclude })` keeps a single source of truth for JSX transforms.

### §6 — Keep component modules to only-export-components so React Fast Refresh hot-updates without a full page reload (eslint-plugin-react-refresh / oxlint only-export-components); never mix non-component exports into a component file
**Simple — right**
```ts
// components/PriceCard.tsx
export function PriceCard() {
  return <div className="card">…</div>;
}

// helpers live in their own module, so PriceCard.tsx is only-export-components
```
**Simple — wrong** — violates: "never mix non-component exports into a component file, which forces a reload on every edit"
```ts
// components/PriceCard.tsx
export function PriceCard() {
  return <div className="card">…</div>;
}

export const formatPrice = (n: number) =>
  new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }).format(n);
export const PRICE_LIMITS = { max: 10_000 };
```
Why it fails: React Fast Refresh only preserves state for files that export components and nothing else. When `PriceCard.tsx` also exports `formatPrice` and `PRICE_LIMITS`, `eslint-plugin-react-refresh` flags the file, and Vite falls back to a full page reload on every edit — the saved form state inside `PriceCard` is thrown away. The rule keeps non-component symbols (helpers, constants) in their own module so the component file remains hot-updatable.

**Complex — right**
```ts
// components/QuoteSummary.tsx — component-only module (Real project-style: React 19 + i18next)
import { useTranslation } from "react-i18next";

export function QuoteSummary({ total }: { total: number }) {
  const { t } = useTranslation();

  // Intl formatting kept inline (or pulled to a lib/ module), not exported from this file
  const fmt = new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
  });
  return (
    <div className="mt-4">
      <span className="text-sm text-muted-foreground">{t("quote.summary.total")}</span>
      <strong className="text-lg font-semibold">{fmt.format(total)}</strong>
    </div>
  );
}
```
**Complex — wrong**
```ts
// components/QuoteSummary.tsx — helper exported from a component file
import { useTranslation } from "react-i18next";

export function QuoteSummary({ total }: { total: number }) {
  const { t } = useTranslation();
  return (
    <div>
      <span>{t("quote.summary.total")}</span>
      <strong>{summaryTotal(total)}</strong>
    </div>
  );
}

export function summaryTotal(total: number) {
  return new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }).format(total);
}
export const QUOTE_SUMMARY_KEY = "quote.summary.total";
```
Why it fails: `QuoteSummary.tsx` exports `summaryTotal` and `QUOTE_SUMMARY_KEY` alongside the component, so `eslint-plugin-react-refresh` (the repo wires `reactRefresh.configs.vite` into its eslint config) marks the module as not-only-export-components. Every edit to `QuoteSummary.tsx` triggers a full reload instead of a Fast Refresh, dropping any in-flight form/tab state the user had — exactly the interactivity loss the §6 rule targets.

### §7 — Use the function-form config with `satisfies UserConfig` (`import type { UserConfig } from 'vite'`) as a type-safe alternative to defineConfig; never ignore config typings and import an untyped object
**Simple — right**
```ts
import type { UserConfig } from "vite";

const config = {
  plugins: [react()],
} satisfies UserConfig;

export default config;
```
**Simple — wrong** — violates: "never ignore config typings and import an untyped object so invalid option names slip past compile"
```ts
import myConfig from "./vite.base";

// myConfig is a plain object with no UserConfig typing
export default myConfig;
```
Why it fails: `vite.base` exports an object that is never checked against `UserConfig`, so `satisfies UserConfig` is absent and invalid option names or wrong value types compile without error. Vite then silently ignores the bad key at runtime, and the only signal is a mis-configured build — days later. Constraining the object with `satisfies UserConfig` (or wrapping in `defineConfig`) makes the misspelling a compile-time error where it belongs.

**Complex — right**
```ts
// vite.config.ts — function-form config with satisfies UserConfig (React 19 / Vite 8 / TS 6)
import path from "node:path";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import type { UserConfig } from "vite";

export default ((env) => ({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: { host: "0.0.0.0", port: 5173, strictPort: true },
})) satisfies (env: { command: "serve" | "build"; mode: string }) => UserConfig;
```
**Complex — wrong**
```ts
// vite.config.ts — config object never typed against UserConfig
import path from "node:path";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default {
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: { host: "0.0.0.0", port: 5173, strcitPort: true }, // typo: strcitPort
};
```
Why it fails: `strcitPort` is a misspelled key, but without `satisfies UserConfig` (or `defineConfig`) the object has no structural type to violate, so `tsc` accepts it and Vite silently drops the option — the dev server does not fail on a busy port and neither compile nor lint reports the typo. The real project wraps its config in `defineConfig` (`ui/vite.config.ts:2`, `landing_page/vite.config.ts:2`) precisely so this class of typo surfaces as a compile error instead of a silent runtime misconfiguration.
