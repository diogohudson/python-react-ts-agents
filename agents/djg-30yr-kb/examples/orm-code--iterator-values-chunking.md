# djg-30yr examples — orm-code.md § iterator(), values(), chunking
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — For large scans touched once, use .iterator(chunk_size=N)
**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    amount_cents = models.BigIntegerField()
    is_reconciled = models.BooleanField(default=False)


def reconcile_all():
    for invoice in Invoice.objects.all().iterator(chunk_size=2000):
        _reconcile(invoice)


def _reconcile(invoice):
    invoice.is_reconciled = True
```
**Simple — wrong** — violates: "without `iterator()`, a full-table loop holds every instance in memory"
```python
from django.db import models


class Invoice(models.Model):
    amount_cents = models.BigIntegerField()
    is_reconciled = models.BooleanField(default=False)


def reconcile_all():
    for invoice in Invoice.objects.all():
        _reconcile(invoice)


def _reconcile(invoice):
    invoice.is_reconciled = True
```
Why it fails: a plain `all()` loop populates `_result_cache`, so every row's model instance stays resident for the whole scan — memory grows linearly with table size. Fix: append `.iterator(chunk_size=2000)` so the cache is bypassed and only one chunk is resident.

**Complex — right**
```python
import csv

from django.db import models
from django.http import StreamingHttpResponse


class MeterReading(models.Model):
    device_serial = models.CharField(max_length=64)
    kwh = models.DecimalField(max_digits=12, decimal_places=3)
    recorded_at = models.DateTimeField()


class ReadingQuerySet(models.QuerySet):
    def for_export(self):
        return self.order_by("recorded_at").values_list(
            "device_serial", "kwh", "recorded_at"
        )


class _Echo:
    def write(self, value):
        return value


def stream_readings():
    writer = csv.writer(_Echo())
    rows = MeterReading.objects.for_export().iterator(chunk_size=2000)

    def generate():
        for row in rows:
            yield writer.writerow(row)

    return StreamingHttpResponse(generate(), content_type="text/csv")
```
**Complex — wrong**
```python
import csv

from django.db import models
from django.http import StreamingHttpResponse


class MeterReading(models.Model):
    device_serial = models.CharField(max_length=64)
    kwh = models.DecimalField(max_digits=12, decimal_places=3)
    recorded_at = models.DateTimeField()


class ReadingQuerySet(models.QuerySet):
    def for_export(self):
        return self.order_by("recorded_at").values_list(
            "device_serial", "kwh", "recorded_at"
        )


class _Echo:
    def write(self, value):
        return value


def stream_readings():
    writer = csv.writer(_Echo())
    rows = list(MeterReading.objects.for_export())

    def generate():
        for row in rows:
            yield writer.writerow(row)

    return StreamingHttpResponse(generate(), content_type="text/csv")
```
Why it fails: `list(...)` materializes the entire result set into worker memory before streaming begins, defeating the point of `StreamingHttpResponse` and holding every row resident. Fix: feed the generator from `.iterator(chunk_size=2000)` so memory stays flat across the download.

### §2 — prefetch_related + iterator(): ONLY works if chunk_size provided
**Simple — right**
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    tags = models.ManyToManyField("Tag", related_name="books")


class Tag(models.Model):
    label = models.CharField(max_length=50)


def index_books():
    qs = Book.objects.prefetch_related("tags")
    for book in qs.iterator(chunk_size=1000):
        _index(book, list(book.tags.all()))


def _index(book, tags):
    return (book.pk, [tag.label for tag in tags])
```
**Simple — wrong** — violates: "iterator() without chunk_size on a prefetched queryset silently drops the prefetch"
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    tags = models.ManyToManyField("Tag", related_name="books")


class Tag(models.Model):
    label = models.CharField(max_length=50)


def index_books():
    qs = Book.objects.prefetch_related("tags")
    for book in qs.iterator():
        _index(book, list(book.tags.all()))


def _index(book, tags):
    return (book.pk, [tag.label for tag in tags])
```
Why it fails: `iterator()` without `chunk_size` cannot batch parents to run the prefetch, so Django silently skips it and `book.tags.all()` fires a fresh query per row — an N+1 with the prefetch still written in the code. Fix: pass `chunk_size` to `iterator()` so the prefetch is actually performed per chunk.

**Complex — right**
```python
from django.db import models


class Warehouse(models.Model):
    code = models.CharField(max_length=16)


class Shipment(models.Model):
    warehouse = models.ForeignKey(
        Warehouse, on_delete=models.PROTECT, related_name="shipments"
    )
    lines = models.ManyToManyField("Sku", related_name="shipments")


class Sku(models.Model):
    part_number = models.CharField(max_length=64)


class ShipmentQuerySet(models.QuerySet):
    def with_lines(self):
        return self.select_related("warehouse").prefetch_related("lines")


def summarize_shipments():
    totals = {}
    for shipment in Shipment.objects.with_lines().iterator(chunk_size=500):
        totals[shipment.warehouse.code] = len(shipment.lines.all())
    return totals
```
**Complex — wrong**
```python
from django.db import models


class Warehouse(models.Model):
    code = models.CharField(max_length=16)


class Shipment(models.Model):
    warehouse = models.ForeignKey(
        Warehouse, on_delete=models.PROTECT, related_name="shipments"
    )
    lines = models.ManyToManyField("Sku", related_name="shipments")


class Sku(models.Model):
    part_number = models.CharField(max_length=64)


class ShipmentQuerySet(models.QuerySet):
    def with_lines(self):
        return self.select_related("warehouse").prefetch_related("lines")


def summarize_shipments():
    totals = {}
    for shipment in Shipment.objects.with_lines().iterator():
        totals[shipment.warehouse.code] = len(shipment.lines.all())
    return totals
```
Why it fails: the queryset advertises `prefetch_related("lines")`, but `iterator()` with no `chunk_size` discards it; `len(shipment.lines.all())` then issues one M2M query per shipment. Fix: call `.iterator(chunk_size=500)` so the M2M prefetch runs and `lines.all()` reads from the populated cache.

### §3 — On PostgreSQL, iterator() uses server-side cursors; behind PgBouncer set DISABLE_SERVER_SIDE_CURSORS
**Simple — right**
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "pgbouncer",
        "PORT": 6432,
        "DISABLE_SERVER_SIDE_CURSORS": True,
    }
}
```
**Simple — wrong** — violates: "set DATABASES[...]['DISABLE_SERVER_SIDE_CURSORS'] = True in that topology"
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "pgbouncer",
        "PORT": 6432,
    }
}
```
Why it fails: behind PgBouncer in transaction-pooling mode the named server-side cursor `iterator()` opens is not guaranteed the same backend connection on the next fetch, producing `cursor "_django_curs..." does not exist`. Fix: set `DISABLE_SERVER_SIDE_CURSORS: True` on that database config.

**Complex — right**
```python
import os

from django.db import models


class AuditEvent(models.Model):
    payload = models.JSONField()
    created_at = models.DateTimeField(auto_now_add=True)


BEHIND_TRANSACTION_POOLER = os.environ.get("DB_POOL_MODE") == "transaction"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "PORT": int(os.environ["DB_PORT"]),
        "DISABLE_SERVER_SIDE_CURSORS": BEHIND_TRANSACTION_POOLER,
    }
}


def stream_audit_events():
    for event in AuditEvent.objects.order_by("pk").iterator(chunk_size=2000):
        yield event.payload
```
**Complex — wrong**
```python
import os

from django.db import models


class AuditEvent(models.Model):
    payload = models.JSONField()
    created_at = models.DateTimeField(auto_now_add=True)


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "PORT": int(os.environ["DB_PORT"]),
    }
}


def stream_audit_events():
    for event in AuditEvent.objects.order_by("pk").iterator(chunk_size=2000):
        yield event.payload
```
Why it fails: the DB is fronted by PgBouncer transaction pooling but the config omits `DISABLE_SERVER_SIDE_CURSORS`, so the second chunk fetch lands on a different pooled backend and the server-side cursor is gone, raising `cursor "_django_curs..." does not exist`. Fix: set `DISABLE_SERVER_SIDE_CURSORS` (here keyed off the pool mode) so `iterator()` falls back to client-side chunked fetching.

### §4 — Use values()/values_list() for raw data, not model instances
**Simple — right**
```python
from django.db import models


class Product(models.Model):
    sku = models.CharField(max_length=64)
    price_cents = models.IntegerField()


def price_lookup():
    return dict(Product.objects.values_list("sku", "price_cents"))
```
**Simple — wrong** — violates: "Use values()/values_list() for raw data, not model instances"
```python
from django.db import models


class Product(models.Model):
    sku = models.CharField(max_length=64)
    price_cents = models.IntegerField()


def price_lookup():
    return {p.sku: p.price_cents for p in Product.objects.all()}
```
Why it fails: iterating full model instances pays `__init__` and descriptor overhead per row purely to read two scalar columns. Fix: pull tuples with `.values_list("sku", "price_cents")` and skip instance construction entirely.

**Complex — right**
```python
from django.db import models


class Category(models.Model):
    name = models.CharField(max_length=100)


class Listing(models.Model):
    category = models.ForeignKey(
        Category, on_delete=models.CASCADE, related_name="listings"
    )
    title = models.CharField(max_length=200)
    view_count = models.IntegerField(default=0)


class ListingQuerySet(models.QuerySet):
    def report_rows(self):
        return self.values(
            "title", "view_count", "category__name"
        ).order_by("-view_count")


def build_report():
    return list(Listing.objects.report_rows().iterator(chunk_size=1000))
```
**Complex — wrong**
```python
from django.db import models


class Category(models.Model):
    name = models.CharField(max_length=100)


class Listing(models.Model):
    category = models.ForeignKey(
        Category, on_delete=models.CASCADE, related_name="listings"
    )
    title = models.CharField(max_length=200)
    view_count = models.IntegerField(default=0)


class ListingQuerySet(models.QuerySet):
    def report_rows(self):
        return self.prefetch_related("category").order_by("-view_count")


def build_report():
    rows = []
    for listing in Listing.objects.report_rows().iterator(chunk_size=1000):
        rows.append(
            {
                "title": listing.title,
                "view_count": listing.view_count,
                "category__name": listing.category.name,
            }
        )
    return rows
```
Why it fails: the report only needs three scalars per row, yet it builds full `Listing` instances, paying model instantiation and descriptor overhead. With `chunk_size=1000` the `prefetch_related("category")` still runs, so `listing.category.name` is served from the populated cache — the wasted work is the instance construction, not N+1. Fix: read the columns directly with `.values("title", "view_count", "category__name")`, expressing the join as a double-underscore field.

### §5 — values('fk') returns FK id under relation name
**Simple — right**
```python
from django.db import models


class Blog(models.Model):
    title = models.CharField(max_length=200)


class Entry(models.Model):
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def blog_ids():
    return [row["blog"] for row in Entry.objects.values("blog")]
```
**Simple — wrong** — violates: "code reading result['blog'] as an object is a latent bug"
```python
from django.db import models


class Blog(models.Model):
    title = models.CharField(max_length=200)


class Entry(models.Model):
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def blog_titles():
    return [row["blog"].title for row in Entry.objects.values("blog")]
```
Why it fails: `values("blog")` returns the FK integer under the key `"blog"` (identical to `values("blog_id")`), not a `Blog` instance, so `row["blog"].title` raises `AttributeError` on an int. Fix: select the related column explicitly with `.values("blog__title")` and read `row["blog__title"]`.

**Complex — right**
```python
from collections import defaultdict

from django.db import models


class Team(models.Model):
    name = models.CharField(max_length=120)


class Member(models.Model):
    team = models.ForeignKey(Team, on_delete=models.CASCADE, related_name="members")
    email = models.EmailField()


class MemberQuerySet(models.QuerySet):
    def team_email_index(self):
        return self.values("team", "email")


def group_emails_by_team():
    index = defaultdict(list)
    for row in Member.objects.team_email_index().iterator(chunk_size=1000):
        index[row["team"]].append(row["email"])
    return index
```
**Complex — wrong**
```python
from collections import defaultdict

from django.db import models


class Team(models.Model):
    name = models.CharField(max_length=120)


class Member(models.Model):
    team = models.ForeignKey(Team, on_delete=models.CASCADE, related_name="members")
    email = models.EmailField()


class MemberQuerySet(models.QuerySet):
    def team_email_index(self):
        return self.values("team", "email")


def group_emails_by_team():
    index = defaultdict(list)
    for row in Member.objects.team_email_index().iterator(chunk_size=1000):
        index[row["team"].name].append(row["email"])
    return index
```
Why it fails: `values("team", ...)` yields the team FK id under `"team"`, so `row["team"].name` treats an integer as a `Team` and raises `AttributeError`. Fix: key on the id directly (`row["team"]`) or add `"team__name"` to `values()` and read that column.

### §6 — For batch jobs, pair iterator() with bulk writes
**Simple — right**
```python
from django.db import models


class Subscriber(models.Model):
    email = models.EmailField()
    is_stale = models.BooleanField(default=False)


def flag_stale(stale_ids):
    batch = []
    for sub in Subscriber.objects.filter(pk__in=stale_ids).iterator(chunk_size=1000):
        sub.is_stale = True
        batch.append(sub)
    Subscriber.objects.bulk_update(batch, ["is_stale"], batch_size=1000)
```
**Simple — wrong** — violates: "per-row .save() inside an iterator loop is the classic 1-read + N-writes pattern"
```python
from django.db import models


class Subscriber(models.Model):
    email = models.EmailField()
    is_stale = models.BooleanField(default=False)


def flag_stale(stale_ids):
    for sub in Subscriber.objects.filter(pk__in=stale_ids).iterator(chunk_size=1000):
        sub.is_stale = True
        sub.save(update_fields=["is_stale"])
```
Why it fails: calling `.save()` inside the iterator loop emits one UPDATE per row — the 1-read + N-writes pattern that saturates the DB on large batches. Fix: accumulate the touched instances and issue one `bulk_update(..., batch_size=1000)`.

**Complex — right**
```python
from django.db import models, transaction


class RawEvent(models.Model):
    body = models.JSONField()
    processed = models.BooleanField(default=False)


class NormalizedEvent(models.Model):
    kind = models.CharField(max_length=64)
    actor_id = models.BigIntegerField()


def normalize_events():
    pending = RawEvent.objects.filter(processed=False)
    to_create = []
    for event in pending.iterator(chunk_size=2000):
        to_create.append(
            NormalizedEvent(kind=event.body["kind"], actor_id=event.body["actor_id"])
        )
    with transaction.atomic():
        NormalizedEvent.objects.bulk_create(to_create, batch_size=1000)
        pending.update(processed=True)
```
**Complex — wrong**
```python
from django.db import models


class RawEvent(models.Model):
    body = models.JSONField()
    processed = models.BooleanField(default=False)


class NormalizedEvent(models.Model):
    kind = models.CharField(max_length=64)
    actor_id = models.BigIntegerField()


def normalize_events():
    pending = RawEvent.objects.filter(processed=False)
    for event in pending.iterator(chunk_size=2000):
        NormalizedEvent.objects.create(
            kind=event.body["kind"], actor_id=event.body["actor_id"]
        )
        event.processed = True
        event.save(update_fields=["processed"])
```
Why it fails: each iteration fires two writes (an INSERT via `create()` plus an UPDATE via `save()`), turning a scan of N rows into 2N write round-trips. Fix: collect the new rows and batch them with `bulk_create(..., batch_size=1000)`, then flip the source rows in one `queryset.update()`.
