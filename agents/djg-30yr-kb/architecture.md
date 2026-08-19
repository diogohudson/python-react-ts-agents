# djg-30yr knowledge base — Django architecture at scale
Part of the djg-30yr agent. Read IN FULL at every dispatch, together with the other six KB files. Rules are mandatory unless the project's own conventions override them.

## Project layout & app boundaries

Apps MUST form a directed acyclic graph. Define an explicit layer order (e.g. core/common → domain apps → API/interface apps) and forbid any import from a lower layer into a higher one. If app A needs app B and B needs A, either merge them or extract the shared concept into a third app both depend on.

Cross-app model relations MUST use string references (`ForeignKey('app_label.ModelName', ...)`, never a direct class import in models.py); this is the documented mechanism for deferring resolution to the app registry and the first line of defense against circular imports.

Module-level imports of another app's models outside models.py are the #1 circular-import source. Imports needed only for signal registration or startup wiring go inside `AppConfig.ready()`, never at module top of apps.py.

Every app has an explicit `apps.py` with `default_auto_field` and a `ready()` that is idempotent (guard signal connections with `dispatch_uid`). NEVER run queries or cache warms in `ready()` — it runs during `migrate`, test collection, and management commands.

If apps live under a package prefix (e.g. `apps/users`), `AppConfig.name` must be the full dotted path (`'apps.users'`) and `INSTALLED_APPS` must list the `AppConfig` path consistently.

**Split criteria:** split an app when it has its own noun vocabulary (bounded context), its models migrate on a different cadence, or a team could own it independently. Do NOT split by technical type (all-models app, all-views app). Resolving Python code cycles with function-level imports is allowed as a tactical fix but must be recorded as a boundary violation to refactor.

**Detection:**
- `pip install import-linter`; define layer contracts in `pyproject.toml [tool.importlinter]`; run `lint-imports` in CI (contract types: `layers`, `forbidden`, `independence`).
- `grep -rn "^from apps\." --include=models.py | grep -v "'"` — cross-app model imports that should be string references.
- `grep -rn "import" api/app/*/apps.py` — verify `apps.py` only imports inside `ready()`.
- `pydeps <package> --show-cycles` to visualize import cycles.
Examples: examples/architecture--project-layout-app-boundaries.md (§N = Nth rule above)

## Fat models vs service layer

Know both canonical positions. **Bennett (b-list.org):** Django is Active Record; a service layer hides QuerySets and means maintaining a private ORM. His placement: single-instance logic → model method; multi-instance logic → QuerySet/manager; alternate constructors → manager methods (`RGBColor.objects.from_hex('#000080')`). **HackSoft styleguide:** business logic in service functions (`<entity>_<action>`: `user_create`; keyword-only args; full type annotations; calls `full_clean()` before save) and selector functions (`<entity>_list`, `<entity>_get`) that own fetching and filtering. Logic does NOT live in views, serializers, signals, or overridden `save()`.

**Decision criteria:** first, project convention wins — if the codebase already has an established style (fat models OR service layer), follow it; never switch styles mid-codebase. Otherwise: (a) single-model CRUD-adjacent logic → model/manager method; (b) operations spanning 3+ models, external side effects (email, Celery), or multi-step invariants → service function; (c) NEVER build a repository/abstraction layer "to swap the ORM later" — that need almost never materializes.

**Write path invariant:** a given state transition exists in exactly one function/method; views, admin, Celery tasks, and management commands all call it. Duplicate write paths are an automatic architecture defect.

**Validation placement:** non-relational multi-field rules in `Model.clean()` called by the service via `full_clean()` (never inside `save()`); single-row invariants as `models.CheckConstraint`/`UniqueConstraint` in `Meta.constraints`; cross-relation validation in the service.

Never override `Model.save()` with business logic — bypassed by `bulk_create`, `bulk_update`, `update()`, and raw SQL, so any invariant there is unenforced on bulk paths.

**Detection:**
- `grep -rn "def save(" --include=models.py` — audit every `save()` override for business logic/side effects.
- `grep -rn "objects\." --include=views.py --include=serializers.py` — ORM calls in views/serializers indicate missing service/selector/manager layer.
- `grep -rn "send_mail\|requests\." --include=models.py` — side effects inside models.
Examples: examples/architecture--fat-models-vs-service-layer.md (§N = Nth rule above)

## ORM layering

Reusable chainable filters go on a `models.QuerySet` subclass, exposed via `CustomQuerySet.as_manager()` when only queryset methods are needed, or `Manager.from_queryset(CustomQuerySet)` when manager-only methods (alternate constructors, aggregates that don't chain) are also required.

Named queryset methods encode domain vocabulary: `Article.objects.published().by_author(a)`. Raw `.filter(status='published', ...)` chains repeated across the codebase are a defect (drift risk: one call site forgets a condition).

Always declare `objects` FIRST on the model — the first declared manager becomes `_default_manager`, used by admin, dumpdata, and related descriptors' defaults. A filtered manager declared first silently hides rows everywhere.

Related-object traversal uses `Model._base_manager`, NOT the default manager — a filtered default manager does not protect related access. Only set `Meta.base_manager_name` if you fully understand that related objects may then become unreachable.

Soft-delete via a filtered default manager: `.objects` excludes deleted rows but related descriptors, admin raw lookups, and `.filter(fk__in=...)` joins still see them. Prefer an explicit `.active()` queryset method over a filtered default manager.

Queryset construction lives in the manager/queryset or selector layer. Serializer methods that lazily traverse relations are the canonical N+1 source — selectors own `select_related`/`prefetch_related` for their exact serialization shape.

**Detection:**
- `grep -rn "objects = " --include=models.py` — verify manager declaration order and spot filtered default managers.
- `grep -rn "\.filter(" --include=views.py --include=serializers.py | sort | uniq -c | sort -rn` — repeated identical filter chains that should be queryset methods.
- `grep -rn "base_manager_name"` — every use requires justification.
Examples: examples/architecture--orm-layering.md (§N = Nth rule above)

## Settings & secrets

Settings are a package, not a file: `settings/base.py` (everything safe to commit), `settings/production.py`, `settings/development.py`, `settings/test.py` — each starting with `from .base import *` and overriding only deltas.

All environment-varying values (`DEBUG`, `DATABASE_URL`, `SECRET_KEY`, `ALLOWED_HOSTS`, cache URLs, API keys) come from the process environment (12-factor), read via `django-environ` (`env.db()`, `env.cache()`, `env.bool('DEBUG', default=False)`) — never hardcoded per-file forks.

Secrets NEVER in VCS, never in settings defaults. Production secret resolution goes through a secret manager (AWS Secrets Manager/Vault) with env-var fallback only for local dev; a missing production secret must fail at boot, not fall back silently.

CI must run `python manage.py check --deploy --settings=<prod settings>` — catches `DEBUG=True`, missing `SECURE_HSTS`, weak `SECRET_KEY`, `ALLOWED_HOSTS=[]`.

Never branch on `if settings.DEBUG` for behavioral logic and never import settings values at module import into constants (breaks `override_settings` in tests) — read settings lazily at call time.

Test settings must pin fast hashers (`MD5PasswordHasher`), in-memory email backend, and eager/dummy external clients, and must be a committed file.

**Detection:**
- `grep -rn "SECRET_KEY\s*=\s*['\"]" settings/` — literal secrets in code.
- `grep -rn "os.environ\[" --include=*.py | grep -v settings/` — env reads scattered outside the settings package.
- `python manage.py diffsettings --settings=app.settings.production` — audit what actually differs from Django defaults.
Examples: examples/architecture--settings-secrets.md (§N = Nth rule above)

## DRF layering & versioning

Views/ViewSets orchestrate only: parse+validate input, call selector/service, serialize output, map exceptions to status codes. Any `.filter()`/`annotate()`/business branch in a view method is a layering violation.

**Serializers:** validate shape and types; do not perform writes with side effects. HackSoft style: nested `InputSerializer`/`OutputSerializer` per API, prefer `serializers.Serializer` over `ModelSerializer` for inputs, avoid reusing one serializer across many endpoints (hidden coupling). Conventional DRF style: `perform_create`/`perform_update` call the service; `serializer.create`/`update` stay thin.

Query parameters validated through a `FilterSerializer` or `django-filter` `FilterSet` — never `request.query_params.get()` with manual casting in the view.

**Versioning:** pick ONE scheme project-wide. `URLPathVersioning` (`/api/v1/...`) is cache/CDN-friendly and explicit; `NamespaceVersioning` scales it with `reverse()` namespaces; `AcceptHeaderVersioning` is cache-hostile (proxies key on URL). For public APIs behind CDNs, default to URL-path or namespace versioning.

Version bumps only on breaking changes (field removal/rename, semantic change); additive fields do NOT get a new version. Branch on `request.version` to select the serializer, not to fork business logic.

Custom `EXCEPTION_HANDLER` maps `django.core.exceptions.ValidationError` to DRF `ValidationError` and application errors to a fixed shape `{"message": ..., "extra": {...}}`.

**Detection:**
- `grep -rn "fields = '__all__'\|fields = \"__all__\"" --include=serializers.py`
- `grep -rn "SerializerMethodField" --include=serializers.py` — audit each for per-row queries.
- `grep -rn "query_params.get" --include=views.py` — unvalidated filter params.
- Assert query counts per endpoint: `pytest-django django_assert_num_queries` or `TestCase.assertNumQueries`.
Examples: examples/architecture--drf-layering-versioning.md (§N = Nth rule above)

## Background work

Every task enqueue that depends on DB state written in the current transaction MUST use `transaction.on_commit(lambda: task.delay(pk))`. A bare `.delay()` inside `atomic()`/`ATOMIC_REQUESTS` races the worker against the commit → `DoesNotExist`. Exact semantics: callbacks run after the outermost commit only, are discarded on rollback, run immediately if no transaction is open, and error if autocommit is off outside `atomic`.

Pass `robust=True` for independent `on_commit` callbacks (errors logged to `django.db.backends.base`). `on_commit` is best-effort, NOT transactional — for billing/ledger events use the transactional outbox: write the event row in the same transaction as the business data; a relay publishes it. Outbox gives at-least-once; consumers must be idempotent.

Pass primary keys and scalar identifiers as task arguments, never model instances or querysets (stale-state and serialization hazards); the task re-fetches fresh state.

Every task touching persistent state or external systems must be idempotent: natural-key `get_or_create`, state-machine guards, or an idempotency-key table. Mandatory once `acks_late=True` is set (worker crash mid-task = redelivery).

**Retry discipline:** `autoretry_for=(RequestException, OperationalError, ...)` with `retry_backoff=True`, `retry_jitter=True`, and a finite `max_retries`. A task with unbounded retries or blanket `autoretry_for=(Exception,)` is a defect. Define an on-failure path (dead-letter handling/failure service) when retries exhaust.

**Queue routing:** separate queues for realtime/user-facing, default, and heavy/batch work with dedicated workers (`task_routes` + `worker -Q`). A single shared queue lets bulk jobs starve user-facing tasks. Set both `soft_time_limit` and `time_limit` on every task.

Tasks are thin interfaces: fetch data, call the service, handle retry. Business logic lives in the service, testable without a broker. Use `TestCase.captureOnCommitCallbacks(execute=True)` — `on_commit` never fires in `TestCase` (never runs inside the rolled-back test transaction).

**Pitfalls:** `CELERY_TASK_ALWAYS_EAGER=True` in tests executes the task inline INSIDE the open transaction — hides the exact race `on_commit` prevents. `acks_late` default is `False`: OOM-kill drops the task; with `acks_late=True` the same crash duplicates it — choose and design idempotency accordingly.

**Detection:**
- `grep -rn "\.delay(\|\.apply_async(" --include=*.py | grep -v on_commit` — every hit inside a service/view using atomic transactions needs justification.
- `grep -rn "acks_late\|autoretry_for\|retry_backoff\|max_retries"` — audit task decorators for the full retry/ack contract.
- `grep -rn "ALWAYS_EAGER" settings/` — flag eager-mode test suites that never exercise `on_commit` ordering.
Examples: examples/architecture--background-work.md (§N = Nth rule above)

## Modular monolith vs microservices

Default answer at scale is modular monolith: bounded-context apps with enforced import boundaries, one deployable, one database with clear table ownership. Extract a service only when a module has (a) independent scaling profile (e.g. CPU-bound media processing), (b) independent deploy cadence blocking others, (c) a hard technology mismatch, or (d) a separate team with a stable API contract. Team pain alone ("the codebase is big") is NOT a criterion.

Module boundaries are only real if enforced by tooling: `import-linter` with `layers` contracts (higher layers may import lower, never reverse), `forbidden` contracts, and `independence` contracts (sibling domains don't import each other), running in CI. Unenforced boundaries decay in months.

Each module exposes a public interface (`services.py`/`selectors.py` or explicit `api.py`/`public.py`); other modules import ONLY that surface, never another module's models, serializers, or internals.

Cross-module writes go through the owning module's service, never by importing the other module's Model and calling `.objects.create()` — table ownership is per-module even inside one database.

Before any extraction: the candidate module must already run in-process with (1) zero inbound imports of its internals, (2) communication via its public API or events, (3) no cross-module JOINs in its queries. If it can't achieve that inside the monolith, it will fail harder as a network service (distributed monolith).

Do not share the Django ORM models package between separately deployed services — it couples schemas and deploys; extracted services get their own schema and contract-based APIs.

**Pitfall:** cross-module FK constraints make later extraction a schema surgery. Where a future split is plausible, use `IntegerField`/UUID reference + service-level integrity instead of a hard FK (tradeoff must be explicit). Signals as the inter-module bus hide the dependency graph — import-linter cannot see a receiver in module B mutating module A's data.

**Detection:**
- `lint-imports` in CI.
- `grep -rn "from <other_module>.models import"` — cross-module model imports bypassing public APIs.
- Query logs / `pg_stat_statements` for JOINs across module-owned tables.
Examples: examples/architecture--modular-monolith-vs-microservices.md (§N = Nth rule above)

## Multitenancy

Three options with hard criteria: (1) **shared schema + tenant FK** — many small tenants, uniform schema, cheapest ops, highest leak risk; (2) **schema-per-tenant** (`django-tenants`, PostgreSQL schemas + `search_path` switching per request via subdomain/header) — fewer, higher-value tenants needing isolation; (3) **database-per-tenant** — single large enterprise contracts/regulatory isolation. Different schema shapes per tenant force (2) or (3).

**Shared-schema discipline:** every tenant-owned table carries an indexed tenant FK; every unique constraint is `UniqueConstraint(fields=['tenant', ...])` (global unique on a tenant-scoped value is a cross-tenant collision bug); every query path tenant-filtered at ONE chokepoint (a `TenantQuerySet.for_tenant(t)` manager method or middleware-scoped manager), never ad-hoc `.filter(tenant=...)` per view — one forgotten filter equals a data breach.

**Defense in depth:** PostgreSQL Row-Level Security (`CREATE POLICY ... USING (tenant_id = current_setting('app.tenant_id')::int)`) with the app connecting as a non-`BYPASSRLS` role, so an ORM-layer miss cannot leak rows.

**Schema-per-tenant scaling limits:** migrations run once PER schema (500 tenants = 500 migrate runs; 45+ minute deploys reported); `pg_catalog` bloat degrades planning at thousands of tenants. `django-tenants` is effectively PostgreSQL-only.

Tenant resolution happens once per request (middleware from subdomain/header/JWT claim); services and selectors take the tenant explicitly as an argument. Cache keys, Celery task args, file storage paths, and search indexes must all embed the tenant identifier — cross-tenant leaks happen off the ORM path (cached queryset served to another tenant) as often as on it.

**django-tenants + Celery pitfall:** the worker does not inherit the request's schema; every task must re-activate the tenant schema from an explicit argument (`tenant_schema_name`) or use tenant-aware task base classes.

**Detection:**
- `grep -rn "class Meta" -A5 --include=models.py | grep -B2 unique` — audit uniques for missing tenant scope.
- Test: create two tenants, run every list endpoint as tenant A, assert zero tenant-B rows.
- `SELECT relname, relrowsecurity FROM pg_class WHERE relrowsecurity = false AND relname IN (<tenant tables>);`
Examples: examples/architecture--multitenancy.md (§N = Nth rule above)

## Zero-downtime schema evolution

During every deploy, old code and new code run against the same database simultaneously (rolling deploy/canary). Every migration must be compatible with the CURRENTLY DEPLOYED code, and every code release must be compatible with the CURRENT schema. Migrations deploy before or independently of code, never atomically-with.

**Expand–contract (three separate deploys):** (1) additive schema change (new nullable column/new table) with new code writing both shapes; (2) backfill data + switch reads to the new shape; (3) remove the old column/table only after zero code references it in any running version.

**Column removal protocol:** ship code that stops referencing the field, and remove the model field BEFORE the `RemoveField` migration deploys (Django SELECTs all model fields by default — old code + dropped column = 500s on every query).

**Column rename is forbidden as a single step:** add-new + dual-write + backfill + switch-reads + drop-old. Same for type changes.

**NOT NULL on existing tables:** add as nullable (or with a DB default on PG 11+, which is metadata-only), backfill in batches, then `SET NOT NULL` separately. On PG 12+: add `CHECK ... NOT VALID`, `VALIDATE`, then `SET NOT NULL` to avoid the full-table scan lock.

**CI gates:** `python manage.py makemigrations --check --dry-run` (no unmigrated model drift) and a linter (`django-migration-linter` or `django-pg-zero-downtime-migrations` backend) that rejects unsafe operations (non-concurrent index creation on big tables, NOT NULL without default strategy, column drops not preceded by code release).

**Data migrations (RunPython):** batched (iterator + bounded UPDATEs, never one giant UPDATE holding row locks), idempotent/resumable, separated from schema migrations. Long backfills belong in management commands run outside deploy, with the migration only enforcing the final constraint.

Migrations must never import application code — use `apps.get_model('app', 'Model')` historical models only; importing real models couples the migration to future code and breaks replays.

**Django specifics:** `CREATE INDEX CONCURRENTLY` requires `atomic = False` on the Migration class and `AddIndexConcurrently` (`django.contrib.postgres.operations`). A migration that both alters schema and backfills data in one transaction holds DDL locks for the whole backfill duration — queue pile-up behind an ACCESS EXCLUSIVE lock takes the site down even if the DDL itself is fast.

**Detection:**
- `python manage.py makemigrations --check --dry-run` in CI.
- `python manage.py sqlmigrate <app> <migration>` — review actual SQL and lock levels before approving any migration on a large table.
- `python manage.py lintmigrations` (`django-migration-linter`) flags backward-incompatible operations.
- `grep -rn "RemoveField\|RenameField\|AlterField" <new migrations in PR>` — every hit requires an expand/contract deploy plan in the PR description.
Examples: examples/architecture--zero-downtime-schema-evolution.md (§N = Nth rule above)

## Async boundaries

The sync ORM API is async-unsafe: calling it from a thread with a running event loop raises `SynchronousOnlyOperation`. In async views use the `a`-prefixed APIs (`afirst`, `aget`, `acreate`, `aupdate`, `adelete`, `async for` on querysets, `acount`, `aexists`) or wrap sync code with `asgiref.sync.sync_to_async`.

`sync_to_async` defaults to `thread_sensitive=True` — all such wrapped calls serialize onto ONE shared thread (DB connections are thread-affine). This is the safe default, but means async code full of `thread_sensitive` wrappers executes sequentially. `thread_sensitive=False` gets a fresh thread but the DB connection must be opened AND closed in that same call — never pass connection/cursor objects across `sync_to_async` boundaries.

Adopt async only where the view is I/O-fan-out-bound (multiple concurrent external HTTP calls, streaming, long-poll). Async gives concurrency per worker, not per-request speed; a CRUD view gains nothing.

Keep the middleware chain uniformly async-capable before claiming async benefits, and serve async code under ASGI (uvicorn/daphne/hypercorn), not WSGI.

Never call `asyncio.run()` or `loop.run_until_complete()` inside request handling; to call async from sync use `async_to_sync`. Blocking calls (`time.sleep`, `requests`, sync ORM) inside an `async def` freeze the whole event loop for every in-flight request on that worker.

Signals, model save/delete, and most third-party libs are sync — an async view triggering them pays `sync_to_async` costs invisibly; audit the full call chain.

**Pitfall:** `asgiref.sync.sync_to_async` thread-safety checks trip when passing ORM objects whose lazy attributes will query in the async context — evaluate/`select_related` BEFORE crossing the boundary. `CONN_MAX_AGE>0` with long-lived async servers can leak/starve connections without connection-pool awareness (use a real pooler).

**Detection:**
- `grep -rn "sync_to_async\|async_to_sync" --include=*.py` — audit every boundary crossing for `thread_sensitive` choice and connection handling.
- `grep -rn "async def" --include=views.py` then trace each for sync ORM calls (`objects.` without `a`-prefix).
- `grep -rn "time.sleep\|requests\."` in any `async def` — event-loop blockers.
Examples: examples/architecture--async-boundaries.md (§N = Nth rule above)

## Caching tiers

Cache in tiers by data shape: (1) per-object/computed values via the low-level API (`cache.get`/`set`/`get_or_set`/`delete`, `cache.get_many`/`set_many`); (2) template fragments via `{% cache timeout key vary_args %}` with `make_template_fragment_key` for invalidation; (3) per-view via `@cache_page` ONLY for anonymous, non-personalized responses; (4) in-process per-instance memoization via `functools.cached_property` (request lifetime); (5) CDN/HTTP layer via `Cache-Control`/`Vary` headers.

Every cache key must embed: an explicit version segment (bump to mass-invalidate on schema/serializer change), the tenant/user scope where applicable, and all parameters that change the value. Key construction lives in ONE function per cached concept, never inline f-strings at call sites.

Every cache entry has a TTL. "Cache forever + invalidate on write" is only acceptable when every write path funnels through a single service that performs the invalidation.

`@cache_page` on authenticated/personalized views is a data-leak bug (user A's page served to user B) unless keyed by `Vary: Cookie` — verify explicitly; prefer low-level caching of the expensive sub-computation instead.

Protect hot keys from stampede: use `cache.get_or_set`, a lock/sentinel key, or probabilistic early refresh. `LocMemCache` is per-process: on multi-worker deployments it silently gives per-worker inconsistency — production shared cache is Redis/Memcached.

Do not cache `QuerySet` objects; cache the rendered/serialized result or a list of PKs — pickled querysets embed stale query graphs.

**Detection:**
- `grep -rn "@cache_page"` — verify each decorated view is anonymous-safe or Vary-keyed.
- `grep -rn "cache.set(\|cache.get(" | grep -v "version="` — keys without explicit versioning/scoping convention.
- `redis-cli --bigkeys` and `MONITOR` sampling to find unversioned or unbounded key families.
Examples: examples/architecture--caching-tiers.md (§N = Nth rule above)

## Testing architecture

**Test pyramid (Django-adjusted):** bulk of tests are service/selector/manager tests that DO hit the database (mocking the ORM tests nothing); a thin layer of API tests per endpoint (auth, status codes, contract shape); very few browser/E2E flows. Mock only external boundaries (HTTP, Celery enqueue, email, clock).

**Test data:** `factory_boy` factories, not JSON fixtures (fixtures rot with every schema change, load slowly). One `factories.py` per app, mirroring models. Factory discipline: create the MINIMAL valid object; avoid `post_generation` hooks that build deep graphs by default; use trait/params for variants. Never call factories at module import time.

**Query-count regressions are test failures:** every list endpoint and every serializer with relations gets an `assertNumQueries(N)` or `django_assert_num_queries` assertion, so an added N+1 fails CI instead of shipping.

`TestCase` wraps each test in a rolled-back transaction: `on_commit` callbacks never run — use `TestCase.captureOnCommitCallbacks(execute=True)`. Code using real commits or `LISTEN/NOTIFY` needs `TransactionTestCase` (flushes DB, much slower — keep rare and explicit).

Structure mirrors source: `app/tests/test_services.py`, `test_selectors.py`, `test_apis.py`, `test_models.py`. Each test asserts one behavior.

**Speed budget:** `PASSWORD_HASHERS=['django.contrib.auth.hashers.MD5PasswordHasher']` in test settings, `--keepdb`/`pytest --reuse-db`, `setUpTestData` over `setUp` for shared read-only objects, `manage.py test --parallel`/`pytest-xdist`.

**Pitfalls:** `CELERY_TASK_ALWAYS_EAGER` + `TestCase` hides the delay-before-commit race entirely. `setUpTestData` objects shared across test methods — mutating them leaks state. `factory.Faker` with unconstrained values makes flaky tests on unique-constraint collisions — use sequences for unique fields.

**Detection:**
- `grep -rn "fixtures = \[" --include=test*.py` — legacy JSON fixtures to migrate to factories.
- `grep -rn "assertNumQueries\|django_assert_num_queries" | wc -l` vs number of list endpoints — coverage gap metric.
- `grep -rn "mock.patch.*objects"` — ORM mocking antipattern.
Examples: examples/architecture--testing-architecture.md (§N = Nth rule above)

## Observability

Structured JSON logs with stable keys: `django-structlog` (or `structlog` + custom middleware) binds `request_id`, `user_id`, and `tenant_id` to every log line via `RequestMiddleware`. A `request_id` is generated (or honored from `X-Request-ID`) at the edge and propagated into Celery task headers so a user action is traceable across web → broker → worker.

**Slow-query visibility layered:** (a) PostgreSQL `log_min_duration_statement` (e.g. 250ms) + `auto_explain.log_min_duration` for plans of slow statements; (b) `pg_stat_statements` as the aggregate source of truth for top `total_exec_time` queries; (c) app-side, `django.db.backends` logger at `DEBUG` for development only — never enabled globally in prod (volume).

**APM integration points are fixed, not ad hoc:** middleware (request span), database instrumentation (per-query spans with SQL), cache spans, Celery task spans, and outbound HTTP — via OpenTelemetry Django/Celery instrumentation or vendor agent (Datadog `ddtrace`, Sentry performance). Trace IDs must appear in structured logs (shared field) so logs and traces join.

Every Celery task logs start/end/duration/`task_id` with the originating `request_id`; queue depth and task latency (`started_at - enqueued_at`) are exported metrics with alerts.

Error tracking (Sentry or equivalent) captures unhandled exceptions with request context and release tag; a custom DRF exception handler must re-raise/report non-4xx errors, not swallow them.

Define per-endpoint SLO metrics (p95 latency, error rate) tagged by view name — "the API is slow" must decompose to a named view and a named query.

**Pitfalls:** logging inside hot loops or logging full serialized payloads turns observability into the performance problem — log IDs and counts, not bodies. `request_id` middleware placed after authentication loses the ID on auth failures — it must be first/outermost in `MIDDLEWARE`.

**Detection:**
- `SELECT query, calls, total_exec_time, mean_exec_time FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 20;`
- `SHOW log_min_duration_statement;` and verify `auto_explain` in `shared_preload_libraries`.
- `grep -rn "print(" --include=*.py api/` — print-debugging that bypasses structured logging.
- `grep -rn "logging.getLogger" | grep -v "__name__"` — non-hierarchical logger names that break per-module log routing.
Examples: examples/architecture--observability.md (§N = Nth rule above)

## Read replicas & routers

**Django router pattern:** `DATABASES` defines `'default'` (primary) + replica aliases. A router class implementing `db_for_read`/`db_for_write`/`allow_relation`/`allow_migrate` is listed in `DATABASE_ROUTERS`. Baseline: writes → `default`, reads → round-robin replicas (`django-multidb-router` `ReplicaRouter` or `django-database-routing` `PrimaryReplicaRouter`). `allow_migrate` must return `False` for replica aliases so `migrate` never targets them.

**Read-your-writes is a design requirement, not a tuning knob.** Physical replication gives NO lower bound on staleness — commit-to-replay is asynchronous, so "read the replica right after `save()`" fails even at single-digit-millisecond lag, and fails worse during WAL bursts. Reject routers that unconditionally return the replica for all reads.

**Write-pinning:** after any write, pin that user/session to the primary for a bounded window. Reference implementation `django-multidb-router`: `PinningRouterMiddleware` sets cookie `multidb_pin_writes` on any non-GET/TRACE/HEAD/OPTIONS request; pinned requests read the primary for `MULTIDB_PINNING_SECONDS` (default 15s); `@db_write` marks read-method views that write; `use_primary_db` is the context-manager/decorator escape hatch. Size the pinning window from MEASURED p99 replay lag plus headroom. Cookie-based pinning only covers the same browser — a write user A must immediately see from user B (shared workspace) is NOT protected; replica reads for shared-visibility data need a staleness budget agreed with product.

**Any read inside `transaction.atomic()` that will be written against MUST run on the primary** — `SELECT` on replica then `UPDATE` on primary is a consistency bug. `select_for_update()` and any locking read is meaningless on a replica and errors on hot standby — always primary.

**Celery + replica — on_commit is necessary but NOT sufficient.** `transaction.on_commit(lambda: task.delay(...))` only guarantees the task is enqueued after the primary's commit; it guarantees NOTHING about replica replay. A Celery worker whose queries route to a replica can read pre-commit state — enqueue-to-execute latency can be shorter than replay lag, especially during WAL bursts. Default rule: Celery task code reads the PRIMARY (writer alias) unless explicitly declared staleness-tolerant. If a task MUST read a replica and needs the triggering write: (a) gate on LSN — capture `SELECT pg_current_wal_lsn()` at enqueue; in the worker poll `SELECT pg_last_wal_replay_lsn()` on the replica until `pg_wal_lsn_diff >= 0`; or (b) make the task idempotent and retry with countdown when the expected row/state is missing (treat 'not found' as 'not replayed yet', bounded retries); or (c) pass the full payload in the task message so the task does not re-read at all. Beat-scheduled/nightly aggregate jobs on replicas must handle `SQLSTATE 40001` recovery-conflict cancellation (retry once) AND respect the `max_standby_streaming_delay` budget.

**synchronous_commit spectrum:** `off`/`local` (no replication wait) → `remote_write` (standby has written, not fsynced) → `on` (standby has flushed to disk; durability, still stale reads) → `remote_apply` (standby has applied; queries on that standby now see the committed transaction = physical read-your-writes). `remote_apply` requires `synchronous_standby_names` to be configured; empty `synchronous_standby_names` silently makes every level behave asynchronously. `synchronous_commit` is settable per-transaction — surgical use: `SET LOCAL synchronous_commit = remote_apply` inside only transactions whose writes must be immediately visible on replicas; every other commit stays fast. Cost: every `remote_apply` commit waits for the SLOWEST required standby's replay; a lagged standby transfers its lag directly into primary write latency. If a synchronous standby disappears, commits HANG — pair with standby-count monitoring and a documented degrade procedure before recommending it.

**Only route to replicas queries that tolerate staleness** (feeds, search, analytics, list pages); user-owned detail pages right after mutation flows stay pinned. Document per-endpoint staleness tolerance as part of API design.

**Lag-throttled backfill design:** every batched backfill/data migration MUST check replica replay lag between batches and pause when it exceeds a byte threshold. Gate run on the primary after each batch:
```sql
SELECT COALESCE(max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)), 0)
FROM pg_stat_replication;
```
Sleep-and-recheck while it exceeds ~100MB instead of firing the next batch. Batch by primary-key ranges in physical order (`WHERE id BETWEEN x AND y`) — ordered batches minimize full-page images versus random-order updates. Never wrap the whole backfill in one transaction. In Django: management commands or Celery tasks doing `.filter(...).update(...)` over millions of rows must expose `batch_size`, `sleep_between_batches`, and a lag-gate; reviewers reject backfills lacking all three.

**Monitoring gate — refuse to approve replica-read code unless ALL of these exist:** (1) byte-lag alert per standby from `pg_stat_replication` (warn >100MB avg over an hour, critical >1024MB); (2) time-lag alert with idle-primary guard on the standby (replay_lag >30s warn on async replicas); (3) alert on `pg_stat_database_conflicts` — any non-zero growth rate is actionable; (4) slot audit alert (inactive slot or retained WAL >1GB, `wal_status != 'reserved'`); (5) replication-DOWN alert on `pg_stat_replication` row count. Averaged lag metrics hide bursts — keep a max-over-window series alongside the average.

**Additional reviewer-gate requirements:** require a 40001 retry policy (retry once, then fall back to primary or fail loudly) for ALL standby-executed statements — 'canceling statement due to conflict with recovery' shares `SQLSTATE 40001` with serialization failures, so one handler serves both. Require maintenance runbooks (index builds, `pg_repack`, backfills) to include a replica-lag watch step and an abort threshold — any DDL/vacuum advice must always name its replication cost. For any new standby, require an explicit role declaration in config review: HA standby (low `max_standby_streaming_delay`, no feedback) vs reporting standby (feedback on OR delay -1) — a standby serving both roles is an architecture defect, not a tuning problem.

**Detection:**
- `grep -rn "DATABASE_ROUTERS" settings/` — confirm router exists before adding a replica alias.
- `rg -n 'DATABASE_ROUTERS|db_for_read|db_for_write' settings/ app/`
- `rg -n "\.using\(" api/` — flag any `.using('<replica-alias>')` within a function that also calls `.save()`/`.create()`/`.update()`/`bulk_create`.
- `rg -n 'PinningRouterMiddleware|MULTIDB_PINNING_SECONDS|use_primary_db|db_write'` — verify pinning middleware present when a replica alias exists.
- `rg -n 'on_commit' api/` and cross-reference each enqueued task's queries against the router/alias they use.
- `grep -rn "select_for_update"` — verify each is on primary-routed code paths.
- `SELECT application_name, pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS bytes, replay_lag FROM pg_stat_replication;`

For replication DIAGNOSIS (measuring lag, standby-side queries, conflict taxonomy, `hot_standby_feedback` bloat, WAL bursts, slot management, Aurora vs RDS differences), see the runbooks KB file.
Examples: examples/architecture--read-replicas-routers.md (§N = Nth rule above)

## Signals as architecture

Signals (`post_save`/`pre_save`/`m2m_changed`) are for decoupled cross-cutting concerns across app boundaries you don't own — NEVER for core business logic in your own module. Business flow via signals is untraceable: reading the service tells you nothing about what actually happens.

A signal receiver must be: registered in `AppConfig.ready()` with `dispatch_uid` (prevents double-registration under repeated imports), idempotent, fast, and side-effect-deferred (heavy work → `on_commit` + Celery, never inline in the receiver).

`post_save` receivers do NOT fire on `queryset.update()`, `bulk_create` (pre-Django-5.0 semantics vary), or raw SQL — any invariant enforced only in a signal is unenforced on bulk paths. Move invariants to DB constraints or the single-entry service.

An exception in a signal receiver propagates into the caller's transaction and rolls back the save — receivers touching external systems must catch/route errors deliberately.

When reviewing: every receiver must answer "why is this not a direct call in the service?" Acceptable answers are dependency-direction (lower layer can't import higher) or third-party model ownership. Signals as the inter-module bus are invisible to `import-linter` — a receiver in module B mutating module A's data does not appear in the import graph.

**Pitfalls:** signal chains (receiver saves a model that fires another receiver) create hidden recursion and ordering dependence that only reproduces in production data shapes. Receivers registered at module import (not `ready()`) silently don't fire when the import path isn't loaded in a given entrypoint (celery worker vs web).

**Detection:**
- `grep -rn "@receiver\|post_save.connect\|pre_save.connect" --include=*.py` — inventory all receivers; each needs a documented justification.
- `grep -rn "dispatch_uid"` — receivers without it are double-registration candidates.
Examples: examples/architecture--signals-as-architecture.md (§N = Nth rule above)
