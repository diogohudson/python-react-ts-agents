# djg-30yr examples — dba.md § pg_stat_statements workflow
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Enable shared_preload_libraries='pg_stat_statements' + CREATE EXTENSION everywhere

**Simple — right**
```sql
-- postgresql.conf (requires restart), then in every database including production:
-- shared_preload_libraries = 'pg_stat_statements'
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
```

**Simple — wrong** — violates: "everywhere including production"
```sql
-- only run in the local dev database, never on the production instance
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
```
Why it fails: without `shared_preload_libraries` set at server start AND the extension created in the production database, the view has no data on the one node whose latency matters. Fix: set the preload GUC + restart + `CREATE EXTENSION` on every node, prod included.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("analytics", "0001_initial")]

    operations = [
        migrations.RunSQL(
            sql="CREATE EXTENSION IF NOT EXISTS pg_stat_statements;",
            reverse_sql="DROP EXTENSION IF EXISTS pg_stat_statements;",
        )
    ]
```

**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations
from django.conf import settings


class Migration(migrations.Migration):
    dependencies = [("analytics", "0001_initial")]

    operations = (
        [
            migrations.RunSQL(
                sql="CREATE EXTENSION IF NOT EXISTS pg_stat_statements;",
                reverse_sql="DROP EXTENSION IF EXISTS pg_stat_statements;",
            )
        ]
        if settings.DEBUG
        else []
    )
```
Why it fails: gating the `CREATE EXTENSION` on `settings.DEBUG` skips it in production (where `DEBUG=False`), so the extension exists everywhere except the node under real load. Fix: emit the extension unconditionally and ensure the server-level preload GUC is set on every environment.

### §2 — Triage order: (1) total impact total_exec_time; (2) per-call mean; (3) I/O shared_blks_read

**Simple — right**
```sql
SELECT queryid, calls, round(total_exec_time::numeric, 1) AS total_ms
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 20;
```

**Simple — wrong** — violates: "(1) total impact — ORDER BY total_exec_time DESC"
```sql
SELECT queryid, calls, round(mean_exec_time::numeric, 2) AS mean_ms
FROM pg_stat_statements
ORDER BY mean_exec_time DESC
LIMIT 20;
```
Why it fails: leading with `mean_exec_time` surfaces one-off analytic queries that ran once slowly while burying the sub-millisecond statement called ten million times that dominates total server time. Fix: triage by `total_exec_time DESC` first, then drill into mean and I/O.

**Complex — right**
```python  # Django 4.2+
from django.db import connection


def top_statements_by_total_time(limit=20):
    sql = """
        SELECT queryid, calls,
               round(total_exec_time::numeric, 1)  AS total_ms,
               round(mean_exec_time::numeric, 2)    AS mean_ms,
               shared_blks_read
        FROM pg_stat_statements
        ORDER BY total_exec_time DESC
        LIMIT %s
    """
    with connection.cursor() as cursor:
        cursor.execute(sql, [limit])
        return cursor.fetchall()
```

**Complex — wrong**
```python  # Django 4.2+
from django.db import connection


def top_statements_by_io(limit=20):
    sql = """
        SELECT queryid, calls,
               round(total_exec_time::numeric, 1)  AS total_ms,
               shared_blks_read
        FROM pg_stat_statements
        ORDER BY shared_blks_read DESC
        LIMIT %s
    """
    with connection.cursor() as cursor:
        cursor.execute(sql, [limit])
        return cursor.fetchall()
```
Why it fails: opening the triage on `shared_blks_read DESC` is step (3), not step (1); a heavy one-time seq scan tops the list while the aggregate-time hog is invisible. Fix: rank by `total_exec_time` first; reserve the I/O ordering for the third pass.

### §3 — High calls + tiny mean time + huge total = N+1 from ORM; fix in Django not Postgres

**Simple — right**
```python  # Django 4.2+
from django.db import models


class Comment(models.Model):
    author = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="comments")
    body = models.TextField()


def comment_authors():
    return [c.author.username for c in Comment.objects.select_related("author")]
```

**Simple — wrong** — violates: "Fix in Django (select_related/prefetch_related/annotate), not in Postgres"
```python  # Django 4.2+
from django.db import models


class Comment(models.Model):
    author = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="comments")
    body = models.TextField()


def comment_authors():
    return [c.author.username for c in Comment.objects.all()]
```
Why it fails: the loop lazy-loads `c.author` per row, producing thousands of tiny `SELECT ... WHERE id = ?` statements — the exact high-calls/low-mean/huge-total signature. No index or Postgres knob removes the round-trip count; only fetching the join once does. Fix: add `select_related("author")` so the ORM joins in a single query.

**Complex — right**
```python  # Django 4.2+
from django.db import models
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    title = models.CharField(max_length=200)


class Tag(models.Model):
    articles = models.ManyToManyField(Article, related_name="tags")
    label = models.CharField(max_length=50)


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    tag_labels = serializers.SlugRelatedField(source="tags", slug_field="label", many=True, read_only=True)

    class Meta:
        model = Article
        fields = ["id", "title", "author_name", "tag_labels"]


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer
    queryset = Article.objects.select_related("author").prefetch_related("tags")
```

**Complex — wrong**
```python  # Django 4.2+
from django.db import models
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    title = models.CharField(max_length=200)


class Tag(models.Model):
    articles = models.ManyToManyField(Article, related_name="tags")
    label = models.CharField(max_length=50)


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    tag_labels = serializers.SlugRelatedField(source="tags", slug_field="label", many=True, read_only=True)

    class Meta:
        model = Article
        fields = ["id", "title", "author_name", "tag_labels"]


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer
    queryset = Article.objects.all()
```
Why it fails: serializing each row triggers one `author` fetch and one `tags` fetch per article, so `pg_stat_statements` shows two statements with enormous `calls`, tiny `mean_exec_time`, and a dominating `total_exec_time`. Fix: `select_related("author").prefetch_related("tags")` collapses the fan-out into a bounded set of queries.

### §4 — rows/calls ratio near 1 with large shared_blks_read = missing/wrong index

**Simple — right**
```python  # Django 4.2+
from django.db import models


class Order(models.Model):
    tracking_code = models.CharField(max_length=32)

    class Meta:
        indexes = [models.Index(fields=["tracking_code"], name="order_tracking_idx")]


def find_order(code):
    return Order.objects.get(tracking_code=code)
```

**Simple — wrong** — violates: "rows/calls ratio near 1 with large shared_blks_read per call = missing/wrong index"
```python  # Django 4.2+
from django.db import models


class Order(models.Model):
    tracking_code = models.CharField(max_length=32)


def find_order(code):
    return Order.objects.get(tracking_code=code)
```
Why it fails: a `.get()` returns one row, so rows/calls is ~1, but with no index on `tracking_code` each call seq-scans the table and reports a large `shared_blks_read` — the missing-index fingerprint. Fix: add a B-tree index on the filtered column.

**Complex — right**
```python  # Django 4.2+
from django.db import models
from django.utils import timezone


class Shipment(models.Model):
    carrier = models.ForeignKey("logistics.Carrier", on_delete=models.CASCADE, related_name="shipments")
    barcode = models.CharField(max_length=40)
    scanned_at = models.DateTimeField()

    class Meta:
        indexes = [models.Index(fields=["barcode"], name="shipment_barcode_idx")]


class ShipmentQuerySet(models.QuerySet):
    def scanned_today(self, barcode):
        start = timezone.now().replace(hour=0, minute=0, second=0, microsecond=0)
        return self.filter(barcode=barcode, scanned_at__gte=start)
```

**Complex — wrong**
```python  # Django 4.2+
from django.db import models
from django.utils import timezone


class Shipment(models.Model):
    carrier = models.ForeignKey("logistics.Carrier", on_delete=models.CASCADE, related_name="shipments")
    barcode = models.CharField(max_length=40)
    scanned_at = models.DateTimeField()


class ShipmentQuerySet(models.QuerySet):
    def scanned_today(self, barcode):
        start = timezone.now().replace(hour=0, minute=0, second=0, microsecond=0)
        return self.filter(barcode=barcode, scanned_at__gte=start)
```
Why it fails: the highly selective `barcode` filter returns roughly one row per call, but with no index the planner reads the whole heap, so `shared_blks_read` per call stays large while rows/calls hovers at 1. Fix: index `barcode` (the equality leading column) so the selective lookup becomes an index scan.

### §5 — Snapshot and diff: cumulative — capture periodic snapshots, record stats_reset

**Simple — right**
```sql
SELECT now() AS captured_at,
       (SELECT stats_reset FROM pg_stat_statements_info) AS stats_reset,
       queryid, calls, round(total_exec_time::numeric, 1) AS total_ms
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 20;
```

**Simple — wrong** — violates: "always record stats_reset time next to any conclusion"
```sql
SELECT queryid, calls, round(total_exec_time::numeric, 1) AS total_ms
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 20;
```
Why it fails: the counters are cumulative since the last reset; a single snapshot with no `stats_reset` timestamp cannot tell a one-hour spike from a month of steady traffic, and cross-snapshot deltas are meaningless if a reset happened in between. Fix: record `stats_reset` (from `pg_stat_statements_info`) alongside every captured row.

**Complex — right**
```python  # Django 4.2+
from django.db import connection, models


class StatementSnapshot(models.Model):
    captured_at = models.DateTimeField(auto_now_add=True)
    stats_reset = models.DateTimeField()
    queryid = models.BigIntegerField()
    calls = models.BigIntegerField()
    total_ms = models.FloatField()


def capture_snapshot():
    sql = """
        SELECT (SELECT stats_reset FROM pg_stat_statements_info),
               queryid, calls, round(total_exec_time::numeric, 1)
        FROM pg_stat_statements
        ORDER BY total_exec_time DESC
        LIMIT 50
    """
    with connection.cursor() as cursor:
        cursor.execute(sql)
        rows = cursor.fetchall()
    StatementSnapshot.objects.bulk_create(
        StatementSnapshot(stats_reset=r[0], queryid=r[1], calls=r[2], total_ms=r[3]) for r in rows
    )
```

**Complex — wrong**
```python  # Django 4.2+
from django.db import connection, models


class StatementSnapshot(models.Model):
    captured_at = models.DateTimeField(auto_now_add=True)
    queryid = models.BigIntegerField()
    calls = models.BigIntegerField()
    total_ms = models.FloatField()


def capture_snapshot():
    sql = """
        SELECT queryid, calls, round(total_exec_time::numeric, 1)
        FROM pg_stat_statements
        ORDER BY total_exec_time DESC
        LIMIT 50
    """
    with connection.cursor() as cursor:
        cursor.execute(sql)
        rows = cursor.fetchall()
    StatementSnapshot.objects.bulk_create(
        StatementSnapshot(queryid=r[0], calls=r[1], total_ms=r[2]) for r in rows
    )
```
Why it fails: the snapshot model has no `stats_reset` column, so a diff of two rows silently spans a reset boundary and reports negative or absurd deltas with no way to detect it. Fix: persist `stats_reset` on every snapshot row and reject any diff whose two endpoints disagree on it.

### §6 — Map back to code via compute_query_id, then EXPLAIN with real parameters

**Simple — right**
```sql
-- confirm the fingerprint is stable, then EXPLAIN the concrete statement
SHOW compute_query_id;
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM orders WHERE tracking_code = 'TRK-91422';
```

**Simple — wrong** — violates: "EXPLAIN (ANALYZE, BUFFERS) the concrete statement with real parameters before changing anything"
```sql
-- read the normalized text from pg_stat_statements and add an index off it
-- SELECT * FROM orders WHERE tracking_code = $1
CREATE INDEX order_tracking_idx ON orders (tracking_code);
```
Why it fails: acting on the parameter-stripped `$1` text without running `EXPLAIN (ANALYZE, BUFFERS)` on a statement bound to real values skips proving the plan; the chosen index may never be used due to casts, collation, or selectivity. Fix: substitute real parameters, EXPLAIN ANALYZE, and only then change the schema.

**Complex — right**
```python  # Django 4.2+
from django.db import models


class Invoice(models.Model):
    customer = models.ForeignKey("billing.Customer", on_delete=models.CASCADE, related_name="invoices")
    status = models.CharField(max_length=20)


def diagnose_pending(customer_id):
    qs = Invoice.objects.filter(customer_id=customer_id, status="pending")
    return qs.explain(analyze=True, buffers=True)
```

**Complex — wrong**
```python  # Django 4.2+
from django.db import connection, models


class Invoice(models.Model):
    customer = models.ForeignKey("billing.Customer", on_delete=models.CASCADE, related_name="invoices")
    status = models.CharField(max_length=20)


def diagnose_pending():
    normalized = "SELECT * FROM billing_invoice WHERE customer_id = $1 AND status = $2"
    with connection.cursor() as cursor:
        cursor.execute("EXPLAIN " + normalized)
        return cursor.fetchall()
```
Why it fails: pasting the normalized `$1`/`$2` text into plain `EXPLAIN` fails to bind (or estimates against no real parameters) and skips `ANALYZE, BUFFERS`, so the actual rows, loops, and heap reads are never observed. Fix: capture the real parameters and run `qs.explain(analyze=True, buffers=True)` on the concrete query.

### §7 — Pitfall: mean_exec_time hides bimodal behavior — check stddev/min/max

**Simple — right**
```sql
SELECT queryid, calls,
       round(mean_exec_time::numeric, 2)   AS mean_ms,
       round(stddev_exec_time::numeric, 2) AS stddev_ms,
       round(min_exec_time::numeric, 2)    AS min_ms,
       round(max_exec_time::numeric, 2)    AS max_ms
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 20;
```

**Simple — wrong** — violates: "mean_exec_time hides bimodal behavior — check stddev_exec_time/min/max"
```sql
SELECT queryid, calls, round(mean_exec_time::numeric, 2) AS mean_ms
FROM pg_stat_statements
ORDER BY mean_exec_time DESC
LIMIT 20;
```
Why it fails: a statement that is fast on a cached path and pathologically slow on a cold one averages out to a middling mean; ranking on the mean alone conceals the tail that hurts users. Fix: select `stddev_exec_time`, `min_exec_time`, and `max_exec_time` to expose the bimodal spread.

**Complex — right**
```python  # Django 4.2+
from django.db import connection


def flag_bimodal_statements(threshold_ratio=3.0):
    sql = """
        SELECT queryid, calls,
               mean_exec_time, stddev_exec_time,
               min_exec_time, max_exec_time
        FROM pg_stat_statements
        WHERE calls > 100
        ORDER BY total_exec_time DESC
        LIMIT 100
    """
    with connection.cursor() as cursor:
        cursor.execute(sql)
        rows = cursor.fetchall()
    suspects = []
    for queryid, calls, mean, stddev, low, high in rows:
        if mean and stddev / mean > threshold_ratio:
            suspects.append((queryid, calls, mean, stddev, low, high))
    return suspects
```

**Complex — wrong**
```python  # Django 4.2+
from django.db import connection


def flag_slow_statements(mean_threshold_ms=50.0):
    sql = """
        SELECT queryid, calls, mean_exec_time
        FROM pg_stat_statements
        WHERE calls > 100
        ORDER BY mean_exec_time DESC
        LIMIT 100
    """
    with connection.cursor() as cursor:
        cursor.execute(sql)
        rows = cursor.fetchall()
    return [(qid, calls, mean) for qid, calls, mean in rows if mean > mean_threshold_ms]
```
Why it fails: filtering solely on `mean_exec_time` passes over any statement whose average sits under the threshold while its `max_exec_time` spikes into seconds — the bimodal case the mean is blind to. Fix: pull `stddev_exec_time`/`min`/`max` and flag on the spread, not on the mean alone.
