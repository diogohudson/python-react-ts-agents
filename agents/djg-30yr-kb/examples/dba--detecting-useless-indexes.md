# djg-30yr examples — dba.md § Detecting useless indexes
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Never drop index backing UNIQUE/PRIMARY KEY/exclusion constraint at idx_scan=0
**Simple — right**
```sql
SELECT s.indexrelname, s.idx_scan, i.indisunique, i.indisprimary
FROM pg_stat_user_indexes s
JOIN pg_index i ON i.indexrelid = s.indexrelid
WHERE s.idx_scan = 0
  AND NOT i.indisunique
  AND NOT i.indisprimary
ORDER BY pg_relation_size(s.indexrelid) DESC;
```
**Simple — wrong** — violates: "Never drop an index backing a UNIQUE/PRIMARY KEY/exclusion constraint at idx_scan=0"
```sql
DROP INDEX orders_email_key;
```
Why it fails: `orders_email_key` at `idx_scan=0` still enforces the UNIQUE constraint on every INSERT/UPDATE — dropping it removes the correctness guarantee, not just a read path, and lets duplicates in. Fix: join `pg_index.indisunique`/`indisprimary` and exclude constraint-backing indexes before recommending any drop.

**Complex — right**
```python
from django.db import connection

UNUSED_DROPPABLE_INDEXES = """
SELECT s.relname            AS table_name,
       s.indexrelname       AS index_name,
       pg_size_pretty(pg_relation_size(s.indexrelid)) AS index_size
FROM pg_stat_user_indexes s
JOIN pg_index i ON i.indexrelid = s.indexrelid
WHERE s.idx_scan = 0
  AND NOT i.indisunique
  AND NOT i.indisprimary
  AND NOT EXISTS (
      SELECT 1 FROM pg_constraint c WHERE c.conindid = s.indexrelid
  )
ORDER BY pg_relation_size(s.indexrelid) DESC;
"""


def find_droppable_indexes():
    with connection.cursor() as cursor:
        cursor.execute(UNUSED_DROPPABLE_INDEXES)
        return cursor.fetchall()
```
**Complex — wrong**
```python
from django.db import connection

NAIVE_UNUSED_INDEXES = """
SELECT relname, indexrelname
FROM pg_stat_user_indexes
WHERE idx_scan = 0
ORDER BY pg_relation_size(indexrelid) DESC;
"""


def find_droppable_indexes():
    with connection.cursor() as cursor:
        cursor.execute(NAIVE_UNUSED_INDEXES)
        rows = cursor.fetchall()
    for table_name, index_name in rows:
        with connection.cursor() as cursor:
            cursor.execute(f"DROP INDEX {index_name};")
    return rows
```
Why it fails: the query returns primary-key and unique indexes too (a rarely-read table shows `idx_scan=0` on its PK), and the auto-drop loop destroys constraint-backing indexes, removing uniqueness/PK enforcement. Fix: filter out `indisunique`/`indisprimary`/`pg_constraint`-backed indexes and never auto-drop.

### §2 — Check stats age before trusting idx_scan
**Simple — right**
```sql
SELECT stats_reset FROM pg_stat_bgwriter;
```
**Simple — wrong** — violates: "Check stats age before trusting idx_scan"
```sql
SELECT indexrelname FROM pg_stat_user_indexes WHERE idx_scan = 0;
```
Why it fails: reading `idx_scan=0` without knowing when the counters were last reset treats a freshly-reset instance as evidence of an unused index — every index reads 0 right after a reset. Fix: read `stats_reset` from `pg_stat_bgwriter` and only trust idx_scan when the counter has accumulated a full traffic cycle.

**Complex — right**
```python
from datetime import timedelta
from django.db import connection
from django.utils import timezone

MIN_STATS_AGE = timedelta(days=7)


def unused_index_report():
    with connection.cursor() as cursor:
        cursor.execute("SELECT stats_reset FROM pg_stat_bgwriter;")
        (stats_reset,) = cursor.fetchone()
        if stats_reset is None or timezone.now() - stats_reset < MIN_STATS_AGE:
            raise RuntimeError("Stats window too young to trust idx_scan=0")
        cursor.execute(
            "SELECT indexrelname, idx_scan FROM pg_stat_user_indexes "
            "WHERE idx_scan = 0 ORDER BY pg_relation_size(indexrelid) DESC;"
        )
        return cursor.fetchall()
```
**Complex — wrong**
```python
from django.db import connection


def unused_index_report():
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT indexrelname, idx_scan FROM pg_stat_user_indexes "
            "WHERE idx_scan = 0 ORDER BY pg_relation_size(indexrelid) DESC;"
        )
        return cursor.fetchall()
```
Why it fails: the report never reads `stats_reset`, so a counter reset an hour ago (deploy, crash, manual `pg_stat_reset()`) makes every index appear unused and the report recommends dropping live indexes. Fix: gate the report on a minimum `stats_reset` age from `pg_stat_bgwriter`.

### §3 — Exact-duplicate detection: GROUP BY on (indrelid||indclass||indkey...)
**Simple — right**
```sql
SELECT (array_agg(indexrelid::regclass))[1] AS keep,
       (array_agg(indexrelid::regclass))[2] AS duplicate
FROM (
    SELECT indexrelid,
           indrelid::text || E'\n' || indclass::text || E'\n' ||
           indkey::text   || E'\n' || coalesce(indexprs::text, '') ||
           E'\n' || coalesce(indpred::text, '') AS key
    FROM pg_index
) sub
GROUP BY key
HAVING count(*) > 1;
```
**Simple — wrong** — violates: "Exact-duplicate detection: GROUP BY on `(indrelid || indclass || indkey || indexprs || indpred)`"
```sql
SELECT indrelid::regclass, indkey, count(*)
FROM pg_index
GROUP BY indrelid, indkey
HAVING count(*) > 1;
```
Why it fails: grouping on only `indrelid` and `indkey` ignores `indclass` (opclass), `indexprs` (expression), and `indpred` (partial predicate), so two indexes on the same columns but with different opclasses or WHERE clauses are reported as duplicates when they serve different queries. Fix: build the group key from all five columns (`indrelid`, `indclass`, `indkey`, `indexprs`, `indpred`).

**Complex — right**
```python
from django.db import connection

DUPLICATE_INDEX_SQL = """
SELECT pg_size_pretty(sum(pg_relation_size(idx))::bigint) AS total_size,
       (array_agg(idx))[1] AS keep,
       (array_agg(idx))[2] AS drop_candidate
FROM (
    SELECT indexrelid::regclass AS idx,
           indrelid::text || E'\n' || indclass::text || E'\n' ||
           indkey::text   || E'\n' || coalesce(indexprs::text, '') ||
           E'\n' || coalesce(indpred::text, '') AS key
    FROM pg_index
) sub
GROUP BY key
HAVING count(*) > 1
ORDER BY sum(pg_relation_size(idx)) DESC;
"""


def exact_duplicate_indexes():
    with connection.cursor() as cursor:
        cursor.execute(DUPLICATE_INDEX_SQL)
        return cursor.fetchall()
```
**Complex — wrong**
```python
from django.db import connection

DUPLICATE_INDEX_SQL = """
SELECT indrelid::regclass AS table_name,
       array_agg(indexrelid::regclass) AS indexes
FROM pg_index
GROUP BY indrelid, indkey
HAVING count(*) > 1;
"""


def exact_duplicate_indexes():
    with connection.cursor() as cursor:
        cursor.execute(DUPLICATE_INDEX_SQL)
        return cursor.fetchall()
```
Why it fails: grouping on `(indrelid, indkey)` alone flags a `gin_trgm_ops` index and a plain B-tree on the same column as duplicates, and misses partial-vs-full pairs — it drops indexes that answer distinct query shapes. Fix: hash the full `(indrelid, indclass, indkey, indexprs, indpred)` tuple as the group key.

### §4 — Prefix-redundant rule: (A) is redundant when (A,B) exists with same opclasses
**Simple — right**
```python
from django.db import models


class Shipment(models.Model):
    warehouse_id = models.BigIntegerField()
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["warehouse_id", "created_at"], name="ship_wh_created_idx"),
        ]
```
**Simple — wrong** — violates: "index on (A) is redundant when an index on (A, B) exists with the same opclasses and no differing WHERE predicate"
```python
from django.db import models


class Shipment(models.Model):
    warehouse_id = models.BigIntegerField()
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["warehouse_id"], name="ship_wh_idx"),
            models.Index(fields=["warehouse_id", "created_at"], name="ship_wh_created_idx"),
        ]
```
Why it fails: the composite `(warehouse_id, created_at)` already serves every `WHERE warehouse_id=?` query via its leftmost prefix, so `ship_wh_idx` is dead weight — it pays write/vacuum overhead and returns nothing the composite doesn't. Fix: drop the single-column `(warehouse_id)` index; the composite's leading column covers it.

**Complex — right**
```python
from django.contrib.postgres.operations import AddIndexConcurrently, RemoveIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("logistics", "0031_shipment_indexes")]

    operations = [
        AddIndexConcurrently(
            "shipment",
            models.Index(fields=["warehouse_id", "created_at"], name="ship_wh_created_idx"),
        ),
        RemoveIndexConcurrently("shipment", "ship_wh_idx"),
    ]
```
**Complex — wrong**
```python
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("logistics", "0031_shipment_indexes")]

    operations = [
        AddIndexConcurrently(
            "shipment",
            models.Index(fields=["warehouse_id", "created_at"], name="ship_wh_created_idx"),
        ),
    ]
```
Why it fails: the migration adds the composite but leaves the pre-existing single-column `ship_wh_idx` in place; with the same opclass and no differing predicate, `(warehouse_id)` is now a prefix-redundant duplicate carried forever. Fix: pair the composite add with `RemoveIndexConcurrently` of the redundant single-column prefix index.

### §5 — Every index proposal on hot-write table must state the read query it serves
**Simple — right**
```python
from django.db import models


class AuditEvent(models.Model):
    actor_id = models.BigIntegerField()
    occurred_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["actor_id", "occurred_at"], name="audit_actor_time_idx"),
        ]
```
**Simple — wrong** — violates: "Every index proposal on a hot-write table must state the read query it serves; \"might help someday\" is a rejection"
```python
from django.db import models


class AuditEvent(models.Model):
    actor_id = models.BigIntegerField()
    occurred_at = models.DateTimeField()
    payload = models.JSONField()

    class Meta:
        indexes = [
            models.Index(fields=["payload"], name="audit_payload_idx"),
        ]
```
Why it fails: no query filters, joins, or sorts on `payload` — the index is speculative ("might help someday"), so on this write-heavy table it only adds write amplification and GIN maintenance while serving zero reads. Fix: delete the index; add one only when a named `.filter()`/`.order_by()` requires it.

**Complex — right**
```python
from django.db import models
from django.db.models import QuerySet


class AuditEvent(models.Model):
    actor_id = models.BigIntegerField()
    occurred_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["actor_id", "occurred_at"], name="audit_actor_time_idx"),
        ]


def recent_events_for_actor(actor_id: int) -> QuerySet[AuditEvent]:
    return (
        AuditEvent.objects.filter(actor_id=actor_id)
        .order_by("-occurred_at")[:50]
    )
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import QuerySet


class AuditEvent(models.Model):
    actor_id = models.BigIntegerField()
    occurred_at = models.DateTimeField()
    session_uuid = models.UUIDField()

    class Meta:
        indexes = [
            models.Index(fields=["actor_id", "occurred_at"], name="audit_actor_time_idx"),
            models.Index(fields=["session_uuid"], name="audit_session_idx"),
        ]


def recent_events_for_actor(actor_id: int) -> QuerySet[AuditEvent]:
    return (
        AuditEvent.objects.filter(actor_id=actor_id)
        .order_by("-occurred_at")[:50]
    )
```
Why it fails: `audit_session_idx` has no reader — no queryset filters on `session_uuid`; it exists on a hot-write table with no read query to justify it, so it burns write throughput for nothing. Fix: remove indexes that no queryset uses; require a named read query per index at review.

### §6 — Indexing frequently-UPDATEd column disqualifies HOT updates for whole row
**Simple — right**
```sql
SELECT n_tup_upd, n_tup_hot_upd,
       round(100.0 * n_tup_hot_upd / nullif(n_tup_upd, 0), 1) AS hot_pct
FROM pg_stat_user_tables
WHERE relname = 'job_run';
```
**Simple — wrong** — violates: "Indexing a frequently-UPDATEd column disqualifies HOT updates for the whole row"
```python
from django.db import models


class JobRun(models.Model):
    state = models.TextField()
    heartbeat_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["heartbeat_at"], name="jobrun_heartbeat_idx"),
        ]
```
Why it fails: `heartbeat_at` is rewritten on every heartbeat; indexing it forces a new index entry per UPDATE, so PostgreSQL cannot do a HOT (heap-only-tuple) update — the whole row's index set is rewritten and bloat climbs. Fix: drop the index on the churning column, or store the volatile value in a separate unindexed table.

**Complex — right**
```python
from django.db import models


class JobRun(models.Model):
    queue = models.TextField()
    state = models.TextField()
    heartbeat_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(
                fields=["queue"],
                condition=models.Q(state="running"),
                name="jobrun_running_queue_idx",
            ),
        ]
```
**Complex — wrong**
```python
from django.db import models


class JobRun(models.Model):
    queue = models.TextField()
    state = models.TextField()
    heartbeat_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=["queue"], name="jobrun_queue_idx"),
            models.Index(fields=["heartbeat_at"], name="jobrun_heartbeat_idx"),
        ]
```
Why it fails: `heartbeat_at` updates every few seconds; the index on it collapses the HOT-update ratio (`n_tup_hot_upd / n_tup_upd`), turning cheap in-page updates into full-row index rewrites and bloat that never self-heals. Fix: remove the index on the high-churn `heartbeat_at`; keep only the predicate index that reads actually need.

### §7 — Low-cardinality single-column B-trees near-useless alone; use partial index
**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    status = models.TextField()

    class Meta:
        indexes = [
            models.Index(
                fields=["status"],
                condition=models.Q(status="overdue"),
                name="invoice_overdue_idx",
            ),
        ]
```
**Simple — wrong** — violates: "Low-cardinality single-column B-trees (boolean, 2-5 value status columns) are near-useless alone; replace with a partial index on the rare value(s) actually queried"
```python
from django.db import models


class Invoice(models.Model):
    is_paid = models.BooleanField(default=False)

    class Meta:
        indexes = [
            models.Index(fields=["is_paid"], name="invoice_is_paid_idx"),
        ]
```
Why it fails: a boolean has two values, so `is_paid=False` matches ~half the table — the planner reads more pages via the index+heap than a straight seq scan, so the full B-tree is near-useless while paying write cost. Fix: replace with a partial index `condition=Q(is_paid=False)` on the rare value the query actually needs.

**Complex — right**
```python
from django.db import models
from django.db.models import QuerySet


class Invoice(models.Model):
    account_id = models.BigIntegerField()
    status = models.TextField()

    class Meta:
        indexes = [
            models.Index(
                fields=["account_id"],
                condition=models.Q(status="overdue"),
                name="invoice_overdue_acct_idx",
            ),
        ]


def overdue_invoices(account_id: int) -> QuerySet[Invoice]:
    return Invoice.objects.filter(account_id=account_id, status="overdue")
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import QuerySet


class Invoice(models.Model):
    account_id = models.BigIntegerField()
    status = models.TextField()

    class Meta:
        indexes = [
            models.Index(fields=["status"], name="invoice_status_idx"),
        ]


def overdue_invoices(account_id: int) -> QuerySet[Invoice]:
    return Invoice.objects.filter(account_id=account_id, status="overdue")
```
Why it fails: `status` has a handful of values and `overdue` is skewed-rare, so the full single-column B-tree indexes millions of `paid`/`draft` rows nobody queries by status; the reader also filters `account_id`, which the index doesn't carry. Fix: build a partial index keyed on `account_id` with `condition=Q(status="overdue")`, indexing only the rare rows the query reads.

### §8 — Remember replicas: dropping 10GB index frees ~10GB on primary AND each replica
**Simple — right**
```bash
psql -h primary -c "DROP INDEX CONCURRENTLY orders_stale_idx;"
# streaming replicas replay the catalog drop via WAL — no per-replica DROP needed
```
**Simple — wrong** — violates: "dropping a 10GB index frees ~10GB on the primary AND on each replica"
```bash
# "It's only 10GB, the primary has room" — ignores that the same 10GB is
# duplicated on every physical replica and reporting standby.
psql -h primary -c "SELECT 'no action, disk is fine on primary';"
```
Why it fails: reasoning about index cost from the primary's free space alone undercounts the footprint — a physical replica stores an identical copy, so a 10GB unused index costs 10GB × (1 + replica count) and inflates WAL/replay on every standby. Fix: size index decisions against the whole cluster (primary + N replicas), not one node.

**Complex — right**
```python
from django.db import connection


def cluster_index_footprint(index_name: str, replica_count: int) -> int:
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT pg_relation_size(%s::regclass);", [index_name]
        )
        (primary_bytes,) = cursor.fetchone()
    return primary_bytes * (1 + replica_count)
```
**Complex — wrong**
```python
from django.db import connection


def index_footprint(index_name: str) -> int:
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT pg_relation_size(%s::regclass);", [index_name]
        )
        (primary_bytes,) = cursor.fetchone()
    return primary_bytes
```
Why it fails: the footprint function reports only the primary's copy, so a capacity/cost report understates a 10GB index as 10GB when three streaming replicas make its true cluster cost 40GB. Fix: multiply the primary size by `(1 + replica_count)` to account for every physical replica.

### §9 — Use HypoPG / index-advisor what-if analysis before creating
**Simple — right**
```sql
SELECT * FROM hypopg_create_index('CREATE INDEX ON orders (customer_id, created_at)');
EXPLAIN SELECT * FROM orders WHERE customer_id = 42 ORDER BY created_at DESC LIMIT 20;
SELECT hypopg_reset();
```
**Simple — wrong** — violates: "Use HypoPG / index-advisor style what-if analysis before creating"
```sql
CREATE INDEX orders_customer_created_idx ON orders (customer_id, created_at);
EXPLAIN SELECT * FROM orders WHERE customer_id = 42 ORDER BY created_at DESC LIMIT 20;
```
Why it fails: the index is physically built (minutes of I/O and lock cost on a large table) just to discover whether the planner would even use it — if the plan doesn't change, the whole build was wasted. Fix: create a hypothetical index with `hypopg_create_index` and EXPLAIN first; build for real only after the plan confirms adoption.

**Complex — right**
```python
from django.db import connection


def would_planner_use(create_index_sql: str, probe_query: str) -> str:
    with connection.cursor() as cursor:
        cursor.execute("SELECT * FROM hypopg_create_index(%s);", [create_index_sql])
        try:
            cursor.execute(f"EXPLAIN {probe_query}")
            plan = "\n".join(row[0] for row in cursor.fetchall())
        finally:
            cursor.execute("SELECT hypopg_reset();")
    return plan
```
**Complex — wrong**
```python
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("sales", "0044_order")]

    operations = [
        AddIndexConcurrently(
            "order",
            models.Index(fields=["customer_id", "created_at"], name="order_cust_created_idx"),
        ),
    ]
```
Why it fails: the migration ships the real concurrent build with no prior what-if evidence that the planner will pick it — casts, collation, or cost may make it unused, and the team pays the build + permanent write overhead for a dead index. Fix: validate with HypoPG (`hypopg_create_index` + EXPLAIN) before writing the `AddIndexConcurrently` migration.

### §10 — CREATE INDEX CONCURRENTLY failures leave INVALID indexes; detect and drop
**Simple — right**
```sql
SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid;
DROP INDEX CONCURRENTLY orders_customer_created_idx;
```
**Simple — wrong** — violates: "After any failure: SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid; then DROP INDEX CONCURRENTLY and retry"
```sql
-- CREATE INDEX CONCURRENTLY orders_customer_created_idx failed (deadlock).
-- Just run it again with the same name:
CREATE INDEX CONCURRENTLY orders_customer_created_idx ON orders (customer_id, created_at);
```
Why it fails: the failed build left an INVALID index of the same name still on disk, so the retry errors on the duplicate name while the INVALID copy pays full per-write maintenance yet serves zero reads. Fix: query `pg_index WHERE NOT indisvalid`, `DROP INDEX CONCURRENTLY` the leftover, then retry.

**Complex — right**
```python
from django.db import connection


def clean_invalid_indexes():
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT indexrelid::regclass::text FROM pg_index WHERE NOT indisvalid;"
        )
        invalid = [row[0] for row in cursor.fetchall()]
    for index_name in invalid:
        with connection.cursor() as cursor:
            cursor.execute(f"DROP INDEX CONCURRENTLY IF EXISTS {index_name};")
    return invalid
```
**Complex — wrong**
```python
from django.db import connection


def rebuild_index():
    with connection.cursor() as cursor:
        cursor.execute(
            "CREATE INDEX CONCURRENTLY orders_customer_created_idx "
            "ON orders (customer_id, created_at);"
        )
```
Why it fails: if the concurrent build was interrupted the function retries the create without first scanning `pg_index WHERE NOT indisvalid`, so the INVALID stub survives (name clash aborts the retry) and keeps charging write overhead for zero reads. Fix: detect INVALID indexes first, `DROP INDEX CONCURRENTLY` them, then rebuild.

### §11 — Pitfall: pg_stat_user_indexes counters on primary say nothing about replica reads
**Simple — right**
```bash
# idx_scan is per-instance — gather on the primary AND every replica before judging.
for host in primary replica-a replica-b; do
  psql -h "$host" -c "SELECT indexrelname, idx_scan FROM pg_stat_user_indexes WHERE indexrelname = 'orders_region_idx';"
done
```
**Simple — wrong** — violates: "pg_stat_user_indexes counters on the primary say nothing about replica read traffic — dropping an index that only replicas use takes down reporting queries"
```bash
# idx_scan = 0 on the primary, so drop it:
psql -h primary -c "SELECT idx_scan FROM pg_stat_user_indexes WHERE indexrelname = 'orders_region_idx';"
psql -h primary -c "DROP INDEX orders_region_idx;"
```
Why it fails: `idx_scan` is per-instance; a reporting standby may scan `orders_region_idx` thousands of times while the primary reads 0, so the primary-only check is blind to replica traffic and the drop propagates via WAL and breaks those reporting queries. Fix: collect `idx_scan` from every replica as well as the primary before concluding an index is unused.

**Complex — right**
```python
from django.db import connections

READ_NODES = ["default", "replica_a", "replica_b"]

IDX_SCAN_SQL = (
    "SELECT indexrelname, idx_scan FROM pg_stat_user_indexes "
    "WHERE idx_scan = 0 ORDER BY pg_relation_size(indexrelid) DESC;"
)


def globally_unused_indexes():
    used_anywhere = set()
    zero_scan_per_node = {}
    for alias in READ_NODES:
        with connections[alias].cursor() as cursor:
            cursor.execute(
                "SELECT indexrelname, idx_scan FROM pg_stat_user_indexes;"
            )
            for name, scans in cursor.fetchall():
                if scans and scans > 0:
                    used_anywhere.add(name)
                zero_scan_per_node.setdefault(name, True)
    return sorted(zero_scan_per_node.keys() - used_anywhere)
```
**Complex — wrong**
```python
from django.db import connections

IDX_SCAN_SQL = (
    "SELECT indexrelname, idx_scan FROM pg_stat_user_indexes "
    "WHERE idx_scan = 0 ORDER BY pg_relation_size(indexrelid) DESC;"
)


def globally_unused_indexes():
    with connections["default"].cursor() as cursor:
        cursor.execute(IDX_SCAN_SQL)
        return [row[0] for row in cursor.fetchall()]
```
Why it fails: the report reads `idx_scan` only from the `default` (primary) alias, so an index scanned exclusively by reporting replicas shows 0 there and is recommended for a drop that would break those replica queries. Fix: union the per-node counters across the primary and every replica alias, and treat an index as unused only when it is 0 on all of them.
