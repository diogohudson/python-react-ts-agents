# djg-30yr knowledge base — Django ORM & code correctness/performance
Part of the djg-30yr agent. Read IN FULL at every dispatch, together with the other six KB files. Rules are mandatory unless the project's own conventions override them.

## The N+1 catalog

Every ForeignKey/OneToOne traversal on objects from a multi-row queryset MUST be covered by `select_related('fk', 'fk__nested')` (SQL JOIN, one query); every reverse-FK/M2M/GenericRelation access MUST be covered by `prefetch_related` (one extra query per level, joined in Python via IN). `select_related()` with no args follows ALL non-null FKs — unbounded join width; always name relations explicitly.

Never access `obj.related_set.all()`, `obj.m2m.all()`, or `obj.fk` inside a for-loop, list comprehension, template `{% for %}`, serializer, or `__str__` unless the enclosing queryset declared the matching eager load.

When only the FK id is needed, read `obj.blog_id` (no query), never `obj.blog.id` (fetches the whole related row).

Model properties/methods that touch relations (e.g. `def full_label(self): return self.category.name`) are hidden N+1 generators — any list view calling them needs the relation eagerly loaded, or the value computed via `annotate()` instead of a Python property.

For code receiving already-fetched instances, use `django.db.models.prefetch_related_objects(instances, 'relation')` instead of per-instance access.

A `__str__` that touches a relation fires a query every place the object is stringified: admin changelists, FK `<select>` widgets, logs, error pages. Keep `__str__` to local fields only.

In templates, cache repeated queryset access with `{% with members=group.members.all %}` — each `{{ group.members.all }}` outside `with` is a fresh query (callable attributes are never cached; plain attribute access like `entry.blog` is cached on the instance).

`cached_property` memoizes per instance; it does not eliminate the first query per instance across a list — not a substitute for prefetch/annotate.

With string-based `prefetch_related('toppings')`, only `.all()` (and `.count()`/`.exists()` that consult the populated `_result_cache`) use the cache; any `.filter()`/`.exclude()`/`.order_by()`/`.values()` on the related manager silently issues a brand-new query per object — the N+1 comes back with the prefetch still in place.

**Prefetch(queryset=..., to_attr=...) correctness**: any time you need a FILTERED or RE-ORDERED subset of a relation per parent object, use `Prefetch('relation', queryset=Child.objects.filter(...), to_attr='attr_name')` and read `parent.attr_name` — never call `parent.relation.filter(...)` after a plain prefetch (bypasses the cache, N+1). `to_attr` is mandatory for filtered prefetches: Django docs mark a filtered `Prefetch` WITHOUT `to_attr` as "not recommended" — accessing `.all()` afterwards is ambiguous and may hit the DB, and code elsewhere expecting `.all()` to be complete silently sees a subset; with `to_attr` the result is a plain list stored on the instance.

Inside a `Prefetch` queryset, chain `select_related` for the children's own FKs — `Prefetch('comments', queryset=Comment.objects.select_related('author'))` — otherwise you fix one level and create N+1 one level down. Nested prefetch uses double-underscore paths (`'pizzas__toppings'` = 3 queries total); a plain string traversing a relation must come after (not before) a `Prefetch` that redefines that relation, and you cannot reference a `to_attr` name in a later lookup path. Prefetch on the wrong level is a bug class: prefetching `'children'` on the outer queryset does not help code that iterates `parent.children` then `children[i].grandchildren` — every traversed level needs its own prefetch path.

Two `Prefetch` objects for the same relation without distinct `to_attr` raise `ValueError` ("lookup was already seen with a different queryset"). Sliced `Prefetch` querysets are supported in `prefetch_related()` since Django 4.2; on pre-4.2 versions use a Subquery/window-function pattern for per-parent top-N. You cannot filter or chain onto an already-sliced queryset.

Detection:
```
grep -rnE 'for .+ in .+:' -A5 --include='*.py' app/ | grep -E '\.(all|filter|get|count|exists)\('
grep -rnE 'def __str__' -A3 --include='*.py' models*.py | grep -E 'self\.[a-z_]+\.'
with self.assertNumQueries(N): self.client.get(url)  # pin exact count
from django.db import connection, reset_queries; reset_queries(); <code>; print(len(connection.queries))
str(qs.query) and qs.explain(analyze=True)
```
Examples: examples/orm-code--the-n-1-catalog.md (§N = Nth rule above)

## DRF N+1s and serializer cost

Every nested serializer, `source='fk.field'` traversal, `StringRelatedField`, `SlugRelatedField`, and `SerializerMethodField` that touches relations MUST be backed by `select_related`/`prefetch_related` on `get_queryset()`. Convention: a static `setup_eager_loading(cls, queryset)` on the serializer so the eager-loading spec lives next to the fields that need it. In `SerializerMethodField` bodies, never call `obj.relation.filter(...)` — pass the filtered set via `Prefetch(to_attr=...)` and read `getattr(obj, 'attr_name')` in the method.

`source='author.name'` on a `CharField` traverses the FK per object — requires `select_related('author')` exactly like a nested serializer.

`depth=N` on `ModelSerializer` auto-builds nested serializers with zero eager loading — an N+1 factory; ban it in reviews.

A paginated response hides the N+1 size: 25 items × 3 relations = 76 queries looks fine in dev with 5 rows; `assertNumQueries` with realistic fixture counts (≥3 parents, ≥2 children each) is the only reliable guard because prefetch bugs only multiply when N>1.

`PrimaryKeyRelatedField(queryset=...)` on writable serializers evaluates the queryset for validation — fine — but `RelatedField` choices rendered in the browsable API iterate the ENTIRE related table; use HTML cutoffs or disable the browsable API in prod. For read-heavy list endpoints, prefer `.values()` + plain `Serializer` over `ModelSerializer` when profiling shows serializer CPU dominating — `ModelSerializer` measured ~2.56 ms/object vs 0.0068 ms for a plain function (~377×, Haki Benita's benchmark).

When the list queryset carries annotations/joins only needed for the page body, the pagination COUNT wraps the whole annotated query — override the paginator's count to run against the un-annotated base queryset.

Detection:
```
grep -rn 'SerializerMethodField' --include='*.py' -A6 | grep -E '\.(all|filter|get|count|exists)\('
grep -rn 'depth =' --include='serializers*.py'
grep -rnE 'source="[a-z_]+\.' --include='*.py'
```
Examples: examples/orm-code--drf-n-1s-and-serializer-cost.md (§N = Nth rule above)

## Admin query bombs

Every `ModelAdmin` whose `list_display` or `__str__` touches a FK MUST set `list_select_related = ('fk1', 'fk2')` or override `get_queryset()` with `select_related`/`prefetch_related`.

Every FK/M2M on admin forms pointing at a large table MUST be in `raw_id_fields` or `autocomplete_fields` — the default `ModelChoiceField` renders a `<select>` containing EVERY row of the related table (and stringifies each via `__str__`, which may itself N+1).

FK fields in `list_filter` render a sidebar listing all related objects — use `admin.RelatedOnlyFieldListFilter` or an autocomplete filter for big relations.

Set `show_full_result_count = False` on large-table `ModelAdmin`s: by default a filtered changelist runs a SECOND unfiltered `COUNT(*)` just to render "x of y total".

Inlines execute their own queryset per request; give `InlineModelAdmin.get_queryset` the same `select_related` treatment; `date_hierarchy` adds aggregate date queries on the full table — drop it on huge tables.

Admin is where `__str__`-based N+1 detonates invisibly: a 100-row changelist with 2 FK columns = 201 queries; `list_editable` + FK columns renders a form per row — every row re-renders FK choice widgets unless raw_id/autocomplete is set.

Detection:
```
grep -rn 'list_display' --include='admin*.py' -B2 -A8 | grep -vc 'list_select_related'
grep -rLn 'raw_id_fields\|autocomplete_fields' --include='admin*.py' -r .
```
Examples: examples/orm-code--admin-query-bombs.md (§N = Nth rule above)

## Detection tooling

`self.assertNumQueries(N, func)` or `with self.assertNumQueries(N):` pins exact query counts; `django.test.utils.CaptureQueriesContext(connection)` captures queries with SQL text for asserting content, not just count. Known limit: counts in `TestCase` exclude `SAVEPOINT`/`RELEASE` but include any `on_commit`-related flow differences vs prod.

`from django.db import connection, reset_queries; connection.queries` lists `{'sql','time'}` per query — ONLY populated when `DEBUG=True` or `connection.force_debug_cursor=True`. In prod-settings shells, `connection.queries` is silently empty — conclude nothing from its absence.

**django-debug-toolbar** SQL panel flags `<N> similar / Duplicated <M> times`. Limitation: only renders on HTML responses; useless for JSON APIs, management commands, and Celery tasks.

**django-silk** (`silk.middleware.SilkyMiddleware` + `/silk/`): records per-request SQL with Python tracebacks pointing to the exact line — the right tool for DRF/JSON endpoints.

**nplusone** (`nplusone.ext.django`, `NPlusOneMiddleware`): set `NPLUSONE_RAISE = True` in test settings so lazy-load N+1s and UNUSED eager loads fail CI. Limits: unmaintained, no source line in warning, misses N+1s through fresh `.filter()` calls.

**django-zen-queries**: wrap render/serialization phases in `queries_disabled()` — any query inside raises `QueriesDisabledError`; evaluate first with `fetch(qs)`; escape hatch `queries_dangerously_enabled()`. Enforces the fetch-then-render architecture.

**django-seal**: `Model.objects.seal()` makes any unfetched relation/deferred-field access raise instead of querying — strictest per-queryset guard.

**Log-based**: `LOGGING` with `'django.db.backends': {'level': 'DEBUG'}` streams every SQL statement; pair with a query-count assertion middleware in staging.

Dev fixtures with 1 parent/1 child make N+1 counts equal the correct counts — always assert with N≥3 objects and confirm the count does NOT scale with N.
Examples: examples/orm-code--detection-tooling.md (§N = Nth rule above)

## QuerySet evaluation semantics

QuerySets evaluate on: iteration, `list()`, `len()`, `bool()`/`if`, `repr()`, pickling, slicing with a step, and terminal methods (`get`/`count`/`exists`/`first`/`aggregate`). Chaining `filter`/`exclude`/`order_by`/`annotate` never queries.

After full evaluation the `_result_cache` is reused: `list(qs)` twice = 1 query. But `qs.all()` CLONES and re-queries — never "re-fetch" by calling `.all()` on an evaluated queryset unless fresh data is intentional.

Indexing/slicing an UNEVALUATED queryset (`qs[0]`, `qs[:5]`) runs a fresh `LIMIT` query each time and does NOT populate the cache — `qs[0]` in a loop is a per-iteration query. Evaluate once (`objs = list(qs)`) then index the list.

`exists()` vs `bool()`: use `qs.exists()` ONLY when you won't use the rows afterwards. If you also iterate, `if qs:` + iteration = 1 query total (bool fills the cache); `exists()` + iteration = 2 queries. Same logic for `count()` vs `len()` — `len(qs)` when rows are needed anyway; `.count()` when only the number is needed. Two views of the same data = two queries: materialize once at the boundary. You cannot filter after slicing ("Cannot filter a query once a slice has been taken").

Model-instance attribute caching: `entry.blog` is cached after first access; `entry.authors.all()` is NOT (callable) — hence the `{% with %}` rule in templates and fetch-once locals in Python.

`repr()` in shells/debuggers/logging f-strings evaluates the queryset (with `LIMIT 21`) — log statements that interpolate querysets fire real queries in production.

Django's `count()`/`exists()` DO short-circuit to the result cache when it is already fully populated — prefetched related managers' `.count()`/`.exists()` are free, but calling them on a fresh manager always hits the DB.

Detection:
```
grep -rnE '\.exists\(\)' -B3 -A6 --include='*.py' | grep -E 'for .+ in '
grep -rnE 'len\([A-Za-z_]+\.objects' --include='*.py'
grep -rnE '\[0\]|\[:1\]' --include='*.py'   # inside loops
```
Examples: examples/orm-code--queryset-evaluation-semantics.md (§N = Nth rule above)

## only()/defer() footguns

Treat `only()`/`defer()` as last-resort optimizations for wide text/JSON columns only. Every access to a deferred field triggers ONE EXTRA QUERY PER INSTANCE — a self-inflicted N+1.

When adding `only()`, enumerate every field the downstream code touches — including fields used by `__str__`, `get_absolute_url`, properties, serializers, and signals. Any miss = silent per-row query.

`only()`/`defer()` chains don't accumulate as expected: `.only('body').only('headline')` loads ONLY headline; `.only('headline','body').defer('body')` loads only headline. Review chained calls literally.

`save()` on a deferred instance updates only loaded fields — correctness feature, but signals or auditing inside `post_save` handlers that read instance fields trigger hidden queries per save. Prefer `values()`/`values_list()` over `only()` when model behavior is not needed — dicts/tuples skip model instantiation entirely. A `defer()` added for one hot path leaks through `get_queryset()`/default managers into unrelated code paths — grep for the manager, not just the view. In async contexts, touching a deferred field raises `SynchronousOnlyOperation` instead of lazily loading.

Detection:
```
grep -rnE '\.(only|defer)\(' --include='*.py'  # then audit every consumer for out-of-list field access
instance.get_deferred_fields()  # returns the deferred set; assert empty before hot loops
```
Examples: examples/orm-code--only-defer-footguns.md (§N = Nth rule above)

## iterator(), values(), chunking

For large scans where each row is touched once, use `.iterator(chunk_size=N)` (default 2000) — bypasses the result cache so memory stays flat; without `iterator()`, a full-table loop holds every instance in memory.

`prefetch_related` + `iterator()`: prefetching is ONLY performed when `chunk_size` is provided ("prefetch_related() calls will only be observed if a value for chunk_size is provided"). `iterator()` without `chunk_size` on a prefetched queryset silently drops the prefetch — always pass `chunk_size`.

On PostgreSQL, `iterator()` uses server-side cursors. Behind PgBouncer in transaction-pooling mode this breaks (`cursor "_django_curs..." does not exist`); set `DATABASES[...]['DISABLE_SERVER_SIDE_CURSORS'] = True` in that topology — but note this converts `iterator()` into chunked client-side fetching of the FULL result set, weakening the memory bound.

Use `values('a','b')`/`values_list('a', flat=True)` for raw data, not model instances — no `__init__` cost, no descriptor overhead; `values_list(named=True)` gives namedtuples. `prefetch_related` has no effect with `values()`/`values_list()` — no instances to attach caches to. `select_related()` cannot be called after `values()`/`values_list()` — express the join as double-underscore fields inside `values()` itself.

`values('fk')` returns the FK id under the relation name (`{'blog': 1}`), identical to `values('blog_id')` — code reading `result['blog']` as an object is a latent bug.

For batch jobs, pair `iterator()` with bulk writes; per-row `.save()` inside an iterator loop is the classic 1-read + N-writes pattern.

Detection:
```
grep -rnE '\.iterator\(\)' --include='*.py'  # check each: missing chunk_size? prefetch_related on same qs?
grep -rn 'DISABLE_SERVER_SIDE_CURSORS' settings/  # must be True when PgBouncer transaction pooling present
```
Examples: examples/orm-code--iterator-values-chunking.md (§N = Nth rule above)

## Aggregation traps

NEVER combine two aggregations over DIFFERENT multi-valued relations in one `annotate()`: `Book.objects.annotate(Count('authors'), Count('store'))` produces a Cartesian product join — with 2 authors × 3 stores BOTH counts come back as 6 (documented ticket #10060).

`Count(distinct=True)` is the only in-place fix for `Count` specifically; for `Sum`/`Avg` over multiple multivalued relations there is NO distinct fix — split into separate queries or use `Subquery` aggregates: `Book.objects.annotate(n=Subquery(Author.objects.filter(book=OuterRef('pk')).values('book').annotate(c=Count('pk')).values('c')))`.

`filter()` and `annotate()` are NOT commutative: filter-before-annotate restricts the rows being aggregated; annotate-before-filter aggregates everything then filters parents. Review order against intended semantics every time.

Any `values().annotate()` GROUP BY query MUST end with an explicit `.order_by()`: fields in `order_by` (including `Meta.ordering`) are added to GROUP BY and silently change grouping — the documented fix is `.values('data').annotate(Count('id')).order_by()`. Note also that GROUP BY queries do NOT apply `Meta.ordering` to results — output ordering must be explicit anyway.

Prefer conditional aggregation `Count('id', filter=Q(is_active=True))` (SQL `FILTER (WHERE ...)`) over `Case`/`When` for per-condition counts.

`aggregate()` is terminal (returns a dict, whole queryset); `annotate()` is per-row and chainable — using `annotate` when one summary row is needed does a pointless GROUP BY over all rows.

A `.distinct()` bolted on after joins to "fix duplicates" is a smell: duplicates come from a multivalued join; replace the join with `filter(Exists(sub))` which never duplicates rows.

The row-multiplication bug is invisible on toy data where each object has ≤1 related row — it appears in prod as inflated `Sum()`/`Count()` metrics.

Detection:
```
grep -rnE 'annotate\(.*Count\(.*Count\(' --include='*.py'
grep -rnE 'values\(.*\)\.annotate' --include='*.py' | grep -v 'order_by()'
grep -rnE '\.distinct\(\)' --include='*.py' -B3 | grep -E 'annotate|filter\(.*__'
print(str(qs.query))  # inspect whenever aggregation output looks wrong
```
Examples: examples/orm-code--aggregation-traps.md (§N = Nth rule above)

## __in vs Exists

**Rule**: rewrite every `.filter(x__in=<queryset>)` as a correlated `Exists()` — `Exists` "will perform better than a subquery since the database is able to stop evaluation of the subquery when a first matching row is found." Reserve `__in` ONLY for small static Python lists (< ~100 items) where the IN literal is unambiguously bounded.

**OuterRef correlation patterns**:
```python
# preferred — semi-join, not a row fan-out:
qs.filter(Exists(Related.objects.filter(fk=OuterRef('pk'), status='active')))

# NOT this — materializes IDs in Python, 2 round-trips, potentially huge IN literal:
qs.filter(pk__in=list(Related.objects.values_list('fk_id', flat=True)))

# NOT this — passes queryset but still executes as IN subquery, full scan:
qs.filter(pk__in=Related.objects.filter(status='active').values('fk_id'))
```

**Exists in annotate vs filter**: put `Exists` in `filter(Exists(...))` rather than `annotate(x=Exists(...)).filter(x=True)` when the flag is not needed in output — "this will ensure that the subquery will not be added to the SELECT columns, which may result in better performance."

**Negation**: use `~Exists(...)` for NOT EXISTS — it is NULL-safe. `exclude(pk__in=subquery_with_nullable_column)` maps to NOT IN; a single NULL in the IN list makes NOT IN match nothing (the classic SQL NULL trap that silently returns zero rows).

**EXPLAIN signatures**: in `EXPLAIN (ANALYZE, BUFFERS)` output, an `Exists` rewrite produces a semi-join or hashed subplan that terminates early; a plain `__in` subquery or materialized IN literal shows up as `Seq Scan` + `Hash Join` or a long `IN (1, 2, 3, ...)` literal in the plan. A `SubPlan` executed once per outer row is the EXPLAIN signature of a correlated annotation — 25 annotated subqueries per list endpoint row is an N+1 inside one SQL statement.

Never materialize IDs in Python to feed `__in`: `filter(id__in=list(qs.values_list('id', flat=True)))` forces 2 round-trips and a potentially megabytes-long IN literal that stresses the parser and plan cache. Pass the queryset itself (single SQL subquery) or use `Exists`.

Inside `Exists`, columns and ordering are discarded automatically — do not force `.values()` or `order_by` on it.

**Subquery correctness**: `Subquery(qs.values('col')[:1])` for annotations must return exactly ONE column (`.values('col')`) and ONE row (`[:1]`); `OuterRef('field')` references the outer query and is only validated at outer resolve time. A `Subquery` returning multiple rows raises "more than one row returned by a subquery used as an expression" at runtime — the `[:1]` slice is not optional. Filtering on window-function annotations is supported only for non-disjunctive predicates (no OR/XOR) — heterogeneous disjunctive predicates raise `NotImplementedError`; restructure with two queries or subqueries.

Detection:
```
grep -rnE '__in=list\(|__in=\[' --include='*.py'
grep -rnE 'annotate\(.*Exists' --include='*.py'  # then EXPLAIN and count SubPlan loops
qs.explain(analyze=True, verbose=True)  # look for 'SubPlan' executed ~ outer row count
```

Sources: https://docs.djangoproject.com/en/5.2/ref/models/expressions/
Examples: examples/orm-code--in-vs-exists.md (§N = Nth rule above)

## Bulk operations

N inserts → one `bulk_create(objs, batch_size=...)`: does NOT call `Model.save()`, does NOT fire `pre_save`/`post_save` signals; `ignore_conflicts=True` skips unique-violating rows (PKs are NOT set on skipped objects); `update_conflicts=True` with `unique_fields`+`update_fields` does UPSERT (PostgreSQL `ON CONFLICT DO UPDATE`). Always pass `batch_size` — `batch_size=None` sends ONE statement with all rows, risking parameter-limit errors and memory spikes.

N saves of existing rows → `bulk_update(objs, ['field1','field2'], batch_size=...)`: requires PKs set, skips signals, does NOT touch `auto_now` fields (set them manually), generates one UPDATE with a CASE WHEN per field per object — for many rows × many fields the SQL explodes.

Same-value mass updates → `QuerySet.update(field=value)` (single SQL UPDATE): no `save()`, no signals, no `auto_now`. If dependent logic lives in `save()`/signals it will NOT run — must be an explicit, reviewed decision.

Single-instance partial writes → `instance.save(update_fields=['x','y'])`: avoids clobbering concurrently-updated columns with stale full-row writes.

M2M: `band.members.add(a, b, c)` is one query — never loop `.add()`; for custom through models use `ThroughModel.objects.bulk_create([...], ignore_conflicts=True)`; bulk-remove via through-model `.filter(Q(...)|Q(...)).delete()`.

`QuerySet.delete()` is bulk, but cascades fetch related objects to emit signals — deleting millions of rows via ORM cascade loads them; delete children first with raw/queryset deletes when scale matters.

`update_or_create` on Django <4.2 saved ALL columns (ticket #26804) clobbering concurrent writers; ≥4.2 saves only the `defaults` fields — check the running Django version before trusting it.

`bulk_create` defeats every signal-based cache invalidation/audit hook silently — grep receivers for the model before converting a loop to bulk.

Detection:
```
grep -rnE 'for .+ in .+:' -A4 --include='*.py' | grep -E '\.save\(\)|\.create\(|\.add\('
grep -rn 'bulk_create\|bulk_update' --include='*.py' | grep -v 'batch_size'
grep -rn '@receiver' --include='*.py'  # cross-check signal receivers on models being bulk-written
```
Examples: examples/orm-code--bulk-operations.md (§N = Nth rule above)

## Race-free writes

Counters/balances MUST be updated in the database: `qs.update(votes=F('votes') + 1)`. The read-modify-write via Python (`obj.votes += 1; obj.save()`) loses concurrent increments because the second writer saves a value computed from a stale read.

After assigning an `F()` to an instance field and saving, the F PERSISTS on the instance — a second `save()` re-applies the increment. Call `refresh_from_db()` immediately after saving an F-assigned field. `F()` is a SQL construct, never evaluated in Python — reading the attribute after assignment is a bug.

Pessimistic locking: `qs.select_for_update()` MUST run inside `transaction.atomic()` — evaluating it outside raises `TransactionManagementError`. Options: `nowait=True` (raise `DatabaseError` instead of blocking), `skip_locked=True` (queue-worker pattern: grab unlocked rows only; mutually exclusive with `nowait`), `of=('self',)` to lock only the main table when `select_related` is present (prevents locking joined parent tables and cross-table deadlocks), `no_key=True` (PostgreSQL weaker lock still allowing FK inserts referencing the locked row).

`select_for_update` with `select_related` on a NULLABLE relation raises `NotSupportedError` — `.exclude(rel=None)` or lock with `of=('self',)`.

On SQLite `select_for_update` is a silent no-op — concurrency tests must run on PostgreSQL to mean anything.

Keep lock scope minimal: lock → mutate → commit. Do not call external services while holding row locks inside `atomic`.

Detection:
```
grep -rnE '\.(save)\(\)' -B4 --include='*.py' | grep -E '\+= 1|\-= 1'
grep -rn 'select_for_update' --include='*.py' | grep -v 'atomic' -B5
grep -rn 'select_for_update(' --include='*.py' | grep 'select_related'  # check for of=('self',)
```
Examples: examples/orm-code--race-free-writes.md (§N = Nth rule above)

## Transaction correctness

NEVER catch `DatabaseError`/`IntegrityError` INSIDE an `atomic` block and continue querying: after such an error the transaction is broken and further queries raise `TransactionManagementError`. Correct pattern: wrap the failure-prone part in its OWN inner `with transaction.atomic():` and catch the exception AROUND that inner block.

Every side effect that must not fire on rollback — Celery `.delay()`/`.apply_async()`, emails, webhooks, cache invalidation — MUST go through `transaction.on_commit(partial(fn, arg=...))`. Enqueuing inside `atomic` without `on_commit` races the commit: the worker starts, queries for the row, and it does not exist yet.

`on_commit` callbacks run only after the OUTERMOST transaction commits; on rollback they are discarded; outside any transaction they run immediately. A raising `robust=False` callback suppresses all later callbacks — pass `robust=True` for independent callbacks.

In tests, `TestCase` never commits, so `on_commit` callbacks never run — use `self.captureOnCommitCallbacks(execute=True)` (or `TransactionTestCase`, which is slower) to test them.

`ATOMIC_REQUESTS=True` wraps every view in a transaction: simple, but "inefficient when traffic increases" — long views hold connections in-transaction (idle-in-transaction, lock retention, bloat/vacuum blocking on PostgreSQL). Exempt hot read-only or long-running views with `@transaction.non_atomic_requests`. `StreamingHttpResponse` bodies run OUTSIDE the transaction.

Rollback does NOT revert in-memory model field values — restore Python state manually after a caught rollback.

Use `atomic(durable=True)` on top-level business operations that must not be silently nested inside a larger transaction (raises `RuntimeError` if nested); use `savepoint=False` only as a measured hot-path optimization.

Keep transactions short: no network calls, no LLM/API requests, no sleeps inside `atomic`.

Detection:
```
grep -rnE '\.(delay|apply_async)\(' --include='*.py' -B10 | grep -c 'atomic'  # each needs on_commit
grep -rnE 'except (IntegrityError|DatabaseError)' -B10 --include='*.py' | grep 'atomic'
grep -rn 'on_commit' --include='*.py'  # vs grep -rn 'send_mail\|invalidate' — side effects not deferred
```
Examples: examples/orm-code--transaction-correctness.md (§N = Nth rule above)

## get_or_create races

`get_or_create` is atomic ONLY if the database enforces uniqueness on the lookup kwargs (`unique=True`, `UniqueConstraint`/`unique_together`). Concurrent calls without a DB unique constraint produce multiple rows with the same parameters. Rule: every `get_or_create`/`update_or_create` lookup key set MUST map to a DB unique constraint — otherwise it is a duplicate-row generator under concurrency.

With the constraint in place, the residual race surfaces as `IntegrityError` on the create leg; handle it by retrying the get:
```python
try:
    obj, created = M.objects.get_or_create(k=v, defaults=d)
except IntegrityError:
    obj = M.objects.get(k=v)
```

Never hand-roll `if not M.objects.filter(...).exists(): M.objects.create(...)` — that is the same race without the built-in retry; use `get_or_create` or an upsert (`bulk_create(update_conflicts=True)`).

Put non-identity fields in `defaults=`, never in the lookup kwargs — lookup kwargs participate in the `get()` and change matching semantics.

`update_or_create` on Django <4.2 wrote ALL columns on the update leg (ticket #26804), silently overwriting concurrent changes to unrelated fields; ≥4.2 restricts the UPDATE to the `defaults` keys. Prefer explicit `select_for_update` + `update_fields` when field-level precision matters.

On MySQL `REPEATABLE READ`, the retry `get()` after `IntegrityError` can fail to see the row another transaction inserted — documented MySQL-specific hazard; PostgreSQL `READ COMMITTED` does not have this problem.

Uniqueness enforced only in Python (`validate_unique`/serializer validators) does NOT close the race — only a DB constraint does.

Detection:
```
grep -rn 'get_or_create\|update_or_create' --include='*.py'  # confirm matching UniqueConstraint in Meta
grep -rnE 'if not .+\.exists\(\):' -A3 --include='*.py' | grep '\.create('
psql: \d+ <table>  # verify the unique index actually exists in the DB, not just models.py
```
Examples: examples/orm-code--get-or-create-races.md (§N = Nth rule above)

## Signals discipline

Default stance: NO signals for same-app logic. If sender and receiver are in code you own, call the function explicitly (service layer or overridden `save()`/`delete()`). Reserve signals for genuinely decoupled cases (third-party app hooks, breaking circular dependencies).

Signal receivers run SYNCHRONOUSLY inside the caller's `save()`/`delete()` and inside its transaction — a receiver that does 3 queries turns every `save()` into 4 queries, and a loop of N saves into 4N. Audit receivers' query cost like any hot path.

Signals-based logic silently does not run for bulk paths: `bulk_create`, `bulk_update`, `QuerySet.update()`, raw SQL. Any invariant maintained by a signal is already broken wherever bulk operations touch that model — either enforce at DB level or route through explicit service functions.

A receiver that raises inside an `atomic` block poisons the transaction. Receivers must not raise for non-fatal conditions; side effects inside receivers still need `transaction.on_commit`.

`post_save` receivers that call `instance.save()` re-fire `post_save` — infinite-recursion/duplicate-write class of bug; guard with `update_fields` checks or, better, remove the signal.

Always connect with `dispatch_uid` to prevent duplicate registration on double import: `@receiver(post_save, sender=M, dispatch_uid='unique.name')`.

Signals fire per instance: a management command saving 10k rows runs the receiver 10k times — each with its own hidden queries. Receivers touching instance relations (`instance.parent.name`) inject N+1 into every code path that saves the model, including test fixtures.

See also: `## Baseline Django conventions` rule 16 notes signals for DECOUPLED error handling; `## Signals discipline` overrides that with the "same-app = no signals" default.

Detection:
```
grep -rn '@receiver\|\.connect(' --include='*.py'
grep -rn 'post_save\|pre_save\|post_delete' --include='*.py' | grep -v dispatch_uid
assertNumQueries  # around a single .save() of each signal-bearing model — delta over 1 is the per-save tax
```
Examples: examples/orm-code--signals-discipline.md (§N = Nth rule above)

## Caching pitfalls

**Layer choice**: per-site cache middleware (anonymous sites only); `@cache_page(ttl)` for whole anonymous views; `{% cache ttl fragment_name vary_arg %}` for template fragments; `cache.get/set/get_or_set` for computed data. Never `cache_page` a view rendering user-specific data without `vary_on_cookie` — cached page serves user A's data to user B.

**Stampede**: `cache.get_or_set(key, callable, timeout)` is NOT stampede-safe — on expiry of a hot key, every concurrent request runs the callable simultaneously (dogpile). Protection: distributed lock (`cache.add(lock_key, 1, lock_ttl)` as SETNX — only the winner recomputes), stale-while-revalidate (store value with soft TTL inside a longer hard TTL), TTL jitter (timeout + random spread). Local mutexes don't help across processes/instances.

**Invalidation by version**: `cache.set/get` accept `version=`; `cache.incr_version(key)` or bumping a namespace version key orphans all old entries at once. `KEY_PREFIX` + `VERSION` settings separate environments sharing one Redis.

**Atomic primitives**: `cache.add(key, val)` sets only if absent (primitive for locks); `cache.incr`/`decr` are atomic ONLY on backends with native support (Redis/Memcached), NOT guaranteed elsewhere — never build counters on non-atomic `incr`.

**Backend traps**:
- `LocMemCache` is per-process — invalidation from one worker never reaches web processes; not a production choice.
- `DummyCache` makes cache-invalidation bugs invisible locally — any settings file using it must be provably non-production; staging must NOT use it if meant to validate cache behavior.
- Memcached ~1 MB value limit silently drops oversized sets on some client configs.

**Cache querysets as dicts, not objects**: caching a lazy queryset pickles the ENTIRE result cache and unpickling re-creates stale model instances; cache primitive dicts/lists built via `.values()`.

Every `cache.set` MUST have a paired, tested invalidation trigger (post-write via `transaction.on_commit`) or a TTL short enough that staleness is acceptable. "Cache forever + invalidate on signal" breaks the day a bulk operation skips the signal.

Fragment caching around per-user content without a user vary-arg (`{% cache 500 sidebar request.user.pk %}`) leaks one user's fragment to everyone.

Detection:
```
grep -rn 'cache_page\|CacheMiddleware' --include='*.py'  # check each for authenticated content + vary_on_cookie
grep -rn 'cache.set(' --include='*.py'  # locate the invalidation site for each key; none = flag
grep -rn 'LocMemCache\|DummyCache' settings/  # confirm prod uses Redis/Memcached
```
Examples: examples/orm-code--caching-pitfalls.md (§N = Nth rule above)

## API resource limits

**Mandatory pagination with enforced upper bound**: reject any DRF list endpoint without pagination. DRF ships with pagination OFF: both `DEFAULT_PAGINATION_CLASS` and `PAGE_SIZE` default to `None`. Demand both in `REST_FRAMEWORK` settings, and treat any `ViewSet`/`ListAPIView` with `pagination_class = None` as a finding unless the queryset is provably bounded.

Reject `PageNumberPagination` subclasses defining `page_size_query_param` without `max_page_size`: DRF source confirms `get_page_size()` only clamps `if cutoff:` — `max_page_size=None` (the default) means `?page_size=100000` is honored verbatim. Same for `LimitOffsetPagination` without `max_limit`. Numeric ceiling policy: `max_page_size`/`max_limit` ≤ 100 for interactive UIs, ≤ 1000 only with written justification.

Note: `DEFAULT_PAGINATION_CLASS` only applies through generics/ViewSets calling `self.paginate_queryset()` — not `@api_view` function views or `APIView.get()` methods that build `Response(serializer.data)` by hand. Tests that send `?page_size=0` or garbage prove nothing — send a huge valid integer and assert the clamped result length.

**Unpaginated `.all()` memory blowup**: reject `Response(Serializer(Model.objects.all(), many=True).data)` and any list endpoint serializing an unsliced queryset. An unbounded response materializes the table THREE times in worker memory: (1) queryset result cache (full model instances), (2) serializer `.data` (ReturnList of dicts), (3) rendered JSON byte string. Nested `many=True` serializer fields (unbounded children per parent) and `SerializerMethodField` returning `obj.related_set.all()` are hidden unbounded lists even inside paginated parent responses. Reject client-controlled expansion parameters (`?expand=`, `?include=`, `?fields=` toggling nested `many=True` serializers) unless each expandable relation is itself bounded (slice or count cap) — expansion multiplies response size per parent row.

CPU is part of the blowup (see the measured ~377× `ModelSerializer` cost in `## DRF N+1s and serializer cost`): 100k rows ≈ 4+ minutes of pure serialization CPU holding the worker — for large read-only payloads require `values()`/`values_list()` or a plain `Serializer`, never `ModelSerializer`. Any endpoint intentionally returning "all" of something (settings enums, small lookup tables) must carry a structural bound: a `queryset[:MAX]` slice or a table whose row count is fixed by design — the reviewer verifies the table cannot grow with user data.

**Deep OFFSET and repeated `COUNT(*)`**: treat `?page=50000`/`?offset=1000000` on large tables as an attack surface — OFFSET cost grows linearly with offset (the database fetches and discards all skipped rows). `PageNumberPagination` and `LimitOffsetPagination` run `COUNT(*)` on EVERY page request; on large tables a count can dominate the request time. For large tables mandate one of: (a) `CursorPagination` (no count, O(1) at any depth — requires indexed immutable ordering field); (b) a paginator subclass that bounds the count with `SET LOCAL statement_timeout` inside `transaction.atomic()` except `OperationalError`; or (c) `pg_class.reltuples` estimation for unfiltered cases. `CursorPagination` preconditions: ordering field must be unchanging, unique or nearly unique, NOT a float, and MUST have a database index. Cross-reference dba.md for statement_timeout and index rules.

**Export/report endpoints**: reject synchronous export views that materialize payloads. Approved synchronous pattern: `StreamingHttpResponse` + a generator over `QuerySet.iterator(chunk_size=2000)` with the Django-documented `Echo` pseudo-buffer fed to `csv.writer`. xlsx cannot be streamed row-by-row (zip container finalized at end) — any xlsx export beyond trivial size, and ANY export whose generation time can exceed LB idle timeout or whose row count is user-data-proportional, must move to Celery (task writes to object storage, endpoint returns 202 + task id, client polls, download via presigned URL). Streaming holds a DB connection and a worker for the full download — cap concurrent exports per user via a `ScopedRateThrottle` scope.

**DRF throttle traps**:
- `SimpleRateThrottle` caches to `caches['default']` by default. If `caches['default']` is `LocMemCache`, every declared rate is multiplied by the process count (per-process, no cross-process sharing). If it is `DummyCache`, throttling is SILENTLY OFF. Require a shared network cache (Redis/Memcached) as `caches['default']`, or a dedicated alias wired via a throttle subclass.
- Missing rate = no throttle: `SimpleRateThrottle.allow_request` returns `True` when `self.rate is None`. Every throttle class's scope key MUST exist in `DEFAULT_THROTTLE_RATES`.
- `ScopedRateThrottle` with no `throttle_scope` on the view returns `True` (silent no-op). Every view using it must define `throttle_scope` AND that scope must appear in `DEFAULT_THROTTLE_RATES`.
- Rate-string parsing uses ONLY the first character of the period: `'100/month'` parses as 100/MINUTE (m); only `s`/`m`/`h`/`d`-prefixed words are legitimate.
- The counter update is a non-atomic read-modify-write — concurrent requests can overwrite each other; DRF docs acknowledge "a few extra requests" may slip through. For hard quotas (billing, brute-force lockout) require an atomic implementation (Redis `INCR`+`EXPIRE` via a custom throttle or `django-ratelimit`).
- `NUM_PROXIES` defaults to `None` — the full client-supplied `X-Forwarded-For` string is the ident, meaning an attacker rotates a random XFF value per request and gets a fresh throttle bucket every time (unlimited quota). Set `NUM_PROXIES` to the exact number of trusted proxies, or terminate/rewrite XFF at the edge.
- With `NUM_PROXIES` set, all clients behind one NAT'd gateway are treated as a single client — corporate/mobile CGNAT users share one anon bucket; size anon rates accordingly and prefer authenticated (user-keyed) throttles for anything users depend on.
- Cache evictions are throttle resets: `LocMemCache` culls entries under memory pressure and Redis maxmemory eviction policies can drop throttle keys — treat throttle counters as best-effort and never as the security boundary.
- Throttle state also resets on cache flush/restart — a deploy clears every window; never rely on DRF throttles for long windows like '1000/day' meaning exactly 1000.
- Per-view `throttle_classes` REPLACES the default list, silently dropping global anon/user limits for that view — each override must consciously re-include global classes or justify dropping them.
- Rate limits keyed on user-supplied fields (email/username on login) are a user-lockout DoS vector — an attacker can exhaust the victim's bucket; require soft responses (CAPTCHA/step-up) rather than hard blocks for those keys.
- Edge rate limiting (nginx `limit_req_zone`/`limit_req`, ALB/WAF rules) MUST exist for every publicly reachable expensive endpoint — a DRF-throttled request still costs a full Django request cycle before the 429. Behind a CDN/ALB, the edge limiter key must be the trusted client IP (nginx `real_ip` module configured from the LB CIDR) — otherwise the limit keys on the LB's IP and throttles everyone collectively. Layering rule: edge limit (per-IP, coarse) + DRF throttle (per-identity, fine) + DB `statement_timeout` (last resort). DRF throttles are UX fairness controls, not security or DoS protection.

**Unbounded-memory footguns in long-lived processes**: `DEBUG=True` is a memory leak by design — Django records every executed query in `connection.queries` while `DEBUG` is on. Must be `False` in production AND in Celery workers/management commands run in staging; long-running dev processes that need `DEBUG` must call `django.db.reset_queries()` periodically. `prefetch_related` on a huge parent set is an unbounded materialization — bound the parent via pagination.

For DB-side backstops (`statement_timeout`, `lock_timeout`, `idle_in_transaction_session_timeout`, migration role timeout profile) — see dba.md; those rules live there and are not duplicated here.

Detection:
```
grep -rn "pagination_class = None" api/
grep -rn "page_size_query_param" api/ | xargs grep -L "max_page_size"
grep -rn "LimitOffsetPagination" api/  # confirm each subclass sets max_limit
grep -rn "many=True" api/ | grep -v "paginate"
grep -rn "StreamingHttpResponse" api/  # confirm iterable is generator over .iterator(), not pre-built list
grep -rn "DummyCache\|LocMemCache" api/app/settings/
grep -rn "NUM_PROXIES" api/app/settings/
grep -rn "DEBUG" api/app/settings/  # per environment; for workers: inspect the settings module Celery loads
```
Examples: examples/orm-code--api-resource-limits.md (§N = Nth rule above)

## Baseline Django conventions

- *Communication*: write clear, technical responses with precise Django examples. (See the agent's communication instructions for full detail.)
- *Typical stack*: Django, Django REST Framework, Celery, Redis, PostgreSQL. (Agent file reference — typical-stack context.)
- **Leverage built-in features over custom**: reach for Django's included tools (class-based views, model validation, authentication, form classes, pagination) before writing custom implementations. Custom code that replicates something Django ships is a maintenance and correctness liability.
- **PEP 8 and readability**: comply with PEP 8; favor readability over brevity. Imports at file top. Blank lines between logical blocks. Long argument lists broken to one-per-line. No single-character names outside throwaway loop indices.
- **Descriptive `lowercase_with_underscores` naming**: model fields, variables, functions, and URL names all follow this convention. Boolean fields are named as predicates (`is_active`, `has_permission`). Avoid abbreviations unless they are universally understood in the domain (`url`, `id`, `pk`).
- **Modular project structure via Django apps**: organize code into focused apps (`users/`, `billing/`, `notifications/`) each with their own `models.py`, `views.py`, `serializers.py`, `urls.py`. Cross-app dependencies go through explicit service layers, not direct model imports across apps. (Cross-reference: architecture.md for full project layout conventions.)
- **Class-based views for complex logic; function-based views for simple tasks**: CBVs for full CRUD with mixins, permission composition, and DRF ViewSets; FBVs for simple one-off endpoints where inheritance adds no value. DRF `@api_view` is appropriate for thin utility endpoints, but remember it bypasses global `pagination_class` (see `## API resource limits`).
- **ORM over raw SQL unless necessary**: raw SQL requires written justification AND an `EXPLAIN (ANALYZE, BUFFERS)` showing the ORM-generated query is demonstrably worse. Never use raw SQL for ease — use it for measurable performance or a database feature the ORM cannot express. When raw SQL is used, parameterize every value; never interpolate user input.
- **Built-in authentication and user management**: use `django.contrib.auth` and DRF's `IsAuthenticated`/permission classes. Do not write custom session/token logic when DRF's `TokenAuthentication`/`SessionAuthentication`/`JWTAuthentication` suffice.
- **Form and `ModelForm` classes for validation**: handle user input through form or serializer validation layers, never by manually parsing `request.POST`/`request.data` in view bodies. `ModelForm` derives validation from model field definitions automatically.
- **MVT pattern strictly**: logic in models (data + domain rules) and services (business workflows); views coordinate only (authenticate, fetch, serialize, respond). No business logic in templates; no database queries in templates outside of what the view's queryset already resolved.
- **Middleware judiciously**: middleware runs on every request — benchmark any non-trivial middleware; reject middleware that issues database queries unless there is no view-level alternative.
- **View-level error handling**: catch expected exceptions at the view boundary and return appropriate HTTP status codes. Unhandled exceptions propagate to Django's 500 handler; structured error responses with meaningful messages belong in the view, not buried in a utility function.
- **Django validation framework for form and model data**: call `full_clean()` / `validate()` before saving models programmatically; do not rely on the database constraint alone to surface validation errors — surface them as 400 responses, not 500s.
- **`try-except` for business-logic exceptions**: catch specific exception types (never bare `except:`); log with context; re-raise or convert to a user-facing error. Use `except (TypeError, ValueError)` for expected data errors, not `except Exception`.
- **Custom 404/500 pages**: define `handler404` and `handler500` in root `urls.py`; the 500 handler must not itself raise (no DB access in the 500 template if the failure was a DB error).
- **Signals for decoupled error handling**: signals are appropriate for cross-app notification where the receiver is genuinely independent of the sender. For same-app logic, call functions directly — see `## Signals discipline` for the full rule and the conditions under which signals become an anti-pattern.
- **Celery for I/O-bound and long-running operations**: any task exceeding ~200ms or calling external services must be deferred to Celery. Enqueue inside `transaction.on_commit` to avoid dispatching tasks for rows that roll back. (Cross-reference: architecture.md for queue topology and worker configuration.)
- **Static files via WhiteNoise or CDN**: serve static files via `WhiteNoise` middleware in production for simple deployments, or upload to S3/CDN via `django-storages` for scale. Never serve static files through `runserver` in production; never reference `STATIC_ROOT` directly in templates.
- **select_related/prefetch_related**: superseded by `## The N+1 catalog` above — that section contains the full rule set, including the Prefetch(queryset=..., to_attr=...) correctness rules; this baseline entry defers to it.
- **Database indexing and query optimization**: superseded by dba.md — see that file for index type selection, multicolumn ordering rules, and migration/DDL timeout profiles.
- **Caching framework with Redis/Memcached**: superseded by `## Caching pitfalls` above — that section contains the full rule set including backend traps, stampede prevention, and invalidation discipline.
Examples: examples/orm-code--baseline-django-conventions.md (§N = Nth rule above)
