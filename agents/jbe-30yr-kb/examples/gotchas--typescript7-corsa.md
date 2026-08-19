# jbe-30yr examples — gotchas.md § typescript7-corsa

Real-project grounding: this project is on TypeScript `~6.0.2` (ui/package.json) with the parallel TypeScript 7 (Go-native `tsgo`, Project Corsa) upgrade ahead. The tsconfig and Vite 8 config in `ui/` are already Corsa/bundler-aligned in several places, which makes the remaining gaps concrete and reviewable.

### §1 — Treat TypeScript 7 (the Go-native tsgo compiler from Project Corsa) as behaviorally close but NOT fully drop-in from 6.

**Simple — right**
```ts
// Do the migration in two phases. Keep building on tsc 6.0.2 for CI, and add tsgo
// as an independent check that runs early and often (see §6).
// package.json
{
  "scripts": {
    "build:types": "tsc -b",
    "typecheck:tsgo": "tsgo --noEmit"
  }
}
```
**Simple — wrong** — violates: "Treat TypeScript 7 … as behaviorally close but NOT fully drop-in from 6"
```ts
// Swapping the compiler as one edit, assuming zero behavioral difference.
"build:types": "tsgo -b"   // npx tsgo -b
```
Why it fails: `tsgo` is a source-file-level checker and does not implement project-references/build-mode compilation the way `tsc -b` does. This project's build is `tsc -b` (ui/package.json `build:types`), which drives `tsconfig.json --references` → `tsconfig.app.json` + `tsconfig.node.json`. Pointing that script at `tsgo` fails to typecheck `vite.config.ts` the same way and treats the compilers as interchangeable, which §1 says they are not.

**Complex — right**
```ts
// ui/package.json — keep tsc as the authoritative project build, add tsgo as a
// separate guard. This mirrors §6 ("run tsgo --noEmit early and often").
"scripts": {
  "build:types": "tsc -b",
  "build:vite": "NODE_OPTIONS='--max-old-space-size=4096' vite build",
  "build": "export VITE_BUILD_ID=$(date -u +%Y%m%d%H%M%S) && npm run build:types && npm run build:vite",
  "typecheck:tsgo": "tsgo --noEmit -p tsconfig.app.json"
}

// package.json versions stay pinned on 6 until parity is proven:
// "typescript": "~6.0.2"   (ui/package.json)
```
**Complex — wrong**
```ts
// "One-line" replacement that fans out the whole build pipeline to tsgo day one.
"build": "export VITE_BUILD_ID=$(date -u +%Y%m%d%H%M%S) && tsgo -b && npm run build:vite"
```
Why it fails: §1 and §6 are explicit that tsgo is for *early detection*, not a drop-in build engine. The project's real build runs `tsc -b` then `vite build` (ui/package.json `build`), and `vite build` itself shells out to Vite 8 / Rolldown for bundling, which has its own TypeScript story (§4 custom transformers / plugin API). Replacing the entire typecheck step with `tsgo -b` hides the fact that tsgo does not implement the project-references model, so the build "passes" without ever checking `tsconfig.app.json` + `tsconfig.node.json` together.

---

### §2 — Audit tsconfig before 7: drop deprecated options such as target:'es5', moduleResolution:'node'/'classic', out, and charset, which TS 6 deprecates and 7 removes.

**Simple — right**
```ts
// tsconfig.app.json — declare the modern values explicitly so the upgrade to
// tsgo under TS 7 doesn't trip on removed keys.
{
  "compilerOptions": {
    "target": "es2023",
    "module": "esnext",
    "moduleResolution": "bundler"
  }
}
```
**Simple — wrong** — violates: "drop deprecated options … which TS 6 deprecates and 7 removes"
```ts
{
  "compilerOptions": {
    "target": "es5",
    "module": "commonjs",
    "moduleResolution": "node",
    "charset": "utf8"
  }
}
```
Why it fails: `target:"es5"`, `moduleResolution:"node"`, and `charset` are among the options TypeScript 6 deprecates and the Go-native compiler removes outright. `charset` historically only accepted `utf8` anyway, so it is pure noise that must go. Leaving any of them in means `tsgo` errors the moment it parses `tsconfig.json`.

**Complex — right**
```ts
// ui/tsconfig.app.json — the actual current config is already Corsa-safe here:
// "target": "es2023"        (tsconfig.app.json:4)
// "moduleResolution": "bundler"  (tsconfig.app.json:14)
// "module": "esnext"        (tsconfig.app.json:9)
// All deprecated keys (es5 / node / classic / out / charset) are absent.
{
  "compilerOptions": {
    "tsBuildInfoFile": "./node_modules/.tmp/tsconfig.app.tsbuildinfo",
    "target": "es2023",
    "module": "esnext",
    "moduleResolution": "bundler",
    "verbatimModuleSyntax": true,
    "noEmit": true,
    "jsx": "react-jsx"
  }
}

// Drop-in for the TS 7 audit: the only gap to close is the explicit
// "ignoreDeprecations": "6.0" flag (tsconfig.app.json:5), which suppresses the
// deprecation diagnostics for the CURRENT minor and must be re-checked after the bump.
```
**Complex — wrong**
```ts
// ui/tsconfig.app.json — carrying the deprecated surface plus the deprecation
// suppressor into the TS 7 era.
{
  "compilerOptions": {
    "ignoreDeprecations": "6.0",   // hides the very diagnostics §2 wants visible
    "target": "es2023",
    "module": "esnext",
    "moduleResolution": "node",     // legacy resolution — removed in TS 7
    "noEmit": true
  }
}
```
Why it fails: `moduleResolution:"node"` is removed under TS 7 and `ignoreDeprecations:"6.0"` (present today at ui/tsconfig.app.json:5) intentionally silences the deprecation warnings. Combining them ahead of the upgrade means the build stays green while secretly depending on resolution behavior the next compiler deletes — the audit exists to surface, not hide, that. The project keeps `moduleResolution:"bundler"` (tsconfig.app.json:14), which is the correct recommendation: the JSX/import-extension behavior this codebase relies on (`allowImportingTsExtensions`, `verbatimModuleSyntax`) only works under a modern resolution mode.

---

### §3 — Prepare for strict mode becoming default in TS 7 by making strict:true explicit and fixing newly-surfaced type errors before you hit the upgrade.

**Simple — right**
```ts
// tsconfig.app.json — opt in deliberately, not silently inherited.
{
  "compilerOptions": {
    "strict": true,
    "noImplicitAny": true,
    "strictNullChecks": true
  }
}
```
**Simple — wrong** — violates: "making strict:true explicit"
```ts
{
  "compilerOptions": {
    // strict:true omitted — "it's coming as default anyway"
  }
}
```
Why it fails: TS 7 makes strict mode default. Relying on that default means the config does not document the decision, and any `strict:false`-era code (implicit any, unguarded null access) that slipped in does not get flagged during the 6→7 bridge — it only breaks the moment the default flips, in production-adjacent CI, not in a prepared audit.

**Complex — right**
```ts
// ui/tsconfig.app.json — the project already runs strict surface checks today:
//   "noUnusedLocals": true             (tsconfig.app.json:22)
//   "noUnusedParameters": true         (tsconfig.app.json:23)
//   "erasableSyntaxOnly": true         (tsconfig.app.json:24, duplicated at tsconfig.node.json:20)
// Make the strict family explicit rather than implicit for the TS 7 hand-off.
{
  "compilerOptions": {
    "strict": true,
    "noUncheckedIndexedAccess": true,   // surfaces arrays/maps as possibly-undefined
    "noUnusedLocals": true,
    "noUnusedParameters": true,
    "noFallthroughCasesInSwitch": true,
    "verbatimModuleSyntax": true
  }
}
```
**Complex — wrong**
```ts
// ui/tsconfig.app.json — strict surfaced through unrelated options, not named.
{
  "compilerOptions": {
    "noImplicitReturns": true,
    "noUnusedLocals": true,
    "erasableSyntaxOnly": true
    // "strict": true never appears, but the team assumes it's on
  }
}
```
Why it fails: `noImplicitReturns`, `noUnusedLocals`, and `erasableSyntaxOnly` (the last two are genuinely present at tsconfig.app.json:22-24) each tighten *one* lint facet, but none is `strict`. TS 7 defaults the whole `strict` family; if this file is the audit surface and `strict` is never spelled out, then `strictNullChecks`/`noImplicitAny` regressions remain invisible until the compiler flips on everything at once — exactly the "fix it before the upgrade" window §3 warns about. The correct move is to write `"strict": true` explicitly and let TS 6 surface every newly-flagged error now.

---

### §4 — Replace custom transformers, Compiler-API plugins, ts-morph, ttypescript, and LanguageServicePlugin usage before 7 — the Go compiler exposes a different programmatic API.

**Simple — right**
```ts
// Do not lean on the TypeScript Compiler-API in build/tooling code.
import sass from "vite-plugin-sass";       // native Vite hook, no TS compiler internals
// Instead of a ts-morph codemod, keep AST manipulation to the editor/one-off scripts.
```
**Simple — wrong** — violates: "Replace custom transformers, Compiler-API plugins, ts-morph, ttypescript … before 7"
```ts
import ts from "typescript";
import ttypescript from "ttypescript";

// A bespoke transformer wired into the compile step — requires the JS compiler API.
export function myTransformer() {
  return (ctx: ts.TransformationContext) => (sourceFile: ts.SourceFile) => sourceFile;
}
```
Why it fails: `ttypescript` and the `ts.TransformationContext`/`ts.TransformationContext`-style plugin surface are built on the TypeScript Compiler-API, which the Go-native tsgo does not expose (it parses/typechecks and has a different programmatic hook). Any build or test that imports `typescript` compiler symbols and runs a custom transformer breaks outright under TS 7.

**Complex — right**
```ts
// grep over the real repo shows NO ts-morph / ttypescript / ts-loader /
// fork-ts-checker / LanguageServicePlugin usage under ui/ (checked via
// `grep -rnE "ts-morph|ttypescript|ts-loader|fork-ts-checker|LanguageServicePlugin" ui/`).
// So this codebase is already clean for §4 — keep it that way by adding a guard:

// ui/package.json
"lint:tooling": "grep -rnE \"ts-morph|ttypescript|ts-loader|fork-ts-checker|LanguageServicePlugin\" src vite.config.ts && echo 'BLOCKED: compiler-plugin surface' && exit 1 || echo ok"

// ui/vite.config.ts — the bundling layer already uses pure Vite 8 hooks, no TS
// compiler API (ui/vite.config.ts:1-14): role/plugin imports only.
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
```
**Complex — wrong**
```ts
// ui/vite.config.ts — a custom transform that depends on the JS TypeScript API.
import type * as ts from "typescript";
export default defineConfig({
  plugins: [
    {
      name: "ts-enum-inline",
      transform(code) {
        // Compiler-API-based enum/literal rewriting — dies on tsgo.
        const sf = ts.createSourceFile("x.ts", code, ts.ScriptTarget.Latest, true);
        return replace(sf);
      },
    },
  ],
});
```
Why it fails: not only does this violate §4's explicit "custom transformers … before 7" (the Go compiler exposes a different programmatic API), it also collides with Vite 8. Here `vite.config.ts` sits in the `tsconfig.node.json` project (ui/tsconfig.node.json `include: ["vite.config.ts"]`), so a TS-Compiler-API dependency in the config becomes a hard dependency of the node-side typecheck too. Vite 8's own transform pipeline runs through Rolldown/Oxc, not the TS compiler, so the plugin's assumptions about `ts.*` internals have no home to run in after the upgrade.

---

### §5 — Disable or re-test tsserver-wrapping tooling (typescript-language-server, ts-loader, fork-ts-checker, Angular ngc) against tsgo during the TS 6 bridge period.

**Simple — right**
```ts
// Editor/LSP surface: pin to a tsgo-aware language server during the bridge,
// or fall back to plain tsc-based diagnostics for a typecheck.
"typescript": "~6.0.2"
// IDE plugin "typescript-language-server" → verify the binary it spawns (tsgo, not tsc)
```
**Simple — wrong** — violates: "Disable or re-test tsserver-wrapping tooling … against tsgo during the TS 6 bridge"
```ts
// Keeping fork-ts-checker's webpack/ts-loader bridge active with no tsgo test.
"webpack": { "module.rules": [{ "test": /\.tsx?$/, "loader": "ts-loader" }] }
```
Why it fails: `ts-loader` and `fork-ts-checker` run on `tsserver`/`tsc` internals. During the bridge, `npx tsgo --noEmit` (the §6 guard) reports files clean while ts-loader's node app sits on stale on-disk diagnostics — so the two typechecks disagree silently, and the loader path crashes or misreports once tsgo replaces tsc.

**Complex — right**
```ts
// This repo uses NO tsserver-wrapping tooling (no ts-loader, no fork-ts-checker,
// no Angular ngc — none appear under ui/ or landing_page/). So the bridge plan
// is: keep the existing toolchain, and only add the tsgo guard, not disable
// anything that isn't there.

// ui/package.json — bridge-phase scripts (TS 6 tsc + tsgo probe side by side)
"scripts": {
  "build:types": "tsc -b",
  "typecheck:tsgo": "tsgo --noEmit -p tsconfig.app.json"
}

// Pre-push gate (hooks) — fail the push if the two engines disagree:
npx tsc -b && npx tsgo --noEmit -p tsconfig.app.json
```
**Complex — wrong**
```ts
// ui/package.json — router the editor's diagnostics through an LSP wrapper that
// has not been pointed at tsgo.
"scripts": {
  "yarn.lock": {},
  "lsp": "typescript-language-server --stdio"   // still spawning tsc under the hood
}
// .vscode/settings.json
{ "typescript.tsdk": "node_modules/typescript" } // silently resolves to @typescript/typescript 6
```
Why it fails: during the bridge (§5), `typescript-language-server`/`tsdk` resolution still spawns the TS 6 compiler, so *editor* diagnostics differ from the `tsgo --noEmit` CI gate — a file can be "red" in the editor and "green" in CI or vice-versa, which is the exact drift the rule says to "re-test against tsgo" for. The project's effective posture is already correct (no wrapper tooling), so the bridge action is to keep `tsc -b` authoritative, add the tsgo probe, and make the pre-push gate require agreement between them.

---

### §6 — Run npx tsgo --noEmit early and often to surface behavioral diffs before the TS 7.0 stable release.

**Simple — right**
```ts
// One-off gate, run now, not at the upgrade window.
npx tsgo --noEmit -p tsconfig.app.json
```
**Simple — wrong** — violates: "Run npx tsgo --noEmit early and often to surface behavioral diffs before the TS 7.0 stable release"
```ts
// Deferring the probe until the pinned upgrade date.
// "we'll run npx tsgo once the package.json bumps to 7.0.0"
```
Why it fails: §6's whole point is *before* the stable release — running tsgo at the moment of the bump only discovers behavioral diffs simultaneously with the breaking change, leaving no bridge window to fix them. "Early and often" turns the compiler switch from a discovery problem into a fix-now urgency.

**Complex — right**
```ts
// Wire the probe into the everyday typecheck so diffs surface incrementally,
// not in one migration burst. tsgo is a source-file checker, so point it at the
// app project (tsconfig.app.json) that has the strict/erasable flags.

// ui/package.json
"scripts": {
  "build:types": "tsc -b",
  "build": "export VITE_BUILD_ID=$(date -u +%Y%m%d%H%M%S) && npm run build:types && npm run build:vite",
  "typecheck:tsgo": "tsgo --noEmit -p tsconfig.app.json"
}

// Pre-push gate runs both engines (tsc authoritative, tsgo as the parity probe):
npx tsc -b && npx tsgo --noEmit -p tsconfig.app.json
```
**Complex — wrong**
```ts
// "Often" taken too far / badly: running tsgo only inside a single CI shard,
// after the vite build has already produced the bundle.

# .github/workflows/typecheck.yml
- run: npm run build:vite   # bundling first
- run: npx tsgo --noEmit -p tsconfig.app.json   # caught too late, if at all
```
Why it fails: surfacing the diff only on the CI path *after* bundling defeats the purpose of "early" (it is no longer early) and couples the probe to a build that TS-7 config changes can silently break differently (Vite 8/Rolldown bundling is a separate surface from tsgo typechecking). The daily/local `tsgo --noEmit` run (as the `typecheck:tsgo` script / pre-push gate above shows) is what §6 asks for: cheap, source-level, and run repeatedly so each behavioral diff lands as a small, isolated fix rather than a migration-day pileup — the same loop the repo already uses today with `tsc -b` as its authoritative typecheck.
