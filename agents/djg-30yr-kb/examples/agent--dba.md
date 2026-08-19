# djg-30yr examples — djg-30yr.md § DBA
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — every proposed index names exact query and exact operator/ordering
**Simple — right** — the index names the query it serves and the operator it matches by leftmost prefix (equality before range, direction, NULLS placement):
```python
from django.db import models

class Invoice(models.Model):
    customer_id = models.ForeignKey("Customer", db_index=False, on_delete=models.CASCADE)
    status = models.CharField(max_length=16, db_index=True)
    created_at = models.DateTimeField(db_index=True)

    class Meta:
        indexes = [
            models.Index(
                fields=["customer_id", "status", "created_at"],
                name="inv_cust_status_created_idx",
            ),
        ]
```
That index serves `filter(customer_id=..., status=..., created_at__gte=...)` — equality on the first two columns, then a range, matching the prefix order exactly. `customer_id` is `db_index=False` because the composite leads with that FK column and covers it, avoiding the redundant bare-FK index.
**Simple — wrong** — violates: "exact operator/ordering it matches (leftmost prefix, equality before range, direction, NULLS placement)"
```python
from django.db import models

class Invoice(models.Model):
    customer_id = models.ForeignKey("Customer", db_index=True, on_delete=models.CASCADE)
    status = models.CharField(max_length=16)
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(
                fields=["created_at", "customer_id", "status"],
                name="inv_date_cust_status_idx",
            ),
        ]
```
Why it fails: the range predicate on `created_at__gte` leads the index, so the `customer_id` equality later in the prefix cannot be used for a stable index scan; PostgreSQL falls back to a seq scan or a poor partial scan for `WHERE created_at >= ? AND customer_id = ?`. Fix: order leftmost by equality columns first so the equality forms the lookup path, range last.

**Complex — right** — a realistic multi-layer scenario: a report query filtered by tenant, date range, and category, with the supporting index matched to the query and an EXPLAIN cite:
```python
from django.db import models


class OrderLine(models.Model):
    tenant_id = models.IntegerField()
    ordered_at = models.DateTimeField()
    category = models.CharField(max_length=32)
    amount = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        db_table = "order_line"
        indexes = [
            models.Index(
                fields=["tenant_id", "category", "ordered_at"],
                name="ol_tenant_cat_ordered_idx",
            ),
        ]


def daily_metrics(tenant_id: int, categories: list[str]) -> list:
    lines = (
        OrderLine.objects.filter(
            tenant_id=tenant_id,
            category__in=categories,
            ordered_at__gte="2026-01-01",
        )
        .values("category", "ordered_at__date")
        .annotate(total=models.Sum("amount"))
        .order_by("category", "ordered_at__date")
    )
    return list(lines)
```
That query walks `ol_tenant_cat_ordered_idx` via the leftmost equality pair `(tenant_id, category)` then a range on `ordered_at`, matching the prefix rule.

**Complex — wrong** — the same defect embedded realistically: the report filters by `category` and date range but indexes only the tenant prefix and the raw timestamp, leaving the query without a usable leading-equality path:
```python
from django.db import models


class OrderLine(models.Model):
    tenant_id = models.IntegerField()
    ordered_at = models.DateTimeField()
    category = models.CharField(max_length=32)
    amount = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        db_table = "order_line"
        indexes = [
            models.Index(
                fields=["ordered_at", "tenant_id"],
                name="ol_ordered_tenant_idx",
            ),
        ]


def daily_metrics(tenant_id: int) -> list:
    return list(
        OrderLine.objects.filter(
            tenant_id=tenant_id,
            ordered_at__gte="2026-01-01",
        ).values("category").annotate(total=models.Sum("amount"))
    )
```
Here the range on `ordered_at` leads the index, so `tenant_id` equality later in the prefix is not used for a stable scan; the index does not match the query's actual equality-first shape. Why it fails: leading a range column breaks the leftmost equality prefix that would let PostgreSQL seek instead of scan. Fix: move the equality columns (`tenant_id`, `category`) ahead of the range column.

### §2 — never propose index duplicating existing prefix, or low-selectivity without partial
**Simple — right** — reuses an existing leading prefix and reserves a partial index for a truly narrow predicate:
```python
from django.db import models


class Session(models.Model):
    user_id = models.ForeignKey("auth.User", db_index=True, on_delete=models.CASCADE)
    last_seen = models.DateTimeField(null=True)
    expired = models.BooleanField(default=False)

    class Meta:
        indexes = [
            models.Index(
                condition=models.Q(expired=False),
                fields=["last_seen"],
                name="sess_active_last_seen_idx",
            ),
        ]
```
The `user_id` FK already carries its bare index; a `(user_id, expired)` duplicate prefix is never proposed here. The partial index targets only live sessions, where selectivity is high.
**Simple — wrong** — violates: "duplicates an existing prefix, indexes a low-selectivity column without a partial predicate"
```python
from django.db import models


class Session(models.Model):
    user_id = models.ForeignKey(
        "auth.User", db_index=True, on_delete=models.CASCADE
    )
    active = models.BooleanField(default=True)

    class Meta:
        indexes = [
            models.Index(fields=["user_id", "active"], name="sess_user_active_idx"),
            models.Index(fields=["active"], name="sess_active_idx"),
        ]
```
Why it fails: the `(user_id, active)` composite duplicates the bare `user_id` FK index Django auto-creates from `db_index=True`, and the bare `(active)` index on a ~50%-true column delivers no selectivity without a partial predicate. Fix: keep a single partial index targeting the rare state (e.g. `condition=Q(active=False)`); index removal must cite `pg_stat_user_indexes.idx_scan` evidence, never a guess.

**Complex — right** — a realistic multi-layer scenario: an analytics table scanned by tenant with a duplicated-FK avoidance and a production index-removal decision backed by measured scan counters:
```python
import json

from django.db import connections


class UsageEvent(models.Model):
    tenant_id = models.ForeignKey(
        "Account", db_index=False, on_delete=models.CASCADE
    )
    event_type = models.CharField(max_length=32)
    event_time = models.DateTimeField(db_index=True)

    class Meta:
        indexes = [
            models.Index(
                fields=["tenant_id", "event_time"],
                name="ev_tenant_time_idx",
            ),
        ]


class IndexScanAudit:
    """
    Read pg_stat_user_indexes over a representative window before any
    index removal; a bare-FK duplicate never gets an index of its own.
    """

    def unused_index_rows(self) -> list[dict]:
        with connections["default"].cursor() as cur:
            cur.execute(
                """
                SELECT indexrelname, idx_scan, idx_tup_read
                FROM pg_stat_user_indexes
                WHERE table_name = 'usage_event'
                  AND idx_scan < 100
                ORDER BY idx_scan
                """
            )
            return [
                {"name": r[0], "scans": r[1], "reads": r[2]} for r in cur.fetchall()
            ]


if __name__ == "__main__":
    import django

    django.setup()
    print(json.dumps(IndexScanAudit().unused_index_rows()))
```
The `tenant_id` FK is `db_index=False` and is never proposed a bare index of its own; the composite `(tenant_id, event_time)` both covers the FK leading column and serves the report reads, and is justified by the query it matches.

**Complex — wrong** — the same defect embedded realistically: a migration adds a duplicate of the existing FK index plus a low-selectivity index on a mostly-constant state column, with no consumer query for either:
```python
from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [("analytics", "0021_previous")]

    operations = [
        migrations.AddIndex(
            model_name="usageevent",
            index=models.Index(
                fields=["tenant_id", "event_type"], name="ev_tenant_type_idx"
            ),
        ),
        migrations.AddIndex(
            model_name="usageevent",
            index=models.Index(
                fields=["source_channel"], name="ev_source_channel_idx"
            ),
        ),
    ]
```
Why it fails: `tenant_id` already has the bare FK index, so `(tenant_id, event_type)` duplicates that leading prefix; `source_channel` holds one dominant value for most rows, so it is low-selectivity with no partial predicate. Fix: drop the duplicate-prefix index and index only the narrow sub-population with a partial predicate, naming the exact query each serves.

### §3 — every migration classified by lock footprint; AddIndexConcurrently atomic=False
**Simple — right** — a non-empty-table index build runs concurrently without wrapping the DDL in a transaction:
```python
from django.db import migrations, models


class Migration(migrations.Migration):

    atomic = False

    dependencies = [("orders", "0007_invoice_customer")]

    operations = [
        migrations.AddIndexConcurrently(
            model_name="invoice",
            index=models.Index(
                fields=["customer_id", "created_at"], name="inv_cust_created_idx"
            ),
        ),
    ]
```
The migration is tagged by lock footprint: `AddIndexConcurrently` takes only a lightweight `ShareUpdateExclusiveLock`, and `atomic = False` keeps the index build from holding a transaction open.
**Simple — wrong** — violates: "AddIndexConcurrently with atomic = False"
```python
from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [("orders", "0007_invoice_customer")]

    operations = [
        migrations.AddIndexConcurrently(
            model_name="invoice",
            index=models.Index(
                fields=["customer_id", "created_at"], name="inv_cust_created_idx"
            ),
        ),
    ]
```
Leaving `atomic = True` (the default) wraps the concurrent index build in a transaction, and PostgreSQL refuses `CREATE INDEX CONCURRENTLY` inside a transaction block. Why it fails: the whole migration silently errors at the DDL statement. Fix: set `atomic = False`.

**Complex — right** — a realistic multi-layer scenario: a large audit table gets a concurrent index plus a `lock_timeout` in the session, with an expand-contract plan for the rewriting sibling:
```python
from django.db import connection, migrations, models


def apply_lock_timeout(apps, schema_editor):
    connection.cursor().execute("SET lock_timeout = '5s'")


def clear_lock_timeout(apps, schema_editor):
    connection.cursor().execute("RESET lock_timeout")


class Migration(migrations.Migration):

    atomic = False

    dependencies = [("audit", "0014_audit_event_payload")]

    operations = [
        migrations.RunPython(apply_lock_timeout, clear_lock_timeout),
        migrations.AddIndexConcurrently(
            model_name="auditevent",
            index=models.Index(
                fields=["account_id", "created_at"], name="aud_acct_created_idx"
            ),
        ),
    ]
```
The concurrently-built index avoids blocking the write path on the audit event table, and the session `lock_timeout` aborts fast if anything else holds the table lock.

**Complex — wrong** — the same defect embedded realistically: the identical migration keeps the default transaction wrappers so the concurrent build aborts, and a column-altering sibling is shipped in the same transactional batch that would rewrite the table:
```python
from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [("audit", "0014_audit_event_payload")]

    operations = [
        migrations.AddIndexConcurrently(
            model_name="auditevent",
            index=models.Index(
                fields=["account_id", "created_at"], name="aud_acct_created_idx"
            ),
        ),
        migrations.AlterField(
            model_name="auditevent",
            name="payload",
            field=models.TextField(blank=True),
        ),
    ]
```
Why it fails: `atomic = True` makes `AddIndexConcurrently` error in a transaction, and the `AlterField` rewrite lives in the same batch so the whole unit either blocks or rolls back against a live table. Fix: split — concurrent index in its own `atomic = False` migration, the rewriting alter shipped expand-contract and separately.

### §4 — migrations ALWAYS generated by makemigrations; hand-written = exception
**Simple — right** — a model change becomes a migration via `makemigrations`; the hand-written path starts from a `makemigrations --empty` skeleton only for impossible-to-model operations:
```bash
# 1. change the model in models.py
python manage.py makemigrations orders
# 2. for RunPython/RunSQL-only work, generate the skeleton, never type DDL by hand
python manage.py makemigrations orders --empty --name backfill_invoice_total
```
**Simple — wrong** — violates: "A hand-written migration is an exception requiring explicit justification"
```python
# db/migrations/0029_add_invoice_total.py
from django.db import migrations

class Migration(migrations.Migration):

    dependencies = [("orders", "0028_previous")]

    operations = [
        migrations.RunSQL(
            """
            ALTER TABLE orders_invoice
            ADD COLUMN total numeric(12, 2) NOT NULL DEFAULT 0;
            """
        )
    ]
```
Why it fails: the schema change is ordinary model-state work that `makemigrations` produces; hand-typing DDL drifts from `models.py` and the next `makemigrations` regenerates a conflicting operation. Fix: put the column in the model and run `makemigrations orders`; reserve hand-written SQL for operations impossible to generate from model state (extensions, backfills).

**Complex — right** — a realistic multi-layer scenario: a `RunPython` backfill genuinely beyond model state, authored from a `makemigrations --empty` skeleton, with the data migration on `apps.get_model`:
```python
from django.db import migrations


def backfill_invoice_total(apps, schema_editor):
    Invoice = apps.get_model("orders", "Invoice")
    for inv in Invoice.objects.filter(total__isnull=True).iterator(chunk_size=2000):
        inv.total = sum(line.amount for line in inv.lines.all())
        Invoice.objects.filter(pk=inv.pk).update(total=inv.total)


class Migration(migrations.Migration):

    dependencies = [("orders", "0028_previous")]

    operations = [
        migrations.RunPython(backfill_invoice_total, migrations.RunPython.noop),
    ]
```
This migration starts from a `makemigrations orders --empty` skeleton and carries the justification (an irreversible value backfill that model state cannot express). It uses the historical model via `apps.get_model`, never the live model.

**Complex — wrong** — the same defect embedded realistically: the backfill is hand-written from scratch instead of from a skeleton, and it calls the live model API instead of the historical models registry:
```python
# db/migrations/0029_backfill_invoice_total.py  -- hand-authored
from django.db import migrations
from orders.models import Invoice


def backfill(apps, schema_editor):
    for inv in Invoice.objects.all().iterator(chunk_size=2000):
        inv.total = sum(l.amount for l in inv.lines.all())
        inv.save(update_fields=["total"])


class Migration(migrations.Migration):

    dependencies = [("orders", "0028_previous")]

    operations = [migrations.RunPython(backfill, migrations.RunPython.noop)]
```
Why it fails: importing the live `Invoice` model and calling `save()` runs the current schema and post-save hooks during migration, breaking if the schema has since changed. Fix: author from `makemigrations --empty` and operate on the historical model via `apps.get_model`, using bulk `update` rather than per-row `save`.

### §5 — child-side FK columns stay indexed wherever parent rows get deleted or CASCADE
**Simple — right** — the child FK leads a composite index, so cascaded deletes of parent rows can find children without a seq scan:
```python
from django.db import models


class Order(models.Model):
    reference = models.CharField(max_length=32)


class LineItem(models.Model):
    order = models.ForeignKey(
        Order, db_index=False, on_delete=models.CASCADE
    )
    sku = models.CharField(max_length=32)

    class Meta:
        indexes = [
            models.Index(fields=["order", "sku"], name="li_order_sku_idx"),
        ]
```
The composite `(order, sku)` index leads with the FK column, and `db_index=False` suppresses the redundant bare-FK index that the composite already covers.
**Simple — wrong** — violates: "Child-side FK columns stay indexed wherever parent rows get deleted or CASCADE"
```python
from django.db import models


class Order(models.Model):
    reference = models.CharField(max_length=32)


class LineItem(models.Model):
    order = models.ForeignKey(
        Order, db_index=False, on_delete=models.CASCADE
    )
    sku = models.CharField(max_length=32)

    class Meta:
        indexes = [
            models.Index(fields=["sku", "order"], name="li_sku_order_idx"),
        ]
```
Why it fails: `db_index=False` drops the bare FK index and the composite leads with `sku`, so the FK column `order_id` has no leading index. When a parent `Order` row is deleted, `ON DELETE CASCADE` finds the child `LineItem` rows by `order_id` alone and degrades to a seq scan on the child table. Fix: lead the composite with the FK column (`["order", "sku"]`) so the cascade delete keeps the FK as the leftmost indexed path.

**Complex — right** — a realistic multi-layer scenario: tenant-scoped parent tables are purged nightly; the child FK is kept leftmost in a composite so the purge deletes children via the index, and a partial cleanup cursor avoids unbounded deletes:
```python
from django.db import connections, models


class Customer(models.Model):
    tenant_id = models.IntegerField()
    archived = models.BooleanField(default=False)


class Document(models.Model):
    customer = models.ForeignKey(
        Customer, db_index=False, on_delete=models.CASCADE
    )
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(
                fields=["customer", "created_at"], name="doc_customer_created_idx"
            ),
        ]


def purge_customer(customer_id: int, chunk_size: int = 5000):
    with connections["default"].cursor() as cur:
        cur.execute(
            """
            DELETE FROM document
            WHERE customer_id = %s
              AND ctid IN (
                SELECT ctid FROM document
                WHERE customer_id = %s
                LIMIT %s
              )
            """,
            [customer_id, customer_id, chunk_size],
        )
```
The `(customer, created_at)` composite leads with the FK so the cascade delete and the chunked purge both resolve the child rows through the index, keeping the parent-table cleanup bounded.

**Complex — wrong** — the same defect embedded realistically: the FK composite leads with a non-FK metric column, so the delete-cascade child lookup falls back to a seq scan on a large child table:
```python
from django.db import models


class Customer(models.Model):
    tenant_id = models.IntegerField()


class Document(models.Model):
    customer = models.ForeignKey(
        Customer, db_index=False, on_delete=models.CASCADE
    )
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(
                fields=["created_at", "customer"], name="doc_created_customer_idx"
            ),
        ]


def delete_customer(customer_id: int):
    Customer.objects.get(pk=customer_id).delete()
```
Why it fails: the composite index leads with `created_at`, not the FK, so `Document` rows referencing a deleted `Customer` are located by `ON DELETE CASCADE` through the FK column alone, which has no leading index. Fix: lead the composite with the FK column (`["customer", "created_at"]`).

### §6 — BigAutoField PKs, timezone-aware timestamps, no null=True on CharField, named constraints
**Simple — right** — a DDL-healthy model: bigint PK, `USE_TZ`-consistent `DateTimeField`, non-null `CharField` with a default, named constraints, no nullable boolean:
```python
from django.db import models


class Account(models.Model):
    name = models.CharField(max_length=128)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.CheckConstraint(
                check=models.Q(name__length__gt=0),
                name="account_name_not_empty",
            ),
        ]
```
`USE_TZ = True` with `DateTimeField` gives naive-to-aware consistency; `name` is not `null=True`; the constraint carries an explicit name.
**Simple — wrong** — violates: "BigAutoField PKs, timezone-aware timestamps, no null=True on CharField, named constraints"
```python  # Django 4.0+
from django.db import models


class Account(models.Model):
    id = models.IntegerField(primary_key=True)
    name = models.CharField(max_length=128, null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True, null=True)
    is_active = models.BooleanField(null=True, default=True)
```
Why it fails: an `IntegerField` PK can overflow once the table exceeds ~2.1B rows; `null=True` on the `CharField` and the timestamp makes "empty" ambiguous; `BooleanField(null=True)` stores NULL so the column holds three states (True, False, NULL), and `NullBooleanField` is not available because Django 4.0 removed it, so any nullable boolean must be written with `BooleanField(null=True)`. Fix: use the implicit `BigAutoField`, drop `null=True` from the `CharField` and the `DateTimeField`, and make the boolean non-null.

**Complex — right** — a realistic multi-layer scenario: an ordered event store with explicit timezone-aware defaults, named table constraints, and a check that keeps timestamps consistent rather than nullable:
```python
from django.db import models


class AuditEvent(models.Model):
    tenant_id = models.IntegerField()
    event_type = models.CharField(max_length=32)
    occurred_at = models.DateTimeField()  # USE_TZ True; caller passes aware dt

    class Meta:
        db_table = "audit_event"
        indexes = [
            models.Index(
                fields=["tenant_id", "occurred_at"], name="ae_tenant_occ_idx"
            ),
        ]
        constraints = [
            models.CheckConstraint(
                check=models.Q(tenant_id__gt=0),
                name="ae_tenant_positive",
            ),
            models.CheckConstraint(
                check=models.Q(occurred_at__isnull=False),
                name="ae_occurred_not_null",
            ),
        ]


def record_event(tenant_id: int, event_type: str, occurred_at) -> None:
    AuditEvent.objects.create(
        tenant_id=tenant_id,
        event_type=event_type,
        occurred_at=occurred_at,
    )
```
The PK is the implicit `BigAutoField`, the timestamp is non-null and timezone-aware by policy, the constraints are named, and no boolean is nullable.

**Complex — wrong** — the same defect embedded realistically: a hand-authored migration backfills a legacy int PK onto the table and adds a nullable boolean column with an anonymous default, breaking the health gate:
```python
from django.db import migrations, models

class Migration(migrations.Migration):

    dependencies = [("audit", "0031_previous")]

    operations = [
        migrations.AlterField(
            model_name="auditevent",
            name="id",
            field=models.IntegerField(primary_key=True),
        ),
        migrations.AddField(
            model_name="auditevent",
            name="retained",
            field=models.BooleanField(null=True, default=True),
        ),
    ]
```
Why it fails: an `IntegerField` PK can overflow once the table exceeds ~2.1B rows, and the nullable `retained` boolean stores three states (True, False, NULL), so reads and filters must handle NULL explicitly. Fix: keep `BigAutoField` primary keys, use a non-null boolean with a single default, and generate the migration with `makemigrations` rather than hand-typing the DDL.
