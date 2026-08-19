# djg-30yr examples — docs-protocol.md § Per-version ORM/DB deltas
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Do NOT recommend db_default, GeneratedField, create_defaults, dict-based choices

**Simple — right**

```python  # Django 4.2
from django.db import models


class Invoice(models.Model):
    created_at = models.DateTimeField(auto_now_add=True)
    status = models.CharField(max_length=16, default="draft")
```

**Simple — wrong** — violates: "Do NOT recommend db_default ... to a 4.2 project — all are 5.0+"

```python  # Django 4.2 — db_default does not exist here
from django.db import models
from django.db.models.functions import Now


class Invoice(models.Model):
    created_at = models.DateTimeField(db_default=Now())
    status = models.CharField(max_length=16, default="draft")
```

Why it fails: `Field.db_default` was added in 5.0; on a 4.2 project `models.DateTimeField(db_default=...)` raises `TypeError: __init__() got an unexpected keyword argument 'db_default'`. Fix: drop `db_default=Now()` and use `auto_now_add=True` or an app-level `default` on 4.2.

**Complex — right**

```python  # Django 4.2
from django.db import models


class Membership(models.Model):
    tier = models.CharField(max_length=12, default="bronze")
    seat_count = models.IntegerField(default=1)


class MembershipQuerySet(models.QuerySet):
    def ensure_default(self, account_id):
        obj, _ = self.update_or_create(
            account_id=account_id,
            defaults={"seat_count": 1},
        )
        return obj


class MembershipManager(models.Manager.from_queryset(MembershipQuerySet)):
    pass
```

**Complex — wrong**

```python  # Django 4.2 — create_defaults + dict choices + db_default are all 5.0+
from django.db import models


TIER_CHOICES = {"bronze": "Bronze", "gold": "Gold"}


class Membership(models.Model):
    tier = models.CharField(max_length=12, choices=TIER_CHOICES)
    seat_count = models.IntegerField(db_default=1)


class MembershipQuerySet(models.QuerySet):
    def ensure_default(self, account_id):
        obj, _ = self.update_or_create(
            account_id=account_id,
            create_defaults={"seat_count": 4},
            defaults={"seat_count": 1},
        )
        return obj
```

Why it fails: dict-based `choices`, `Field.db_default`, and the `create_defaults=` kwarg on `update_or_create()` all landed in 5.0; on 4.2 the model raises `TypeError` on `db_default`, `choices` iterates the dict as `(key, value)` pairs incorrectly, and `update_or_create()` rejects `create_defaults`. Fix: use a list-of-tuples `choices`, an app-level `default=1`, and merge create-time values into `defaults` on 4.2.

### §2 — CheckConstraint(check=...) in new code on any version >=5.1 is a flag

**Simple — right**

```python  # Django 5.1+
from django.db import models


class Order(models.Model):
    total = models.DecimalField(max_digits=10, decimal_places=2)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=models.Q(total__gte=0),
                name="order_total_non_negative",
            ),
        ]
```

**Simple — wrong** — violates: "CheckConstraint(check=...) in new code is a flag on any version ≥5.1 (dies in 6.0)"

```python  # Django 5.1+
from django.db import models


class Order(models.Model):
    total = models.DecimalField(max_digits=10, decimal_places=2)

    class Meta:
        constraints = [
            models.CheckConstraint(
                check=models.Q(total__gte=0),
                name="order_total_non_negative",
            ),
        ]
```

Why it fails: `CheckConstraint(check=...)` was deprecated in 5.1 in favor of `condition=` and is removed in 6.0, so new code written with `check=` is dead-on-arrival for the next upgrade. Fix: write `condition=` on any project at 5.1 or newer.

**Complex — right**

```python  # Django 5.1+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("billing", "0007_order")]

    operations = [
        migrations.AddConstraint(
            model_name="order",
            constraint=models.CheckConstraint(
                condition=models.Q(total__gte=0) & models.Q(currency__isnull=False),
                name="order_total_and_currency_valid",
            ),
        ),
    ]
```

**Complex — wrong**

```python  # Django 5.1+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("billing", "0007_order")]

    operations = [
        migrations.AddConstraint(
            model_name="order",
            constraint=models.CheckConstraint(
                check=models.Q(total__gte=0) & models.Q(currency__isnull=False),
                name="order_total_and_currency_valid",
            ),
        ),
    ]
```

Why it fails: the same `check=` keyword deprecated in 5.1 is baked into a migration operation; the migration file will hard-fail on 6.0 when the keyword is removed, blocking every subsequent migrate. Fix: emit `condition=` in the generated migration (regenerate under 5.1+ so `makemigrations` writes `condition=`).

### §3 — {'pool':...} in project below 5.1 or on psycopg2 is a configuration error

**Simple — right**

```python  # Django 5.1+ with psycopg 3 + psycopg[pool]
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "OPTIONS": {"pool": {"min_size": 2, "max_size": 4, "timeout": 10}},
    }
}
```

**Simple — wrong** — violates: "{'pool': ...} in a project below 5.1 or on psycopg2 is a configuration error, not a tuning option"

```python  # Django 4.2 — 'pool' is not recognized here
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 600,
        "OPTIONS": {"pool": True},
    }
}
```

Why it fails: native PostgreSQL connection pooling via the `pool` OPTION arrived in 5.1 and requires psycopg 3 with `psycopg[pool]`; on 4.2 (or on psycopg2) `pool` is an unrecognized `OPTIONS` key that raises `ImproperlyConfigured` at connection setup, and it is mutually incompatible with `CONN_MAX_AGE`. Fix: remove `pool` on sub-5.1 or psycopg2 setups and rely on `CONN_MAX_AGE` (or an external pooler).

**Complex — right**

```python  # Django 5.1+ with psycopg 3
import os


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "OPTIONS": {"pool": {"min_size": 4, "max_size": 20, "timeout": 5}},
    }
}
```

**Complex — wrong**

```python  # Django 5.0 — 'pool' predates native pooling; psycopg2 has no pool support
import os


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "CONN_MAX_AGE": 300,
        "OPTIONS": {
            "pool": {"min_size": 4, "max_size": 20},
            "server_side_binding": True,
        },
    }
}
```

Why it fails: the project is on 5.0 where the `pool` OPTION does not exist yet, so Django raises `ImproperlyConfigured` before serving a request; even reading it as psycopg2 the driver has no pool support, and `pool` conflicts with the `CONN_MAX_AGE` set alongside it. Fix: upgrade to 5.1+ with `psycopg[pool]` before using `pool`, and drop `CONN_MAX_AGE` when the pool manages lifetimes.

### §4 — DB_CASCADE/DB_SET_NULL/DB_SET_DEFAULT skip Python object loading AND signals

**Simple — right**

```python  # Django 6.1
from django.db import models


class Comment(models.Model):
    article = models.ForeignKey(
        "Article", on_delete=models.CASCADE, related_name="comments"
    )
```

**Simple — wrong** — violates: "These skip Python object loading and skip pre_delete/post_delete signals — flag any migration to DB_CASCADE on models with delete signal receivers"

```python  # Django 6.1
from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver


class Comment(models.Model):
    article = models.ForeignKey(
        "Article", on_delete=models.DB_CASCADE, related_name="comments"
    )


@receiver(post_delete, sender=Comment)
def purge_search_index(sender, instance, **kwargs):
    remove_from_index(instance.pk)
```

Why it fails: `DB_CASCADE` emits an SQL `ON DELETE CASCADE` clause and never loads the child rows into Python, so `post_delete` never fires and `purge_search_index` never runs — the search index silently keeps deleted rows. Fix: use `on_delete=models.CASCADE` (Python-level) whenever a `pre_delete`/`post_delete` receiver must run for the child.

**Complex — right**

```python  # Django 6.1
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [("catalog", "0012_lineitem")]

    operations = [
        migrations.AlterField(
            model_name="lineitem",
            name="cart",
            field=models.ForeignKey(
                on_delete=models.CASCADE,
                to="catalog.cart",
                related_name="line_items",
            ),
        ),
    ]
```

**Complex — wrong**

```python  # Django 6.1
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0012_lineitem")]

    operations = [
        migrations.AlterField(
            model_name="lineitem",
            name="cart",
            field=models.ForeignKey(
                on_delete=models.DB_CASCADE,
                to="catalog.cart",
                related_name="line_items",
            ),
        ),
    ]
```

Why it fails: switching `LineItem.cart` to `DB_CASCADE` generates a real `ALTER TABLE` that adds an SQL `ON DELETE CASCADE` constraint and bypasses every `pre_delete`/`post_delete` receiver on `LineItem`; any inventory-decrement or audit-log signal on line items is silently skipped when a cart is deleted at the DB level. Fix: keep Python-level `CASCADE` on models with delete receivers, and treat any `DB_CASCADE` migration as a signal-behavior review, not a mechanical schema change.

### §5 — Bare select_related() deprecated in 6.1 — flag only on 6.1+ projects

**Simple — right**

```python  # Django 6.1
from django.db import models


class BookQuerySet(models.QuerySet):
    def with_author(self):
        return self.select_related("author")
```

**Simple — wrong** — violates: "select_related() with no arguments (use explicit fields or FETCH_PEERS)"

```python  # Django 6.1
from django.db import models


class BookQuerySet(models.QuerySet):
    def with_author(self):
        return self.select_related()
```

Why it fails: bare `select_related()` (no field arguments) is deprecated in 6.1 and raises a `RemovedInDjango`-cycle warning; it also eagerly joins every FK, which is the behavior the deprecation targets. Fix: name the relations explicitly, e.g. `select_related("author")`, on 6.1+ projects.

**Complex — right**

```python  # Django 6.1
from django.db import models


class OrderQuerySet(models.QuerySet):
    def for_dashboard(self):
        return self.select_related("customer", "customer__region")


class OrderManager(models.Manager.from_queryset(OrderQuerySet)):
    def dashboard_rows(self):
        return self.get_queryset().for_dashboard().order_by("-created_at")
```

**Complex — wrong**

```python  # Django 6.1
from django.db import models


class OrderQuerySet(models.QuerySet):
    def for_dashboard(self):
        return self.select_related()


class OrderManager(models.Manager.from_queryset(OrderQuerySet)):
    def dashboard_rows(self):
        return self.get_queryset().for_dashboard().order_by("-created_at")
```

Why it fails: the dashboard queryset uses argument-less `select_related()`, which is deprecated on 6.1 and joins all FKs indiscriminately instead of the two relations the view actually reads. Fix: pass the exact relations (`select_related("customer", "customer__region")`), or adopt `fetch_mode(models.FETCH_PEERS)` on 6.1+.

### §6 — 6.0 custom-expression audit: as_sql() must return params as tuple not list

**Simple — right**

```python  # Django 6.0
from django.db.models import Func


class UpperTrim(Func):
    function = "UPPER"
    template = "%(function)s(TRIM(%(expressions)s))"

    def as_sql(self, compiler, connection, **extra_context):
        sql, params = super().as_sql(compiler, connection, **extra_context)
        return sql, tuple(params)
```

**Simple — wrong** — violates: "as_sql() must return params as a tuple, not a list"

```python  # Django 6.0
from django.db.models import Func


class UpperTrim(Func):
    function = "UPPER"
    template = "%(function)s(TRIM(%(expressions)s))"

    def as_sql(self, compiler, connection, **extra_context):
        return "UPPER(TRIM(%s))", ["  hello  "]
```

Why it fails: on 6.0 a custom `as_sql()` returning `(sql, [params_list])` breaks subtly because the compiler now requires params as a tuple; a list param leaks through query composition and mismatches on concatenation. Fix: return `(sql, tuple(params))` from every custom `as_sql()`.

**Complex — right**

```python  # Django 6.0
from django.db.models import Func


class DateBucket(Func):
    function = "DATE_TRUNC"
    arity = 2

    def as_sql(self, compiler, connection, **extra_context):
        sql, params = super().as_sql(compiler, connection, **extra_context)
        return sql, tuple(params)


class ReportQuerySet:
    def monthly(self, qs):
        return qs.annotate(bucket=DateBucket("month", "created_at"))
```

**Complex — wrong**

```python  # Django 6.0
from django.db.models import Func


class DateBucket(Func):
    function = "DATE_TRUNC"
    arity = 2

    def as_sql(self, compiler, connection, **extra_context):
        sql = "DATE_TRUNC(%s, %s)"
        params = ["month", "created_at"]
        return sql, params


class ReportQuerySet:
    def monthly(self, qs):
        return qs.annotate(bucket=DateBucket("month", "created_at"))
```

Why it fails: `DateBucket.as_sql()` returns `params` as a list; when this annotation is combined with other expressions in the report queryset, 6.0's compiler mishandles the list-typed params during SQL composition. Fix: coerce the return to `(sql, tuple(params))` (and prefer delegating to `super().as_sql()`).

### §7 — 4.2 Review rule: index_together in a 4.2 project must be flagged

**Simple — right**

```python  # Django 4.2
from django.db import models


class Event(models.Model):
    user_id = models.IntegerField()
    occurred_on = models.DateField()

    class Meta:
        indexes = [models.Index(fields=["user_id", "occurred_on"])]
```

**Simple — wrong** — violates: "never introduce a new index_together"

```python  # Django 4.2
from django.db import models


class Event(models.Model):
    user_id = models.IntegerField()
    occurred_on = models.DateField()

    class Meta:
        index_together = [["user_id", "occurred_on"]]
```

Why it fails: `Meta.index_together` is deprecated in 4.2 and removed entirely in 5.1, so any new `index_together` is dead-on-arrival and blocks the next upgrade. Fix: declare the composite index with `Meta.indexes = [models.Index(fields=[...])]`.

**Complex — right**

```python  # Django 4.2
from django.db import models


class PageView(models.Model):
    session_id = models.CharField(max_length=40)
    path = models.CharField(max_length=200)
    viewed_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["session_id", "viewed_at"], name="pv_session_time"),
            models.Index(fields=["path"], name="pv_path"),
        ]
```

**Complex — wrong**

```python  # Django 4.2
from django.db import models


class PageView(models.Model):
    session_id = models.CharField(max_length=40)
    path = models.CharField(max_length=200)
    viewed_at = models.DateTimeField()

    class Meta:
        index_together = [["session_id", "viewed_at"]]
        indexes = [models.Index(fields=["path"], name="pv_path")]
```

Why it fails: the model mixes a new `index_together` alongside modern `indexes`; the `index_together` composite index vanishes when the project reaches 5.1, silently dropping the `session_id`/`viewed_at` covering index and degrading query plans. Fix: move the composite into `Meta.indexes` as a named `models.Index` and delete `index_together`.

### §8 — 4.2 Behavior change: update_or_create() passes update_fields to Model.save()

**Simple — right**

```python  # Django 4.2+
from django.db import models
from django.utils import timezone


class Profile(models.Model):
    handle = models.CharField(max_length=30)
    display_name = models.CharField(max_length=60)
    updated_at = models.DateTimeField(null=True)

    def save(self, *args, update_fields=None, **kwargs):
        self.updated_at = timezone.now()
        if update_fields is not None:
            update_fields = {*update_fields, "updated_at"}
        super().save(*args, update_fields=update_fields, **kwargs)
```

**Simple — wrong** — violates: "custom save() methods that mutate extra fields must add them to update_fields before calling super(), or those writes are silently dropped"

```python  # Django 4.2+
from django.db import models
from django.utils import timezone


class Profile(models.Model):
    handle = models.CharField(max_length=30)
    display_name = models.CharField(max_length=60)
    updated_at = models.DateTimeField(null=True)

    def save(self, *args, **kwargs):
        self.updated_at = timezone.now()
        super().save(*args, **kwargs)
```

Why it fails: as of 4.2 `update_or_create()` forwards `update_fields` to `save()`; when that set is present but does not include `updated_at`, the mutation to `updated_at` is silently dropped because the `UPDATE` only writes the listed columns. Fix: add every field the custom `save()` mutates into `update_fields` before calling `super().save()`.

**Complex — right**

```python  # Django 4.2+
from django.db import models
from django.utils import timezone


class Subscription(models.Model):
    account_id = models.IntegerField()
    plan = models.CharField(max_length=20)
    renewed_at = models.DateTimeField(null=True)

    def save(self, *args, update_fields=None, **kwargs):
        self.renewed_at = timezone.now()
        if update_fields is not None:
            update_fields = {*update_fields, "renewed_at"}
        super().save(*args, update_fields=update_fields, **kwargs)


class SubscriptionManager(models.Manager):
    def set_plan(self, account_id, plan):
        obj, _ = self.update_or_create(
            account_id=account_id, defaults={"plan": plan}
        )
        return obj
```

**Complex — wrong**

```python  # Django 4.2+
from django.db import models
from django.utils import timezone


class Subscription(models.Model):
    account_id = models.IntegerField()
    plan = models.CharField(max_length=20)
    renewed_at = models.DateTimeField(null=True)

    def save(self, *args, **kwargs):
        self.renewed_at = timezone.now()
        super().save(*args, **kwargs)


class SubscriptionManager(models.Manager):
    def set_plan(self, account_id, plan):
        obj, _ = self.update_or_create(
            account_id=account_id, defaults={"plan": plan}
        )
        return obj
```

Why it fails: `set_plan()` calls `update_or_create()`, which on the update path passes `update_fields={"plan"}` into `save()`; the custom `save()` sets `renewed_at` but never adds it to `update_fields`, so the timestamp write is discarded and `renewed_at` never advances on plan changes. Fix: have `save()` accept `update_fields`, union in `renewed_at` when it is not None, and forward it to `super()`.

### §9 — 5.2 Review rule: CompositePrimaryKey has limitations — verify each usage

**Simple — right**

```python  # Django 5.2
from django.db import models


class Enrollment(models.Model):
    pk = models.CompositePrimaryKey("course_id", "student_id")
    course_id = models.IntegerField()
    student_id = models.IntegerField()
    grade = models.CharField(max_length=2, null=True)
```

**Simple — wrong** — violates: "subquery lookups beyond __in and raw() support arrive only in 6.0. Verify each usage ... before approving"

```python  # Django 5.2
from django.db import models


class Enrollment(models.Model):
    pk = models.CompositePrimaryKey("course_id", "student_id")
    course_id = models.IntegerField()
    student_id = models.IntegerField()
    grade = models.CharField(max_length=2, null=True)


class EnrollmentQuerySet(models.QuerySet):
    def missing_grade(self):
        graded = self.exclude(grade__isnull=True)
        return self.filter(pk=models.Subquery(graded.values("pk")))
```

Why it fails: on 5.2 a composite `pk` only supports the `__in` subquery lookup; using `pk=Subquery(...)` (a scalar subquery lookup beyond `__in`) is unsupported until 6.0 and does not resolve correctly against the composite key. Fix: on 5.2 restrict composite-pk subqueries to `pk__in=Subquery(...)` (or upgrade to 6.0 for broader lookups).

**Complex — right**

```python  # Django 5.2
from django.db import models


class TeamMember(models.Model):
    pk = models.CompositePrimaryKey("team_id", "user_id")
    team_id = models.IntegerField()
    user_id = models.IntegerField()
    role = models.CharField(max_length=20)


class TeamMemberQuerySet(models.QuerySet):
    def in_teams(self, memberships):
        keys = [(team_id, user_id) for team_id, user_id in memberships]
        return self.filter(pk__in=keys)


class TeamMemberManager(models.Manager.from_queryset(TeamMemberQuerySet)):
    def active_rows(self, pairs):
        return self.get_queryset().in_teams(pairs)
```

**Complex — wrong**

```python  # Django 5.2
from django.db import models


class TeamMember(models.Model):
    pk = models.CompositePrimaryKey("team_id", "user_id")
    team_id = models.IntegerField()
    user_id = models.IntegerField()
    role = models.CharField(max_length=20)


class TeamMemberQuerySet(models.QuerySet):
    def in_active_teams(self, active_qs):
        return self.raw(
            "SELECT * FROM app_teammember WHERE (team_id, user_id) IN %s",
            [tuple(active_qs.values_list("pk", flat=True))],
        )


class TeamMemberManager(models.Manager.from_queryset(TeamMemberQuerySet)):
    pass
```

Why it fails: `in_active_teams()` reaches for `raw()` over a composite-pk model, but `raw()` support for `CompositePrimaryKey` arrives only in 6.0; on 5.2 the composite `pk` does not round-trip through `raw()` result mapping, so instances come back with an unusable primary key. Fix: on 5.2 use `pk__in=[(a, b), ...]` tuples via the ORM and defer `raw()`/scalar-subquery composite lookups until the project is on 6.0.

### §10 — 6.1 Recommend FETCH_RAISE in test settings on 6.1+ projects

**Simple — right**

```python  # Django 6.1 — test settings
from django.db import models


class ForwardingManager(models.Manager):
    def get_queryset(self):
        return super().get_queryset().fetch_mode(models.FETCH_RAISE)
```

**Simple — wrong** — violates: "Recommend FETCH_RAISE in test settings on 6.1+ projects to make N+1 a hard failure"

```python  # Django 6.1 — test settings
from django.db import models


class ForwardingManager(models.Manager):
    def get_queryset(self):
        return super().get_queryset().fetch_mode(models.FETCH_ONE)
```

Why it fails: there is no Django setting that sets a global or per-database fetch mode; the only documented default mechanism is a custom manager whose `get_queryset()` applies `.fetch_mode(...)` to every queryset the manager hands back. `FETCH_ONE` is the legacy default that lazily loads each unfetched field per instance, so N+1 access patterns stay silent in tests instead of failing; `FETCH_RAISE` is the 6.1 tripwire that turns lazy fetches into a hard error. Fix: override `get_queryset()` in a custom manager to return `.fetch_mode(models.FETCH_RAISE)` so an unbatched lazy load raises `FieldFetchBlocked`.

**Complex — right**

```python  # Django 6.1
from django.db import models


class ArticleQuerySet(models.QuerySet):
    def for_feed(self):
        return self.select_related("author").fetch_mode(models.FETCH_RAISE)


class ArticleManager(models.Manager.from_queryset(ArticleQuerySet)):
    def feed(self):
        return self.get_queryset().for_feed()
```

**Complex — wrong**

```python  # Django 6.1
from django.db import models


class ArticleQuerySet(models.QuerySet):
    def for_feed(self):
        return self.fetch_mode(models.FETCH_ONE)


class ArticleManager(models.Manager.from_queryset(ArticleQuerySet)):
    def feed(self):
        return self.get_queryset().for_feed()
```

Why it fails: the feed queryset pins `FETCH_ONE`, which reinstates per-instance lazy loading and lets an N+1 over `author` slip through tests undetected on a 6.1 project. Fix: run tests under `FETCH_RAISE` (via the queryset `fetch_mode(models.FETCH_RAISE)` or the test-settings default) so any unbatched access raises `FieldFetchBlocked`.
