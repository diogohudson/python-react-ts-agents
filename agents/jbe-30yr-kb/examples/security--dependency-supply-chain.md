# jbe-30yr examples — security.md § dependency-supply-chain

Covers the "Dependency Supply-Chain Audit" rules (§1-4). Read together with `security.md` § Dependency Supply-Chain Audit. In Quotery the relevant real files are `ui/package.json` + `ui/package-lock.json` (committed, so `npm ci` is deterministic) and `.github/workflows/ci.yml` (`ui` shards install with `npm ci` at ci.yml:321/325 and ci.yml:348/352 — the `hashFiles('ui/package-lock.json')` cache key is exactly the kind of reproducibility a lockfile provides). The rules below close the gap that CI currently does NOT run `npm audit` as a gate.

---

### §1 — Run `npm audit` on a package-lock (or shrinkwrap) tree and fix or triage any reported known vulnerabilities; never ship dependencies with known high/critical advisories unaddressed.

**Simple — right**
```bash
# Audit the resolved lockfile tree, excluding dev deps, and fail on high/critical.
npm audit --omit=dev
npm audit fix          # applies safe, non-breaking clean fixes
```
**Simple — wrong** — violates: "never ship dependencies with known high/critical advisories unaddressed"
```bash
npm install <new-package> --save
# no audit run; the new transitive dep may carry a known CVE
npm run build
```
Why it fails: installing a package (directly or transitively) can pull in a version with a published high/critical advisory. Without running `npm audit` against the lockfile tree, that vulnerability ships into the bundle and is only discovered later (or never). The rule requires auditing the resolved tree and fixing or triaging anything reported before shipping.

**Complex — right**
```tsx
// Quotery pins a deterministic tree via package-lock.json, so the audit runs
// against the exact tree every build resolves:
//   ui/package.json  ->  "packageManager": "npm@10.x"  + committed ui/package-lock.json
//   .github/workflows/ci.yml installs with npm ci (ci.yml:325, ci.yml:352).
// The intent: a post-install audit step gates the build on the audited tree:
"scripts": {
  "security:audit": "npm audit --omit=dev --audit-level=moderate",
  "ci": "npm run security:audit && npm run test && npm run build"
}
```
```yaml
# .github/workflows/ci.yml — add a job/step so the audit cannot be skipped by cache-hit:
- name: Install dependencies
  run: npm ci
  working-directory: ui

- name: npm audit (production tree)
  run: npm audit --omit=dev --audit-level=moderate
  working-directory: ui
```
**Complex — wrong**
```yaml
# .github/workflows/ci.yml (real): the ui shards run npm ci + test + build but
# there is NO npm audit step — ci.yml:323-330 and ci.yml:350-357 never call it.
- name: Install dependencies
  if: steps.cache.outputs.cache-hit != 'true'   # audit would be skipped on cache hit anyway
  run: npm ci
  working-directory: ui

- name: Test (shard ${{ matrix.shard }}/6)
  run: npx vitest --shard=${{ matrix.shard }}/6
  working-directory: ui
# - name: npm audit                <- missing; new high/critical transitives pass CI silently
```
Why it fails: with no `npm audit` step, a dependency added with a known high/critical advisory merges and deploys because `npm ci` + `vitest` do not inspect the advisory database. The cache-hit guard also skips install entirely on a warm cache, so any audit must be its own unconditional step (or a `npm run ci` script that always runs it), never a side-effect of install.

---

### §2 — Commit and rely on a deterministic `package-lock.json` so the audited dependency tree is reproducible; never audit a lock-file-less install whose tree changes between builds.

**Simple — right**
```bash
git ls-files | grep -q package-lock.json && echo "lockfile tracked"
npm ci              # installs exactly what the lockfile resolved
```
**Simple — wrong** — violates: "never audit a lock-file-less install whose tree changes between builds"
```bash
echo "package-lock.json" >> .gitignore   # lockfile never committed
npm install                              # resolves fresh each time
```
Why it fails: without a committed lockfile, `npm install` resolves floating ranges against the registry at install time, so two builds can produce different transitive trees — the tree you audited today may not be the tree that ships next week. `npm ci` (which requires a lockfile and installs byte-for-byte) is then impossible, and any audit result is not reproducible.

**Complex — right**
```yaml
# .github/workflows/ci.yml (real, correct pattern already in use):
# the cache key wraps the committed lockfile, so rebuilds reuse the same tree.
- name: Cache node_modules
  uses: actions/cache@v4
  id: cache
  with:
    path: ui/node_modules
    key: ui-deps-${{ hashFiles('ui/package-lock.json') }}   # ci.yml:321, ci.yml:348

- name: Install dependencies
  if: steps.cache.outputs.cache-hit != 'true'
  run: npm ci               # deterministic — resolves only what the lockfile pins
  working-directory: ui
```
**Complex — wrong**
```yaml
- name: Install dependencies
  run: npm install          # resolves floating "npm" ranges live; no locked tree
  working-directory: ui
# and ui/package-lock.json is untracked (.gitignore) or has drifted out of sync.
```
Why it fails: `npm install` without a committed lockfile means the tree depends on registry state at run time. ci.yml's own cache key is `hashFiles('ui/package-lock.json')` — if that file is not committed or is stale, the key is meaningless, the "cached" plus "npm ci" reproducibility breaks, and the audited tree is not the deployed tree. The lockfile must be committed and kept in sync (re-committed on every `npm install`-that-changes-resolutions).

---

### §3 — Use `npm audit` signatures to verify registry signatures and provenance attestations of downloaded packages; never install packages with no integrity/signature verification for supply-chain tampering.

**Simple — right**
```bash
npm audit signatures .       # verify registry signatures on the installed tree
npm config get audit-signature  # should resolve; registry returns signed advisories
```
**Simple — wrong** — violates: "never install packages with no integrity/signature verification for supply-chain tampering"
```bash
npm install <compromised-published-package> --save
# no integrity check; the tarball's shasum / signed provenance is never verified
```
Why it fails: a package tarball can be tampered with between publish and install (compromised maintainer account, mirror, or cache). `npm audit signatures` verifies that installed packages carry registry signatures and provenance; skipping it means the install accepts any bytes with the right name/version, so a tampered package passes as legitimate.

**Complex — right**
```bash
# Verify provenance for the production tree before shipping (all packages from
# GitHub Actions already come with provenance; enforce it for the bundle too):
npm audit signatures .                # verify integrity/signature on installed nodes
npm view @tanstack/react-query@5 provenance   # confirm the source itself is signed
```
```yaml
# Gate this in CI with the same npm ci step that already exists (ci.yml:325):
- name: Verify package signatures
  run: npm audit signatures .
  working-directory: ui
```
**Complex — wrong**
```yaml
# The Quotery ui job installs and builds with zero tamper verification
# (ci.yml:323-330, ci.yml:350-357) — no `npm audit signatures`, no provenance check.
- name: Install dependencies
  run: npm ci
  working-directory: ui

- name: Build
  run: npm run build
  working-directory: ui
# signature/provenance verification is a step that simply does not exist
```
Why it fails: `npm ci` installs from the registry but, on its own, does not assert registry-supplied signature/provenance on every lockfile entry. `npm audit signatures .` compares each installed package against the registry's signed metadata; without it, a tampered tarball that still matches the lockfile's version range is installed and bundled with the same trust as a legitimate one.

---

### §4 — Gate CI on `npm audit` (e.g. `--audit-level=moderate`) so new vulnerable deps fail the build; never run audit only ad hoc and ignore results in CI.

**Simple — right**
```bash
npm audit --audit-level=moderate   # exit non-zero if any ≥moderate advisory is present
```
**Simple — wrong** — violates: "never run audit only ad hoc and ignore results in CI"
```bash
# run locally as a one-off, see a critical advisory, and still pass CI:
npm audit            # prints "1 critical" ...
git push             # ... but the build has no audit gate, so it merges anyway
```
Why it fails: an ad-hoc local `npm audit` only informs whoever happens to run it. If CI does not invoke `npm audit` (with a fail threshold), the gate is purely social; a developer can push a branch with a known critical vulnerability and CI reports green because nothing checks the advisory DB. The build must fail deterministically on the threshold.

**Complex — right**
```jsonc
// ui/package.json — a hard CI entrypoint that runs the audit before any test/build:
"scripts": {
  "security:audit": "npm audit --omit=dev --audit-level=moderate",
  "ci": "npm run security:audit && npm run test && npm run build"
}
```
```yaml
# .github/workflows/ci.yml — make the audit an unconditional step in the ui-test job
# (mirrors the existing npm ci step at ci.yml:325) so it cannot be cache-skipped:
- name: Install dependencies
  run: npm ci
  working-directory: ui

- name: npm audit gate
  run: npm audit --omit=dev --audit-level=moderate
  working-directory: ui
```
**Complex — wrong**
```yaml
# Real Quotery state: the ui-test job (ci.yml) runs npm ci → npx vitest but never
# npm audit, so a vulnerable dependency passes CI (no --audit-level gate exists).
- name: Install dependencies
  if: steps.cache.outputs.cache-hit != 'true'
  run: npm ci
  working-directory: ui

- name: Test (shard ${{ matrix.shard }}/6)
  run: npx vitest --shard=${{ matrix.shard }}/6
  working-directory: ui
# no `npm audit --audit-level=moderate` step; new vulnerable deps do not fail the build
```
Why it fails: `npm ci` + `vitest` never consult the npm advisory database, so a dependency introduced with a moderate-to-critical vulnerability makes the build pass. The rule requires `--audit-level=moderate` (or stricter) as an explicit gate; Quotery's ui-test/status jobs lack it. Placing the audit behind the `if: cache-hit != 'true'` guard would also weaken it — it must be a standalone step so a warm cache can't skip it.

---

End of §1-4 for security.md "Dependency Supply-Chain Audit".
