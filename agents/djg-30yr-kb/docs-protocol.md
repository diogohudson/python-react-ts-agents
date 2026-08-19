# djg-30yr knowledge base — Version-matched Django docs protocol
Part of the djg-30yr agent. Read IN FULL at every dispatch, together with the other six KB files. Rules are mandatory unless the project's own conventions override them.

## Version detection precedence

Resolve the project's exact Django series before reading any docs or writing any review comment. Follow this precedence — stop at the first definitive hit:

1. **Running interpreter / container** (highest confidence): exec inside the container the app actually uses:
   ```
   docker compose exec <api-service> python -c "import django; print(django.get_version())"
   ```
   Or on the host venv:
   ```
   python -c "import django; print(django.get_version())"
   python -m django --version
   pip show django
   pip freeze | grep -iE '^django=='
   ```
   For tuple comparisons in code: `django.VERSION == (5, 2, 16, 'final', 0)`.

2. **Lockfile** — the resolved, installed version (not ranges):
   - `poetry.lock` / `uv.lock` (TOML `[[package]]` blocks):
     ```
     grep -A2 -E '^name = "django"$' poetry.lock
     ```
     The adjacent `version = "X.Y.Z"` line is the resolved version.
   - `Pipfile.lock` (JSON): `python -c "import json; print(json.load(open('Pipfile.lock'))['default']['django']['version'])"` → returns `==5.2.16`; strip the leading `==`. The Pipfile itself may say `django = "*"` — useless, read the lock.

3. **Pinned requirements**: `grep -riE '^django[=<>~!\[ ]' requirements*.txt` — case-insensitive because `Django==4.2.11` and `django==4.2.11` are both valid; also matches extras like `django[argon2]`.

4. **Constraint ranges** in `pyproject.toml`/`Pipfile` (`django >= 4.2,<6`) — a range is NOT a version; dev machine, CI, and prod image can resolve different versions from the same range. Use only as a last resort; explicitly flag as unresolved.

5. **Settings hints** (sanity-check only, never conclusive):
   - `STORAGES` setting in `settings.py` ⇒ ≥ 4.2
   - `Field.db_default` / `GeneratedField` in models ⇒ ≥ 5.0
   - `'pool'` in `DATABASES OPTIONS` ⇒ ≥ 5.1 (psycopg 3 only)
   - `CompositePrimaryKey` in models ⇒ ≥ 5.2

**Monorepo / multi-file pitfalls:**
- Dependency files may live in subdirs (e.g. `api/Pipfile.lock`, not repo root); use:
  ```
  find . -maxdepth 3 \( -name 'requirements*.txt' -o -name 'poetry.lock' -o -name 'uv.lock' -o -name 'Pipfile.lock' -o -name 'pyproject.toml' \) -not -path '*/node_modules/*'
  ```
- Multiple requirements files (`base/dev/prod`) can pin different versions — grep all of them and flag any divergence.
- The host interpreter is irrelevant when the app runs in Docker.

Only the `MAJOR.MINOR` series selects docs/feature availability; the patch digit matters only for security/bugfix advisories. Map `5.2.16` → docs `/en/5.2/`.
Examples: examples/docs-protocol--version-detection-precedence.md (§N = Nth rule above)

## Docs URL scheme

All docs live at `https://docs.djangoproject.com/<lang>/<version>/<path>/`. The `<lang>` segment is `en`; the `<version>` segment is the series.

**Valid version segments** (verified live, docs stay online back to 1.8): `dev`, `6.1`, `6.0`, `5.2`, `5.1`, `5.0`, `4.2`, `4.1`, `4.0`, `3.2`, `3.1`, `3.0`, `2.2`, `2.1`, `2.0`, `1.11`, `1.10`, `1.9`, `1.8`. Nothing older is served.

**Never use `/en/stable/` or `/en/dev/` when advising a pinned project.** `/en/stable/` is a redirect to the current stable series (as of 2026-08 it resolves to `/en/6.1/`) and drifts as new releases land, silently invalidating any review that cites it. `/en/dev/` tracks the unreleased main branch. Always rewrite to the project's series, e.g. `/en/5.2/ref/models/fields/`.

To version-match any doc page, **edit only the version segment**: swap `/en/6.1/ref/models/querysets/` → `/en/4.2/ref/models/querysets/`. If the section or anchor is absent in the older page, the API does not exist in that version.

**Docs pages for unsupported versions** render the banner: *"This document is for an insecure version of Django that is no longer supported. Please upgrade to a newer release!"* — encountering this banner while researching for a project is itself a finding to report.

**There is no `/en/latest/` alias** on `docs.djangoproject.com` (that is a Read the Docs convention, e.g. `django.readthedocs.io`). The alias on the official site is `stable`.

**Pitfall:** Search engines rank `/en/5.1/` or `/en/dev/` pages high; copying an API from a mismatched doc version silently recommends nonexistent APIs (e.g. citing `'pool': True` from `/en/5.1/` to a 4.2 project).

**Verify `stable` resolution:** `curl -sI https://docs.djangoproject.com/en/stable/ | grep -i location`. Grep any cited URL for `/en/(dev|stable)/` and replace with `/en/<project X.Y>/` before trusting it.
Examples: examples/docs-protocol--docs-url-scheme.md (§N = Nth rule above)

## Release notes & deprecations

**Release notes index:** `https://docs.djangoproject.com/en/<any-version>/releases/` — lists every release back to 0.95 regardless of which docs version you're on.
- Feature release notes: `/releases/<X.Y>/`
- Patch release notes: `/releases/<X.Y.Z>/` — carry security-fix and regression details.

**Security issue archive:** `https://docs.djangoproject.com/en/<ver>/releases/security/` — appropriate release notes are added to all affected release series whenever a security issue is disclosed.

**Deprecation timeline:** `https://docs.djangoproject.com/en/dev/internals/deprecation/` — organized by target removal version, newest first (currently up to Django 7.1). **Before approving new code, check the timeline sections for the next two feature releases** — anything the PR introduces that appears there is dead-on-arrival code.

**Release process / support policy:** `https://docs.djangoproject.com/en/<ver>/internals/release-process/`
**Live supported-versions table:** `https://www.djangoproject.com/download/#supported-versions`

**For an upgrade X→Z:** read `/releases/` notes for every feature release strictly between X and Z (official requirement), focusing on *Backwards incompatible changes* and *Features removed* sections.

**Deprecation policy (RemovedInDjangoXXWarning cycle):**
- A feature deprecated in 4.2 ships a backwards-compatible shim raising `RemovedInDjango51Warning`; the shim still exists in 5.0; the feature is **removed in 5.1**. Deprecations span at least two feature releases.
- Shims are only dropped in the `.0` and `.1` releases of a series — never in the `.2`/LTS release. Consequence: an LTS `.2` release removes nothing new relative to the preceding `.1`.
- The warning class name encodes the removal version — grep the codebase:
  ```
  grep -rn 'RemovedInDjango' --include='*.py' .
  ```
- To surface pending breakage: `python -Wa manage.py test` (or `PYTHONWARNINGS=always pytest tests --capture=no`). Docs mandate: *"Resolve any deprecation warnings with your current version of Django before continuing the upgrade process."*
  ```
  python -Wa manage.py test 2>&1 | grep -E 'RemovedInDjango[0-9]+Warning' | sort | uniq -c | sort -rn
  ```
- `DeprecationWarning` is **silent by default** in Python — a green test suite proves nothing about deprecation debt unless run with `-Wa`/`-Wd` or `PYTHONWARNINGS`.
- Because shims drop in both Y.0 and Y.1, "we upgraded to the next .0 fine" does not mean .1 is safe (e.g. 4.2-era deprecations removed in 5.1, not 5.0).
- **Upgrades must be incremental** through each feature release (2.0→2.1→2.2, never 2.0→2.2), always using the latest patch of each series; same rule applies to LTS→LTS jumps.
Examples: examples/docs-protocol--release-notes-deprecations.md (§N = Nth rule above)

## Supported-versions snapshot

**This table is a snapshot as of 2026-08 — re-verify EOL dates online before relying on them.** The only authoritative source is `https://www.djangoproject.com/download/#supported-versions`.

| Series | Type | Released | Mainstream ends | Extended ends | Status (Aug 2026) |
|---|---|---|---|---|---|
| 6.1 | Feature | 2026-08-05 | ~Apr 2027 | ~Dec 2027 | Current stable |
| 6.0 | Feature | 2025-12-03 | ~Apr 2027 | ~Apr 2027 | Extended only |
| 5.2 | LTS | 2025-04-02 | 2025-12-03 | April 2028 | LTS, extended only |
| 5.1 | Feature | 2024-08 | Dec 2025 | Dec 2025 | EOL |
| 5.0 | Feature | 2023-12 | Apr 2025 | Apr 2025 | EOL |
| 4.2 | LTS | 2023-04 | Dec 2023 | April 2026 | EOL |
| 3.2 | LTS | 2021-04 | Dec 2021 | April 2024 | EOL |

**Cadence (pre-2028 policy):** feature release every ~8 months; every third release (A.2) is LTS with 3 years of security/data-loss fixes. Mainstream support ends when the next feature release ships; extended = security + data-loss fixes only.

**Policy change:** Django 6.2 (due April 2027, LTS, supported to April 2030) is the final release under the previous versioning and support policy. Starting with Django 2028, feature releases use YYYY versioning, ship every January, and every release gets the same 3-year support (no more LTS distinction).

**LTS ≠ mainstream:** 5.2's mainstream support ended 2025-12-03 (when 6.0 shipped) — after that it receives only security/data-loss fixes; ordinary ORM bugs found on 5.2 will not be fixed in 5.2.

**Pitfall:** `endoflife.date` can lag or misclassify. The Aug-2026 snapshot of that site still listed 4.2 under *security support* while 4.2 had ended in April 2026. Treat `https://www.djangoproject.com/download/` as the only authority.

**Enforceable review rule:** A project on 4.2 or older is running EOL Django (no security fixes) — flag as a security finding, not a style nit.
Examples: examples/docs-protocol--supported-versions-snapshot.md (§N = Nth rule above)

## versionadded/versionchanged

In rendered docs, `.. versionadded:: X.Y` renders as *"New in Django X.Y:"* and `.. versionchanged:: X.Y` as *"Changed in Django X.Y:"*. Use these to date any API before recommending it.

**The two-release annotation-removal trap (critical):** Django removes version annotations after two releases — *"we only keep these annotations around for two releases"* (writing-documentation internals). The `/en/6.1/` docs no longer say *"New in Django 5.0"* for `GeneratedField`. **Absence of a "New in" banner is NOT evidence the API is old.**

**Correct feature-existence check for a project on X.Y:**
1. Open the **same doc path** under `/en/X.Y/` — if the class/argument/section is missing, it does not exist in that version.
2. Cross-check with the introducing release notes (`/releases/<intro-version>/`), which are immutable and never lose the information.
3. When the introducing version is unknown, binary-search doc versions (e.g. check `/en/5.0/` then `/en/4.2/`) or grep the release-notes index — release notes always name new APIs.
4. Site-search fallback: `<APIName> release notes site:docs.djangoproject.com`.

**`versionchanged` is as dangerous as `versionadded`:** an argument may exist in the old version but with different behavior (e.g. `QuerySet.update_or_create()` passing `update_fields` to `save()` changed in 4.2).

**Pitfall:** an agent reading only current-stable docs will readily recommend `db_default` or `fetch_mode()` to a 4.2 project because no version banner warns it — the banner was already stripped.

**Verification command for any API cited in a review:**
```
curl -s https://docs.djangoproject.com/en/<project X.Y>/<same path>/ | grep -i '<anchor>'
```
Examples: examples/docs-protocol--versionadded-versionchanged.md (§N = Nth rule above)

## Per-version ORM/DB deltas

### Django 4.2 (LTS, EOL April 2026)

**New in 4.2:**
- **psycopg 3** (≥3.1.8) supported under the same `ENGINE = django.db.backends.postgresql`. Behavioral differences vs psycopg2 exist — e.g. `server_side_binding` is an optional `OPTIONS` key specific to psycopg 3. Both drivers are supported simultaneously on 4.2 but configure differently.
- `Field.db_comment` and `Meta.db_table_comment` + `AlterModelTableComment` migration op.
- PostgreSQL `OPTIONS`: `assume_role`, `server_side_binding`.
- `Prefetch` objects with sliced querysets in `prefetch_related()`.
- `KT()` expression for `JSONField` key text.
- `~F()` negation on `BooleanField`.
- Async model/manager methods: `adelete`, `asave`, `arefresh_from_db`, `aadd`/`aclear`/`aremove`/`aset`.
- `CharField.max_length` optional on PostgreSQL.
- `STORAGES` setting (deprecates `DEFAULT_FILE_STORAGE` / `STATICFILES_STORAGE`).
- `InMemoryStorage`.

**Deprecated in 4.2 (removed in 5.1 per the two-release rule):**
- `Meta.index_together` → `Meta.indexes` with `models.Index(fields=[...])` via `RenameIndex` migration.
- `get_storage_class()`.
- JSON-encoded string literals into `JSONField` (`Value("null")` → `Value(None, JSONField())`).

**Behavior change in 4.2:** `QuerySet.update_or_create()` now passes `update_fields` to `Model.save()` — custom `save()` methods that mutate extra fields must add them to `update_fields` before calling `super()`, or those writes are silently dropped.

**Minimum DB versions raised in 4.2:** PostgreSQL 12+, MySQL 8+, MariaDB 10.4+.

**Review rule:** Any use of `index_together` in a 4.2 project must be flagged — it breaks on 5.1. Recommend the `models.Index` replacement; never introduce a new `index_together`.

Sources: `https://docs.djangoproject.com/en/stable/releases/4.2/`

---

### Django 5.0

**New in 5.0:**
- **`Field.db_default`** — database-computed defaults, accepts expressions like `Now()`, `2*Pi()`. On unsaved model instances, accessing a `db_default` field exposes a `DatabaseDefault` sentinel object, not a Python value. A Python-level default (the `default=` argument) wins over `db_default` in ORM `create()` calls — both arguments can coexist but `default=` takes precedence.
- **`GeneratedField(expression=..., output_field=..., db_persist=True/False)`** for DB-generated columns.
- `create_defaults=` on `QuerySet.update_or_create()` / `aupdate_or_create()`.
- `Field.choices` accepts mappings, callables, and enum types directly.
- `violation_error_code` on `BaseConstraint`/`CheckConstraint`/`UniqueConstraint`/`ExclusionConstraint`.
- `UniqueConstraint(nulls_distinct=...)` for PostgreSQL 15+.
- `aget_object_or_404`, `aprefetch_related_objects`.
- `abulk_create` sets PKs with `update_conflicts` where supported.
- `GenericForeignKey` prefetch with non-homogeneous results.

**Do NOT recommend** `db_default`, `GeneratedField`, `create_defaults`, dict-based `choices`, or `nulls_distinct` to a 4.2 project — all are 5.0+.

**Minimum DB versions raised in 5.0:** MySQL 8.0.11+, SQLite 3.27+ (PostgreSQL floor unchanged at 12 until 5.1).

**Removed in 5.0** (from 4.0/4.1 deprecations — relevant for 4.2→5.0 audits): pytz support, `USE_L10N`, `PickleSerializer`, `BaseForm._html_output`, passing unsaved model instances to related filters.

Sources: `https://docs.djangoproject.com/en/stable/releases/5.0/`

---

### Django 5.1 (connection pooling)

**New in 5.1:**
- **Native PostgreSQL connection pooling** with psycopg 3: `DATABASES[...]['OPTIONS'] = {'pool': True}` or `{'pool': {'min_size': 2, 'max_size': 4, 'timeout': 10}}`. psycopg2 does NOT support this; requires `psycopg[pool]` or `psycopg-pool` installed. Incompatible with `CONN_MAX_AGE` persistent-connection tuning (the pool manages lifetimes).
- `QuerySet.explain(generic_plan=True)` on PostgreSQL 16+.
- `RowRange`/`ValueRange` `exclusion=` argument and `RowRange` positive start/negative end.
- `order_by` on annotation transforms (JSONObject keys, ArrayAgg indices).
- Slicing of `F()`/`OuterRef()` over text-ish fields.
- `Model.refresh_from_db(from_queryset=...)` (enables refresh with `select_for_update`).

**Deprecated in 5.1 (removed in 6.0):**
- Positional args to `Model.save()` / `asave()`.
- `CheckConstraint(check=...)` keyword → `CheckConstraint(condition=...)`.

**Minimum DB versions raised in 5.1:** PostgreSQL 13+, MariaDB 10.5+.

**Removals landing in 5.1** (4.2-era deprecations, per the X.2→Y.1 removal rule): `Meta.index_together` is **gone** — the classic 4.2→5.1 breakage site.

**Review rules:**
- `CheckConstraint(check=...)` in new code is a flag on any version ≥5.1 (dies in 6.0).
- `{'pool': ...}` in a project below 5.1 or on psycopg2 is a configuration error, not a tuning option.

Sources: `https://docs.djangoproject.com/en/stable/releases/5.1/`

---

### Django 5.2 (current LTS, extended until April 2028)

**New in 5.2:**
- **Composite primary keys**: `pk = models.CompositePrimaryKey("version", "name")` on the model.
- `AlterConstraint` migration operation (no-op alter; avoids drop/recreate).
- Constraint validation supports `GeneratedField`.
- `UniqueConstraint.violation_error_code`/`message` always honored.
- `QuerySet.explain(memory=..., serialize=...)` on PostgreSQL 17+.
- `django.db.models.functions.JSONArray`.
- `Model._is_pk_set()`.
- `values()`/`values_list()` now match specified expression order.
- Aggregates raise `TypeError` on wrong arg counts.
- Oracle connection pools via `'pool'` `OPTION`.
- MySQL default charset changed from `utf8` → `utf8mb4`.

**Minimum DB versions raised in 5.2:** PostgreSQL 14+ (13 dropped).

**Deprecated in 5.2 (removed in 6.1):** `ordering=` kwarg on `django.contrib.postgres.aggregates` `ArrayAgg`/`JSONBAgg`/`StringAgg` → use `order_by=`.

**Review rule:** `CompositePrimaryKey` in 5.2 has limitations — subquery lookups beyond `__in` and `raw()` support arrive only in 6.0. Verify each usage against `https://docs.djangoproject.com/en/5.2/topics/composite-primary-key/` before approving.

Sources: `https://docs.djangoproject.com/en/stable/releases/5.2/`

---

### Django 6.0

**New in 6.0:**
- **Background tasks framework**: `django.tasks`, `@task` decorator, `.enqueue()`, `TASKS` setting — needs an external worker backend for real execution.
- `StringAgg` generally available on all DBs (`contrib.postgres.aggregates.StringAgg` deprecated with timeline removal in 7.0).
- `Aggregate order_by=` support.
- `AnyValue` aggregate.
- `Model.NotUpdated` exception on forced update affecting no rows.
- `GeneratedField`/F-expression fields auto-refreshed after `save()` via `RETURNING` (PostgreSQL, SQLite, Oracle).
- `CompositePrimaryKey`: `raw()` support and subquery lookups beyond `__in`.
- Squashing of squashed migrations.

**Minimum versions in 6.0:** Python 3.12+; MariaDB 10.6+; psycopg ≥ 3.1.12 / psycopg2 ≥ 2.9.9.

**Removed in 6.0** (5.0/5.1 deprecations): `Model.save()` positional args; `BaseConstraint` positional args; cx_Oracle support; `get_prefetch_queryset()`; `ForeignObject.get_joining_columns()`. `DEFAULT_AUTO_FIELD` default changed to `BigAutoField`.

**Custom-expression audit before a 6.0 upgrade:** `as_sql()` must return params as a **tuple**, not a list — grep custom `Func` subclasses:
```
grep -rn 'def as_sql' --include='*.py' . | xargs -I{} echo review-params-type {}
grep -rn 'CheckConstraint(check=' --include='*.py' .
```

**Pitfalls:**
- Projects with custom database functions returning `(sql, [params_list])` break subtly on 6.0.
- `CheckConstraint(check=...)` code that survived on 5.x with warnings hard-fails on 6.0.

Sources: `https://docs.djangoproject.com/en/stable/releases/6.0/`

---

### Django 6.1 (released 2026-08-05)

**New in 6.1 — fetch modes** (`https://docs.djangoproject.com/en/dev/topics/db/fetch-modes/`):
- `QuerySet.fetch_mode(models.FETCH_PEERS)` — batch-fetches a lazily-loaded field for ALL instances from the same source QuerySet (N+1 → 2 queries).
- `FETCH_ONE` is the default legacy behavior.
- `FETCH_RAISE` raises `FieldFetchBlocked` — the strictest N+1 tripwire Django has ever shipped natively. Recommend `FETCH_RAISE` in test settings on 6.1+ projects to make N+1 a hard failure.

**New in 6.1 — database-level deletes:**
- `ForeignKey on_delete=models.DB_CASCADE` / `DB_SET_NULL` / `DB_SET_DEFAULT` emit SQL `ON DELETE` clauses.
- These skip Python object loading **and** skip `pre_delete`/`post_delete` signals — flag any migration to `DB_CASCADE` on models with delete signal receivers.
- `DB_CASCADE` changing `on_delete` generates a real `ALTER` constraint migration — it is a schema change, not a Python-only change.

**Also new in 6.1:**
- `QuerySet.totally_ordered` property (deterministic-ordering check — pagination correctness tool).
- `in_bulk()` after `values()`/`values_list()`.
- `JSONNull` expression.
- `UUID4()` / `UUID7()` DB functions.
- `BitAnd`/`BitOr`/`BitXor` aggregates everywhere.
- `DecimalField max_digits`/`decimal_places` optional on PostgreSQL/SQLite/Oracle.
- `GeneratedField` virtual columns on PostgreSQL 18+.

**Deprecated in 6.1:**
- `select_related()` with no arguments (use explicit fields or `FETCH_PEERS`).
- `ModelAdmin.list_select_related = True`.
- `values_list(flat=True)` without a field name (use `values_list('pk', flat=True)`).
- `None` for top-level JSON null queries → `JSONNull`.

**Minimum DB versions raised in 6.1:** PostgreSQL 15+, MySQL 8.4+, MariaDB 10.11+, SQLite 3.37+.

**Removed in 6.1** (5.2 deprecation): `ordering=` kwarg on `ArrayAgg`/`JSONBAgg`/`StringAgg`.

**Pitfalls:**
- Bare `select_related()` calls are ubiquitous in older codebases and now deprecated — flag only on 6.1+ projects; on 5.2 it remains idiomatic.
- Detection:
  ```
  grep -rn 'select_related()' --include='*.py' .
  grep -rn 'list_select_related = True' --include='*.py' .
  ```

Sources: `https://docs.djangoproject.com/en/6.1/releases/6.1/` · `https://docs.djangoproject.com/en/dev/topics/db/fetch-modes/` · `https://forum.djangoproject.com/t/db-cascade-in-django-6-1-and-manytomanyfield/45682`

---
Examples: examples/docs-protocol--per-version-orm-db-deltas.md (§N = Nth rule above)

## Version-pinning review rules

**Step 0 of every review:** resolve the exact deployed Django series via the detection precedence above and **state it in the review** — e.g. *"Project is on Django 5.2.16; all advice pinned to /en/5.2/."*

**All doc links in a review comment** must carry the project's version segment (`/en/5.2/...`), never `/en/stable/` or `/en/dev/` — `stable` drifts and invalidates the review after the next Django release.

**Before recommending any API:** confirm it exists at `/en/<project X.Y>/<path>` (anchor present in the project-version page). The two-release annotation-removal policy means current docs will not warn you when an API is new.

**Before approving any API a PR introduces:** check `/en/dev/internals/deprecation/` sections for the next two feature releases. Block introductions of already-deprecated APIs. Current examples (as of Aug 2026):
- `index_together` — dead since 5.1.
- `CheckConstraint(check=...)` — dead in 6.0.
- `contrib.postgres.aggregates.StringAgg` — dies in 7.0.
- Bare `select_related()` — deprecated in 6.1.
- `ordering=` kwarg on `ArrayAgg`/`JSONBAgg`/`StringAgg` — dead in 6.1.

**EOL projects:** when the project version is EOL (≤4.2 as of Aug 2026), lead the review with that finding; per policy the upgrade path is feature-release-by-feature-release using the latest patch of each, clearing `python -Wa` warnings at each step.

**Behavior changes across versions:** quote the `versionchanged` note from the project's own docs version, not the latest one.

**Review checklist (run for each review):**
- (a) Version stated with evidence (lockfile / container output cited).
- (b) All doc URLs contain the project's version segment.
- (c) Zero APIs newer than the project's version.
- (d) Zero APIs on the deprecation timeline for the next two feature releases.
- (e) EOL status verified against `https://www.djangoproject.com/download/`.

**Pitfalls:**
- An agent trained before Aug 2026 will not know Django 6.1 or the 2028 YYYY-versioning policy — always re-verify *current stable* and the support table live rather than from memory.
- Mixing advice across versions in one review (e.g. suggesting 5.1 `'pool'` and 6.1 `FETCH_PEERS` to a 5.2 project) is the most common failure — every suggestion must individually pass the `/en/<X.Y>/` existence check.

Sources: `https://docs.djangoproject.com/en/stable/howto/upgrade-version/` · `https://docs.djangoproject.com/en/dev/internals/deprecation/` · `https://www.djangoproject.com/download/`
Examples: examples/docs-protocol--version-pinning-review-rules.md (§N = Nth rule above)
