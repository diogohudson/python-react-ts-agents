# djg-30yr examples — architecture.md § Zero-downtime schema evolution
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — During every deploy, old code and new code run

**Simple — right**

```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("billing", "0041_invoice")]

    operations = [
        migrations.AddField(
            model_name="invoice",
            name="external_ref",
            field=models.CharField(max_length=64, null=True),
        ),
    ]
```

**Simple — wrong** — violates: "every migration must be compatible with the CURRENTLY DEPLOYED code"

```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("billing", "0041_invoice")]

    operations = [
        migrations.RemoveField(model_name="invoice", name="legacy_ref"),
        migrations.AddField(
            model_name="invoice",
            name="external_ref",
            field=models.CharField(max_length=64, null=False, default=""),
        ),
    ]
```

Why it fails: this migration deploys while the old pods still SELECT `legacy_ref`; the drop lands before the code that stops referencing it, so every old-code query 500s until the rollout finishes. Fix: split into an additive-only migration now and drop `legacy_ref` in a later deploy after the referencing code is gone.

**Complex — right**

```python
from django.db import migrations, models


class Invoice(models.Model):
    account_id = models.BigIntegerField()
    external_ref = models.CharField(max_length=64, null=True)


class InvoiceQuerySet(models.QuerySet):
    def for_account(self, account_id):
        return self.filter(account_id=account_id)


def invoice_attach_ref(*, invoice_id, ref):
    Invoice.objects.filter(pk=invoice_id).update(external_ref=ref)


class Migration(migrations.Migration):
    dependencies = [("billing", "0041_invoice")]
    operations = [
        migrations.AddField(
            model_name="invoice",
            name="external_ref",
            field=models.CharField(max_length=64, null=True),
        ),
    ]
```

**Complex — wrong**

```python
from django.db import migrations, models


class Invoice(models.Model):
    account_id = models.BigIntegerField()
    external_ref = models.CharField(max_length=64)


class Migration(migrations.Migration):
    dependencies = [("billing", "0041_invoice")]
    operations = [
        migrations.AddField(
            model_name="invoice",
            name="external_ref",
            field=models.CharField(max_length=64, default=""),
        ),
        migrations.RunSQL(
            "ALTER TABLE billing_invoice ALTER COLUMN external_ref SET NOT NULL",
            reverse_sql="ALTER TABLE billing_invoice ALTER COLUMN external_ref DROP NOT NULL",
        ),
    ]
```

Why it fails: the model declares the column NOT NULL and the migration enforces it in the same deploy, so old code still running does INSERTs without `external_ref` and hits a NOT NULL violation before the new code that populates it is live. Fix: land the column nullable first, deploy writing code, then flip NOT NULL in a later migration.

### §2 — Expand-contract (three separate deploys): additive change, backfill

**Simple — right**

```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0007_product")]
    operations = [
        migrations.AddField(
            model_name="product",
            name="price_cents",
            field=models.IntegerField(null=True),
        ),
    ]
```

**Simple — wrong** — violates: "remove the old column/table only after zero code references it in any running version"

```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0007_product")]
    operations = [
        migrations.AddField(
            model_name="product",
            name="price_cents",
            field=models.IntegerField(null=True),
        ),
        migrations.RemoveField(model_name="product", name="price_dollars"),
    ]
```

Why it fails: adding the new column and removing the old one in a single migration collapses the three expand-contract deploys into one, so the read-switch and backfill never happen between add and drop — running code still reading `price_dollars` breaks. Fix: three deploys — add nullable column, backfill and switch reads, then drop the old column.

**Complex — right**

```python
from django.db import migrations, models


class Product(models.Model):
    price_dollars = models.DecimalField(max_digits=8, decimal_places=2, null=True)
    price_cents = models.IntegerField(null=True)

    def display_price_cents(self):
        if self.price_cents is not None:
            return self.price_cents
        return int(self.price_dollars * 100)


def product_set_price(*, product_id, cents):
    Product.objects.filter(pk=product_id).update(
        price_cents=cents,
        price_dollars=cents / 100,
    )


class Migration(migrations.Migration):
    dependencies = [("catalog", "0007_product")]
    operations = [
        migrations.AddField(
            model_name="product",
            name="price_cents",
            field=models.IntegerField(null=True),
        ),
    ]
```

**Complex — wrong**

```python
from django.db import migrations, models


class Product(models.Model):
    price_cents = models.IntegerField(null=True)

    def display_price_cents(self):
        return self.price_cents


def product_set_price(*, product_id, cents):
    Product.objects.filter(pk=product_id).update(price_cents=cents)


class Migration(migrations.Migration):
    dependencies = [("catalog", "0007_product")]
    operations = [
        migrations.AddField(
            model_name="product",
            name="price_cents",
            field=models.IntegerField(null=True),
        ),
        migrations.RunPython(
            lambda apps, schema_editor: None,
            migrations.RunPython.noop,
        ),
        migrations.RemoveField(model_name="product", name="price_dollars"),
    ]
```

Why it fails: the new code drops all reads and writes of `price_dollars` and the same migration removes the column, but the previous release still deployed against `price_dollars` runs concurrently during the rollout and its ORM SELECTs reference a column that no longer exists. Fix: keep the old column through the deploy that ships dual-write + read-switch, and drop it only in the deploy after that.

### §3 — Column removal protocol: ship code stopping reference BEFORE

**Simple — right**

```python
from django.db import models


class Subscription(models.Model):
    plan = models.CharField(max_length=32)
```

**Simple — wrong** — violates: "remove the model field BEFORE the RemoveField migration deploys"

```python
from django.db import models


class Subscription(models.Model):
    plan = models.CharField(max_length=32)
    deprecated_tier = models.CharField(max_length=32, null=True)
```

Why it fails: the `RemoveField` migration for `deprecated_tier` is queued but the model still declares the field, so Django SELECTs it on every `Subscription` query the instant the column is dropped, 500ing until code catches up. Fix: delete the model field and deploy that code, then run `RemoveField` in a later migration.

**Complex — right**

```python
from django.db import migrations, models


class Subscription(models.Model):
    account_id = models.BigIntegerField()
    plan = models.CharField(max_length=32)


class SubscriptionQuerySet(models.QuerySet):
    def active(self):
        return self.filter(plan__in=("pro", "team"))


def subscription_list(*, account_id):
    return Subscription.objects.filter(account_id=account_id).active()


class Migration(migrations.Migration):
    dependencies = [("billing", "0052_subscription_drop_tier_code")]
    operations = [
        migrations.RemoveField(model_name="subscription", name="deprecated_tier"),
    ]
```

**Complex — wrong**

```python
from django.db import migrations, models


class Subscription(models.Model):
    account_id = models.BigIntegerField()
    plan = models.CharField(max_length=32)
    deprecated_tier = models.CharField(max_length=32, null=True)


def subscription_list(*, account_id):
    return Subscription.objects.filter(account_id=account_id)


class Migration(migrations.Migration):
    dependencies = [("billing", "0051_subscription")]
    operations = [
        migrations.RemoveField(model_name="subscription", name="deprecated_tier"),
    ]
```

Why it fails: the model keeps `deprecated_tier` declared while the same PR's migration drops the column, so `subscription_list` issues `SELECT ... deprecated_tier ...` against a table where that column is already gone. Fix: remove the field from the model and ship that release first; drop the column in a separate follow-up migration.

### §4 — Column rename forbidden as single step: add-new + dual-write

**Simple — right**

```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("crm", "0012_contact")]
    operations = [
        migrations.AddField(
            model_name="contact",
            name="full_name",
            field=models.CharField(max_length=200, null=True),
        ),
    ]
```

**Simple — wrong** — violates: "Column rename is forbidden as a single step"

```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("crm", "0012_contact")]
    operations = [
        migrations.RenameField(
            model_name="contact",
            old_name="name",
            new_name="full_name",
        ),
    ]
```

Why it fails: `RenameField` emits a single `ALTER TABLE ... RENAME COLUMN`; the moment it commits, old code still SELECTing `name` and new code SELECTing `full_name` cannot both be right against the one physical column. Fix: add-new + dual-write + backfill + switch-reads + drop-old across separate deploys.

**Complex — right**

```python
from django.db import migrations, models


class Contact(models.Model):
    name = models.CharField(max_length=200)
    full_name = models.CharField(max_length=200, null=True)


def contact_rename(*, contact_id, value):
    Contact.objects.filter(pk=contact_id).update(name=value, full_name=value)


def backfill_full_name(apps, schema_editor):
    Contact = apps.get_model("crm", "Contact")
    qs = Contact.objects.filter(full_name__isnull=True).order_by("pk")
    last = 0
    while True:
        batch = list(qs.filter(pk__gt=last).values_list("pk", "name")[:1000])
        if not batch:
            break
        for pk, name in batch:
            Contact.objects.filter(pk=pk).update(full_name=name)
        last = batch[-1][0]


class Migration(migrations.Migration):
    dependencies = [("crm", "0013_contact_add_full_name")]
    operations = [
        migrations.RunPython(backfill_full_name, migrations.RunPython.noop),
    ]
```

**Complex — wrong**

```python
from django.db import migrations, models


class Contact(models.Model):
    full_name = models.CharField(max_length=200)


def contact_rename(*, contact_id, value):
    Contact.objects.filter(pk=contact_id).update(full_name=value)


class Migration(migrations.Migration):
    dependencies = [("crm", "0012_contact")]
    operations = [
        migrations.RenameField(
            model_name="contact",
            old_name="name",
            new_name="full_name",
        ),
    ]
```

Why it fails: the model and service already renamed to `full_name` while the migration does the physical rename in one shot, so during the rollout the prior release still writing `name` writes to a column that no longer exists under that name. Fix: keep both columns, dual-write, backfill, switch reads, and drop `name` only after all versions reference `full_name`.

### §5 — NOT NULL on existing tables: add nullable, backfill batches

**Simple — right**

```python  # Django 5.0+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0020_order")]
    operations = [
        migrations.AddField(
            model_name="order",
            name="currency",
            field=models.CharField(max_length=3, db_default="USD"),
        ),
    ]
```

**Simple — wrong** — violates: "add as nullable (or with a DB default on PG 11+...), backfill in batches, then SET NOT NULL separately"

```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0020_order")]
    operations = [
        migrations.AddField(
            model_name="order",
            name="currency",
            field=models.CharField(max_length=3, null=False),
        ),
    ]
```

Why it fails: adding a NOT NULL column with no default to a populated table forces PostgreSQL to reject the ALTER (or rewrite every row) and blocks writes behind an ACCESS EXCLUSIVE lock. Fix: add nullable (or `db_default` on PG 11+), backfill in batches, then `SET NOT NULL` in a separate migration.

**Complex — right**

```python  # PostgreSQL 12+
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("orders", "0021_order_add_region")]
    operations = [
        migrations.RunSQL(
            "ALTER TABLE orders_order "
            "ADD CONSTRAINT orders_region_not_null "
            "CHECK (region IS NOT NULL) NOT VALID",
            reverse_sql="ALTER TABLE orders_order DROP CONSTRAINT orders_region_not_null",
        ),
        migrations.RunSQL(
            "ALTER TABLE orders_order VALIDATE CONSTRAINT orders_region_not_null",
            reverse_sql=migrations.RunSQL.noop,
        ),
        migrations.RunSQL(
            "ALTER TABLE orders_order ALTER COLUMN region SET NOT NULL",
            reverse_sql="ALTER TABLE orders_order ALTER COLUMN region DROP NOT NULL",
        ),
    ]
```

**Complex — wrong**

```python
from django.db import migrations, models


class Order(models.Model):
    region = models.CharField(max_length=16, null=True)


class Migration(migrations.Migration):
    dependencies = [("orders", "0021_order_add_region")]
    operations = [
        migrations.AlterField(
            model_name="order",
            name="region",
            field=models.CharField(max_length=16, null=False),
        ),
    ]
```

Why it fails: `AlterField` to `null=False` emits a plain `ALTER COLUMN ... SET NOT NULL`, which takes an ACCESS EXCLUSIVE lock and scans the whole table to verify existing rows, stalling all traffic on a large table. Fix: add `CHECK ... NOT VALID`, `VALIDATE CONSTRAINT` (no exclusive scan), then `SET NOT NULL`.

### §6 — CI gates: makemigrations --check --dry-run and migration linter

**Simple — right**

```bash
python manage.py makemigrations --check --dry-run --settings=app.settings.production
python manage.py lintmigrations
```

**Simple — wrong** — violates: "CI gates: makemigrations --check --dry-run ... and a linter ... that rejects unsafe operations"

```bash
python manage.py migrate --settings=app.settings.production
python manage.py test
```

Why it fails: running `migrate` and the test suite never detects model-vs-migration drift or backward-incompatible operations; an unmigrated field change or a raw column drop passes CI and ships. Fix: add `makemigrations --check --dry-run` and a migration linter as blocking CI steps.

**Complex — right**

```bash
set -euo pipefail
python manage.py makemigrations --check --dry-run --settings=app.settings.production
python manage.py lintmigrations --exclude-apps admin auth contenttypes sessions
python manage.py sqlmigrate orders 0022_order_region_not_null
```

**Complex — wrong**

```bash
set -euo pipefail
python manage.py makemigrations --settings=app.settings.production
python manage.py migrate --settings=app.settings.production
```

Why it fails: `makemigrations` without `--check --dry-run` silently generates and applies new migration files in CI instead of failing when the tree drifts, and there is no linter step, so an unsafe non-concurrent index or column drop is never rejected. Fix: use `--check --dry-run` (fail on drift) plus `lintmigrations`, and never auto-generate migrations in CI.

### §7 — Data migrations (RunPython): batched, idempotent, separated

**Simple — right**

```python
from django.db import migrations


def backfill_slug(apps, schema_editor):
    Article = apps.get_model("blog", "Article")
    qs = Article.objects.filter(slug="").order_by("pk")
    last = 0
    while True:
        batch = list(qs.filter(pk__gt=last).values_list("pk", flat=True)[:2000])
        if not batch:
            break
        for pk in batch:
            Article.objects.filter(pk=pk).update(slug=f"article-{pk}")
        last = batch[-1]


class Migration(migrations.Migration):
    dependencies = [("blog", "0009_article_slug")]
    operations = [migrations.RunPython(backfill_slug, migrations.RunPython.noop)]
```

**Simple — wrong** — violates: "batched (iterator + bounded UPDATEs, never one giant UPDATE holding row locks)"

```python
from django.db import migrations


def backfill_slug(apps, schema_editor):
    Article = apps.get_model("blog", "Article")
    Article.objects.filter(slug="").update(slug="pending")


class Migration(migrations.Migration):
    dependencies = [("blog", "0009_article_slug")]
    operations = [migrations.RunPython(backfill_slug, migrations.RunPython.noop)]
```

Why it fails: one unbounded `UPDATE` locks every matched row for the whole statement, so on a large table it holds locks for minutes and blocks concurrent writers. Fix: iterate in bounded PK batches with a resumable filter.

**Complex — right**

```python
from django.db import migrations


def backfill_normalized_email(apps, schema_editor):
    User = apps.get_model("accounts", "User")
    qs = User.objects.filter(email_normalized__isnull=True).order_by("pk")
    last = 0
    while True:
        batch = list(qs.filter(pk__gt=last).values_list("pk", "email")[:1000])
        if not batch:
            break
        for pk, email in batch:
            User.objects.filter(pk=pk).update(email_normalized=email.strip().lower())
        last = batch[-1][0]


class Migration(migrations.Migration):
    dependencies = [("accounts", "0031_user_email_normalized")]
    operations = [
        migrations.RunPython(backfill_normalized_email, migrations.RunPython.noop),
    ]
```

**Complex — wrong**

```python
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0030_user")]
    operations = [
        migrations.AddField(
            model_name="user",
            name="email_normalized",
            field=models.CharField(max_length=254, null=True),
        ),
        migrations.RunPython(
            lambda apps, se: apps.get_model("accounts", "User").objects.update(
                email_normalized=models.F("email")
            ),
            migrations.RunPython.noop,
        ),
    ]
```

Why it fails: the schema `AddField` and a single table-wide `RunPython` UPDATE share one migration and (with the default `atomic=True`) one transaction, so DDL locks are held for the entire backfill and the update is neither batched nor resumable. Fix: keep the `AddField` migration separate, and run the batched backfill as its own migration or an out-of-deploy management command.

### §8 — Migrations must never import application code — use apps.get_model()

**Simple — right**

```python
from django.db import migrations


def seed_defaults(apps, schema_editor):
    Category = apps.get_model("catalog", "Category")
    Category.objects.get_or_create(name="uncategorized")


class Migration(migrations.Migration):
    dependencies = [("catalog", "0003_category")]
    operations = [migrations.RunPython(seed_defaults, migrations.RunPython.noop)]
```

**Simple — wrong** — violates: "Migrations must never import application code — use apps.get_model('app', 'Model') historical models only"

```python
from django.db import migrations

from catalog.models import Category


def seed_defaults(apps, schema_editor):
    Category.objects.get_or_create(name="uncategorized")


class Migration(migrations.Migration):
    dependencies = [("catalog", "0003_category")]
    operations = [migrations.RunPython(seed_defaults, migrations.RunPython.noop)]
```

Why it fails: importing the real `Category` binds the migration to the model's CURRENT fields, so a future schema change makes replaying this historical migration reference columns that did not exist at its point in history. Fix: resolve the model via `apps.get_model('catalog', 'Category')`.

**Complex — right**

```python
from django.db import migrations


def assign_default_role(apps, schema_editor):
    User = apps.get_model("accounts", "User")
    Role = apps.get_model("accounts", "Role")
    member, _ = Role.objects.get_or_create(code="member")
    qs = User.objects.filter(role__isnull=True).order_by("pk")
    last = 0
    while True:
        batch = list(qs.filter(pk__gt=last).values_list("pk", flat=True)[:1000])
        if not batch:
            break
        User.objects.filter(pk__in=batch).update(role=member)
        last = batch[-1]


class Migration(migrations.Migration):
    dependencies = [("accounts", "0040_user_role")]
    operations = [
        migrations.RunPython(assign_default_role, migrations.RunPython.noop),
    ]
```

**Complex — wrong**

```python
from django.db import migrations

from accounts.models import Role
from accounts.services import assign_default_role


def run_backfill(apps, schema_editor):
    default_role = Role.objects.get(code="member")
    assign_default_role(role=default_role)


class Migration(migrations.Migration):
    dependencies = [("accounts", "0040_user_role")]
    operations = [
        migrations.RunPython(run_backfill, migrations.RunPython.noop),
    ]
```

Why it fails: importing `accounts.models.Role` and `accounts.services.assign_default_role` couples the migration to today's model shape and business logic, so a replay after those evolve executes against a schema state they never expected and can crash or corrupt the backfill. Fix: use `apps.get_model` historical models and inline the batched update in the migration instead of calling live service code.
