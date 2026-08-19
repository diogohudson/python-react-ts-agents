# djg-30yr examples — dba.md § Migration linters
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Run a migration linter in CI on every migration-touching PR
**Simple — right**
```bash
python manage.py makemigrations --check --dry-run
python manage.py sqlmigrate orders 0042 | squawk
```
**Simple — wrong** — violates: "Run a migration linter in CI on every migration-touching PR"
```bash
python manage.py migrate
```
Why it fails: the pipeline runs the migration but never lints the emitted SQL, so an unsafe ALTER ships unreviewed. Fix: add a `squawk`/`lintmigrations` step gating merge on every migration-touching PR.

**Complex — right**
```bash
#!/usr/bin/env bash
set -euo pipefail
CHANGED=$(git diff --name-only origin/dev...HEAD | grep -E '/migrations/[0-9].*\.py$' || true)
[ -z "$CHANGED" ] && { echo "no migrations changed"; exit 0; }
python manage.py makemigrations --check --dry-run
python manage.py lintmigrations --git-commit-id origin/dev
for f in $CHANGED; do
  app=$(echo "$f" | awk -F/ '{print $(NF-2)}')
  num=$(basename "$f" | cut -d_ -f1)
  python manage.py sqlmigrate "$app" "$num" | squawk
done
```
**Complex — wrong**
```bash
#!/usr/bin/env bash
set -euo pipefail
python manage.py test
python manage.py makemigrations --check --dry-run
```
Why it fails: `--check` only proves migrations are not missing; it never inspects the generated SQL for lock hazards, so an `AlterField` int→bigint rewrite passes CI green. Fix: run `sqlmigrate | squawk` (or `lintmigrations`) on each changed migration in the same job.

### §2 — Adopt squawk's rule set as the review checklist
**Simple — right**
```bash
# squawk config pinning the sanctioned rule set
cat > .squawk.toml <<'TOML'
[rules]
excluded_rules = []
TOML
python manage.py sqlmigrate accounts 0011 | squawk --config .squawk.toml
```
**Simple — wrong** — violates: "Adopt squawk's rule set as the review checklist"
```bash
python manage.py sqlmigrate accounts 0011 | squawk \
  --exclude require-concurrent-index-creation \
  --exclude adding-not-nullable-field \
  --exclude changing-column-type
```
Why it fails: excluding the core lock-hazard rules silences exactly the checks that catch blocking DDL, turning the linter into a rubber stamp. Fix: keep `require-concurrent-index-creation/deletion`, `adding-not-nullable-field`, `changing-column-type`, `constraint-missing-not-valid`, and the rest enabled.

**Complex — right**
```python
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("orders", "0041_order_status")]
    operations = [
        AddIndexConcurrently(
            "order",
            Index(fields=["customer", "created_at"], name="order_cust_created_idx"),
        ),
    ]
```
**Complex — wrong**
```python
from django.db import migrations
from django.db.models import Index


class Migration(migrations.Migration):
    dependencies = [("orders", "0041_order_status")]
    operations = [
        migrations.AddIndex(
            "order",
            Index(fields=["customer", "created_at"], name="order_cust_created_idx"),
        ),
    ]
```
Why it fails: plain `AddIndex` compiles to `CREATE INDEX` (SHARE lock, blocks writes) — squawk's `require-concurrent-index-creation` flags it, but only if the checklist rule stays enabled. Fix: use `AddIndexConcurrently` in an `atomic = False` migration so the linter and the lock profile both pass.

### §3 — django-pg-zero-downtime-migrations key settings: RAISE_FOR_UNSAFE in CI
**Simple — right**
```python
# settings/ci.py
DATABASES = {
    "default": {
        "ENGINE": "django_zero_downtime_migrations.backends.postgres",
        "NAME": "app",
    }
}
ZERO_DOWNTIME_MIGRATIONS_RAISE_FOR_UNSAFE = True
ZERO_DOWNTIME_MIGRATIONS_LOCK_TIMEOUT = "2s"
ZERO_DOWNTIME_MIGRATIONS_STATEMENT_TIMEOUT = "5s"
ZERO_DOWNTIME_MIGRATIONS_FLEXIBLE_STATEMENT_TIMEOUT = True
```
**Simple — wrong** — violates: "ZERO_DOWNTIME_MIGRATIONS_RAISE_FOR_UNSAFE=True in CI"
```python
# settings/ci.py
DATABASES = {
    "default": {
        "ENGINE": "django_zero_downtime_migrations.backends.postgres",
        "NAME": "app",
    }
}
ZERO_DOWNTIME_MIGRATIONS_RAISE_FOR_UNSAFE = False
```
Why it fails: with `RAISE_FOR_UNSAFE=False` the backend only logs a warning and lets the unsafe DDL execute, so CI never fails on a blocking migration. Fix: set `ZERO_DOWNTIME_MIGRATIONS_RAISE_FOR_UNSAFE = True` in the CI settings module.

**Complex — right**
```python
# settings/base.py
import os

_zdt = "django_zero_downtime_migrations.backends.postgres"
DATABASES = {
    "default": {
        "ENGINE": _zdt,
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
    }
}
ZERO_DOWNTIME_MIGRATIONS_LOCK_TIMEOUT = "2s"
ZERO_DOWNTIME_MIGRATIONS_STATEMENT_TIMEOUT = "10s"
ZERO_DOWNTIME_MIGRATIONS_FLEXIBLE_STATEMENT_TIMEOUT = True
ZERO_DOWNTIME_MIGRATIONS_RAISE_FOR_UNSAFE = os.environ.get("CI") == "1"
```
**Complex — wrong**
```python
# settings/base.py
import os

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
    }
}
ZERO_DOWNTIME_MIGRATIONS_RAISE_FOR_UNSAFE = True
```
Why it fails: the guard flag is set but the vanilla `django.db.backends.postgresql` engine never reads it — the zero-downtime backend is what enforces the flag, and it is not installed. Fix: point `ENGINE` at `django_zero_downtime_migrations.backends.postgres` so the setting takes effect.

### §4 — Every migration PR must show sqlmigrate output; approve based on SQL not Python ops
**Simple — right**
```bash
python manage.py sqlmigrate billing 0007 > /tmp/0007.sql
```
**Simple — wrong** — violates: "approve based on the SQL and lock analysis, never on the Python operations list"
```bash
python manage.py showmigrations billing
```
Why it fails: `showmigrations` lists operation names only; `AlterField` hides whether the SQL is a metadata flip or a full-table ACCESS EXCLUSIVE rewrite. Fix: attach `sqlmigrate` output and review the emitted `ALTER TABLE`.

**Complex — right**
```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0018_product_sku")]
    operations = [
        migrations.AlterField(
            "product",
            "sku",
            models.CharField(max_length=64),
        ),
    ]
```
```bash
# sqlmigrate pasted into the PR proves a metadata-only widen (varchar(32)->varchar(64)):
python manage.py sqlmigrate catalog 0019
# ALTER TABLE "catalog_product" ALTER COLUMN "sku" TYPE varchar(64);
```
**Complex — wrong**
```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0018_product_sku")]
    operations = [
        migrations.AlterField(
            "product",
            "id",
            models.BigAutoField(primary_key=True),
        ),
    ]
```
Why it fails: reviewed on the Python op list this reads as a one-line `AlterField`, but `sqlmigrate` would reveal an int→bigint PK rewrite — hours of ACCESS EXCLUSIVE on a large table. Fix: require the `sqlmigrate` output in the PR and approve on the SQL, catching the rewrite before merge.

### §5 — Backward-compatibility invariant: old code must run against new schema; forbid same-release drop/rename
**Simple — right**
```python
# release 1: keep referencing the existing column name so old pods stay green
class Order(models.Model):
    legacy_total = models.DecimalField(max_digits=10, decimal_places=2, null=True)
```
**Simple — wrong** — violates: "Forbid same-release drop/rename of anything still referenced; use the two-release pattern"
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("orders", "0033_order_total")]
    operations = [
        migrations.RenameField("order", "legacy_total", "total"),
    ]
```
Why it fails: the rename drops the `legacy_total` column in the same release the app still reads it — old pods query a column the new schema no longer has, so they error until every pod cycles. Fix: split into two releases (add/dual-write, then remove) so old and new code overlap safely.

**Complex — right**
```python
# migration in release 1 — additive only; drop deferred to release 2
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0050_user_phone")]
    operations = [
        migrations.AddField(
            "user",
            "phone_e164",
            models.CharField(max_length=16, null=True),
        ),
    ]
```
**Complex — wrong**
```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0050_user_phone")]
    operations = [
        migrations.AddField(
            "user",
            "phone_e164",
            models.CharField(max_length=16, null=True),
        ),
        migrations.RemoveField("user", "phone"),
    ]
```
Why it fails: adding the new column and dropping the old one in one release means old code (still serving requests mid-deploy) selects `phone`, which no longer exists → errors until every pod cycles. Fix: keep the `RemoveField` in a later release after all code stops referencing `phone`.

### §6 — Data backfills go in RunPython with batching, in their own non-schema migration
**Simple — right**
```python
from django.db import migrations


def backfill(apps, schema_editor):
    Order = apps.get_model("orders", "Order")
    qs = Order.objects.filter(currency="").order_by("pk")
    for order in qs.iterator(chunk_size=10000):
        Order.objects.filter(pk=order.pk).update(currency="USD")


class Migration(migrations.Migration):
    dependencies = [("orders", "0044_order_currency")]
    operations = [migrations.RunPython(backfill, migrations.RunPython.noop)]
```
**Simple — wrong** — violates: "Data backfills go in RunPython with batching ... never inside the atomic DDL migration"
```python
from django.db import migrations, models


def backfill(apps, schema_editor):
    Order = apps.get_model("orders", "Order")
    Order.objects.filter(currency="").update(currency="USD")


class Migration(migrations.Migration):
    dependencies = [("orders", "0043_order")]
    operations = [
        migrations.AddField("order", "currency", models.CharField(max_length=3, default="")),
        migrations.RunPython(backfill, migrations.RunPython.noop),
    ]
```
Why it fails: the DDL and an unbatched `update()` share one atomic migration — the `ADD COLUMN` lock is held for the entire backfill, and the single UPDATE bloats dead tuples on the whole table. Fix: move the batched `RunPython` into its own schema-free migration.

**Complex — right**
```python
from django.db import migrations


def backfill_status(apps, schema_editor):
    Invoice = apps.get_model("billing", "Invoice")
    last_pk = 0
    while True:
        batch = list(
            Invoice.objects.filter(pk__gt=last_pk, status="")
            .order_by("pk")
            .values_list("pk", flat=True)[:5000]
        )
        if not batch:
            break
        Invoice.objects.filter(pk__in=batch).update(status="draft")
        last_pk = batch[-1]


def unset_status(apps, schema_editor):
    Invoice = apps.get_model("billing", "Invoice")
    Invoice.objects.filter(status="draft").update(status="")


class Migration(migrations.Migration):
    dependencies = [("billing", "0061_invoice_status")]
    operations = [migrations.RunPython(backfill_status, unset_status)]
```
**Complex — wrong**
```python
from django.db import migrations, models


def backfill_status(apps, schema_editor):
    Invoice = apps.get_model("billing", "Invoice")
    for invoice in Invoice.objects.all():
        invoice.status = "draft"
        invoice.save()


class Migration(migrations.Migration):
    dependencies = [("billing", "0060_invoice")]
    operations = [
        migrations.AddField("invoice", "status", models.CharField(max_length=16, default="")),
        migrations.AlterField("invoice", "status", models.CharField(max_length=16)),
        migrations.RunPython(backfill_status),
    ]
```
Why it fails: three problems in one — the loop loads every row into memory with no pk-range chunking, `save()` re-writes whole rows one at a time, and the backfill rides inside the DDL migration with no reverse function. Fix: pk-range-chunked `.update()` in a dedicated non-schema migration with a `reverse_code`.

### §7 — Pitfall: Linters see SQL not table size — pair with pg_class.reltuples at review time
**Simple — right**
```sql
SELECT reltuples::bigint AS est_rows FROM pg_class WHERE relname = 'order';
```
**Simple — wrong** — violates: "Linters see SQL, not table size — pair with a table-size lookup at review time"
```bash
python manage.py sqlmigrate orders 0045 | squawk && echo "safe to ship"
```
Why it fails: a green squawk run says the SQL shape is fine but knows nothing about row count — a "safe" `SET NOT NULL` path still scans a billion-row table. Fix: look up `pg_class.reltuples` for the target table alongside the lint result.

**Complex — right**
```sql
SELECT c.relname AS tbl,
       c.reltuples::bigint AS est_rows,
       pg_size_pretty(pg_relation_size(c.oid)) AS heap_size
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('order', 'order_line', 'shipment')
ORDER BY c.reltuples DESC;
```
**Complex — wrong**
```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0044_order_line")]
    operations = [
        migrations.AlterField(
            "orderline",
            "quantity",
            models.PositiveIntegerField(null=False),
        ),
    ]
```
Why it fails: the migration lints clean as an `AlterField`, but with no `pg_class.reltuples` check nobody notices `order_line` holds 400M rows, so the `SET NOT NULL` scan runs under ACCESS EXCLUSIVE for minutes. Fix: query `reltuples` for `order_line` at review time and route large tables through the NOT-VALID-CHECK-then-validate path.
