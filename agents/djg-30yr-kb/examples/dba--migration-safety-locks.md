# djg-30yr examples — dba.md § Migration safety & locks
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Assume every ALTER TABLE takes ACCESS EXCLUSIVE unless proven otherwise
**Simple — right**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("orders", "0007_prev")]
    operations = [
        AddIndexConcurrently(
            "order",
            Index(fields=["placed_at"], name="order_placed_at_idx"),
        ),
    ]
```
**Simple — wrong** — violates: "Assume every ALTER TABLE takes ACCESS EXCLUSIVE (blocks reads AND writes) unless proven otherwise"
```python  # Django 4.2+
from django.db import migrations
from django.db.models import Index


class Migration(migrations.Migration):
    operations = [
        migrations.AddIndex(
            "order",
            Index(fields=["placed_at"], name="order_placed_at_idx"),
        ),
    ]
```
Why it fails: plain `AddIndex` emits `CREATE INDEX` which takes a SHARE lock and blocks every write to the table for the whole build. Fix: use `AddIndexConcurrently` in an `atomic = False` migration.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index, Q


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("billing", "0031_invoice_status")]
    operations = [
        AddIndexConcurrently(
            "invoice",
            Index(
                fields=["account_id", "issued_at"],
                name="invoice_acct_issued_idx",
                condition=Q(status="open"),
            ),
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations
from django.db.models import Index, Q


class Migration(migrations.Migration):
    dependencies = [("billing", "0031_invoice_status")]
    operations = [
        migrations.AddIndex(
            "invoice",
            Index(
                fields=["account_id", "issued_at"],
                name="invoice_acct_issued_idx",
                condition=Q(status="open"),
            ),
        ),
    ]
```
Why it fails: `CREATE INDEX` on the multi-million-row `invoice` table holds a SHARE lock; every INSERT/UPDATE/DELETE queues for minutes during deploy. Fix: build with `AddIndexConcurrently` and `atomic = False`.

### §2 — On non-trivial table, index changes MUST use AddIndexConcurrently/RemoveIndexConcurrently
**Simple — right**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import RemoveIndexConcurrently


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("catalog", "0012_product_idx")]
    operations = [
        RemoveIndexConcurrently("product", "product_legacy_sku_idx"),
    ]
```
**Simple — wrong** — violates: "index changes MUST use AddIndexConcurrently/RemoveIndexConcurrently in a migration with atomic = False — CONCURRENTLY cannot run inside a transaction block"
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("catalog", "0012_product_idx")]
    operations = [
        migrations.RemoveIndex("product", "product_legacy_sku_idx"),
    ]
```
Why it fails: plain `RemoveIndex` runs `DROP INDEX` inside the default transaction and takes ACCESS EXCLUSIVE on the table. Fix: `RemoveIndexConcurrently` in an `atomic = False` migration.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import (
    AddIndexConcurrently,
    RemoveIndexConcurrently,
)
from django.db.models import Index


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("events", "0044_event_ts")]
    operations = [
        RemoveIndexConcurrently("event", "event_ts_old_idx"),
    ]


class MigrationReplace(migrations.Migration):
    atomic = False
    dependencies = [("events", "0045_drop_old")]
    operations = [
        AddIndexConcurrently(
            "event",
            Index(fields=["occurred_at", "id"], name="event_occurred_id_idx"),
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations
from django.db.models import Index


class Migration(migrations.Migration):
    dependencies = [("events", "0044_event_ts")]
    operations = [
        migrations.RemoveIndex("event", "event_ts_old_idx"),
        migrations.AddIndex(
            "event",
            Index(fields=["occurred_at", "id"], name="event_occurred_id_idx"),
        ),
    ]
```
Why it fails: both operations take ACCESS EXCLUSIVE/SHARE inside one transaction on a hot `event` table, compounding lock hold and blocking writes for the whole build. Fix: split into two `atomic = False` migrations using the concurrent operations.

### §3 — Migration with atomic=False must contain ONLY the concurrent operation(s)
**Simple — right**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("shipping", "0009_parcel")]
    operations = [
        AddIndexConcurrently(
            "parcel",
            Index(fields=["tracking_code"], name="parcel_tracking_idx"),
        ),
    ]
```
**Simple — wrong** — violates: "A migration with atomic=False must contain ONLY the concurrent operation(s); mixing data changes loses rollback protection"
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index


def backfill(apps, schema_editor):
    Parcel = apps.get_model("shipping", "Parcel")
    Parcel.objects.filter(tracking_code="").update(tracking_code="PENDING")


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("shipping", "0009_parcel")]
    operations = [
        migrations.RunPython(backfill, migrations.RunPython.noop),
        AddIndexConcurrently(
            "parcel",
            Index(fields=["tracking_code"], name="parcel_tracking_idx"),
        ),
    ]
```
Why it fails: with `atomic = False` the `RunPython` backfill is not wrapped in a transaction, so a mid-run failure leaves the data partially mutated with no rollback. Fix: put the backfill in its own atomic migration; keep the concurrent index alone.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index


def backfill_region(apps, schema_editor):
    Warehouse = apps.get_model("logistics", "Warehouse")
    for wh in Warehouse.objects.filter(region_code="").iterator(chunk_size=1000):
        wh.region_code = wh.country_code[:2].upper()
        wh.save(update_fields=["region_code"])


class BackfillMigration(migrations.Migration):
    atomic = True
    dependencies = [("logistics", "0021_add_region_col")]
    operations = [
        migrations.RunPython(backfill_region, migrations.RunPython.noop),
    ]


class IndexMigration(migrations.Migration):
    atomic = False
    dependencies = [("logistics", "0022_backfill_region")]
    operations = [
        AddIndexConcurrently(
            "warehouse",
            Index(fields=["region_code"], name="warehouse_region_idx"),
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index


def backfill_region(apps, schema_editor):
    Warehouse = apps.get_model("logistics", "Warehouse")
    for wh in Warehouse.objects.filter(region_code="").iterator(chunk_size=1000):
        wh.region_code = wh.country_code[:2].upper()
        wh.save(update_fields=["region_code"])


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("logistics", "0021_add_region_col")]
    operations = [
        migrations.RunPython(backfill_region, migrations.RunPython.noop),
        AddIndexConcurrently(
            "warehouse",
            Index(fields=["region_code"], name="warehouse_region_idx"),
        ),
    ]
```
Why it fails: `atomic = False` strips transactional protection from the multi-thousand-row backfill; a crash between saves leaves rows half-updated and the migration non-idempotent on rerun. Fix: separate the backfill (atomic) from the concurrent index (atomic=False).

### §4 — After failed concurrent build: check NOT indisvalid then DROP INDEX CONCURRENTLY
**Simple — right**
```sql
SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid;
DROP INDEX CONCURRENTLY order_placed_at_idx;
```
**Simple — wrong** — violates: "After a failed concurrent build: ... then DROP INDEX CONCURRENTLY and retry"
```sql
CREATE INDEX CONCURRENTLY order_placed_at_idx ON "order" (placed_at);
```
Why it fails: rerunning `CREATE INDEX CONCURRENTLY` without dropping the leftover INVALID index errors on the duplicate name, and the invalid index keeps paying full write overhead while serving zero reads. Fix: find the invalid index via `NOT indisvalid`, `DROP INDEX CONCURRENTLY`, then retry.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("payments", "0015_charge")]
    operations = [
        migrations.RunSQL(
            sql="DROP INDEX CONCURRENTLY IF EXISTS charge_captured_at_idx;",
            reverse_sql=migrations.RunSQL.noop,
        ),
        migrations.RunSQL(
            sql='CREATE INDEX CONCURRENTLY charge_captured_at_idx ON "charge" (captured_at);',
            reverse_sql="DROP INDEX CONCURRENTLY IF EXISTS charge_captured_at_idx;",
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("payments", "0015_charge")]
    operations = [
        migrations.RunSQL(
            sql='CREATE INDEX CONCURRENTLY charge_captured_at_idx ON "charge" (captured_at);',
            reverse_sql="DROP INDEX CONCURRENTLY IF EXISTS charge_captured_at_idx;",
        ),
    ]
```
Why it fails: after a prior aborted concurrent build the name is already taken by an INVALID index, so this migration errors immediately and the invalid index remains, taxing every write. Fix: precede the create with a `DROP INDEX CONCURRENTLY IF EXISTS` cleanup step.

### §5 — Unique index built concurrently starts ENFORCING uniqueness during second scan
**Simple — right**
```sql
-- dedupe first so the second-scan uniqueness check has nothing to reject:
DELETE FROM account a USING account b
  WHERE a.ctid > b.ctid AND lower(a.email) = lower(b.email);
-- only now build concurrently; enforcement mid-build finds no repeat:
CREATE UNIQUE INDEX CONCURRENTLY account_email_uniq ON account (lower(email));
```
**Simple — wrong** — violates: "Unique index built concurrently starts ENFORCING uniqueness during the second scan — other transactions can see constraint errors before the index is usable"
```sql
CREATE UNIQUE INDEX CONCURRENTLY account_email_uniq ON account (lower(email));
-- a pre-existing duplicate trips the build's second scan:
--   ERROR:  could not create unique index "account_email_uniq"
```
Why it fails: during the second scan the concurrent build begins ENFORCING uniqueness; one stray duplicate aborts the entire build with a duplicate-key error before the index becomes usable, and the leftover INVALID unique index keeps enforcing on every insert until it is dropped. Fix: remove duplicates before running the concurrent unique build.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


def dedupe_contacts(apps, schema_editor):
    Contact = apps.get_model("crm", "Contact")
    seen = set()
    dupes = []
    for c in Contact.objects.order_by("id").only("id", "external_id").iterator(chunk_size=1000):
        key = str(c.external_id).casefold()
        if key in seen:
            dupes.append(c.id)
        else:
            seen.add(key)
    Contact.objects.filter(id__in=dupes).delete()


class Dedupe(migrations.Migration):
    dependencies = [("crm", "0033_contact")]
    operations = [
        migrations.RunPython(dedupe_contacts, migrations.RunPython.noop),
    ]


class BuildUnique(migrations.Migration):
    atomic = False
    dependencies = [("crm", "0034_dedupe_contact")]
    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE UNIQUE INDEX CONCURRENTLY contact_extid_uniq "
                'ON "contact" (external_id);'
            ),
            reverse_sql="DROP INDEX CONCURRENTLY IF EXISTS contact_extid_uniq;",
        ),
        migrations.RunSQL(
            sql=(
                'ALTER TABLE "contact" ADD CONSTRAINT contact_extid_uniq '
                "UNIQUE USING INDEX contact_extid_uniq;"
            ),
            reverse_sql='ALTER TABLE "contact" DROP CONSTRAINT contact_extid_uniq;',
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("crm", "0033_contact")]
    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE UNIQUE INDEX CONCURRENTLY contact_extid_uniq "
                'ON "contact" (external_id);'
            ),
            reverse_sql="DROP INDEX CONCURRENTLY IF EXISTS contact_extid_uniq;",
        ),
    ]
```
Why it fails: the concurrent build starts ENFORCING uniqueness during its second scan, so a hidden duplicate `external_id` aborts the build with `could not create unique index` before the index becomes valid; the attach step never runs and the app gains no unique protection, while the failed build leaves an INVALID unique index enforcing on every write. Fix: dedupe (or otherwise prove uniqueness) in a prior atomic migration before issuing the concurrent unique build.

### §6 — Only one CONCURRENTLY build per table at a time
**Simple — right**
```sql
CREATE INDEX CONCURRENTLY event_type_idx ON event (event_type);
-- wait for completion, then:
CREATE INDEX CONCURRENTLY event_actor_idx ON event (actor_id);
```
**Simple — wrong** — violates: "Only one CONCURRENTLY build per table at a time"
```sql
-- session A
CREATE INDEX CONCURRENTLY event_type_idx ON event (event_type);
-- session B, started before A finished, same table
CREATE INDEX CONCURRENTLY event_actor_idx ON event (actor_id);
```
Why it fails: two simultaneous concurrent builds on the same table conflict on the SHARE UPDATE EXCLUSIVE lock; the second waits on the first, and pre-PG14 both hold back the vacuum xmin horizon cluster-wide. Fix: serialize concurrent builds per table — run them one after another.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db.models import Index


class MigrationOne(migrations.Migration):
    atomic = False
    dependencies = [("audit", "0007_logline")]
    operations = [
        AddIndexConcurrently(
            "logline",
            Index(fields=["actor_id"], name="logline_actor_idx"),
        ),
    ]


class MigrationTwo(migrations.Migration):
    atomic = False
    dependencies = [("audit", "0008_logline_actor_idx")]
    operations = [
        AddIndexConcurrently(
            "logline",
            Index(fields=["created_at"], name="logline_created_idx"),
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+ — two separate deploy runners, each building on the same table
from django.db import migrations


class RunnerAUncoordinated(migrations.Migration):
    atomic = False
    dependencies = [("audit", "0007_logline")]
    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE INDEX CONCURRENTLY logline_actor_idx "
                'ON "logline" (actor_id);'
            ),
            reverse_sql="DROP INDEX CONCURRENTLY IF EXISTS logline_actor_idx;",
        ),
    ]


class RunnerBUncoordinated(migrations.Migration):
    atomic = False
    dependencies = [("audit", "0007_logline")]
    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE INDEX CONCURRENTLY logline_created_idx "
                'ON "logline" (created_at);'
            ),
            reverse_sql="DROP INDEX CONCURRENTLY IF EXISTS logline_created_idx;",
        ),
    ]
```
This block shows the failure realistically: two separate deploy runs each issue one concurrent build on `logline` with no ordering between them. In a single migrate session Django runs migration operations sequentially, so the two builds cannot overlap — the defect is not sequential ops in one migration. Fix: coordinate the two builds so only one runs per table at a time — gate one behind the other's completed migration (chain `dependencies`), or serialize the two deploy runs so each build finishes before the next starts.

### §7 — DROP INDEX CONCURRENTLY cannot drop constraint-backing indexes (PK/UNIQUE)
**Simple — right**
```sql
ALTER TABLE account DROP CONSTRAINT account_email_key;
```
**Simple — wrong** — violates: "DROP INDEX CONCURRENTLY cannot drop constraint-backing indexes (PK/UNIQUE)"
```sql
DROP INDEX CONCURRENTLY account_email_key;
```
Why it fails: `account_email_key` backs a UNIQUE constraint; `DROP INDEX CONCURRENTLY` refuses to drop a constraint-owned index and errors. Fix: drop the constraint with `ALTER TABLE ... DROP CONSTRAINT`, which removes the backing index.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0040_lineitem")]
    operations = [
        migrations.RemoveConstraint("lineitem", "lineitem_order_sku_uniq"),
        migrations.AddConstraint(
            "lineitem",
            models.UniqueConstraint(
                fields=["order_id", "sku", "warehouse_id"],
                name="lineitem_order_sku_wh_uniq",
            ),
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("orders", "0040_lineitem")]
    operations = [
        migrations.RunSQL(
            sql="DROP INDEX CONCURRENTLY lineitem_order_sku_uniq;",
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
Why it fails: `lineitem_order_sku_uniq` is owned by a UNIQUE constraint, so `DROP INDEX CONCURRENTLY` raises "cannot drop index ... because constraint requires it". Fix: remove the constraint (`RemoveConstraint`), which drops the index it owns.

### §8 — Adding CHECK/NOT NULL safely: AddConstraintNotValid (migration 1) then ValidateConstraint
**Simple — right**
```python  # Django 4.2+
from django.db import migrations, models


class MigrationAdd(migrations.Migration):
    dependencies = [("billing", "0050_invoice")]
    operations = [
        migrations.RunSQL(
            sql=(
                'ALTER TABLE "invoice" ADD CONSTRAINT invoice_amount_nonneg '
                "CHECK (amount_cents >= 0) NOT VALID;"
            ),
            reverse_sql='ALTER TABLE "invoice" DROP CONSTRAINT invoice_amount_nonneg;',
        ),
    ]


class MigrationValidate(migrations.Migration):
    dependencies = [("billing", "0051_add_check")]
    operations = [
        migrations.RunSQL(
            sql='ALTER TABLE "invoice" VALIDATE CONSTRAINT invoice_amount_nonneg;',
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
**Simple — wrong** — violates: "AddConstraintNotValid (migration 1) then ValidateConstraint (SEPARATE migration 2)"
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("billing", "0050_invoice")]
    operations = [
        migrations.RunSQL(
            sql=(
                'ALTER TABLE "invoice" ADD CONSTRAINT invoice_amount_nonneg '
                "CHECK (amount_cents >= 0);"
            ),
            reverse_sql='ALTER TABLE "invoice" DROP CONSTRAINT invoice_amount_nonneg;',
        ),
    ]
```
Why it fails: `ADD CONSTRAINT ... CHECK` without `NOT VALID` scans and validates the whole table under ACCESS EXCLUSIVE, blocking reads and writes for the full scan. Fix: add `NOT VALID` first (brief lock), then `VALIDATE CONSTRAINT` in a separate migration (SHARE UPDATE EXCLUSIVE).

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class AddNotValid(migrations.Migration):
    dependencies = [("hr", "0060_employee")]
    operations = [
        migrations.RunSQL(
            sql=(
                'ALTER TABLE "employee" ADD CONSTRAINT employee_email_present '
                "CHECK (email IS NOT NULL) NOT VALID;"
            ),
            reverse_sql='ALTER TABLE "employee" DROP CONSTRAINT employee_email_present;',
        ),
    ]


class Validate(migrations.Migration):
    dependencies = [("hr", "0061_add_email_check")]
    operations = [
        migrations.RunSQL(
            sql='ALTER TABLE "employee" VALIDATE CONSTRAINT employee_email_present;',
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("hr", "0060_employee")]
    operations = [
        migrations.RunSQL(
            sql=(
                'ALTER TABLE "employee" ADD CONSTRAINT employee_email_present '
                "CHECK (email IS NOT NULL) NOT VALID;"
            ),
            reverse_sql='ALTER TABLE "employee" DROP CONSTRAINT employee_email_present;',
        ),
        migrations.RunSQL(
            sql='ALTER TABLE "employee" VALIDATE CONSTRAINT employee_email_present;',
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
Why it fails: adding then validating in the same transaction holds the constraint's locks together, and `VALIDATE` immediately after `ADD ... NOT VALID` in one atomic block scans the whole table while the ADD's lock is still held. Fix: put `VALIDATE CONSTRAINT` in a separate migration so its lighter SHARE UPDATE EXCLUSIVE lock stands alone.

### §9 — Never combine multiple DDL statements against different tables in one transaction
**Simple — right**
```python  # Django 4.2+
from django.db import migrations, models


class AlterOrder(migrations.Migration):
    dependencies = [("sales", "0070_base")]
    operations = [
        migrations.AddField(
            "order", "coupon_code", models.TextField(null=True)
        ),
    ]


class AlterCustomer(migrations.Migration):
    dependencies = [("sales", "0071_order_coupon")]
    operations = [
        migrations.AddField(
            "customer", "loyalty_tier", models.TextField(null=True)
        ),
    ]
```
**Simple — wrong** — violates: "Never combine multiple DDL statements against different tables in one transaction — multiple exclusive locks compound queue time and deadlock risk"
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("sales", "0070_base")]
    operations = [
        migrations.AddField(
            "order", "coupon_code", models.TextField(null=True)
        ),
        migrations.AddField(
            "customer", "loyalty_tier", models.TextField(null=True)
        ),
    ]
```
Why it fails: one atomic migration takes ACCESS EXCLUSIVE on `order` and `customer` together and holds both until commit, compounding queue time and inviting deadlocks with app transactions touching them in the opposite order. Fix: one table per migration.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations, models


class AlterCart(migrations.Migration):
    dependencies = [("checkout", "0080_base")]
    operations = [
        migrations.AlterField(
            "cart", "note", models.TextField(default="")
        ),
    ]


class AlterPayment(migrations.Migration):
    dependencies = [("checkout", "0081_cart_note")]
    operations = [
        migrations.AlterField(
            "payment", "memo", models.TextField(default="")
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("checkout", "0080_base")]
    operations = [
        migrations.AlterField(
            "cart", "note", models.TextField(default="")
        ),
        migrations.AlterField(
            "payment", "memo", models.TextField(default="")
        ),
    ]
```
Why it fails: the single transaction grabs exclusive locks on `cart` and `payment` and holds them together; a concurrent request locking `payment` then `cart` deadlocks, and total blocked time is the sum of both waits. Fix: separate migrations, one exclusive lock at a time.

### §10 — ADD COLUMN nullable without default: always safe; with NON-VOLATILE default safe PG11+
**Simple — right**
```python  # Django 4.2+ / PostgreSQL 11+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("blog", "0005_post")]
    operations = [
        migrations.AddField(
            "post",
            "view_count",
            models.IntegerField(default=0),
        ),
    ]
```
**Simple — wrong** — violates: "VOLATILE default (per-row function): FULL TABLE REWRITE"
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("blog", "0005_post")]
    operations = [
        migrations.AddField(
            "post",
            "random_seed",
            models.FloatField(db_default=models.functions.Random()),
        ),
    ]
```
Why it fails: `Random()` as a `db_default` is a VOLATILE per-row function, so PostgreSQL must materialize a distinct value for every existing row — a full table rewrite under ACCESS EXCLUSIVE. Fix: add the column nullable (or with a non-volatile constant default) and backfill randomness in a batched data migration.

**Complex — right**
```python  # Django 5.0+ / PostgreSQL 11+
import uuid
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("inventory", "0022_item")]
    operations = [
        migrations.AddField(
            "item",
            "public_ref",
            models.UUIDField(default=uuid.uuid4, null=True),
        ),
        migrations.AddField(
            "item",
            "restock_flag",
            models.BooleanField(db_default=False),
        ),
    ]
```
**Complex — wrong**
```python  # Django 5.0+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("inventory", "0022_item")]
    operations = [
        migrations.AddField(
            "item",
            "weight_factor",
            models.FloatField(db_default=models.functions.Random()),
        ),
        migrations.AddField(
            "item",
            "restock_flag",
            models.BooleanField(db_default=False),
        ),
    ]
```
Why it fails: a `db_default` of `Random()` is server-side and VOLATILE, so PostgreSQL must materialize a distinct value for every existing row, rewriting the whole `item` table under ACCESS EXCLUSIVE; the constant `db_default=False` in the right version is metadata-only and never rewrites. Fix: accept the volatile default only when the constant would corrupt data and instead backfill randomness in a batched data migration, keeping the column add metadata-only.

### §11 — SET NOT NULL directly = full table scan under ACCESS EXCLUSIVE; use safe path
**Simple — right**
```sql
ALTER TABLE profile ADD CONSTRAINT profile_bio_present CHECK (bio IS NOT NULL) NOT VALID;
ALTER TABLE profile VALIDATE CONSTRAINT profile_bio_present;   -- SHARE UPDATE EXCLUSIVE
ALTER TABLE profile ALTER COLUMN bio SET NOT NULL;             -- PG12+ skips the scan
ALTER TABLE profile DROP CONSTRAINT profile_bio_present;
```
**Simple — wrong** — violates: "SET NOT NULL directly = full table scan under ACCESS EXCLUSIVE"
```sql
ALTER TABLE profile ALTER COLUMN bio SET NOT NULL;
```
Why it fails: a bare `SET NOT NULL` scans every row to prove no NULLs exist while holding ACCESS EXCLUSIVE, blocking reads and writes for the full scan. Fix: add a `CHECK (col IS NOT NULL) NOT VALID`, `VALIDATE` it, then `SET NOT NULL` (PG12+ proves it from the validated CHECK).

**Complex — right**
```python  # Django 4.2+ / PostgreSQL 12+
from django.db import migrations


class AddCheckNotValid(migrations.Migration):
    dependencies = [("accounts", "0090_user")]
    operations = [
        migrations.RunSQL(
            sql=(
                'ALTER TABLE "user" ADD CONSTRAINT user_country_present '
                "CHECK (country_code IS NOT NULL) NOT VALID;"
            ),
            reverse_sql='ALTER TABLE "user" DROP CONSTRAINT user_country_present;',
        ),
    ]


class ValidateAndSet(migrations.Migration):
    dependencies = [("accounts", "0091_add_country_check")]
    operations = [
        migrations.RunSQL(
            sql='ALTER TABLE "user" VALIDATE CONSTRAINT user_country_present;',
            reverse_sql=migrations.RunSQL.noop,
        ),
        migrations.RunSQL(
            sql='ALTER TABLE "user" ALTER COLUMN country_code SET NOT NULL;',
            reverse_sql='ALTER TABLE "user" ALTER COLUMN country_code DROP NOT NULL;',
        ),
        migrations.RunSQL(
            sql='ALTER TABLE "user" DROP CONSTRAINT user_country_present;',
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0090_user")]
    operations = [
        migrations.AlterField(
            "user",
            "country_code",
            models.CharField(max_length=2, null=False),
        ),
    ]
```
Why it fails: `AlterField` flipping `null=True`→`null=False` emits `ALTER COLUMN ... SET NOT NULL`, which scans the whole `user` table under ACCESS EXCLUSIVE. Fix: the CHECK-NOT-VALID → VALIDATE → SET NOT NULL path so the expensive proof runs under a light lock.

### §12 — Type changes metadata-only: varchar(n)→varchar(m>n), varchar→text; everything else = rewrite
**Simple — right**
```sql
ALTER TABLE article ALTER COLUMN slug TYPE text;   -- varchar->text is metadata-only (PG9.1+)
```
**Simple — wrong** — violates: "Everything else (int→bigint, text→varchar(n), numeric scale change, timestamp→timestamptz) = full table AND index rewrite under ACCESS EXCLUSIVE"
```sql
ALTER TABLE article ALTER COLUMN body TYPE varchar(500);   -- text -> varchar(n)
```
Why it fails: narrowing `text`→`varchar(500)` must re-check and rewrite every row (and dependent indexes) under ACCESS EXCLUSIVE. Fix: keep `text`; enforce length with an app-level or CHECK constraint added `NOT VALID` then validated.

**Complex — right**
```python  # Django 4.2+ / PostgreSQL 9.1+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("cms", "0030_page")]
    operations = [
        migrations.AlterField(
            "page",
            "title",
            models.TextField(),
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("cms", "0030_page")]
    operations = [
        migrations.AlterField(
            "page",
            "amount",
            models.DecimalField(max_digits=12, decimal_places=4),
        ),
    ]
```
Why it fails: changing a `numeric` scale (here to 4 decimal places) is not metadata-only; PostgreSQL rewrites the whole `page` table and its indexes under ACCESS EXCLUSIVE. Fix: add a new column, dual-write with a trigger, backfill in batches, then rename-cutover instead of an in-place `AlterField`.

### §13 — int→bigint PK migration is canonical rewrite trap on multi-hundred-GB tables
**Simple — right**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("ledger", "0001_initial")]
    operations = [
        migrations.RunSQL(
            sql='ALTER TABLE "ledger_entry" ADD COLUMN id_new bigint;',
            reverse_sql='ALTER TABLE "ledger_entry" DROP COLUMN id_new;',
        ),
    ]
```
**Simple — wrong** — violates: "int→bigint PK migration is the canonical rewrite trap ... plan the new-column/dual-write path ... instead of letting Django's AlterField run"
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("ledger", "0001_initial")]
    operations = [
        migrations.AlterField(
            "ledgerentry",
            "id",
            models.BigAutoField(primary_key=True),
        ),
    ]
```
Why it fails: `AlterField` int→bigint on the PK rewrites the entire table and every index under ACCESS EXCLUSIVE — hours of downtime on a multi-hundred-GB table. Fix: add a new `bigint` column, dual-write, backfill in batches, and swap the PK at cutover (or logical-replication swap).

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class AddBigintColumn(migrations.Migration):
    atomic = False
    dependencies = [("txn", "0100_base")]
    operations = [
        migrations.RunSQL(
            sql='ALTER TABLE "txn_record" ADD COLUMN id_bigint bigint;',
            reverse_sql='ALTER TABLE "txn_record" DROP COLUMN id_bigint;',
        ),
        migrations.RunSQL(
            sql=(
                "CREATE OR REPLACE FUNCTION txn_record_sync_id() RETURNS trigger AS $$ "
                "BEGIN NEW.id_bigint := NEW.id; RETURN NEW; END; $$ LANGUAGE plpgsql;"
            ),
            reverse_sql="DROP FUNCTION IF EXISTS txn_record_sync_id();",
        ),
        migrations.RunSQL(
            sql=(
                "CREATE TRIGGER txn_record_id_bigint_sync "
                "BEFORE INSERT OR UPDATE OF id ON txn_record "
                "FOR EACH ROW EXECUTE FUNCTION txn_record_sync_id();"
            ),
            reverse_sql="DROP TRIGGER IF EXISTS txn_record_id_bigint_sync ON txn_record;",
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("txn", "0100_base")]
    operations = [
        migrations.AlterField(
            "txnrecord",
            "id",
            models.BigAutoField(primary_key=True),
        ),
    ]
```
Why it fails: on the huge `txn_record` table the single `AlterField` triggers a full heap-and-index rewrite under ACCESS EXCLUSIVE, taking the table offline for hours. Fix: stage a new `bigint` column with a dual-write trigger, backfill by pk range, then cut the PK over.

### §14 — ADD FOREIGN KEY safely: NOT VALID then VALIDATE CONSTRAINT
**Simple — right**
```sql
ALTER TABLE comment ADD CONSTRAINT comment_post_fk
    FOREIGN KEY (post_id) REFERENCES post (id) NOT VALID;
ALTER TABLE comment VALIDATE CONSTRAINT comment_post_fk;   -- SHARE UPDATE EXCLUSIVE
```
**Simple — wrong** — violates: "ADD FOREIGN KEY safely: ADD CONSTRAINT … FOREIGN KEY … NOT VALID (brief), then VALIDATE CONSTRAINT"
```sql
ALTER TABLE comment ADD CONSTRAINT comment_post_fk
    FOREIGN KEY (post_id) REFERENCES post (id);
```
Why it fails: adding the FK without `NOT VALID` locks both tables and scans all existing `comment` rows to verify referential integrity while holding strong locks. Fix: add the FK `NOT VALID` (brief lock), then `VALIDATE CONSTRAINT` under SHARE UPDATE EXCLUSIVE.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class AddFkNotValid(migrations.Migration):
    dependencies = [("forum", "0044_reply")]
    operations = [
        migrations.RunSQL(
            sql=(
                'ALTER TABLE "reply" ADD CONSTRAINT reply_thread_fk '
                'FOREIGN KEY (thread_id) REFERENCES "thread" (id) NOT VALID;'
            ),
            reverse_sql='ALTER TABLE "reply" DROP CONSTRAINT reply_thread_fk;',
        ),
    ]


class ValidateFk(migrations.Migration):
    dependencies = [("forum", "0045_add_reply_fk")]
    operations = [
        migrations.RunSQL(
            sql='ALTER TABLE "reply" VALIDATE CONSTRAINT reply_thread_fk;',
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("forum", "0044_reply")]
    operations = [
        migrations.AddField(
            "reply",
            "thread",
            models.ForeignKey(
                "forum.Thread",
                on_delete=models.CASCADE,
                related_name="replies",
                null=True,
            ),
        ),
        migrations.RunSQL(
            sql='ALTER TABLE "reply" VALIDATE CONSTRAINT reply_thread_fk;',
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
Why it fails: the `ForeignKey` field is created WITHOUT the `NOT VALID` pattern — Django's `AddField` emits `ALTER TABLE ... ADD FOREIGN KEY` directly, which validates every existing `reply` row's `thread_id` in the same statement under ACCESS EXCLUSIVE, blocking reads and writes for the full scan of the populated table; the follow-up `VALIDATE CONSTRAINT` step is then a no-op on an already-validated constraint and misleadingly mimics the safe pattern. Fix: add the FK column nullable, backfill the values, then create the FK as `NOT VALID` and `VALIDATE` it in a separate step so the scan runs under SHARE UPDATE EXCLUSIVE.

### §15 — DROP COLUMN is catalog-only but irreversibly destroys data; deploy code first
**Simple — right**
```python  # Django 4.2+  release 2 of 2 (usage already removed in release 1)
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("profile", "0060_stop_using_nickname")]
    operations = [
        migrations.RemoveField("profile", "nickname"),
    ]
```
**Simple — wrong** — violates: "deploy code that stops referencing the column FIRST (Django: two releases — remove usage, then remove field)"
```python  # Django 4.2+  same release still reads profile.nickname
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("profile", "0059_add_display_name")]
    operations = [
        migrations.RemoveField("profile", "nickname"),
    ]
```
Why it fails: dropping the column in the same release that still runs code selecting `nickname` makes old app instances raise `UndefinedColumn` during the rollout overlap. Fix: ship a release that stops referencing the column, then drop it in the next release.

**Complex — right**
```python  # Django 4.2+  field removal ships after code deploy removed all reads
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("catalog", "0071_stop_reading_legacy_price")]
    operations = [
        migrations.RemoveField("product", "legacy_price"),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0070_add_price_cents")]
    operations = [
        migrations.AddField(
            "product",
            "price_cents",
            models.IntegerField(null=True),
        ),
        migrations.RemoveField("product", "legacy_price"),
    ]
```
Why it fails: the same deploy adds the replacement column and drops `legacy_price` while old workers still read `legacy_price`; those workers 500 until the rollout completes, and the drop is irreversible. Fix: add the new column and migrate reads in release 1, drop the old column only in release 2.

### §16 — RENAME of tables/columns is metadata-fast but breaks running application code
**Simple — right**
```python  # Django 4.2+  new column added; old code keeps using old column during overlap
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0080_base")]
    operations = [
        migrations.AddField(
            "order", "purchased_at", models.DateTimeField(null=True)
        ),
    ]
```
**Simple — wrong** — violates: "RENAME of tables/columns is metadata-fast but breaks running application code mid-deploy"
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("orders", "0080_base")]
    operations = [
        migrations.RenameField("order", "created_at", "purchased_at"),
    ]
```
Why it fails: the rename is instant in the catalog, but old app instances still issuing `SELECT created_at` during the rollout hit `UndefinedColumn` the moment the migration commits. Fix: add the new column, dual-write across a compat window, migrate reads, then drop the old column — never an in-place rename mid-deploy.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations, models


def copy_forward(apps, schema_editor):
    Shipment = apps.get_model("logistics", "Shipment")
    Shipment.objects.filter(dispatched_at__isnull=True).update(
        dispatched_at=models.F("sent_at")
    )


class Migration(migrations.Migration):
    dependencies = [("logistics", "0091_add_dispatched_at")]
    operations = [
        migrations.RunPython(copy_forward, migrations.RunPython.noop),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("logistics", "0090_base")]
    operations = [
        migrations.RenameModel("Shipment", "Dispatch"),
        migrations.RenameField("dispatch", "sent_at", "dispatched_at"),
    ]
```
Why it fails: renaming the model and column in one migration rewrites the catalog names instantly while old workers still query `logistics_shipment.sent_at`, breaking them for the whole rollout overlap. Fix: introduce new names additively (new column/model), dual-write through a compat window, cut over, then remove the old names.

### §17 — ALTER TYPE ... ADD VALUE (enum) is safe; RENAME VALUE safe; DELETING enum value impossible
**Simple — right**
```sql
ALTER TYPE order_status ADD VALUE IF NOT EXISTS 'refunded';
```
**Simple — wrong** — violates: "DELETING an enum value is impossible without recreating the type"
```sql
ALTER TYPE order_status DROP VALUE 'legacy_pending';
```
Why it fails: PostgreSQL has no `ALTER TYPE ... DROP VALUE`; the statement errors — removing a value requires recreating the whole type and re-pointing every dependent column. Fix: leave the value in place, or model status as text + CHECK where values are freely editable.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("orders", "0110_status_enum")]
    operations = [
        migrations.RunSQL(
            sql="ALTER TYPE order_status ADD VALUE IF NOT EXISTS 'partially_refunded';",
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("orders", "0110_status_enum")]
    operations = [
        migrations.RunSQL(
            sql="ALTER TYPE order_status DROP VALUE 'partially_refunded';",
            reverse_sql="ALTER TYPE order_status ADD VALUE 'partially_refunded';",
        ),
    ]
```
Why it fails: `ALTER TYPE ... DROP VALUE` is not supported by PostgreSQL and the migration errors on apply; enum values cannot be removed without recreating the type. Fix: never model deletable states as a native enum — use `TextChoices` stored as text with a CHECK constraint, or add-only the enum.

### §18 — Every DDL session must set lock_timeout (~2s) with retry-with-backoff
**Simple — right**
```sql
SET lock_timeout = '2s';
ALTER TABLE account ADD COLUMN referral_code text;
```
**Simple — wrong** — violates: "Every DDL session must set lock_timeout (~2s)"
```sql
ALTER TABLE account ADD COLUMN referral_code text;
```
Why it fails: with no `lock_timeout`, the `ALTER TABLE` waiting on ACCESS EXCLUSIVE queues indefinitely behind any long query, and every new query on `account` blocks behind that pending request. Fix: `SET lock_timeout = '2s'` before the DDL and retry with backoff on timeout.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("crm", "0120_lead")]
    operations = [
        migrations.RunSQL(
            sql=[
                ("SET lock_timeout = '2s';", None),
                ('ALTER TABLE "lead" ADD COLUMN source text;', None),
            ],
            reverse_sql='ALTER TABLE "lead" DROP COLUMN source;',
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("crm", "0120_lead")]
    operations = [
        migrations.AddField(
            "lead", "source", models.TextField(null=True)
        ),
    ]
```
Why it fails: the ORM `AddField` opens no `lock_timeout`, so the exclusive-lock request can wait unbounded behind a long `lead` query and simultaneously stall all new queries on the table — the queued request is the outage. Fix: front the DDL with `SET lock_timeout = '2s'` and wrap deploy in retry-with-backoff.

### §19 — Before DDL, check for long-running transactions on target table
**Simple — right**
```sql
SELECT pid, now() - xact_start AS dur, query
FROM pg_stat_activity
WHERE state <> 'idle'
ORDER BY xact_start;
-- only proceed with the ALTER once no long transaction holds the target table
```
**Simple — wrong** — violates: "do not even request the lock while a long transaction holds the table"
```sql
ALTER TABLE report ADD COLUMN generated_by text;   -- issued blind, no activity check
```
Why it fails: firing the DDL without checking `pg_stat_activity` means the ACCESS EXCLUSIVE request can land behind an hour-long analytics transaction on `report`, and every new query queues behind the pending exclusive request. Fix: query `pg_stat_activity` for long transactions on the table first and wait until it is clear.

**Complex — right**
```python  # Django 4.2+
from django.db import connection


def target_table_is_clear(table_name: str, max_seconds: int = 30) -> bool:
    sql = """
        SELECT 1
        FROM pg_stat_activity
        WHERE state <> 'idle'
          AND now() - xact_start > make_interval(secs => %s)
          AND query ILIKE %s
        LIMIT 1;
    """
    with connection.cursor() as cursor:
        cursor.execute(sql, [max_seconds, f"%{table_name}%"])
        return cursor.fetchone() is None
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import connection


def alter_report_table() -> None:
    with connection.cursor() as cursor:
        cursor.execute('ALTER TABLE "report" ADD COLUMN generated_by text;')
```
Why it fails: the alter runs with no pre-check; if a long reporting transaction holds `report`, the exclusive-lock request blocks and every subsequent query on the table queues behind it. Fix: gate DDL on a `pg_stat_activity` long-transaction check before requesting the lock.

### §20 — A fast DDL still causes outage if queued behind long-running query
**Simple — right**
```sql
SET lock_timeout = '2s';
ALTER TABLE session ADD COLUMN device_id text;   -- fails fast instead of queuing the outage
```
**Simple — wrong** — violates: "the ACCESS EXCLUSIVE REQUEST is the outage, not the hold time"
```sql
ALTER TABLE session ADD COLUMN device_id text;   -- metadata-only, but no lock_timeout
```
Why it fails: even though `ADD COLUMN` is catalog-only, without a `lock_timeout` its ACCESS EXCLUSIVE request parks behind a long query and every new `session` query stacks behind the pending request — the wait, not the hold, is the outage. Fix: set a short `lock_timeout` so the request fails fast and retries rather than blocking the table.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("web", "0201_session")]
    operations = [
        migrations.RunSQL(
            sql=[
                ("SET lock_timeout = '2s';", None),
                ('ALTER TABLE "session" ADD COLUMN device_id text;', None),
            ],
            reverse_sql='ALTER TABLE "session" DROP COLUMN device_id;',
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("web", "0201_session")]
    operations = [
        migrations.AddField(
            "session", "device_id", models.TextField(null=True)
        ),
    ]
```
Why it fails: the metadata-only add still requests ACCESS EXCLUSIVE with no timeout, so on a hot `session` table it queues behind any long query and blocks all incoming queries until it acquires — a self-inflicted outage from a "safe" change. Fix: prefix the DDL with `SET lock_timeout = '2s'` and retry on failure.

### §21 — Pitfall: RunPython data migrations inside same atomic migration hold DDL lock for backfill
**Simple — right**
```python  # Django 4.2+
from django.db import migrations, models


class AddColumn(migrations.Migration):
    dependencies = [("shop", "0010_base")]
    operations = [
        migrations.AddField(
            "order", "total_cents", models.IntegerField(null=True)
        ),
    ]


class Backfill(migrations.Migration):
    dependencies = [("shop", "0011_add_total_cents")]

    def forwards(apps, schema_editor):
        Order = apps.get_model("shop", "Order")
        for o in Order.objects.filter(total_cents__isnull=True).iterator(chunk_size=1000):
            o.total_cents = int(o.total_dollars * 100)
            o.save(update_fields=["total_cents"])

    operations = [migrations.RunPython(forwards, migrations.RunPython.noop)]
```
**Simple — wrong** — violates: "RunPython data migrations inside the same atomic migration as DDL hold the DDL's exclusive lock for the whole backfill"
```python  # Django 4.2+
from django.db import migrations, models


def backfill(apps, schema_editor):
    Order = apps.get_model("shop", "Order")
    Order.objects.update(total_cents=models.F("total_dollars") * 100)


class Migration(migrations.Migration):
    dependencies = [("shop", "0010_base")]
    operations = [
        migrations.AddField(
            "order", "total_cents", models.IntegerField(null=True)
        ),
        migrations.RunPython(backfill, migrations.RunPython.noop),
    ]
```
Why it fails: the `AddField` DDL and the `RunPython` backfill share one atomic transaction, so the column's exclusive lock is held for the entire mass `UPDATE`, blocking the table until the backfill finishes. Fix: split the DDL and the backfill into separate migrations.

**Complex — right**
```python  # Django 4.2+
from django.db import migrations, models


class AddField(migrations.Migration):
    dependencies = [("analytics", "0030_visit")]
    operations = [
        migrations.AddField(
            "visit", "normalized_path", models.TextField(null=True)
        ),
    ]


class BackfillBatched(migrations.Migration):
    dependencies = [("analytics", "0031_add_normalized_path")]

    def forwards(apps, schema_editor):
        Visit = apps.get_model("analytics", "Visit")
        qs = Visit.objects.filter(normalized_path__isnull=True)
        for visit in qs.iterator(chunk_size=5000):
            visit.normalized_path = visit.path.rstrip("/").lower()
            visit.save(update_fields=["normalized_path"])

    operations = [migrations.RunPython(forwards, migrations.RunPython.noop)]
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import migrations, models


def backfill(apps, schema_editor):
    Visit = apps.get_model("analytics", "Visit")
    for visit in Visit.objects.all().iterator(chunk_size=5000):
        visit.normalized_path = visit.path.rstrip("/").lower()
        visit.save(update_fields=["normalized_path"])


class Migration(migrations.Migration):
    dependencies = [("analytics", "0030_visit")]
    operations = [
        migrations.AddField(
            "visit", "normalized_path", models.TextField(null=True)
        ),
        migrations.RunPython(backfill, migrations.RunPython.noop),
    ]
```
Why it fails: the DDL and the row-by-row backfill run in one atomic migration, so the `visit` column's exclusive lock is held for the full multi-million-row iteration, freezing the table for the whole job. Fix: add the column in one migration and run the batched backfill in a separate, non-DDL migration.
