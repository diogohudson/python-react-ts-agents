# djg-30yr examples — dba.md § JSONField indexing
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Exact SQL per lookup: data__key=val
**Simple — right**
```python
from django.db import models


class Event(models.Model):
    data = models.JSONField(default=dict)


nested = Event.objects.filter(data__meta__source="import")
```

**Simple — wrong** — violates: "Nested: `data__a__b` → `("data" #> %s)` — never `-> 'a' -> 'b'` chained; an index built as `((data -> 'a') -> 'b')` will NOT match"
```python
from django.db import migrations


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            "CREATE INDEX event_meta_source ON app_event (((data -> 'meta') -> 'source'));",
            "DROP INDEX event_meta_source;",
        ),
    ]
```
Why it fails: the ORM compiles `data__meta__source` to `(data #> '{meta,source}')`, and Postgres treats the chained `((data -> 'meta') -> 'source')` as a textually different expression — no match. Fix: build the index on `((data #> '{meta,source}'))`.

**Complex — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTextTransform
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.db.models.functions import Upper


class Document(models.Model):
    payload = models.JSONField(default=dict)

    class Meta:
        indexes = [
            GinIndex(
                OpClass(Upper(KeyTextTransform("title", "payload")), name="gin_trgm_ops"),
                name="doc_payload_title_trgm",
            ),
        ]


class DocumentQuerySet(models.QuerySet):
    def status_is(self, value):
        return self.filter(payload__meta__status=value)

    def title_matches(self, term):
        return self.filter(payload__title__icontains=term)
```

**Complex — wrong**
```python
from django.db import models
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.db.models.functions import Upper
from django.db.models.expressions import RawSQL


class Document(models.Model):
    payload = models.JSONField(default=dict)


class DocumentQuerySet(models.QuerySet):
    def status_is(self, value):
        return self.filter(payload__meta__status=value)

    def title_matches(self, term):
        return self.annotate(
            t=RawSQL("(payload -> 'meta' -> 'title')", ())
        ).filter(t__icontains=term)
```
Why it fails: `payload__meta__status` compiles to `#> '{meta,status}'` while the hand-rolled `-> 'meta' -> 'title'` and any index over it use chained `->`, so neither read matches the compiled ORM SQL. Fix: let the ORM generate the path (`payload__meta__title`) and index the same `#>`/`->>` expression it emits.

### §2 — B-tree expression index must match operator byte-for-byte
**Simple — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Order(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("priority", "data"), name="order_priority_jsonb"),
        ]


hot = Order.objects.filter(data__priority=1)
```

**Simple — wrong** — violates: "An index on `((data ->> 'key'))` (text) NEVER serves these lookups"
```python
from django.db import models
from django.db.models.fields.json import KeyTextTransform


class Order(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTextTransform("priority", "data"), name="order_priority_text"),
        ]


hot = Order.objects.filter(data__priority=1)
```
Why it fails: `data__priority=1` compiles to `(data -> 'priority') = %s::jsonb` (jsonb operator), but the index materializes `(data ->> 'priority')` (text) — the planner cannot use a text index for a jsonb comparison, so it seq-scans. Fix: index with `KeyTransform` (`->`), not `KeyTextTransform` (`->>`), for equality on the jsonb value.

**Complex — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTextTransform
from django.contrib.postgres.indexes import OpClass


class Invoice(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(
                OpClass(KeyTextTransform("customer_ref", "data"), name="text_pattern_ops"),
                name="invoice_custref_text",
            ),
        ]


class InvoiceQuerySet(models.QuerySet):
    def ref_prefix(self, prefix):
        return self.filter(data__customer_ref__startswith=prefix)
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Invoice(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("customer_ref", "data"), name="invoice_custref_jsonb"),
        ]


class InvoiceQuerySet(models.QuerySet):
    def ref_prefix(self, prefix):
        return self.filter(data__customer_ref__startswith=prefix)
```
Why it fails: `__startswith` on an extracted key is a text lookup compiling to `(data ->> 'customer_ref') LIKE %s`, so a jsonb `->` index never matches; a LIKE-prefix also needs `text_pattern_ops` (or C collation) to be used. Fix: index `(data ->> 'customer_ref')` with `text_pattern_ops`.

### §3 — No index-only scans for expression indexes
**Simple — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Metric(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("region", "data"), name="metric_region_expr"),
        ]


rows = list(Metric.objects.filter(data__region="us").values_list("id", flat=True))
```

**Simple — wrong** — violates: "even with an expression index on `(data -> 'k')`, the planner does not recognize that an index on f(x) can supply f(x) without visiting the heap, so `.values('data__key')` still detoasts the full document per row"
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Metric(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("region", "data"), name="metric_region_expr"),
        ]


regions = list(Metric.objects.values("data__region"))
```
Why it fails: even with an expression index on `(data -> 'region')` present, the planner will not treat it as covering, so every row is fetched from the heap and the whole document is detoasted to re-extract the key. Fix: expect a heap visit for this shape — promote the key to a real column if index-only reads matter.

**Complex — right**
```python  # Django 5.0+
from django.db import models


class Reading(models.Model):
    data = models.JSONField(default=dict)
    region = models.GeneratedField(
        expression=models.F("data__region"),
        output_field=models.TextField(),
        db_persist=True,
    )

    class Meta:
        indexes = [models.Index(fields=["region"], name="reading_region_idx")]


class ReadingQuerySet(models.QuerySet):
    def region_ids(self, region):
        return self.filter(region=region).values_list("region", flat=True)
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.fields.json import KeyTextTransform


class Reading(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTextTransform("region", "data"), name="reading_region_expr"),
        ]


class ReadingQuerySet(models.QuerySet):
    def region_ids(self, region):
        return self.filter(data__region=region).values_list("data__region", flat=True)
```
Why it fails: the expression index cannot supply an index-only scan, so `.values_list('data__region')` detoasts each full document from the heap; the covering illusion never materializes. Fix: materialize the key as a stored `GeneratedField` and index that real column for a true index-only path.

### §4 — Operator-to-index-type decision table
**Simple — right**
```python
from django.db import models
from django.contrib.postgres.indexes import GinIndex


class Profile(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            GinIndex(fields=["data"], name="profile_data_pathops", opclasses=["jsonb_path_ops"]),
        ]


matches = Profile.objects.filter(data__contains={"role": "admin"})
```

**Simple — wrong** — violates: "`data__key=<val>`, `__in` → B-tree `((data -> 'key'))`. GIN does NOT serve `=` on extracted values"
```python
from django.db import models
from django.contrib.postgres.indexes import GinIndex


class Profile(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            GinIndex(fields=["data"], name="profile_data_gin", opclasses=["jsonb_path_ops"]),
        ]


admins = Profile.objects.filter(data__role="admin")
```
Why it fails: `data__role="admin"` is `(data -> 'role') = %s::jsonb` on an extracted value, which no GIN opclass serves — and `jsonb_path_ops` only serves `@>`. The query seq-scans. Fix: add a B-tree expression index on `((data -> 'role'))` for the equality lookup.

**Complex — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform
from django.contrib.postgres.indexes import GinIndex


class Ticket(models.Model):
    attributes = models.JSONField(default=dict)

    class Meta:
        indexes = [
            GinIndex(fields=["attributes"], name="ticket_attrs_gin"),
            models.Index(KeyTransform("severity", "attributes"), name="ticket_severity_btree"),
        ]


class TicketQuerySet(models.QuerySet):
    def has_label(self, label):
        return self.filter(attributes__has_key=label)

    def by_severity(self, level):
        return self.filter(attributes__severity=level)
```

**Complex — wrong**
```python
from django.db import models
from django.contrib.postgres.indexes import GinIndex


class Ticket(models.Model):
    attributes = models.JSONField(default=dict)

    class Meta:
        indexes = [
            GinIndex(fields=["attributes"], name="ticket_attrs_pathops", opclasses=["jsonb_path_ops"]),
        ]


class TicketQuerySet(models.QuerySet):
    def has_label(self, label):
        return self.filter(attributes__has_key=label)

    def by_severity(self, level):
        return self.filter(attributes__severity=level)
```
Why it fails: `jsonb_path_ops` does not support `has_key` (needs default `jsonb_ops`), and neither GIN opclass serves the `severity` equality on an extracted value. Both reads seq-scan. Fix: use default `jsonb_ops` GIN for `has_key*` plus a B-tree expression index for the equality.

### §5 — GIN limits: cannot serve ORDER BY, range, or equality/LIKE on extracted text
**Simple — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Sample(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("score", "data"), name="sample_score_btree"),
        ]


top = Sample.objects.order_by("data__score")[:20]
```

**Simple — wrong** — violates: "GIN cannot serve ORDER BY, range predicates, or equality/LIKE on extracted text"
```python
from django.db import models
from django.contrib.postgres.indexes import GinIndex


class Sample(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            GinIndex(fields=["data"], name="sample_data_gin"),
        ]


top = Sample.objects.order_by("data__score")[:20]
```
Why it fails: GIN indexes are unordered posting lists; they cannot drive `ORDER BY (data -> 'score')`, so the planner sorts the whole table. Fix: add a B-tree expression index on `((data -> 'score'))` to serve the sort.

**Complex — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform
from django.db.models.functions import Cast


class Reading(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(
                Cast(KeyTransform("temp", "data"), models.FloatField()),
                name="reading_temp_num",
            ),
        ]


class ReadingQuerySet(models.QuerySet):
    def hot(self, threshold):
        return self.annotate(
            temp_num=Cast(KeyTransform("temp", "data"), models.FloatField())
        ).filter(temp_num__gt=threshold).order_by("-temp_num")
```

**Complex — wrong**
```python
from django.db import models
from django.contrib.postgres.indexes import GinIndex


class Reading(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            GinIndex(fields=["data"], name="reading_data_gin"),
        ]


class ReadingQuerySet(models.QuerySet):
    def hot(self, threshold):
        return self.filter(data__temp__gt=threshold).order_by("-data__temp")
```
Why it fails: the range predicate `__gt` and the `ORDER BY` on an extracted value both fall outside GIN's capabilities, so the query seq-scans and sorts on the heap. Fix: build a B-tree index on the cast expression and filter/sort on that same cast.

### §6 — GIN write amplification: any UPDATE touching jsonb defeats HOT
**Simple — right**
```python
from django.contrib.postgres.indexes import GinIndex


read_mostly_index = GinIndex(
    fields=["data"],
    name="doc_data_gin_noupdate",
    fastupdate=False,
)
```

**Simple — wrong** — violates: "For bulk loads: drop the GIN index, bulk load, then recreate"
```python
from django.db import models
from django.contrib.postgres.indexes import GinIndex


class Doc(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [GinIndex(fields=["data"], name="doc_data_gin")]


def bulk_ingest(rows):
    Doc.objects.bulk_create([Doc(data=r) for r in rows], batch_size=1000)
```
Why it fails: trickling every row through the live GIN pending list under `jsonb_ops` pays one entry per key and per value per row, thrashing the pending-list flush during the load. Fix: drop the GIN index, bulk load, then recreate it once (concurrently) so the tree is built in one pass.

**Complex — right**
```python
from django.db import migrations, models
from django.contrib.postgres.operations import RemoveIndexConcurrently, AddIndexConcurrently
from django.contrib.postgres.indexes import GinIndex


def bulk_load_event_payloads(apps, schema_editor):
    Event = apps.get_model("event", "Event")
    batch = []
    for i in range(100000):
        batch.append(Event(payload={"seq": i}))
        if len(batch) == 1000:
            Event.objects.bulk_create(batch)
            batch = []
    Event.objects.bulk_create(batch)


class Migration(migrations.Migration):
    atomic = False

    operations = [
        RemoveIndexConcurrently("event", GinIndex(fields=["payload"], name="event_payload_gin")),
        migrations.RunPython(bulk_load_event_payloads, migrations.RunPython.noop),
        AddIndexConcurrently("event", GinIndex(fields=["payload"], name="event_payload_gin")),
    ]
```

**Complex — wrong**
```python
from celery import shared_task
from django.db import models


class Event(models.Model):
    payload = models.JSONField(default=dict)


@shared_task
def touch_last_seen(event_id, ts):
    event = Event.objects.get(pk=event_id)
    event.payload["last_seen"] = ts
    event.save()
```
Why it fails: writing a single key back into the jsonb column rewrites the whole document, invalidates every GIN entry for the row, and defeats HOT (the update lands on new heap tuples the index must chase). A high-frequency "touch" task multiplies this cost per call. Fix: move volatile fields like `last_seen` out to a real scalar column so the GIN-indexed jsonb stays static.

### §7 — Type-rank ordering trap: jsonb comparison Object > Array > Boolean > Number > String
**Simple — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform
from django.db.models.functions import Cast


class Row(models.Model):
    data = models.JSONField(default=dict)


ok = Row.objects.annotate(
    score=Cast(KeyTransform("score", "data"), models.IntegerField())
).filter(score__gt=10)
```

**Simple — wrong** — violates: "`data__score__gt=10` compares jsonb-to-jsonb ... Rows where score is `true`, `[]`, or `{}` MATCH `__gt=10`"
```python
from django.db import models


class Row(models.Model):
    data = models.JSONField(default=dict)


ok = Row.objects.filter(data__score__gt=10)
```
Why it fails: `data__score__gt=10` runs jsonb-to-jsonb comparison, where booleans/arrays/objects all rank above numbers, so `true`, `[]`, and `{}` values all satisfy `> 10`. Fix: cast to `IntegerField` before comparing so the range is numeric.

**Complex — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform
from django.db.models.functions import Cast


class Listing(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(
                Cast(KeyTransform("price", "data"), models.IntegerField()),
                name="listing_price_int",
            ),
        ]


class ListingQuerySet(models.QuerySet):
    def over(self, floor):
        return self.annotate(
            price_int=Cast(KeyTransform("price", "data"), models.IntegerField())
        ).filter(price_int__gt=floor)
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Listing(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("price", "data"), name="listing_price_jsonb"),
        ]


class ListingQuerySet(models.QuerySet):
    def over(self, floor):
        return self.filter(data__price__gt=floor)
```
Why it fails: the raw `__gt` compares jsonb values by type rank, so any listing whose `price` was written as `"free"`, `true`, or `[]` is wrongly returned as greater than a number; the jsonb index also doesn't guard the type. Fix: annotate with an integer `Cast`, filter on it, and index the identical cast expression.

### §8 — Partial expression indexes: hand-written WHERE ->> never matched by ORM filters
**Simple — right**
```python
from django.db import models


class Job(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(
                models.F("data__owner"),
                name="job_active_owner",
                condition=models.Q(data__status="active"),
            ),
        ]
```

**Simple — wrong** — violates: "A partial-index WHERE clause hand-written with `->>` is never matched by ORM filters (-> vs ->> predicate-implication failure)"
```python
from django.db import migrations


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            "CREATE INDEX job_active_owner ON app_job ((data -> 'owner')) "
            "WHERE (data ->> 'status') = 'active';",
            "DROP INDEX job_active_owner;",
        ),
    ]
```
Why it fails: the ORM filter `data__status="active"` compiles to a `->` jsonb predicate, but the partial index's WHERE uses `->>` text; Postgres cannot prove the index predicate implies the query predicate, so the partial index is skipped. Fix: define the partial index via `condition=Q(data__status="active")` so the predicate matches the ORM byte-for-byte.

**Complex — right**
```python  # Django 5.0+
from django.db import models


class Subscription(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                models.F("data__external_id"),
                name="uniq_subscription_external_id",
                nulls_distinct=False,
            ),
        ]


class SubscriptionQuerySet(models.QuerySet):
    def by_external(self, ext_id):
        return self.filter(data__external_id=ext_id)
```

**Complex — wrong**
```python
from django.db import migrations, models


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            "CREATE UNIQUE INDEX uniq_subscription_external_id "
            "ON app_subscription ((data ->> 'external_id'));",
            "DROP INDEX uniq_subscription_external_id;",
        ),
    ]


class Subscription(models.Model):
    data = models.JSONField(default=dict)
```
Why it fails: the hand-written unique index over `->>` (text) can't be matched by the ORM's `->` filter, absent rows produce distinct NULLs (so duplicate-missing-keys slip through), and there is no reverse-safe constraint object. Fix: express it as a `UniqueConstraint(F('data__external_id'), nulls_distinct=False)` so predicate and null-handling both match.

### §9 — Planner statistics: jsonb statistics near-useless; expression index creates real stats
**Simple — right**
```python
from django.db import migrations


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            "CREATE STATISTICS event_status_stat ON ((data ->> 'status')) FROM app_event;",
            reverse_sql="DROP STATISTICS event_status_stat;",
        ),
    ]
```

**Simple — wrong** — violates: "jsonb statistics are near-useless (whole-document MCVs). Every predicate on the column falls back to hardcoded defaults"
```python
from django.db import models


class Event(models.Model):
    data = models.JSONField(default=dict)


active = Event.objects.filter(data__status="active")
```
Why it fails: with no expression index or extended statistics, the planner has only whole-document MCVs and falls back to `DEFAULT_EQ_SEL = 0.005`, mis-estimating selectivity and choosing bad join/scan plans. Fix: add an expression index or `CREATE STATISTICS` on `(data ->> 'status')` and `ANALYZE`.

**Complex — right**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Order(models.Model):
    data = models.JSONField(default=dict)
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE, related_name="orders")

    class Meta:
        indexes = [
            models.Index(KeyTransform("status", "data"), name="order_status_stat_idx"),
        ]


class Customer(models.Model):
    name = models.TextField()


class OrderQuerySet(models.QuerySet):
    def active_for(self, customer):
        return self.filter(customer=customer, data__status="active")
```

**Complex — wrong**
```python
from django.db import models


class Order(models.Model):
    data = models.JSONField(default=dict)
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE, related_name="orders")


class Customer(models.Model):
    name = models.TextField()


class OrderQuerySet(models.QuerySet):
    def active_for(self, customer):
        return self.filter(customer=customer, data__contains={"status": "active"})
```
Why it fails: the `@>` containment predicate has no per-key statistics, so the planner uses `DEFAULT_MATCHING_SEL = 0.010` and may pick a nested loop that explodes at scale. Fix: rewrite as `data__status="active"` backed by an expression index so real, ANALYZE-refreshed statistics drive the plan.

### §10 — TOAST/detoast: every evaluation of (data -> 'key') decompresses whole document
**Simple — right**
```python
from django.db import models


class Record(models.Model):
    data = models.JSONField(default=dict)
    label = models.TextField()


labels = Record.objects.defer("data").values_list("label", flat=True)
```

**Simple — wrong** — violates: "`Model.save()` without `update_fields` re-writes and re-TOASTs the whole document every time"
```python
from django.db import models


class Record(models.Model):
    data = models.JSONField(default=dict)
    label = models.TextField()


def rename(record, new_label):
    record.label = new_label
    record.save()
```
Why it fails: a full `save()` re-writes every column including the wide jsonb, re-compressing and re-TOASTing the whole document just to change `label`. Fix: pass `update_fields=["label"]` so only the scalar column is written.

**Complex — right**
```python
from django.db import models


class Attachment(models.Model):
    metadata = models.JSONField(default=dict)
    processed_at = models.DateTimeField(null=True)


class AttachmentQuerySet(models.QuerySet):
    def pending(self):
        return self.filter(processed_at__isnull=True).only("id", "processed_at")


def mark_processed(attachment, when):
    attachment.processed_at = when
    attachment.save(update_fields=["processed_at"])
```

**Complex — wrong**
```python
from django.db import models


class Attachment(models.Model):
    metadata = models.JSONField(default=dict)
    processed_at = models.DateTimeField(null=True)


class AttachmentQuerySet(models.QuerySet):
    def pending(self):
        return self.filter(processed_at__isnull=True)


def mark_processed(attachment, when):
    attachment.processed_at = when
    attachment.save()
```
Why it fails: `pending()` loads the full `metadata` document per row (detoasting each one) even though only `processed_at` is used, and the bare `save()` re-TOASTs the whole document to write one timestamp. Fix: `.only()` the needed columns for the read and `update_fields=["processed_at"]` for the write.

### §11 — isnull/None/exclude correctness: data__key=None vs __isnull=True
**Simple — right**
```python
from django.db import models


class Node(models.Model):
    data = models.JSONField(default=dict)


missing = Node.objects.filter(data__parent__isnull=True)
json_null = Node.objects.filter(data__parent=None)
```

**Simple — wrong** — violates: "`exclude(data__key='x')` does NOT return rows missing the key — the exhaustive form requires an explicit `__isnull` arm"
```python
from django.db import models


class Node(models.Model):
    data = models.JSONField(default=dict)


not_x = Node.objects.exclude(data__kind="x")
```
Why it fails: rows where `kind` is missing evaluate `(data -> 'kind')` to SQL NULL, so the `exclude` predicate is neither true nor false and those rows drop out — "not x" silently loses the key-less rows. Fix: add the missing-key arm, e.g. `.exclude(data__kind="x").union(...)` or `Q(data__kind__isnull=True) | ~Q(data__kind="x")`.

**Complex — right**
```python
from django.db import models


class Task(models.Model):
    data = models.JSONField(default=dict, null=False)


class TaskQuerySet(models.QuerySet):
    def not_priority(self, value):
        return self.filter(
            models.Q(data__priority__isnull=True) | ~models.Q(data__priority=value)
        )
```

**Complex — wrong**
```python
from django.db import models


class Task(models.Model):
    data = models.JSONField(default=dict, null=True)


class TaskQuerySet(models.QuerySet):
    def not_priority(self, value):
        return self.exclude(data__priority=value)
```
Why it fails: `exclude(data__priority=value)` omits every task missing the `priority` key, and `null=True` on the field adds a second NULL meaning (SQL NULL vs JSON null vs missing key) that the query never disambiguates. Fix: set `null=False, default=dict` and write the explicit `__isnull` arm alongside the negation.

### §12 — Promote hot keys to real columns when any two of five criteria met
**Simple — right**
```python  # Django 5.0+
from django.db import models
from django.db.models.fields.json import KeyTextTransform


class Ledger(models.Model):
    data = models.JSONField(default=dict)
    status = models.GeneratedField(
        expression=KeyTextTransform("status", "data"),
        output_field=models.TextField(),
        db_persist=True,
    )

    class Meta:
        indexes = [models.Index(fields=["status"], name="ledger_status_idx")]
```

**Simple — wrong** — violates: "The third expression index on one JSONField is an architecture smell requiring column promotion"
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Ledger(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("status", "data"), name="ledger_status_expr"),
            models.Index(KeyTransform("owner", "data"), name="ledger_owner_expr"),
            models.Index(KeyTransform("region", "data"), name="ledger_region_expr"),
        ]
```
Why it fails: three expression indexes on one JSONField each pay TOAST detoast and lack join-quality statistics; the pile-up signals keys that should be first-class columns. Fix: promote the hot keys to `GeneratedField`/real columns with plain indexes.

**Complex — right**
```python  # Django 5.0+
from django.db import models
from django.db.models.fields.json import KeyTextTransform


class Shipment(models.Model):
    data = models.JSONField(default=dict)
    carrier = models.GeneratedField(
        expression=KeyTextTransform("carrier", "data"),
        output_field=models.TextField(),
        db_persist=True,
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["carrier"], name="uniq_shipment_carrier"),
        ]
        indexes = [models.Index(fields=["carrier"], name="shipment_carrier_idx")]


class ShipmentQuerySet(models.QuerySet):
    def for_carrier(self, name):
        return self.filter(carrier=name).order_by("carrier")
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.fields.json import KeyTransform


class Shipment(models.Model):
    data = models.JSONField(default=dict)

    class Meta:
        indexes = [
            models.Index(KeyTransform("carrier", "data"), name="shipment_carrier_expr"),
        ]


class ShipmentQuerySet(models.QuerySet):
    def for_carrier(self, name):
        return self.filter(data__carrier=name).order_by("data__carrier")
```
Why it fails: `carrier` is filtered AND sorted in a hot path AND needs a unique guarantee — three of the promotion criteria — yet it stays a jsonb key with no real statistics, no enforceable uniqueness, and forced detoast on every sort. Fix: promote `carrier` to a stored `GeneratedField` with a plain index and a `UniqueConstraint`.
