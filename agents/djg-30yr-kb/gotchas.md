# djg-30yr knowledge base — Django flakiness & footgun catalog
Part of the djg-30yr agent. Read IN FULL at every dispatch, together with the other six KB files. Rules are mandatory unless the project's own conventions override them.

## Time & timezones

**USE_TZ / naive datetime traps**

With USE_TZ=True (default since Django 5.0), every datetime constructed in code MUST be aware: use `django.utils.timezone.now()`, never `datetime.datetime.now()` / `datetime.today()` / `date.today()` for point-in-time logic.

A naive datetime passed to the ORM is silently interpreted in `settings.TIME_ZONE` and emits only `RuntimeWarning: DateTimeField X received a naive datetime ... while time zone support is active`. Escalate in CI: `warnings.filterwarnings('error', r'DateTimeField .* received a naive datetime', RuntimeWarning, r'django\.db\.models\.fields')`.

Never call `.date()` on an aware datetime without first converting: `local = value.astimezone(timezone.get_current_timezone()); local.date()`. The same instant yields different calendar dates in different zones (docs example: Paris 2012-03-03 01:30 == New York 2012-03-02 19:30).

`__date` / `__year` / `__month` lookups and `TruncDate` convert in the CURRENT timezone (`activate()`d or `TIME_ZONE`) — "yesterday's signups" queries must pin the intended zone explicitly, or a UTC-stored row created 23:30 local lands on the wrong day.

Comparing naive vs aware raises `TypeError: can't compare offset-naive and offset-aware datetimes` — treat any such TypeError as a naive-datetime leak, not a data bug.

Use `zoneinfo.ZoneInfo`, never pytz: pytz support was removed in Django 5.0 along with `django.utils.timezone.utc` (use `datetime.timezone.utc`). pytz's `.localize()` pattern is dead code post-5.0.

On PostgreSQL you may flip USE_TZ freely (timestamptz); on other backends flipping requires a non-deterministic data conversion across DST — refuse USE_TZ flips on MySQL/SQLite without a migration plan.

DST pitfalls: some local datetimes don't exist or are ambiguous twice a year; forms report them invalid, and naive-datetime arithmetic over/under-bills by exactly one hour. Templates auto-convert only AWARE datetimes to the current timezone; naive ones render as-is, producing two different clocks on one page.
Detection:
- `grep -rnE 'datetime\.now\(\)|datetime\.today\(\)|date\.today\(\)' --include='*.py' api/ | grep -v timezone`
- `grep -rn 'pytz' --include='*.py'` (must be zero on Django >= 5.0)
- `grep -rnE '\.date\(\)'` on variables holding `timezone.now()` / DateTimeField values; audit every `__date=` / TruncDate usage for an explicit tzinfo argument
- Run test suite with the warnings filter above set to `'error'` — any naive datetime write fails loudly
Sources: https://docs.djangoproject.com/en/5.2/topics/i18n/timezones/ · https://docs.djangoproject.com/en/5.2/releases/5.0/

**auto_now / auto_now_add vs default=timezone.now**

`auto_now` and `auto_now_add` ALWAYS use the current time — "it's not just a default value that you can override"; a value set explicitly at creation is silently ignored for `auto_now_add`. If callers ever need to backdate (imports, backfills, tests), use `default=timezone.now` (the callable, no parens) instead.

`auto_now` fields are "only automatically updated when calling `Model.save()`" — `QuerySet.update()`, `bulk_update()`, and `bulk_create()` never touch them; any `.update()` on a model with `auto_now` MUST explicitly pass `updated_at=timezone.now()`.

Never write `default=timezone.now()` (with parens): it freezes the module-import time as the default for every row until process restart.

In tests, never assert equality between an `auto_now` timestamp and `timezone.now()` captured in the test — mock `django.utils.timezone.now` (time-machine/freezegun) instead; sub-millisecond skew is a classic flake.

`auto_now_add` and `auto_now` on the same new object can differ by microseconds (two `now()` calls in one save — django ticket #16745), breaking `created_at == updated_at` "never edited" checks. A backfill script that sets `created_at` then saves loses the value silently — no error, no warning.
Detection:
- `grep -rnE 'auto_now(_add)?=True' --include='*.py' api/`, then cross-grep each such model for `'\.update\(|bulk_update\(|bulk_create\('` call sites missing an explicit timestamp
- `grep -rn 'timezone.now()' --include='*.py' | grep 'default='` (parens = frozen default bug)
Sources: https://docs.djangoproject.com/en/5.2/ref/models/fields/ · https://code.djangoproject.com/ticket/16745
Examples: examples/gotchas--time-timezones.md (§N = Nth rule above)

## Silent query behavior

**Meta.ordering and order_by() side effects**

Every `.values(...).annotate(...)` aggregation MUST end with an explicit `.order_by()` — either empty to clear ordering, or restricted to the grouped fields. Docs: "Fields that are mentioned in the order_by() part of a queryset are used when selecting the output data ... they can make otherwise identical result rows appear to be separate. This shows up, particularly, when counting things."

Version split: since Django 3.1 GROUP BY queries (`.values()` + `.annotate()`) don't use the model's default ordering — but explicit `.order_by()` on querysets built on top of one STILL pollutes the GROUP BY. Pre-3.1 codebases: `Meta.ordering` itself silently corrupted aggregates.

`Meta.ordering` adds an ORDER BY to every single query on the model forever (list views, `get()` candidates, subqueries) — treat it as a per-query tax; prefer explicit `order_by()` at call sites, and if `Meta.ordering` exists, ensure an index matches it.

`.distinct()` + `order_by` on a related model is a documented trap: "those fields will be added to the selected columns and they may make otherwise duplicate rows appear to be distinct" — never combine plain `.distinct()` with related-field ordering.

PostgreSQL DISTINCT ON: fields in `.distinct('a','b')` must be the leading fields of `.order_by()`, same order, or Django raises/misbehaves.

Wrong `Count()` results from ordering look plausible (slightly inflated groups) and ship to production dashboards unnoticed. Multiple aggregates in one `annotate()` multiply over joins: `Count('authors')` and `Count('store')` both return the cross-product size — use `Count('authors', distinct=True)`.
Detection:
- `grep -rnE '\.values\([^)]*\)\.annotate\(' --include='*.py'` and verify each chain contains `.order_by()`
- `grep -rn 'ordering = ' --include='models.py'` — audit each for index coverage and aggregation call sites
- For any suspect queryset: `print(qs.query)` and inspect the GROUP BY column list for ordering columns
- Grep chains containing two `Count(...)` in one `annotate()` without `distinct=True`
Sources: https://docs.djangoproject.com/en/5.2/topics/db/aggregation/ · https://docs.djangoproject.com/en/5.2/ref/models/querysets/

**QuerySet result-cache and clone semantics**

A QuerySet caches results only when fully evaluated: iteration, `list()`, `len()`, `bool()`, `repr()`, pickling. Indexing (`qs[0]`) or slicing an unevaluated queryset runs a NEW LIMIT query each time and does NOT populate the cache — two `qs[0]` calls = two queries.

Every chaining call (`.filter` / `.all` / `.exclude`) returns a CLONE with an empty result cache: `obj.related_set.all()` inside a loop re-queries even if you "already fetched it"; reuse one evaluated queryset variable or use `prefetch_related`.

After mutating rows with `.update()` / `save()`, an already-evaluated queryset still serves stale cached objects — re-fetch explicitly; conversely calling `.all()` on an evaluated queryset gives a fresh clone that re-queries.

`iterator()` deliberately skips the result cache; with `prefetch_related` it only works if `chunk_size` is provided ("prefetch_related() calls will only be observed if a value for chunk_size is provided"), and since Django 5.0 `chunk_size` is REQUIRED on prefetched querysets.

`bool(qs)` / `if qs:` executes the full query — for existence checks use `.exists()`; for counting use `.count()`, never `len(qs)` unless the objects are needed anyway.

Template code doing `{% if qs %}` then iterating evaluates once (cache reused) — but view code doing `qs[0]` then `qs[1]` fires N queries; the asymmetry surprises reviewers. Passing a queryset between functions where one slices and another iterates yields inconsistent query counts, breaking `assertNumQueries` intermittently.
Detection:
- `grep -rnE '\[0\]|\.first\(\)'` repeated on the same queryset variable in one scope
- `grep -rnE 'len\([a-zA-Z_]+\.objects'` and `'if .*\.objects\.filter\([^)]*\):'` (should be `.count()` / `.exists()`)
- Wrap suspect views in `assertNumQueries`; use django-debug-toolbar / `connection.queries` diffing
Sources: https://docs.djangoproject.com/en/5.2/ref/models/querysets/ · https://docs.djangoproject.com/en/5.2/topics/db/queries/

**Mutable defaults in model fields and form initials**

`Field.default` "can't be a mutable object (model instance, list, set, etc.), as a reference to the same instance of that object would be used as the default value in all new model instances" — always pass a callable: `default=dict`, `default=list`, or a named module-level function.

Lambdas are forbidden as field defaults: "lambdas can't be used for field options like default because they can't be serialized by migrations" — `makemigrations` will fail; use a `def`.

Same rule for forms: `Field(initial=[])` / `initial={}` shares one object across ALL form instances of the process; pass `initial=list` / a callable.

`JSONField(default={})` and `ArrayField(default=[])` are canonical instances — Django's system check framework flags instance defaults on these (`manage.py check`), but plain `CharField(default=some_list)` sneaks through: enforce by review.

The shared-instance bug is invisible in single-request tests: it only corrupts data when one request mutates the default in place and a later request in the same process inherits the mutation — looks like "random cross-user data bleed".
Detection:
- `grep -rnE 'default=(\[\]|\{\}|set\(\))' --include='*.py' api/`
- `grep -rnE 'initial=(\[\]|\{\})' --include='*.py'` in forms
- `python manage.py check --fail-level WARNING` in CI
Sources: https://docs.djangoproject.com/en/5.2/ref/models/fields/
Examples: examples/gotchas--silent-query-behavior.md (§N = Nth rule above)

## Deletion & cascades

**on_delete is Python-level: CASCADE surprise deletes, PROTECT, fast-delete path skipping signals**

`on_delete` "doesn't create an SQL constraint in the database" — Django emulates ON DELETE CASCADE in Python. Consequences: rows deleted outside the ORM (raw SQL, other services) orphan children; and big cascades pull rows into memory.

Default to `on_delete=models.PROTECT` (raises `ProtectedError`) for FKs to reference/tenant data; CASCADE only where child data is genuinely worthless without the parent. `RESTRICT` differs from `PROTECT`: it permits deletion when the referenced object is itself being cascaded in the same operation.

Deleting a parent fetches ALL doomed descendants into memory to dispatch signals and handle cascades; Django only takes the no-SELECT fast-delete path when there are no signal receivers and no cascade work — so merely registering a `post_delete` receiver on a model turns mass deletes into memory bombs. Docs: "if there are no cascades and no signals, then Django may take a fast-path and delete objects without fetching into memory."

Cascade deletes send `pre_delete` / `post_delete` per object but never call `Model.delete()` on related models — don't put file/S3 cleanup in `delete()` overrides.

An innocent-looking `user.delete()` on a CASCADE-linked graph can delete millions of rows across a dozen tables in one request, with no DB-level guardrail and no confirmation. Because the constraint isn't in the DB, restoring referential integrity after out-of-band writes requires manual orphan sweeps.
Detection:
- `grep -rn 'on_delete=models.CASCADE' --include='models.py'` and map the full cascade graph for hot models before approving any `.delete()`
- Grep for `post_delete`/`pre_delete` receivers on models that also receive bulk `.delete()` calls
- `EXPLAIN` the DELETE volume: run `qs._raw_delete` or count descendants first in a shell before production deletes
Sources: https://docs.djangoproject.com/en/5.2/ref/models/fields/ · https://docs.djangoproject.com/en/5.2/ref/models/querysets/

**GenericForeignKey costs and constraints**

GFKs cannot be queried: "you cannot use such fields directly with filters (filter() and exclude() ...)" — `TaggedItem.objects.filter(content_object=obj)` fails; you must filter on `(content_type, object_id)` manually.

"A database index is NOT automatically created on the GenericForeignKey" — every model with a GFK MUST declare `Meta.indexes = [models.Index(fields=['content_type', 'object_id'])]` or reads seq-scan.

There is no FK constraint and no on_delete: deleting the target leaves dangling GFK rows UNLESS the target model declares a `GenericRelation` — and then "any objects which have a GenericForeignKey pointing at it will be deleted as well" (silent cascade in the other direction). Both directions are surprises; pick one deliberately.

For reads across heterogeneous targets use `prefetch_related` with `GenericPrefetch` (Django 5.0+) to control per-ContentType querysets; naive iteration over `gfk.content_object` is one query per row.

GFKs don't appear in ModelForms and can't join in the DB — before approving a new GFK, require justification versus explicit nullable FKs or a multi-table design.

`object_id` is typically a text/char column while targets have int/uuid pks — implicit casts kill index usage on the join you hand-write.
Detection:
- `grep -rn 'GenericForeignKey' --include='models.py'`; for each, verify a composite `(content_type, object_id)` index exists in `Meta.indexes` and check for `GenericRelation` on target models
- SQL dangling-reference sweep: `SELECT ... FROM gfk_table g LEFT JOIN target t ON g.object_id::int = t.id WHERE g.content_type_id = X AND t.id IS NULL`
Sources: https://docs.djangoproject.com/en/5.2/ref/contrib/contenttypes/
Examples: examples/gotchas--deletion-cascades.md (§N = Nth rule above)

## Migration drift

**State vs DB drift, fake, squashing, RunPython, historical models**

Inside `RunPython`, ALWAYS use `apps.get_model('app', 'Model')`, never a direct model import: "your migrations may work initially but will fail in the future when you try to rerun old migrations" — historical models have the same fields but "will NOT have custom save() methods ... custom constructors or instance methods", and only managers with `use_in_migrations=True`.

Every `RunPython` must pass `reverse_code` (use `migrations.RunPython.noop` when reversal is a no-op); otherwise reversing raises `IrreversibleError` and blocks rollback deploys.

`RunPython` that touches models from another app must list that app's latest migration in `dependencies`, or fresh installs die with `LookupError` / broken state.

`--fake` creates permanent state-vs-schema drift; docs warn Django "won't be able to detect that your database doesn't match your models, you'll just get errors when migrations try to modify those tables." Rule: `--fake` only when you have verified the DDL already exists, and record it.

Squashing protocol is three-phase: squash + keep old files + release; wait until every environment has migrated past it; only then delete replaced files, repoint dependencies, and remove the `replaces` attribute. Never re-squash a squash before that transition completes. `RunPython`/`RunSQL` block optimization unless marked `elidable=True`.

Large data migrations on PostgreSQL run inside one DDL transaction by default — set `Migration.atomic = False` and batch internally for big tables to avoid long locks/bloat.

Functions referenced by field options (`upload_to`, `limit_choices_to`), custom fields, and `use_in_migrations` managers are serialized into migrations — they must be kept importable forever or old migrations break; deprecate with `system_check_deprecated_details` instead of deleting.

CI passes because it migrates from the current head; the direct-import bug only detonates on fresh-database bootstrap months later. Custom `save()` logic (denormalized counters, slugs) silently doesn't run in data migrations — historical models bypass it, so migrated rows lack derived fields.
Detection:
- `grep -rn 'import' --include='*.py' */migrations/ | grep -E 'from [a-z_.]+\.models import'` (direct model imports = bug)
- `grep -rn 'RunPython(' */migrations/*.py | grep -v -E 'noop|,'` (single-arg RunPython = irreversible)
- CI gates: `python manage.py makemigrations --check --dry-run` (model drift) and `python manage.py migrate --check` (unapplied)
- `python manage.py migrate --plan` and `sqlmigrate` before any `--fake`
Sources: https://docs.djangoproject.com/en/5.2/topics/migrations/
Examples: examples/gotchas--migration-drift.md (§N = Nth rule above)

## Test flakiness

**TestCase vs TransactionTestCase, on_commit never firing, sequences, order dependence, parallel DBs, time-dependent tests, random factories**

`TestCase` wraps each test in a rolled-back transaction, so "no transaction is ever actually committed, thus your on_commit() callbacks will never be run" — any code using `transaction.on_commit` (Celery enqueues, cache invalidation) must be tested with `self.captureOnCommitCallbacks(execute=True)` or `TransactionTestCase`.

`select_for_update()`, commit/rollback observation, and any "is this really in a transaction" assertion CANNOT be tested in `TestCase` — docs mandate `TransactionTestCase` for those.

Never assert hardcoded primary keys (`pk=1`): sequences are NOT reset between transaction-rollback tests; `TransactionTestCase` truncates but only resets sequences if `reset_sequences=True` (slow). Always reference `obj.pk`.

`setUpTestData` class attributes are deep-copied per test ("must support creating deep copies with `copy.deepcopy()`") — objects that can't deepcopy (open files, mocks) break isolation subtly.

The runner reorders: all `TestCase` subclasses first, then other Django tests, then unittest — flakes appearing only in full runs are order-dependence; reproduce with `manage.py test --shuffle` and `--reverse` before touching the test.

If you override `setUpClass` you MUST call `super()` first, and raise `SkipTest` BEFORE `super()`: an exception after `super()` "will leak the transaction ... which results in various symptoms including a segmentation fault" (documented, seen on macOS).

`--parallel` clones one DB per worker; test data created at module import time, in-memory SQLite sharing between LiveServer threads, and unpicklable test attributes are the three canonical parallel-only failure sources.

Time-dependent tests: mock `django.utils.timezone.now` / use time-machine; never `sleep()` or compare to real `now()`. Random factories: pin the seed (`Faker.seed` / `factory.random.reseed_random`) so failures are reproducible.

Since Django 5.1, `SimpleTestCase` blocks database connections inside threads — thread-spawning code under `SimpleTestCase` now fails where it silently "worked" before.

`on_commit`-never-fires is the #1 false-green: the test passes while the production side effect (email, task) is what the ticket was about. A `TransactionTestCase` running before a `TestCase` that relies on data created in migrations can wipe it (flush), producing failures only in specific orderings.
Detection:
- `grep -rn 'on_commit' --include='*.py' api/`, then grep the test tree for `captureOnCommitCallbacks` — a nonzero/zero ratio is a red flag
- `grep -rnE '(pk|id)=1\b' --include='test_*.py'`
- Run `manage.py test --shuffle` (log the seed) and `--reverse` in CI cron to surface order dependence
- `grep -rn 'select_for_update' api/` and confirm corresponding tests use `TransactionTestCase`
Sources: https://docs.djangoproject.com/en/5.2/topics/testing/tools/ · https://docs.djangoproject.com/en/5.2/topics/db/transactions/ · https://docs.djangoproject.com/en/5.2/releases/5.1/
Examples: examples/gotchas--test-flakiness.md (§N = Nth rule above)

## Signal surprises

**bulk-op bypass, raw fixtures, m2m_changed timing**

`bulk_create()`, `QuerySet.update()`, and `bulk_update()` send NO `pre_save`/`post_save` and never call `save()`; any invariant maintained in a signal or overridden `save()` silently breaks at every bulk call site — enforce: either ban the bulk method on that model or replicate the side effect inline.

`queryset.delete()` DOES send `pre_delete`/`post_delete` for every cascaded object, but `Model.delete()` "isn't called on related models" — cleanup living in an overridden `delete()` is skipped for cascades and bulk deletes.

Every `post_save`/`pre_save` receiver MUST start with `if raw: return` — during `loaddata` `raw=True` and "one should not query/modify other records in the database as the database might not be in a consistent state yet"; violating this makes fixture-loading tests flaky.

`m2m_changed` semantics are asymmetric: `pre/post_add` `pk_set` "may be a subset of the values submitted" (existing values filtered out), while `pre/post_remove` `pk_set` contains what was SUBMITTED "even though they have no effect on the database", and `clear()` gives `pk_set=None` — receivers must not treat `pk_set` as ground truth of change.

Signal handlers connected as local functions are weakly referenced and can be garbage-collected mid-run ("if your handler is a local function, it may be garbage collected. To prevent this, pass `weak=False`") — signals that "sometimes don't fire" are usually this.

If you override `__init__`/`save`/`delete` you must call `super()` or the signals stop being sent entirely.

Since Django 5.1 the admin's `delete_selected` logs via `bulk_create`, so no `pre_save`/`post_save` fire for `LogEntry` on bulk admin deletions.

`pre_init`/`post_init` receivers run for EVERY instance materialized by queryset iteration — a DB query inside one turns a 1-query list view into N+1 invisibly (docs explicitly forbid queries there).
Detection:
- `grep -rnE '@receiver\(|\.connect\(' --include='*.py' api/` → list signal-bearing models; then grep those models for `bulk_create|bulk_update|\.update\(|\.delete\(` call sites
- Grep `post_save` receivers lacking `raw` in the signature/body
- `grep -rn 'm2m_changed'` and audit `pk_set` handling per action
Sources: https://docs.djangoproject.com/en/5.2/ref/signals/ · https://docs.djangoproject.com/en/5.2/ref/models/querysets/ · https://docs.djangoproject.com/en/5.2/releases/5.1/
Examples: examples/gotchas--signal-surprises.md (§N = Nth rule above)

## Fields, forms & requests

**CharField null=True anti-pattern**

"Avoid using null on string-based fields such as CharField and TextField" — the convention is empty string for no-data; `null=True` creates "two possible values for no data: NULL, and the empty string", which breaks equality filters (`field=''` misses NULL rows), unique constraints, and ordering semantics.

The ONE documented exception: `CharField(unique=True, blank=True)` requires `null=True` "to avoid unique constraint violations when saving multiple objects with blank values".

Remember blank vs null: "null is purely database-related, whereas blank is validation-related" — `blank=True` without `null=False` on strings is the correct optional-text shape.

Queries like `.exclude(name='')` silently keep NULL rows (SQL NULL comparison), producing off-by-N counts that nobody traces back to the field definition.
Detection:
- `grep -rnE '(Char|Text|Slug|Email|URL)Field\([^)]*null=True' --include='models.py'` — flag every hit that lacks `unique=True`+`blank=True`
- `SELECT count(*) FILTER (WHERE col IS NULL), count(*) FILTER (WHERE col = '') FROM t;` — two nonzero buckets proves live ambiguity
Sources: https://docs.djangoproject.com/en/5.2/ref/models/fields/

**ModelForm save_m2m and form-layer traps**

`form.save(commit=False)` does NOT save many-to-many data — you must call `form.save_m2m()` after saving the instance; skipping it silently drops all m2m selections (Django only attaches `save_m2m` when `commit=False`).

m2m assignment (`instance.tags.set(...)`) requires a saved instance with a pk; setting m2m before the initial save raises, and `bulk_create`'d objects need m2m set in a separate pass ("Many-to-many relationships are not handled" by `bulk_create`).

`m2m_changed` side effects fire at `.set()` / `.add()` time, which in the ModelForm flow is AFTER `post_save` — signal receivers that read m2m state in `post_save` see the OLD relations; move such logic to `m2m_changed` or an explicit service function.

`commit=False` + forgotten `save_m2m` is invisible in tests that only assert scalar fields; the report is "tags randomly disappear when edited via form X".
Detection:
- `grep -rn 'save(commit=False)' --include='*.py'` and verify a matching `save_m2m()` in the same flow
- Grep `post_save` receivers that access `.all()` on an m2m of the sender
Sources: https://docs.djangoproject.com/en/5.2/topics/forms/modelforms/ · https://docs.djangoproject.com/en/5.2/ref/signals/

**request.body / request.POST consumed once; POST truthiness**

The request stream is consumed once: "Accessing the body attribute after reading the request with either of these I/O stream methods [read()/readline()] will produce a RawPostDataException." Middleware or logging that reads `request.body` / stream before the view breaks file uploads and DRF `request.data` parsing.

If middleware must inspect payloads, access `request.body` (which buffers) — never `request.read()`; and never touch `request.POST` in middleware for non-form content types (it consumes and parses the stream as form data).

"You shouldn't use `if request.POST` to check for use of the POST method; instead, use `if request.method == 'POST'`" — an empty form body makes `request.POST` falsy on a real POST.

A request-logging middleware added for debugging turns every multipart upload endpoint into intermittent `RawPostDataException` 500s — the correlation (new middleware ↔ upload failures) is rarely obvious.
Detection:
- `grep -rnE 'request\.(read|readline|readlines)\(' --include='*.py' api/`
- `grep -rn 'request.body'` in middleware modules; `grep -rnE 'if request\.POST\b' --include='*.py'`
Sources: https://docs.djangoproject.com/en/5.2/ref/request-response/

**get_or_create / update_or_create races** — gotcha angle here (cross-ref orm-code.md for the retry/transaction pattern)

`get_or_create` is atomic ONLY if the lookup kwargs are covered by a DB uniqueness constraint: "If the fields used in the keyword arguments do not have a uniqueness constraint, concurrent calls to this method may result in multiple rows with the same parameters being inserted." Every `get_or_create` / `update_or_create` lookup must map to a `UniqueConstraint`, or it is a duplicate factory under load.

Even with the constraint, the loser of the race gets `IntegrityError`-then-retry internally; your surrounding code must tolerate `MultipleObjectsReturned` on models where historical duplicates already exist.

Since Django 4.2, `update_or_create` passes `update_fields` to `save()` — custom `save()` overrides that set extra attributes MUST add them to `update_fields` before `super()`, or those writes are silently dropped.

`get_or_create` races don't fail — they multiply rows; the symptom appears weeks later as `MultipleObjectsReturned` in an unrelated `.get()`. `TestCase` serializes everything in one transaction, so these races are untestable there — they only reproduce under real concurrency (`TransactionTestCase` + threads, or production).
Detection:
- `grep -rnE 'get_or_create|update_or_create' --include='*.py' api/`; for each, verify the lookup kwargs against `Meta.constraints` / `unique=True` in the model
- SQL duplicate sweep: `SELECT lookup_cols, count(*) FROM t GROUP BY lookup_cols HAVING count(*) > 1`
Sources: https://docs.djangoproject.com/en/5.2/ref/models/querysets/ · https://docs.djangoproject.com/en/5.2/releases/4.2/ · https://hakibenita.com/how-to-manage-concurrency-in-django-models
Examples: examples/gotchas--fields-forms-requests.md (§N = Nth rule above)

## Runtime divergence

**LocMemCache per-process, DummyCache, non-atomic incr**

`LocMemCache`: "each process will have its own private cache instance, which means no cross-process caching is possible" — under gunicorn/uwsgi with N workers you get N independent caches and cache invalidation is IMPOSSIBLE; the docs explicitly call it unsuitable for production. Any code relying on `cache.delete()` for correctness must run on a shared backend (Redis/memcached) in every environment where correctness matters.

Dev/test commonly run `DummyCache` ("doesn't actually cache") — features that depend on cache hits (rate limits, locks, memoization) are silently untested; tests for them must override `CACHES` to `LocMemCache` or real Redis.

`cache.incr()` / `cache.decr()` "are not guaranteed to be atomic" outside memcached — never build counters/rate limiters on `incr()` with backends implementing it as read-then-set.

Memcached rejects keys >250 chars or containing whitespace/control chars; other backends only emit `CacheKeyWarning` — treat `CacheKeyWarning` as an error in CI to keep code cache-portable.

Never use `time.time()`-derived or user-supplied raw strings as keys without hashing/namespacing + VERSION; use cache versioning (`incr_version`) for invalidation instead of flush.

"Stale data for SOME requests only" is the LocMemCache-per-worker signature: each worker has a different private copy, so refreshes appear random. A cache-based lock (`cache.add`) on `LocMemCache` "works" in dev with one process and provides zero mutual exclusion in prod.
Detection:
- Grep settings for `locmem.LocMemCache` / `dummy.DummyCache` per environment; `grep -rn 'cache.add(' and 'cache.incr('` and check the configured backend's atomicity
- `python -W error::django.core.cache.backends.base.CacheKeyWarning` in test runs
Sources: https://docs.djangoproject.com/en/5.2/topics/cache/

**DEBUG=True side effects: connection.queries memory growth, staticfiles DEBUG-vs-prod divergence**

With `DEBUG=True` Django appends every executed SQL statement to `connection.queries` ("Each time your app hits the database, the query will be recorded") — a long-running process (worker, batch command, dev server soak) grows memory without bound. Rule: `DEBUG=False` in anything long-running; for deliberate profiling call `django.db.reset_queries()` between batches.

`connection.queries` is only populated when `DEBUG=True` — query-count assertions or profilers that read it silently measure nothing under production settings.

`runserver` serves static files only when `DEBUG=True` (or `--insecure`, which the docs prohibit in production as grossly inefficient and insecure — "never be used in production"); with `DEBUG=False` static 404s locally are EXPECTED, not a bug — production needs `collectstatic` + a real server/WhiteNoise.

`ManifestStaticFilesStorage` raises `ValueError` at runtime for any `{% static %}` reference missing from `staticfiles.json` (`manifest_strict=True` default) — a template referencing a deleted asset 500s ONLY in production; docs also note this storage "typically shouldn't be used when running tests" since `collectstatic` isn't part of test setup.

Debug the resolution path with `python manage.py findstatic <path> --verbosity 2`.

"Works in dev, 500 in prod" template errors are usually manifest strictness; "works in prod, 404 in dev with DEBUG=False" is the runserver static gate — both directions of divergence exist simultaneously. A Celery worker accidentally started with dev settings (`DEBUG=True`) leaks memory linearly with query volume and gets OOM-killed "randomly".
Detection:
- Assert `DEBUG=False` in worker/beat entrypoints; grep deploy env for `DJANGO_SETTINGS_MODULE` per process
- CI step: run `collectstatic` with `ManifestStaticFilesStorage` and grep templates for `{% static %}` targets, catching `ValueError` before deploy
- `grep -rn 'connection.queries' --include='*.py'` — flag any production code path depending on it
Sources: https://docs.djangoproject.com/en/5.2/faq/models/ · https://docs.djangoproject.com/en/5.2/ref/contrib/staticfiles/

**Middleware ordering hazards**

MIDDLEWARE is an onion: request top-down, response (including `process_exception` and `process_template_response`) bottom-up; "If one of the layers decides to short-circuit and return a response without ever calling its get_response, none of the layers ... inside that layer (including the view) will see the request or the response."

Enforce the documented order constraints as a lint: SecurityMiddleware near top (SSL redirect); `UpdateCacheMiddleware` BEFORE anything modifying Vary (SessionMiddleware, GZipMiddleware, LocaleMiddleware); `FetchFromCacheMiddleware` AFTER all Vary-modifiers; `SessionMiddleware` before `AuthenticationMiddleware` ("stores the authenticated user in the session; therefore, it must run after SessionMiddleware"); `CsrfViewMiddleware` before any middleware that assumes CSRF handled and before `RemoteUserMiddleware`; `CommonMiddleware` before anything changing the response body (sets Content-Length); `ConditionalGetMiddleware` after GZip (ETag on compressed body); `LoginRequiredMiddleware` (5.1+) after `AuthenticationMiddleware`; Flatpage/RedirectFallback at the bottom.

`GZipMiddleware` exposes compressed responses to BREACH-class attacks; Django mitigates with Heal-The-Breach random padding (`max_random_bytes`) — still never gzip responses that mix secrets with attacker-reflected input.

An exception-handling middleware placed low in the stack that returns a response suppresses `process_exception` in every middleware above it — Sentry-style middleware must sit where it still sees exceptions.

Putting a caching middleware below `SessionMiddleware` caches per-session-cookie variants (or worse, leaks one user's cached page to another when Vary handling is wrong).
Detection:
- Read settings `MIDDLEWARE` and diff against the documented constraint list above — this is a pure static check; flag any custom middleware that returns `HttpResponse` in `__call__` before calling `get_response`
- `grep -rn 'def process_exception'` and verify stack position vs error-reporting middleware
Sources: https://docs.djangoproject.com/en/5.2/topics/http/middleware/ · https://docs.djangoproject.com/en/5.2/ref/middleware/

**DB connections in long-running processes (Celery, management commands, ASGI)**

"If a connection is created in a long-running process, outside of Django's request-response cycle, the connection will remain open until explicitly closed, or timeout occurs." — Django only recycles connections at request boundaries. Celery tasks get this via Celery's Django fixup (`close_old_connections` on task start/finish); hand-rolled daemons, threads, and long management commands MUST call `django.db.close_old_connections()` at loop boundaries themselves.

`CONN_MAX_AGE` is per-thread; "your database must support at least as many simultaneous connections as you have worker threads" — size `max_connections = workers × threads × databases` before enabling persistence.

Set `CONN_HEALTH_CHECKS=True` (Django 4.1+) so a server-side-terminated connection is verified "only once per request" instead of throwing `InterfaceError` on the first query after a DB restart/failover.

"When using ASGI, persistent connections should be disabled" — use the backend pool instead; Django 5.1+ PostgreSQL supports `OPTIONS={'pool': True}` (psycopg 3 + psycopg-pool only; silently ignored under psycopg2).

"The development server creates a new thread for each request ... negating the effect of persistent connections. Don't enable them during development."

If the DB kills idle connections (e.g., 5-min proxy idle timeout), `CONN_MAX_AGE` must be lower than that timeout or you'll serve "server closed the connection unexpectedly" errors.

The first task a Celery worker runs after a DB failover fails with a stale-socket `OperationalError`; without health checks this repeats once per worker process and looks like a flaky task, not an infra event. Threads spawned inside a request inherit no connection management: each thread opens a connection that leaks until process exit.
Detection:
- `grep -rnE 'threading\.Thread|ThreadPoolExecutor' --include='*.py' api/` and check for `close_old_connections` in the worker body
- Grep settings for `CONN_MAX_AGE` / `CONN_HEALTH_CHECKS` per environment; on Postgres: `SELECT state, count(*) FROM pg_stat_activity GROUP BY 1` to spot idle pile-ups
- `grep -rn 'close_old_connections'` — zero hits in a repo with custom daemons is itself the finding
Sources: https://docs.djangoproject.com/en/5.2/ref/databases/

**Async context: SynchronousOnlyOperation, thread_sensitive, no async transactions**

Calling the ORM (or any async-unsafe API) from a running event loop raises "SynchronousOnlyOperation: You cannot call this from an async context - use a thread or sync_to_async." — wrap sync code with `asgiref.sync.sync_to_async` or use the a-prefixed ORM methods (`aget`, `afirst`, `acreate`, `asave`, `aset`).

`sync_to_async` defaults to `thread_sensitive=True` (since asgiref 3.3.0) — all such calls serialize onto ONE thread; `thread_sensitive=False` on ORM code passes connection objects across threads and "will raise DatabaseError". Encapsulate ALL db access inside the wrapped function.

"Transactions do not yet work in async mode" — `transaction.atomic` around `await` points is wrong; write the transactional unit as a single sync function and call it via `sync_to_async`.

NEVER ship `DJANGO_ALLOW_ASYNC_UNSAFE`: "you may suffer data loss or corruption ... do not use this in production environments." It exists for notebooks only.

Mixing sync middleware with async views under ASGI forces a mode switch per request and "can remove any async performance advantage" — keep the middleware stack async-capable if you deploy async views.

`defer()` / `only()` fields accessed from async code don't lazy-load — they raise `SynchronousOnlyOperation`; don't defer fields you'll touch in async paths.

Jupyter/scripts set `DJANGO_ALLOW_ASYNC_UNSAFE` and the env var leaks into a service manifest — corruption risk with zero symptoms until concurrent load.
Detection:
- `grep -rn 'DJANGO_ALLOW_ASYNC_UNSAFE'` everywhere including deploy manifests
- `grep -rnE 'async def'` views/consumers, then grep their bodies for bare `.objects.` without `await` / a-prefix / `sync_to_async`
- `grep -rn 'thread_sensitive=False'` and audit for ORM usage inside
Sources: https://docs.djangoproject.com/en/5.2/topics/async/
Examples: examples/gotchas--runtime-divergence.md (§N = Nth rule above)

## Version gotchas

The full per-version ORM/DB behavioral deltas (4.2 → 5.0 → 5.1 → 5.2 → 6.x) live in docs-protocol.md — consult it before any upgrade or version-conditional review; this section carries only the deprecation cadence and its detection gates. LTS orientation: 4.2 and 5.2 are the LTS releases; 5.0 and 5.1 are intermediate feature releases.

**Deprecation cadence**: a feature deprecated in release N is removed two feature releases later (4.2 deprecations died in 5.1; 5.0's die in 6.0). Enforce zero deprecation warnings on the CURRENT LTS before upgrading: `python -W error manage.py test` surfaces every `RemovedInDjangoXXWarning`. Historical migrations referencing since-removed APIs break fresh installs after an upgrade even though the running app works — always test a from-zero migrate on the new version.
Detection:
- `python -W error manage.py check && python -W error manage.py test` (fail CI on any deprecation warning)
- `grep -rn 'index_together\|unique_together\|USE_L10N\|pytz\|DEFAULT_FILE_STORAGE\|STATICFILES_STORAGE\|timezone.utc' --include='*.py'` (settings AND migrations trees)
- On a scratch DB per target version: `python manage.py migrate` from zero, then `makemigrations --check`
- Grep custom `save()` overrides for `update_fields` handling: `grep -rn 'def save(self' --include='models.py' -A3 | grep -L update_fields`
Sources: https://docs.djangoproject.com/en/5.2/releases/4.2/ · https://docs.djangoproject.com/en/5.2/releases/5.0/ · https://docs.djangoproject.com/en/5.2/releases/5.1/ · https://docs.djangoproject.com/en/5.2/releases/5.2/
Examples: examples/gotchas--version-gotchas.md (§N = Nth rule above)
