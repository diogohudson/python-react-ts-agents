# jbe-30yr examples — docs-protocol.md § Version detection precedence

### §1 — Resolve a runtime/tool's version by checking the LOCKFILE first (`package-lock.json` / `pnpm-lock.yaml` / `yarn.lock`), because it is the source of truth for the installed tree; never advise from `package.json` alone when a lockfile is present.

**Simple — right**
```
# ui/package-lock.json  (source of truth for what is actually installed)
"node_modules/react": {
  "version": "19.2.8",
  ...
}
```
STATED: React 19.2.8 is installed (from the lockfile).

**Simple — wrong** — violates: "never advise from `package.json` alone when a lockfile is present"
```json
{
  "dependencies": {
    "react": "^19.2.0"
  }
}
```
Why it fails: `^19.2.0` is a range, not a version. CI can `npm install` and resolve nothing newer than 19.2.x, but the *installed tree* — what the running app actually executes — is pinned by the lockfile. Advising "React 19.2.0" from the range is factually what a future `npm ci` may or may not produce; the lockfile `19.2.8` is the ground truth.

**Complex — right**
```
# pnpm-lock.yaml (real project): the resolved version, not the range.
  /react@19.2.8:
    resolution: {integrity: sha512-...}
```
STATED: pnpm-lock.yaml resolves `react@19.2.8` (source of truth for behavior).

**Complex — wrong**
```json
{
  "dependencies": {
    "@tanstack/react-query": "^5.62.0"
  }
}
```
Why it fails: On a fresh checkout the lockfile could legitimately resolve `^5.62.0` to `5.62.0`, `5.79.0`, or anything 5.x. A v4→v5 `onSuccess` removal question is answered by the LOCKED major, not the caret. If you advise off the range you cannot know whether the migration-guide's v5 rules even apply until you read the lockfile — you must open `ui/pnpm-lock.yaml` and name the pinned `@tanstack/react-query@5.x.y`.

### §2 — Next check `package.json` for the declared range (which may be WIDER than what is installed); after the lockfile it is only a constraint on CI, never the behavior you resolve on.

**Simple — right**
```
LOCKFILE:  vite resolved to 8.3.1
package.json:  "vite": "^8.0.0"   # declared range — allows any 8.x
```
STATED: lockfile pins Vite 8.3.1; the declared `^8.0.0` range is only what CI may install.

**Simple — wrong** — violates: "may be WIDER than what is installed"
```json
{
  "devDependencies": {
    "vite": "^8.0.0"
  }
}
```
Why it fails: The declared range is a constraint for resolve-on-install, not the installed state. If the lockfile froze `8.0.4` months ago while `^8.0.0` today allows `8.5.x`, a `build.rolldownOptions` answer keyed to the range is wrong for the code actually shipping — resolve against the lockfile first, use `package.json` only as the CI-install ceiling.

**Complex — right**
```
# package.json declares a deliberately WIDE range; lockfile reports the truth.
ui/package.json:    "react": "^18.2.0"
ui/package-lock.json: node_modules/react -> 19.2.8
```
STATED: The declared `^18.2.0` is stale/wide; the LOCKFILE governs → React 19.2.8 is what runs, so 19.x rules (ref-as-prop, `use`) apply.

**Complex — wrong**
```json
{
  "dependencies": {
    "react": "^18.2.0"
  }
}
```
Why it fails: A reviewer answering a React 19 `forwardRef` question from `package.json` sees `^18.2.0` and concludes "React 18, `forwardRef` is fine". But the lockfile resolves `19.2.8` — `forwardRef` is deprecated and ref-as-prop is the 19 path. The wide declared range actively misled the advice. Resolution precedence exists precisely so the lockfile overrides this.

### §3 — Then use `npm ls <pkg> --depth=0` / `pnpm why <pkg>` for the resolved, actually-installed version; use it when you need one tool's concrete version independent of the lockfile's tree shape.

**Simple — right**
```
$ npm ls react --depth=0
ui@1.0.0 /…/quotery.io/ui
└── react@19.2.8
```

**Simple — wrong** — violates: "/depth=0" scoping
```
$ npm ls react          # no --depth=0
└─┬ react-dom@19.2.8
  └── react@19.2.8
```
Why it fails: Without `--depth=0` you walk the whole tree and may report a transitive copy (e.g. `react-dom`'s nested `react`) instead of the top-level dependency the app imports — the numbers can look identical but you have not pinned *the* installed version with the correct subtree.

**Complex — right**
```
$ pnpm why @tanstack/react-query   # resolved, actually-installed version
dependencies:
@tanstack/react-query 5.79.0
```
STATED: TanStack Query 5.79.0 (resolved/installed, per `pnpm why`).

**Complex — wrong**
```
$ pnpm why @tanstack/react-query
→  not shown (package not in the workspace lockfile at the queried depth)
```
Why it fails: `pnpm why` answers the installed-tree question for a *specific* dependency consumer; if you query the wrong scope/depth you get the "not shown" path and conclude "not installed" — then you advise off the declared range again, re-introducing §2's error. Pin the tool to the package the app actually imports before trusting the answer.

### §4 — As a last resort (or to probe the running app) resolve via a runtime probe: `node -p "require('<pkg>/package.json').version"` from the project dir, or `import.meta` / a browser console for the running app; STATE the resolved version(s) before any advice — never advise from memory on a version you have not resolved.

**Simple — right**
```
$ node -p "require('./ui/node_modules/react/package.json').version"
18.2.0   # wait — the LOCKFILE said 19.2.8; reconcile before advising
```

**Simple — wrong** — violates: "never advise from memory on a version you have not resolved"
```
# No probe run. Advising from memory:
"React 19's StrictMode double-invoke is a real detector."
```
Why it fails: At the moment of writing, `ui/node_modules/react/package.json` reports `18.2.0` on this checkout — there is no React 19 here, yet advice written from memory claimed a 19 behavior. The probe (`node -p "require('./ui/node_modules/react/package.json').version"`) would have surfaced the mismatch and forced reconciliation before any 19-specific rule was applied.

**Complex — right**
```
$ node -p "require('./ui/node_modules/react/package.json').version"
19.2.8
$ node -e "const m=require('./ui/dist/…'); console.log(m.version)"  # runtime import.meta probe
```
STATED (both): lockfile 19.2.8 == node_modules probe 19.2.8 == runtime probe 19.2.8 → React 19.2.8 governs.

**Complex — wrong**
```
// Browser console on the RUNNING app (import.meta probe):
window.reactVersion // "19.2.8"  — but this is the DEV server bundle
```
Why it fails: A runtime probe on a dev server reflects the dev dependency tree, not necessarily the same resolution as the lockfile that ships to prod (overrides, workspace hoisting, or a mis-pinned copy can differ). The rule's whole point is redundancy: run the probe from the project dir AND reconcile it against the lockfile/npm-ls answer. Quoting one probe result in isolation repeats §2's range-vs-installed trap at the runtime layer. State the resolved version and how you resolved it before any advice.
