# jbe-30yr examples — typescript.md § typescript-6-vs-7

### §1 — Treat TypeScript 6.0 as the last release on the JavaScript-based compiler and a bridge to the native rewrite, not as new feature territory.

**Simple — right**
```
// In TS 6 you are on the last JS-transpiled compiler. Plan for the native
// rewrite rather than expecting 6.x to grow new language features.
"typescript": "~6.0.2"   // nothing new to chase; 6.x is a stabilization bridge
```
**Simple — wrong** — violates: "not as new feature territory"
```
# assuming 6.x will keep shipping major language features like 4->5 did
npm i typescript@6  # waiting on the "next big feature" that never comes
```
Why it fails: TypeScript 6.0 is explicitly the last release on the JavaScript-based compiler and the bridge into the native rewrite, so features in 6.x are stabilization and deprecation, not a new feature surface. Reading 6.0 as new feature territory sets wrong expectations — the real platform change (the Go compiler) arrives in 7.0, not in a feature-dense 6.x line.

**Complex — right**
```
# ui/package.json (ground truth)
"typescript": "~6.0.2"
# dependency-pin treats 6.0.2 as the tested, stable bridge version.
# 7.0 (native 'Corsa') is tracked separately as @typescript/native-preview —
# never folded into the runtime typescript dep (see §3).
```
**Complex — wrong**
```
# hypothetical: pinning typescript to an unstable 6.x line expecting 6.x
# to be the "next big TS" that adds features you plan features against
"typescript": "6.0.0-beta.0"   # beta of a bridge release, no new features coming
```
Why it fails: the real project pins the stable `~6.0.2` because 6.x is the bridge release — it ships no new feature territory, so reaching for a beta build of it buys nothing and adds instability. Features belong to the native 7.x line; treating 6.0 as their arena conflicts with §1's framing of 6.0 as the final JS-compiler bridge.

### §2 — Expect `strict` to be enabled by default in TypeScript 6.0 — a project with an untouched tsconfig may surface many new errors on upgrade.

**Simple — right**
```
# Confirm strict is on before/upgrading so the new default doesn't surprise you
npx tsc --showConfig | grep '"strict"'
# -> true     ✅ strict family on (strictNullChecks, noImplicitAny, ...)
```
**Simple — wrong** — violates: "a project with an untouched tsconfig may surface many new errors on upgrade"
```
# untouched legacy tsconfig, strict never turned on
{ "compilerOptions": { "target": "es5" } }
# upgrade to TS 6 → hundreds of new errors ON HOLD: none appear because strict is off
```
Why it fails: TypeScript 6.0 turns `strict` on by default, so a tsconfig that was written before strictness existed (or that explicitly left it off) now inherits the full strict family and surfaces many new errors it never saw — `strictNullChecks`, `noImplicitAny`, `strictFunctionTypes`, and friends all activate at once. Reading the current `npx tsc --version` as "still permissive" makes the upgrade land as a wall of new errors.

**Complex — right**
```
# ui/tsconfig.app.json (ground truth) — strict is explicitly on before 6.x
{ "compilerOptions": {
    "strict": true,               // strictNullChecks, noImplicitAny, strictFunctionTypes, ...
    "module": "esnext",
    "moduleResolution": "bundler",
    "verbatimModuleSyntax": true,
    "noEmit": true,               // type-check is a separate tsc step
    "erasableSyntaxOnly": true,
    "skipLibCheck": true
} }
```
**Complex — wrong**
```
# hypothetical untouched tsconfig — strict deliberately missing
{ "compilerOptions": { "module": "esnext", "target": "es2023" } }
```
Why it fails: with `strict` absent, the project relies on a pre-6 permissive default that TS 6 removes. On upgrade, `strictNullChecks` alone makes every `foo.bar` on a `T | null`/optional value a compile error, and `noImplicitAny` flags every unannotated parameter — the untouched tsconfig surfaces a flood of new errors at once. The real config at `tsconfig.app.json` declares `strict: true` explicitly, so upgrading to 6.x surfaces only genuine opt-in strictness and never inherits a surprise default (§2).

### §3 — Know that TypeScript 7.0 is the native (Go) compiler, codenamed 'Corsa', shipping as `@typescript/native-preview` with the `tsgo` command.

**Simple — right**
```
# 7.0 = native Go compiler, codename 'Corsa'
npm i -D @typescript/native-preview   # the preview package
npx tsgo --version                     # the native compiler entrypoint
```
**Simple — wrong** — violates: "Know that TypeScript 7.0 is the native (Go) compiler … with the `tsgo` command"
```
npm i typescript@7   # ❌ there is no published "typescript" 7.x yet
npx tsc -v           # ❌ 'tsc' is the JS compiler; tsgo is the native command
```
Why it fails: TypeScript 7.0 is not shipped as a `typescript` package — it is the native (Go) rewrite codenamed 'Corsa', distributed as `@typescript/native-preview` and invoked with `tsgo`, not `tsc`. Installing `typescript@7` pulls nothing (there is no such line), and running `tsc -v` still reports the JS compiler, so the wrong command/package gives a false sense of already running the native compiler.

**Complex — right**
```
# ui/package.json (ground truth) — stable JS compiler for the shipped build
"typescript": "~6.0.2"
# Type-check CI step (scripts): type-check uses tsc on the strict tsconfig.app.json
"type-check": "tsc --build --pretty false"
# Fast local/experimental path on the same project:
npx @typescript/native-preview       # 'tsgo' — the native Go compiler, codename Corsa
```
**Complex — wrong**
```
# hypothetical: replacing the shipped compiler with the preview to "skip the bridge"
"typescript": "7.0.0"           # no such published line; @typescript/native-preview is the package
# CI now calls: npx tsc --build   # still the JS compiler — nothing got faster
```
Why it fails: the shipped dependency is `~6.0.2` (§1 says 6.x is the bridge), and the native rewrite is only available as `@typescript/native-preview` with the `tsgo` command — switching the `typescript` dep to a nonexistent `7.0.0` fails to resolve, and calling `tsc` in CI still runs the JS compiler, so the "native speedup" never materializes. Keeping `type-check` on `tsc --build` against the real config and running `tsgo`/`@typescript/native-preview` deliberately as the experimental (Corsa) path is what §3 actually prescribes.

### §4 — Treat 6.0 as the deprecation point for behaviors and flags that TypeScript 7.0 will remove or enforce.

**Simple — right**
```
# Deprecations are now: plan the migration in 6.x, don't keep relying on them
"exactOptionalPropertyTypes": true    # 7.0 enforces; opt in now, not later
"erasableSyntaxOnly": true            # 7.0 removes non-erasable syntax like enums
```
**Simple — wrong** — violates: "behaviors and flags that TypeScript 7.0 will remove or enforce"
```
// shipping TS 5-isms into 6: non-erasable syntax and loose optional props,
// betting they'll still be accepted in 7.0
enum Status { Draft, Sent }                 // non-erasable → runtime emit, gone in 7
type Opt = { maybe?: string | undefined }   // explicit undefined on optional, removed in 7
```
Why it fails: 7.0 (the native compiler) removes or enforces the behaviors 6.0 marks as deprecated. `enum` is non-erasable syntax (7.0 enforces erasable-only), and `exactOptionalPropertyTypes` rejects explicit `undefined` on optional props (7.0 enforces it), so code written against the old permissive model fails to compile under 7. 6.0 is the point to migrate off these, not to keep leaning on them.

**Complex — right**
```
# ui/tsconfig.app.json (ground truth) — deprecations already enabled in 6.x
{ "compilerOptions": {
    "verbatimModuleSyntax": true,       // erasable, import-type-preserving
    "erasableSyntaxOnly": true,         // bans non-erasable: enum, namespace, param properties
    "exactOptionalPropertyTypes": true, // optional props are truly optional (7.0-enforced)
    "strict": true,
    "module": "esnext",
    "noEmit": true
} }
# imports use `import type` for types only → erasable, safe under native 7
import type { Quote } from "@/features/quotes/types/quote";
```
**Complex — wrong**
```
# hypothetical: keeping TS5-era deprecations alive through 6.x
{ "compilerOptions": {
    "erasableSyntaxOnly": false,        // allow enums — compiled by JS tsc, but 7.0 drops them
    "exactOptionalPropertyTypes": false // explicit undefined on optionals tolerated
} }
// src/features/status.ts
enum QuoteStatus { Draft, Approved, Sent }   // non-erasable runtime emit
```
Why it fails: disabling `erasableSyntaxOnly` and `exactOptionalPropertyTypes` keeps shipping the two things the native compiler rejects: `enum` emits non-erasable runtime JS that 7.0 refuses to compile, and `exactOptionalPropertyTypes: false` tolerates `string | undefined` on optionals that 7.0 enforces as an error. 6.0 is the deprecation point, so the correct move (as the real config demonstrates) is to enable both flags now and use `import type` (§4) so the codebase is native-compatible by the time `tsgo` takes over.
