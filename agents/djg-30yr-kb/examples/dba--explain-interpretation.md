# djg-30yr examples — dba.md § EXPLAIN interpretation
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Always run EXPLAIN (ANALYZE, BUFFERS) for real diagnosis

**Simple — right**
```python
from django.contrib.auth.models import User

qs = User.objects.filter(is_active=True).order_by("-date_joined")[:20]
print(qs.explain(analyze=True, buffers=True))
```

**Simple — wrong** — violates: "plain EXPLAIN shows only estimates"
```python
from django.contrib.auth.models import User

qs = User.objects.filter(is_active=True).order_by("-date_joined")[:20]
print(qs.explain())
```
Why it fails: plain EXPLAIN prints the planner's estimated `rows=`, never `actual rows=`, `loops=`, or buffer counts, so estimate/reality divergence and disk I/O stay invisible. Fix: pass `analyze=True, buffers=True`.

**Complex — right**
```python
from django.db import connection, transaction

def diagnose_report_write(order_id):
    sql = """
        UPDATE orders_order
        SET status = 'shipped', shipped_at = now()
        WHERE id = %s
    """
    with transaction.atomic():
        with connection.cursor() as cur:
            cur.execute("SET LOCAL statement_timeout = '5s'")
            cur.execute(f"EXPLAIN (ANALYZE, BUFFERS) {sql}", [order_id])
            plan = cur.fetchall()
            transaction.set_rollback(True)
    return plan
```

**Complex — wrong**
```python
from django.db import connection

def diagnose_report_write(order_id):
    sql = """
        UPDATE orders_order
        SET status = 'shipped', shipped_at = now()
        WHERE id = %s
    """
    with connection.cursor() as cur:
        cur.execute(f"EXPLAIN (ANALYZE, BUFFERS) {sql}", [order_id])
        return cur.fetchall()
```
Why it fails: `EXPLAIN (ANALYZE)` on an UPDATE actually executes the write and, with no surrounding transaction to roll back, permanently mutates the row. Fix: wrap production write diagnosis in `BEGIN; ... ROLLBACK;` (here `transaction.atomic()` + `set_rollback(True)`).

### §2 — Compare rows= to actual rows= at every node

**Simple — right**
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM shop_order WHERE tenant_id = 42;
-- Index Scan ... (rows=1180 ... actual rows=1174 ... loops=1)   -- <10x, stats healthy
```

**Simple — wrong** — violates: ">10x divergence = stale statistics ... BEFORE touching indexes"
```sql
EXPLAIN (ANALYZE) SELECT * FROM shop_order WHERE tenant_id = 42;
-- Seq Scan ... (rows=12 ... actual rows=1174 ...)   -- ~98x off, planner misled
-- reflex: CREATE INDEX ON shop_order (tenant_id);   -- WRONG first move
```
Why it fails: a 98x estimate/actual gap means the planner is working from stale statistics; adding an index does not fix the bad row estimate that produced the wrong plan. Fix: run `ANALYZE shop_order` (or raise the column statistics target) and re-plan before indexing.

**Complex — right**
```python
from django.db import migrations

class Migration(migrations.Migration):
    dependencies = [("shop", "0031_order_indexes")]
    operations = [
        migrations.RunSQL(
            sql="CREATE STATISTICS shop_order_tenant_status "
                "ON tenant_id, status FROM shop_order;",
            reverse_sql="DROP STATISTICS IF EXISTS shop_order_tenant_status;",
        ),
        migrations.RunSQL(
            sql="ANALYZE shop_order;",
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```

**Complex — wrong**
```python
from django.db import migrations, models
import django.contrib.postgres.indexes

class Migration(migrations.Migration):
    dependencies = [("shop", "0031_order_indexes")]
    operations = [
        migrations.AddIndex(
            "order",
            django.contrib.postgres.indexes.BTreeIndex(
                fields=["tenant_id", "status"], name="shop_order_tenant_status_ix"
            ),
        ),
    ]
```
Why it fails: the correlated `tenant_id`/`status` predicate underestimates rows because the planner assumes column independence; an index does not correct the cardinality estimate driving the Nested Loop. Fix: create extended `CREATE STATISTICS` + `ANALYZE` and re-check divergence before adding the index.

### §3 — Multiply per-loop numbers by loops=

**Simple — right**
```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.* FROM shop_order o JOIN shop_customer c ON c.id = o.customer_id;
-- Nested Loop
--   -> Seq Scan on shop_customer (actual rows=8 loops=1)
--   -> Index Scan on shop_order  (actual rows=15 loops=8)   -- 15*8=120 rows, indexed inner
```

**Simple — wrong** — violates: "a Nested Loop whose outer side is large and inner side is a seq scan is a missing-index red flag"
```sql
EXPLAIN (ANALYZE) SELECT o.* FROM shop_order o
JOIN shop_customer c ON c.id = o.customer_id;
-- Nested Loop
--   -> Seq Scan on shop_customer (actual rows=90000 loops=1)
--   -> Seq Scan on shop_order    (actual rows=250000 loops=90000)  -- inner scan runs 90k times
```
Why it fails: the inner Seq Scan's cost is per-loop; 250000 rows scanned 90000 times is ~22.5B row visits hidden behind small per-node numbers. Fix: index the inner join key (`shop_order.customer_id`) so the inner side becomes an Index Scan.

**Complex — right**
```python
from django.db import models

class Order(models.Model):
    customer = models.ForeignKey(
        "Customer", on_delete=models.CASCADE, related_name="orders"
    )  # FK auto-creates the inner-side index that keeps the Nested Loop cheap
    status = models.CharField(max_length=16)

class OrderReport:
    @staticmethod
    def recent_by_segment(segment):
        return (
            Order.objects.filter(customer__segment=segment)
            .select_related("customer")
        )
```

**Complex — wrong**
```python
from django.db import models

class Order(models.Model):
    customer_id = models.BigIntegerField(db_index=False)  # raw int, no FK, no index
    status = models.CharField(max_length=16)

class OrderReport:
    @staticmethod
    def recent_by_segment(segment):
        customer_ids = Customer.objects.filter(segment=segment).values_list("id", flat=True)
        return Order.objects.filter(customer_id__in=customer_ids)
```
Why it fails: `customer_id` carries no index, so the join/subquery drives a Seq Scan on `Order` re-executed once per outer customer row — the loops multiplier turns a small plan into billions of row visits. Fix: make it a real ForeignKey (auto-indexed inner side) so the Nested Loop's inner scan becomes an Index Scan.

### §4 — Seq Scan is correct when reading most of the table or the table is tiny

**Simple — right**
```sql
-- 40-row lookup table: Seq Scan is the right plan, do NOT index
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM shop_country;
-- Seq Scan on shop_country (actual rows=40 loops=1)   -- correct, no action
```

**Simple — wrong** — violates: "Flag only when a selective predicate removes >90% of rows on a large table"
```sql
-- 12M-row table, predicate keeps 0.3% of rows -> Seq Scan is the defect here
EXPLAIN (ANALYZE) SELECT * FROM shop_order WHERE reference = 'INV-90A3';
-- Seq Scan on shop_order (actual rows=1 loops=1) Rows Removed by Filter: 11999999
```
Why it fails: a highly selective predicate on a 12M-row table returning one row via Seq Scan reads the whole heap; this is exactly the case to flag. Fix: add an index on `reference` so the selective lookup becomes an Index Scan.

**Complex — right**
```python
from django.db import models

class OrderStatusManager(models.Manager):
    def dashboard_counts(self):
        return self.get_queryset().values("status").annotate(n=models.Count("id"))

class Order(models.Model):
    status = models.CharField(max_length=16)
    objects = OrderStatusManager()
    # full-table GROUP BY over every row -> Seq Scan is expected and correct;
    # no index proposed, because the aggregate reads the whole table anyway
```

**Complex — wrong**
```python
from django.db import migrations, models

class Migration(migrations.Migration):
    dependencies = [("shop", "0040_orderstatusmanager")]
    operations = [
        migrations.AddIndex(
            "order",
            models.Index(fields=["status"], name="shop_order_status_ix"),
        ),
    ]
```
Why it fails: the dashboard aggregate scans every row to GROUP BY status, so a `status` index cannot avoid the Seq Scan — it only adds write overhead on a hot table. Fix: leave the full-table aggregate on its correct Seq Scan and drop the index proposal.

### §5 — Rows Removed by Filter inside an Index Scan = wrong columns/order

**Simple — right**
```sql
-- index (tenant_id, status): both predicates are Index Cond, nothing filtered
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM shop_order WHERE tenant_id = 42 AND status = 'open';
-- Index Cond: ((tenant_id = 42) AND (status = 'open'))   -- Rows Removed by Filter: 0
```

**Simple — wrong** — violates: "that filter should be an Index Cond"
```sql
-- index (tenant_id) only: status resolved by heap Filter, not the index
EXPLAIN (ANALYZE) SELECT * FROM shop_order WHERE tenant_id = 42 AND status = 'open';
-- Index Cond: (tenant_id = 42)
-- Filter: (status = 'open')   Rows Removed by Filter: 88000
```
Why it fails: `status` is not in the index, so Postgres reads every `tenant_id=42` heap row and discards non-matching ones — the 88000 removed rows are wasted heap fetches. Fix: extend the index to `(tenant_id, status)` so `status` becomes an Index Cond.

**Complex — right**
```python
from django.db import models

class Ticket(models.Model):
    project = models.ForeignKey("Project", on_delete=models.CASCADE, related_name="tickets")
    state = models.CharField(max_length=16)
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(
                fields=["project", "state", "-created_at"],
                name="ticket_proj_state_ix",
            )
        ]

class TicketQuery:
    @staticmethod
    def open_for_project(project_id):
        return (
            Ticket.objects.filter(project_id=project_id, state="open")
            .order_by("-created_at")
        )
```

**Complex — wrong**
```python
from django.db import models

class Ticket(models.Model):
    project = models.ForeignKey("Project", on_delete=models.CASCADE, related_name="tickets")
    state = models.CharField(max_length=16)
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["project", "created_at"], name="ticket_proj_created_ix")
        ]

class TicketQuery:
    @staticmethod
    def open_for_project(project_id):
        return (
            Ticket.objects.filter(project_id=project_id, state="open")
            .order_by("-created_at")
        )
```
Why it fails: the equality predicate `state='open'` is absent from `(project, created_at)`, so EXPLAIN shows `state` under Filter with large `Rows Removed by Filter` — the equality column belongs before the range/sort column. Fix: order the index equality-first as `(project, state, -created_at)`.

### §6 — BUFFERS: shared hit vs shared read vs temp read/written

**Simple — right**
```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM shop_order WHERE tenant_id = 42 ORDER BY created_at;
-- Buffers: shared hit=214            -- fully cached, no disk, no temp
```

**Simple — wrong** — violates: "temp read/written = work_mem overflow (Sort Method: external merge Disk)"
```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM shop_order ORDER BY created_at;
-- Sort Method: external merge  Disk: 51280kB
-- Buffers: shared read=9004 read, temp read=6410 written=6410   -- sort spilled to disk
```
Why it fails: `temp read/written` with `Sort Method: external merge Disk` means the sort exceeded `work_mem` and spilled to disk, not a cache-miss to fix with an index. Fix: raise `work_mem` for the query/session or add an index that supplies pre-sorted rows.

**Complex — right**
```python
from django.db import connection, models, transaction

class ExportJob:
    @staticmethod
    def stream_large_report():
        with transaction.atomic():
            with connection.cursor() as cur:
                cur.execute("SET LOCAL work_mem = '256MB'")
                cur.execute(
                    "SELECT tenant_id, sum(total) FROM shop_order "
                    "GROUP BY tenant_id ORDER BY sum(total) DESC"
                )
                return cur.fetchall()
```

**Complex — wrong**
```python
from django.db import connection

class ExportJob:
    @staticmethod
    def stream_large_report():
        with connection.cursor() as cur:
            cur.execute("SET work_mem = '256MB'")
            cur.execute(
                "SELECT tenant_id, sum(total) FROM shop_order "
                "GROUP BY tenant_id ORDER BY sum(total) DESC"
            )
            return cur.fetchall()
```
Why it fails: BUFFERS shows the aggregate spilling (`temp written`) under default `work_mem`; a bare `SET work_mem` on a pooled/persistent connection leaks the 256MB setting to every later query on that backend. Fix: scope the raise with `SET LOCAL` inside `transaction.atomic()`.

### §7 — Heap Fetches > 0 on Index Only Scan = visibility map stale

**Simple — right**
```sql
-- after VACUUM: visibility map current, index-only scan touches no heap
EXPLAIN (ANALYZE, BUFFERS)
SELECT tenant_id FROM shop_order WHERE tenant_id = 42;
-- Index Only Scan ... Heap Fetches: 0
```

**Simple — wrong** — violates: "VACUUM before concluding the covering index doesn't work"
```sql
EXPLAIN (ANALYZE) SELECT tenant_id FROM shop_order WHERE tenant_id = 42;
-- Index Only Scan ... Heap Fetches: 44120   -- stale VM, NOT an index failure
-- reflex: "covering index is useless, drop it"   -- WRONG conclusion
```
Why it fails: high `Heap Fetches` means the visibility map is stale after recent writes, forcing heap visits per row — the index is fine, the map is behind. Fix: `VACUUM shop_order` to refresh the visibility map, then re-run EXPLAIN before judging the index.

**Complex — right**
```python
from django.db import migrations

class Migration(migrations.Migration):
    atomic = False
    dependencies = [("shop", "0050_backfill_orders")]
    operations = [
        migrations.RunSQL(
            sql="VACUUM ANALYZE shop_order;",
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```

**Complex — wrong**
```python
from django.db import migrations, models

class Migration(migrations.Migration):
    dependencies = [("shop", "0050_backfill_orders")]
    operations = [
        migrations.RemoveIndex("order", "shop_order_tenant_covering_ix"),
    ]
```
Why it fails: after a large backfill the visibility map is stale, so the covering index shows nonzero `Heap Fetches`; removing the index treats a VACUUM-fixable symptom as an index defect and destroys a working index. Fix: `VACUUM` the table and re-measure `Heap Fetches` before removing any covering index.

### §8 — Verify a new index by re-running EXPLAIN ANALYZE; the planner ignores it for cost/cast/collation reasons

**Simple — right**
```python
from django.db import models

class Account(models.Model):
    email = models.CharField(max_length=254)

    class Meta:
        indexes = [
            models.Index(
                models.functions.Upper("email"), name="account_email_upper_ix"
            )
        ]

Account.objects.filter(email__iexact="a@b.com").explain(analyze=True, buffers=True)
```

**Simple — wrong** — violates: "The planner ignores indexes due to cost, casts, non-matching collation/opclass, or expression mismatch"
```python
from django.db import models

class Account(models.Model):
    email = models.CharField(max_length=254)

    class Meta:
        indexes = [models.Index(fields=["email"], name="account_email_ix")]

Account.objects.filter(email__iexact="a@b.com")  # assumed served by the plain index
```
Why it fails: `__iexact` compiles to `UPPER(email) = UPPER(%s)`, an expression the plain `email` index cannot match, so the planner seq-scans — assumed, never re-verified with EXPLAIN. Fix: build an `Upper('email')` expression index matching the compiled predicate and confirm with `explain(analyze=True)`.

**Complex — right**
```python
from django.db import migrations
import django.contrib.postgres.operations
import django.contrib.postgres.indexes
from django.db.models.functions import Upper
from django.db.models import Index

class Migration(migrations.Migration):
    atomic = False
    dependencies = [("crm", "0012_contact")]
    operations = [
        django.contrib.postgres.operations.AddIndexConcurrently(
            "contact",
            Index(Upper("email"), name="contact_email_upper_ix"),
        ),
    ]
    # post-deploy: Contact.objects.filter(email__iexact=x).explain(analyze=True)
    # must show Index Scan on contact_email_upper_ix, not Seq Scan
```

**Complex — wrong**
```python
from django.db import migrations
import django.contrib.postgres.operations
from django.db.models import Index

class Migration(migrations.Migration):
    atomic = False
    dependencies = [("crm", "0012_contact")]
    operations = [
        django.contrib.postgres.operations.AddIndexConcurrently(
            "contact",
            Index(fields=["email"], name="contact_email_ix"),
        ),
    ]
    # shipped without re-running EXPLAIN; email__iexact still seq-scans in prod
```
Why it fails: the plain-column index indexes raw `email`, but the query filters `UPPER(email)`; the expression mismatch makes the planner ignore the index, and no post-build EXPLAIN caught it. Fix: index the compiled expression (`Upper('email')`) and verify the new plan with `explain(analyze=True)` after the concurrent build.

### §9 — Pitfall: EXPLAIN ANALYZE distortion, ORM ::text casts, and LIMIT hiding disasters

**Simple — right**
```python
from django.db.models import QuerySet

def capture_plan(qs: QuerySet):
    # capture from the ORM so ::text casts match production SQL exactly
    return qs.explain(analyze=True, buffers=True)
```

**Simple — wrong** — violates: "LIMIT hides disasters: a fast plan at LIMIT 20 can collapse at OFFSET 100000"
```sql
-- validated only at the first page, shipped as "fast"
EXPLAIN (ANALYZE) SELECT * FROM shop_order ORDER BY created_at LIMIT 20;
-- Limit ... actual time=0.4ms   -- looks fine
-- production page 5000: OFFSET 100000 LIMIT 20 -> scans and discards 100020 rows
```
Why it fails: a top-of-list `LIMIT 20` plan says nothing about deep pages; the same query at `OFFSET 100000` must read and throw away 100020 rows. Fix: EXPLAIN the deep-offset case (or switch to keyset/seek pagination) before declaring the plan fast.

**Complex — right**
```python
from django.db import connection

class PlanCapture:
    @staticmethod
    def node_counts_only(qs):
        sql, params = qs.query.sql_with_params()
        with connection.cursor() as cur:
            cur.execute(
                f"EXPLAIN (ANALYZE, BUFFERS, TIMING OFF, VERBOSE) {sql}", params
            )
            return cur.fetchall()
```

**Complex — wrong**
```python
class PlanCapture:
    @staticmethod
    def node_counts_only(qs):
        sql = str(qs.query)
        from django.db import connection
        with connection.cursor() as cur:
            cur.execute(f"EXPLAIN (ANALYZE) {sql}")
            return cur.fetchall()
```
Why it fails: `str(qs.query)` substitutes parameter values inline (`__str__` returns `sql % params`, sharing the same `as_sql()` that keeps the `::text` casts, so the casts are not the difference); the raw inline values skip the driver's quoting/adaptation at `cur.execute`, leaving no `%s` placeholders to bind, and `%` formatting can corrupt values containing `%`; TIMING stays on and distorts very fast nodes. Fix: build SQL from `qs.query.sql_with_params()` and pass `params` to `cur.execute`, using `TIMING OFF` when comparing node counts only.
