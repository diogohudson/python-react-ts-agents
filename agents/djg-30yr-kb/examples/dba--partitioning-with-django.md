# djg-30yr examples — dba.md § Partitioning with Django
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Use PostgreSQL declarative partitioning; use django-postgres-extra for migrations
**Simple — right**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Event(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["created_at"]

    created_at = models.DateTimeField()
    payload = models.JSONField()
```

**Simple — wrong** — violates: "regular `makemigrations` does NOT emit `PostgresCreatePartitionedModel`"
```python
from django.db import models


class Event(models.Model):
    class Meta:
        db_table = "event"

    created_at = models.DateTimeField()
    payload = models.JSONField()
```
Why it fails: a plain `models.Model` produces a `CreateModel` operation that emits an ordinary `CREATE TABLE` — no `PARTITION BY` clause, so the table is never partitioned no matter what maintenance you bolt on. Fix: subclass `PostgresPartitionedModel` with a `PartitioningMeta` and generate with `pgmakemigrations`.

**Complex — right**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import migrations, models
from psqlextra.backend.migrations.operations import PostgresCreatePartitionedModel
from psqlextra.manager import PostgresManager


class AuditLog(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["logged_at"]

    objects = PostgresManager()

    logged_at = models.DateTimeField()
    actor_id = models.BigIntegerField()
    action = models.TextField()


class Migration(migrations.Migration):
    operations = [
        PostgresCreatePartitionedModel(
            name="AuditLog",
            fields=[
                ("id", models.BigAutoField(primary_key=True)),
                ("logged_at", models.DateTimeField()),
                ("actor_id", models.BigIntegerField()),
                ("action", models.TextField()),
            ],
            options={},
            partitioning_options={
                "method": PostgresPartitioningMethod.RANGE,
                "key": ["logged_at"],
            },
        ),
    ]
```

**Complex — wrong**
```python
from django.db import migrations, models


class Migration(migrations.Migration):
    operations = [
        migrations.CreateModel(
            name="AuditLog",
            fields=[
                ("id", models.BigAutoField(primary_key=True)),
                ("logged_at", models.DateTimeField()),
                ("actor_id", models.BigIntegerField()),
                ("action", models.TextField()),
            ],
        ),
    ]
```
Why it fails: `migrations.CreateModel` compiles to a bare `CREATE TABLE audit_log (...)`; the declared partition intent is silently dropped, and later `pgpartition` runs find no partitioned parent to attach children to. Fix: emit `PostgresCreatePartitionedModel` with `partitioning_options` via `pgmakemigrations`.

### §2 — Partition key MUST be part of primary key and every unique constraint
**Simple — right**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Ledger(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["period"]

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["period", "external_ref"], name="ledger_period_ref_uniq"
            )
        ]

    period = models.DateField()
    external_ref = models.TextField()
```

**Simple — wrong** — violates: "The partition key MUST be part of the primary key and every unique constraint"
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Ledger(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["period"]

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["external_ref"], name="ledger_ref_uniq")
        ]

    period = models.DateField()
    external_ref = models.TextField()
```
Why it fails: PostgreSQL rejects a unique constraint on a partitioned table unless every partition-key column is included — `CREATE TABLE` raises "unique constraint on partitioned table must include all partitioning columns". Fix: add `period` to the constraint: `fields=["period", "external_ref"]`.

**Complex — right**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Invoice(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["issued_on"]

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["issued_on", "invoice_number"],
                name="invoice_issued_number_uniq",
            )
        ]

    issued_on = models.DateField()
    invoice_number = models.TextField()
    account_id = models.BigIntegerField()


class InvoiceLine(models.Model):
    invoice_issued_on = models.DateField()
    invoice_number = models.TextField()
    amount = models.DecimalField(max_digits=12, decimal_places=2)
```

**Complex — wrong**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Invoice(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["issued_on"]

    issued_on = models.DateField()
    invoice_number = models.TextField()
    account_id = models.BigIntegerField()


class InvoiceLine(models.Model):
    invoice = models.ForeignKey(Invoice, on_delete=models.CASCADE, related_name="lines")
    amount = models.DecimalField(max_digits=12, decimal_places=2)
```
Why it fails: two defects from this rule. Django's implicit single-column `id` PK omits `issued_on`, which PostgreSQL rejects on a partitioned table; and the `ForeignKey(Invoice)` is an inbound FK to a partitioned parent, which Django models cannot express against a composite/partition-inclusive key. Fix: give `Invoice` a partition-key-inclusive unique key and denormalize the child's reference into plain columns (no inbound FK).

### §3 — Every query must include partition key for pruning; verify with EXPLAIN
**Simple — right**
```python
from datetime import date


def recent_actions(Event, start, end):
    return Event.objects.filter(created_at__gte=start, created_at__lt=end)
```

**Simple — wrong** — violates: "Every query must include the partition key for pruning"
```python
def actions_for_actor(Event, actor_id):
    return Event.objects.filter(actor_id=actor_id)
```
Why it fails: with no predicate on the partition key `created_at`, the planner cannot prune — every partition is scanned, producing an `Append` over all children. Fix: add a bounded partition-key predicate (`created_at__gte=... , created_at__lt=...`) alongside the `actor_id` filter.

**Complex — right**
```python
from datetime import date
from rest_framework import serializers, viewsets


class AuditLogQuerySet:
    @staticmethod
    def for_window(AuditLog, actor_id, window_start, window_end):
        return AuditLog.objects.filter(
            logged_at__gte=window_start,
            logged_at__lt=window_end,
            actor_id=actor_id,
        ).order_by("-logged_at")


class AuditLogViewSet(viewsets.ReadOnlyModelViewSet):
    def get_queryset(self):
        params = self.request.query_params
        return AuditLogQuerySet.for_window(
            self.audit_log_model,
            actor_id=params["actor_id"],
            window_start=date.fromisoformat(params["start"]),
            window_end=date.fromisoformat(params["end"]),
        )
```

**Complex — wrong**
```python
from rest_framework import viewsets


class AuditLogViewSet(viewsets.ReadOnlyModelViewSet):
    def get_queryset(self):
        actor_id = self.request.query_params["actor_id"]
        return self.audit_log_model.objects.filter(actor_id=actor_id).order_by(
            "-logged_at"
        )
```
Why it fails: the endpoint filters only on `actor_id` and never constrains `logged_at`, so every request fans out an `Append` across all partitions and the `ORDER BY` sorts the whole set — pruning is impossible. Fix: require a `logged_at` window in `get_queryset` and confirm with `qs.explain()` that only the expected `Append` children appear.

### §4 — Partition method and key cannot be changed after creation — full table rebuild
**Simple — right**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Metric(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["recorded_at"]

    recorded_at = models.DateTimeField()
    value = models.FloatField()
```

**Simple — wrong** — violates: "The partition method and key cannot be changed after creation — it is a full table rebuild"
```python
from psqlextra.types import PostgresPartitioningMethod
from django.db import migrations
from psqlextra.backend.migrations.operations import PostgresCreatePartitionedModel


class Migration(migrations.Migration):
    dependencies = [("metrics", "0001_initial")]
    operations = [
        migrations.RunSQL(
            "ALTER TABLE metric PARTITION BY LIST (region);",
            reverse_sql="ALTER TABLE metric PARTITION BY RANGE (recorded_at);",
        ),
    ]
```
Why it fails: PostgreSQL has no `ALTER TABLE ... PARTITION BY` to re-partition in place — this SQL is invalid, and even a valid re-partition is a full create-new-table + copy + swap. Fix: create a new partitioned table with the desired method/key, backfill in batches, and cut over with a rename.

**Complex — right**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import migrations, models
from psqlextra.backend.migrations.operations import PostgresCreatePartitionedModel


class SessionEventV2(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["occurred_at"]

    occurred_at = models.DateTimeField()
    session_id = models.BigIntegerField()


def copy_forward(apps, schema_editor):
    schema_editor.execute(
        "INSERT INTO session_event_v2 (id, occurred_at, session_id) "
        "SELECT id, occurred_at, session_id FROM session_event_v1"
    )


class Migration(migrations.Migration):
    operations = [
        PostgresCreatePartitionedModel(
            name="SessionEventV2",
            fields=[
                ("id", models.BigAutoField(primary_key=True)),
                ("occurred_at", models.DateTimeField()),
                ("session_id", models.BigIntegerField()),
            ],
            options={},
            partitioning_options={
                "method": PostgresPartitioningMethod.RANGE,
                "key": ["occurred_at"],
            },
        ),
        migrations.RunPython(copy_forward, migrations.RunPython.noop),
    ]
```

**Complex — wrong**
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("sessions", "0007_session_event")]
    operations = [
        migrations.RunSQL(
            sql="ALTER TABLE session_event ALTER PARTITION KEY USING (region);",
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
Why it fails: `ALTER PARTITION KEY` is not PostgreSQL syntax; the partition key is fixed at `CREATE TABLE` time, so mutating it always means a rebuild. Fix: build a `*_v2` partitioned model with the new key, copy rows forward in a `RunPython`/`RunSQL` backfill, then swap.

### §5 — Partition maintenance must be automated via pgpartition command or pg_partman
**Simple — right**
```bash
python manage.py pgpartition --yes
```

**Simple — wrong** — violates: "A missing future partition turns INSERTs into errors"
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Reading(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["taken_at"]

    taken_at = models.DateTimeField()
    sensor_id = models.BigIntegerField()
```
Why it fails: declaring the RANGE model without any scheduled `pgpartition`/`pg_partman` job means no future partitions are created; the first INSERT past the newest partition's upper bound raises "no partition of relation found for row". Fix: register a `PostgresPartitioningManager` and run `pgpartition` on a schedule that stays ahead of inserts.

**Complex — right**
```python
from datetime import timedelta
from psqlextra.partitioning import (
    PostgresPartitioningManager,
    PostgresCurrentTimePartitioningStrategy,
    PostgresTimePartitionSize,
)
from psqlextra.partitioning.config import PostgresPartitioningConfig


def build_manager(Reading):
    return PostgresPartitioningManager(
        [
            PostgresPartitioningConfig(
                model=Reading,
                strategy=PostgresCurrentTimePartitioningStrategy(
                    size=PostgresTimePartitionSize(days=7),
                    count=6,
                    max_age=timedelta(days=90),
                ),
            )
        ]
    )
```
Scheduled daily: `python manage.py pgpartition --yes` creates the next partitions and drops those older than `max_age`.

**Complex — wrong**
```python
from datetime import date
from django.db import migrations


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE TABLE reading_2026_08 PARTITION OF reading "
                "FOR VALUES FROM ('2026-08-01') TO ('2026-09-01');"
            ),
            reverse_sql="DROP TABLE reading_2026_08;",
        ),
    ]
```
Why it fails: a hand-written one-off migration provisions exactly one month; once inserts pass `2026-09-01` with no automated job creating the next partition, every INSERT errors. Fix: drive partition creation/expiry from a scheduled `pgpartition` (or `pg_partman`) run instead of static migrations.

### §6 — CREATE INDEX CONCURRENTLY not supported on partitioned parent — build per-partition
**Simple — right**
```sql
CREATE INDEX CONCURRENTLY reading_2026_08_sensor_idx
  ON reading_2026_08 (sensor_id);
CREATE INDEX CONCURRENTLY reading_2026_09_sensor_idx
  ON reading_2026_09 (sensor_id);
CREATE INDEX reading_sensor_idx ON ONLY reading (sensor_id);
ALTER INDEX reading_sensor_idx ATTACH PARTITION reading_2026_08_sensor_idx;
ALTER INDEX reading_sensor_idx ATTACH PARTITION reading_2026_09_sensor_idx;
```

**Simple — wrong** — violates: "`CREATE INDEX CONCURRENTLY` is not supported on the partitioned parent"
```sql
CREATE INDEX CONCURRENTLY reading_sensor_idx ON reading (sensor_id);
```
Why it fails: PostgreSQL rejects `CREATE INDEX CONCURRENTLY` on a partitioned parent with "cannot create index on partitioned table ... concurrently". Fix: build each partition's index concurrently, create the parent index with `ON ONLY`, then `ATTACH PARTITION` each child index.

**Complex — right**
```python
from django.db import migrations


class Migration(migrations.Migration):
    atomic = False
    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE INDEX CONCURRENTLY reading_2026_08_sensor_idx "
                "ON reading_2026_08 (sensor_id);"
            ),
            reverse_sql=(
                "DROP INDEX CONCURRENTLY IF EXISTS reading_2026_08_sensor_idx;"
            ),
        ),
        migrations.RunSQL(
            sql="CREATE INDEX reading_sensor_idx ON ONLY reading (sensor_id);",
            reverse_sql="DROP INDEX IF EXISTS reading_sensor_idx;",
        ),
        migrations.RunSQL(
            sql=(
                "ALTER INDEX reading_sensor_idx "
                "ATTACH PARTITION reading_2026_08_sensor_idx;"
            ),
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```

**Complex — wrong**
```python
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    operations = [
        AddIndexConcurrently(
            model_name="reading",
            index=models.Index(fields=["sensor_id"], name="reading_sensor_idx"),
        ),
    ]
```
Why it fails: `AddIndexConcurrently` on the partitioned parent `reading` emits `CREATE INDEX CONCURRENTLY ... ON reading`, which PostgreSQL refuses on a partitioned parent. Fix: index each child concurrently, then `CREATE INDEX ON ONLY` the parent and `ATTACH PARTITION` each child index.

### §7 — BRIN or per-partition local indexes usually replace giant global B-trees
**Simple — right**
```python
from django.contrib.postgres.indexes import BrinIndex
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class TelemetryPoint(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["captured_at"]

    class Meta:
        indexes = [BrinIndex(fields=["captured_at"], name="telemetry_captured_brin")]

    captured_at = models.DateTimeField()
    device_id = models.BigIntegerField()
```

**Simple — wrong** — violates: "uniqueness across partitions is only enforceable if the key includes the partition column"
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class TelemetryPoint(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["captured_at"]

    captured_at = models.DateTimeField()
    device_id = models.BigIntegerField(unique=True)
```
Why it fails: there are no global indexes in Postgres, so `unique=True` on `device_id` alone cannot be enforced across partitions — PostgreSQL rejects the constraint because it omits the partition column `captured_at`. Fix: use a per-partition local index for reads, and if cross-partition uniqueness is required, include `captured_at` in the unique key.

**Complex — right**
```python
from django.contrib.postgres.indexes import BrinIndex
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class ApiCallLog(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["called_at"]

    class Meta:
        indexes = [
            BrinIndex(fields=["called_at"], name="apicall_called_brin", pages_per_range=64),
            models.Index(fields=["called_at", "route_id"], name="apicall_route_local"),
        ]

    called_at = models.DateTimeField()
    route_id = models.BigIntegerField()
    status_code = models.SmallIntegerField()


def calls_for_route(ApiCallLog, route_id, start, end):
    return ApiCallLog.objects.filter(
        called_at__gte=start, called_at__lt=end, route_id=route_id
    )
```

**Complex — wrong**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class ApiCallLog(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["called_at"]

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["request_id"], name="apicall_request_uniq")
        ]

    called_at = models.DateTimeField()
    route_id = models.BigIntegerField()
    request_id = models.UUIDField()
```
Why it fails: the design assumes a global unique index on `request_id`, but Postgres has no global indexes on partitioned tables — the constraint must include the partition column `called_at` or it is rejected. Fix: enforce uniqueness with `fields=["called_at", "request_id"]`, and cover time-ordered reads with a BRIN or per-partition local index rather than a giant global B-tree.

### §8 — Pitfall: Partitioning small tables is pure overhead; ON CONFLICT requires partition key
**Simple — right**
```python
from django.db import models


class Country(models.Model):
    iso_code = models.CharField(max_length=2, unique=True)
    name = models.TextField()
```

**Simple — wrong** — violates: "Partitioning small tables is pure overhead"
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class Country(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.LIST
        key = ["region"]

    region = models.TextField()
    iso_code = models.CharField(max_length=2)
    name = models.TextField()
```
Why it fails: a ~200-row lookup table gains nothing from partition pruning — every partition adds planning cost, a maintenance job, and constraint complexity while the table fits in a single page range. Fix: keep small reference tables as a plain `models.Model`.

**Complex — right**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class DailyRollup(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["day"]

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["day", "account_id"], name="rollup_day_account_uniq"
            )
        ]

    day = models.DateField()
    account_id = models.BigIntegerField()
    total = models.BigIntegerField()


def upsert_rollup(DailyRollup, day, account_id, total):
    return (
        DailyRollup.objects.on_conflict(
            ["day", "account_id"], conflict_action="UPDATE"
        ).insert(day=day, account_id=account_id, total=total)
    )
```

**Complex — wrong**
```python
from psqlextra.models import PostgresPartitionedModel
from psqlextra.types import PostgresPartitioningMethod
from django.db import models


class DailyRollup(PostgresPartitionedModel):
    class PartitioningMeta:
        method = PostgresPartitioningMethod.RANGE
        key = ["day"]

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["day", "account_id"], name="rollup_day_account_uniq"
            )
        ]

    day = models.DateField()
    account_id = models.BigIntegerField()
    total = models.BigIntegerField()


def upsert_rollup(DailyRollup, day, account_id, total):
    return (
        DailyRollup.objects.on_conflict(
            ["account_id"], conflict_action="UPDATE"
        ).insert(day=day, account_id=account_id, total=total)
    )
```
Why it fails: the ON CONFLICT target `["account_id"]` omits the partition key `day`, so no unique index matches it against the parent — PostgreSQL raises "there is no unique or exclusion constraint matching the ON CONFLICT specification". Fix: make the conflict target include the partition column: `["day", "account_id"]`.
