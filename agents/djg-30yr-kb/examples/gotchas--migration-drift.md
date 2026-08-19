# djg-30yr examples — gotchas.md § Migration drift
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Inside RunPython, ALWAYS use apps.get_model()

**Simple — right**
```python
from django.db import migrations


def populate_slugs(apps, schema_editor):
    Article = apps.get_model("blog", "Article")
    for article in Article.objects.all():
        article.slug = article.title.lower().replace(" ", "-")
        article.save(update_fields=["slug"])


class Migration(migrations.Migration):
    dependencies = [("blog", "0004_article_slug")]
    operations = [migrations.RunPython(populate_slugs, migrations.RunPython.noop)]
```

**Simple — wrong** — violates: "ALWAYS use `apps.get_model('app', 'Model')`, never a direct model import"
```python
from django.db import migrations
from blog.models import Article


def populate_slugs(apps, schema_editor):
    for article in Article.objects.all():
        article.slug = article.title.lower().replace(" ", "-")
        article.save(update_fields=["slug"])


class Migration(migrations.Migration):
    dependencies = [("blog", "0004_article_slug")]
    operations = [migrations.RunPython(populate_slugs, migrations.RunPython.noop)]
```
Why it fails: the direct import binds the CURRENT model. When this migration is replayed on a fresh DB months later, `Article` may have new/renamed fields, its custom `save()` may reference a not-yet-existing column, and a since-deleted model raises `ImportError` — the historical model would have matched the schema at this migration's point in history. Fix: resolve the model through `apps.get_model("blog", "Article")`.

**Complex — right**
```python
from django.db import migrations


def backfill_line_totals(apps, schema_editor):
    Invoice = apps.get_model("billing", "Invoice")
    for invoice in Invoice.objects.filter(line_total__isnull=True).iterator(chunk_size=2000):
        invoice.line_total = invoice.quantity * invoice.unit_price
        invoice.save(update_fields=["line_total"])


class Migration(migrations.Migration):
    dependencies = [("billing", "0011_invoice_line_total")]
    operations = [migrations.RunPython(backfill_line_totals, migrations.RunPython.noop)]
```
The model `billing/models.py` overrides `save()` to recompute `line_total` and stamp `audited_by`, but the migration deliberately routes through the historical model so replay never depends on that live method.

**Complex — wrong**
```python
from django.db import migrations
from billing.models import Invoice


def backfill_line_totals(apps, schema_editor):
    for invoice in Invoice.objects.filter(line_total__isnull=True).iterator(chunk_size=2000):
        invoice.line_total = invoice.quantity * invoice.unit_price
        invoice.save(update_fields=["line_total"])


class Migration(migrations.Migration):
    dependencies = [("billing", "0011_invoice_line_total")]
    operations = [migrations.RunPython(backfill_line_totals, migrations.RunPython.noop)]
```
Why it fails: the live `Invoice.save()` here also writes `tax_amount` (a column added in migration 0019). On fresh-DB bootstrap this migration runs before 0019, so the live `save()` issues an UPDATE against a non-existent column and the whole `migrate` aborts — CI never caught it because CI migrates from an existing head, not from zero. Fix: use `apps.get_model("billing", "Invoice")`; historical models carry no custom `save()`.

### §2 — Every RunPython must pass reverse_code

**Simple — right**
```python
from django.db import migrations


def set_default_role(apps, schema_editor):
    User = apps.get_model("accounts", "User")
    User.objects.filter(role="").update(role="member")


class Migration(migrations.Migration):
    dependencies = [("accounts", "0007_user_role")]
    operations = [migrations.RunPython(set_default_role, migrations.RunPython.noop)]
```

**Simple — wrong** — violates: "Every `RunPython` must pass `reverse_code` (use `migrations.RunPython.noop` when reversal is a no-op)"
```python
from django.db import migrations


def set_default_role(apps, schema_editor):
    User = apps.get_model("accounts", "User")
    User.objects.filter(role="").update(role="member")


class Migration(migrations.Migration):
    dependencies = [("accounts", "0007_user_role")]
    operations = [migrations.RunPython(set_default_role)]
```
Why it fails: a single-argument `RunPython` has no `reverse_code`, so `migrate accounts 0006` raises `IrreversibleError` — a rollback deploy cannot unwind past this migration. Fix: pass a reverse callable, or `migrations.RunPython.noop` when the reversal is genuinely a no-op.

**Complex — right**
```python
from django.db import migrations


def split_full_name(apps, schema_editor):
    Contact = apps.get_model("crm", "Contact")
    for contact in Contact.objects.exclude(full_name="").iterator(chunk_size=1000):
        first, _, last = contact.full_name.partition(" ")
        contact.first_name, contact.last_name = first, last
        contact.save(update_fields=["first_name", "last_name"])


def join_full_name(apps, schema_editor):
    Contact = apps.get_model("crm", "Contact")
    for contact in Contact.objects.iterator(chunk_size=1000):
        contact.full_name = f"{contact.first_name} {contact.last_name}".strip()
        contact.save(update_fields=["full_name"])


class Migration(migrations.Migration):
    dependencies = [("crm", "0014_contact_name_parts")]
    operations = [migrations.RunPython(split_full_name, join_full_name)]
```
Because the forward direction destroys `full_name` structure, a real inverse is supplied so a staged release can roll back cleanly.

**Complex — wrong**
```python
from django.db import migrations


def split_full_name(apps, schema_editor):
    Contact = apps.get_model("crm", "Contact")
    for contact in Contact.objects.exclude(full_name="").iterator(chunk_size=1000):
        first, _, last = contact.full_name.partition(" ")
        contact.first_name, contact.last_name = first, last
        contact.save(update_fields=["first_name", "last_name"])


class Migration(migrations.Migration):
    dependencies = [("crm", "0014_contact_name_parts")]
    operations = [migrations.RunPython(split_full_name)]
```
Why it fails: omitting `reverse_code` makes the operation irreversible, so when the release is pulled the rollback `migrate crm 0013` raises `IrreversibleError` and the deploy pipeline wedges mid-rollback with the schema half-applied. Fix: supply `join_full_name` as the reverse callable (or `RunPython.noop` if the forward change is data-additive and safe to leave).

### §3 — RunPython touching models from another app must list that app's latest migration in dependencies

**Simple — right**
```python
from django.db import migrations


def tag_legacy_orders(apps, schema_editor):
    Order = apps.get_model("orders", "Order")
    Region = apps.get_model("geo", "Region")
    default = Region.objects.get(code="US")
    Order.objects.filter(region__isnull=True).update(region=default)


class Migration(migrations.Migration):
    dependencies = [
        ("orders", "0009_order_region"),
        ("geo", "0003_region_code"),
    ]
    operations = [migrations.RunPython(tag_legacy_orders, migrations.RunPython.noop)]
```

**Simple — wrong** — violates: "`RunPython` that touches models from another app must list that app's latest migration in `dependencies`"
```python
from django.db import migrations


def tag_legacy_orders(apps, schema_editor):
    Order = apps.get_model("orders", "Order")
    Region = apps.get_model("geo", "Region")
    default = Region.objects.get(code="US")
    Order.objects.filter(region__isnull=True).update(region=default)


class Migration(migrations.Migration):
    dependencies = [("orders", "0009_order_region")]
    operations = [migrations.RunPython(tag_legacy_orders, migrations.RunPython.noop)]
```
Why it fails: `geo` is not in `dependencies`, so on a fresh install the migrator may run this before `geo.0003_region_code`. `apps.get_model("geo", "Region")` then resolves against a state where `Region.code` does not exist, and the `.get(code="US")` filter raises against an incomplete historical model. Fix: add `("geo", "0003_region_code")` to `dependencies`.

**Complex — right**
```python
from django.db import migrations


def seed_subscription_plans(apps, schema_editor):
    Subscription = apps.get_model("billing", "Subscription")
    Plan = apps.get_model("catalog", "Plan")
    Feature = apps.get_model("catalog", "Feature")
    starter = Plan.objects.get(slug="starter")
    if not Feature.objects.filter(plan=starter).exists():
        Feature.objects.create(plan=starter, key="seats", value="3")
    Subscription.objects.filter(plan__isnull=True).update(plan=starter)


class Migration(migrations.Migration):
    dependencies = [
        ("billing", "0022_subscription_plan_fk"),
        ("catalog", "0015_feature_plan_fk"),
    ]
    operations = [migrations.RunPython(seed_subscription_plans, migrations.RunPython.noop)]
```
The data migration lives in `billing` but reads `catalog.Plan`/`catalog.Feature`, so `catalog`'s latest relevant migration is declared as a cross-app dependency to pin ordering on fresh installs.

**Complex — wrong**
```python
from django.db import migrations


def seed_subscription_plans(apps, schema_editor):
    Subscription = apps.get_model("billing", "Subscription")
    Plan = apps.get_model("catalog", "Plan")
    Feature = apps.get_model("catalog", "Feature")
    starter = Plan.objects.get(slug="starter")
    if not Feature.objects.filter(plan=starter).exists():
        Feature.objects.create(plan=starter, key="seats", value="3")
    Subscription.objects.filter(plan__isnull=True).update(plan=starter)


class Migration(migrations.Migration):
    dependencies = [("billing", "0022_subscription_plan_fk")]
    operations = [migrations.RunPython(seed_subscription_plans, migrations.RunPython.noop)]
```
Why it fails: without `("catalog", "0015_feature_plan_fk")` the run order is unconstrained across apps; a from-zero migrate can execute this before `Feature.plan` exists, so `Feature.objects.filter(plan=starter)` raises `FieldError` / the query dies with a broken historical state. Existing databases never expose it because `catalog` is already fully migrated there. Fix: add the `catalog` dependency so the migrator sequences it first.

### §4 — --fake creates permanent state-vs-schema drift

**Simple — right**
```bash
# Verified the column already exists in the DB before faking:
psql -c "\d+ orders_order" | grep discount_cents   # confirms the DDL is present
python manage.py migrate orders 0031_order_discount_cents --fake
# Recorded in the deploy log: applied out-of-band via hotfix DDL on 2026-08-14, faked to sync state.
```

**Simple — wrong** — violates: "`--fake` only when you have verified the DDL already exists, and record it"
```bash
# Migration is slow, so it gets skipped without checking the DB:
python manage.py migrate orders 0031_order_discount_cents --fake
```
Why it fails: `--fake` marks the migration applied in `django_migrations` without running its DDL. If the `discount_cents` column was never actually created, Django now believes the schema matches the models; every later read/write of that field raises `ProgrammingError: column does not exist`, and `makemigrations --check` stays green because the recorded state is "applied". Fix: confirm the DDL exists in the DB first (`sqlmigrate` + inspect), record why, and only then fake.

**Complex — wrong**
```bash
# A merge conflict duplicated a CreateModel; instead of resolving state, someone fakes past it:
python manage.py migrate reporting 0044_create_snapshot --fake
python manage.py migrate reporting                       # runs 0045+ on top of a table that was never created
```
Why it fails: faking `0044_create_snapshot` records the `Snapshot` table as created without emitting `CREATE TABLE`. Migration `0045_snapshot_add_index` then runs a real `CREATE INDEX ON reporting_snapshot`, which aborts with `relation "reporting_snapshot" does not exist` — the state-vs-schema drift is now permanent and the environment is unbootstrappable from this point. Fix: never fake a `CreateModel` you have not verified exists; unfake (`--fake` back), resolve the conflicting migration graph, and run the real DDL.

**Complex — right**
```bash
# Table WAS created out-of-band by a DBA hotfix; prove it, then fake only that one operation:
python manage.py sqlmigrate reporting 0044_create_snapshot   # inspect the exact DDL that would run
psql -c "\dt reporting_snapshot"                             # row returned => table exists
python manage.py migrate reporting 0044_create_snapshot --fake
# Logged: table pre-created by DBA hotfix ticket; 0044 faked to reconcile state on 2026-08-14.
python manage.py migrate reporting                          # 0045+ now apply against a real table
```
The fake is scoped to the single already-satisfied operation, the existence of the object is proven before faking, and the reason is recorded so the next engineer can trust `django_migrations`.

### §5 — Squashing protocol: squash + keep old files + release; wait until all envs migrated; then delete

**Simple — right**
```bash
# Phase 1: create the squash but keep every replaced file, then release.
python manage.py squashmigrations shop 0001 0040
git add shop/migrations/0001_squashed_0040_*.py   # old 0001..0040 stay on disk
# ... release, let every environment migrate past the squash ...
# Phase 2 (a LATER release, after all envs are past it): delete replaced files,
# repoint dependencies, and remove `replaces` from the squashed migration.
```

**Simple — wrong** — violates: "wait until every environment has migrated past it; only then delete replaced files ... and remove the `replaces` attribute"
```bash
python manage.py squashmigrations shop 0001 0040
git rm shop/migrations/000{1..40}_*.py            # deletes replaced files in the SAME release
# and the squashed migration's `replaces = [...]` is stripped immediately
```
Why it fails: an environment still sitting at `shop.0025` has that row in `django_migrations`, but the replaced files and the `replaces` mapping are gone, so Django can neither recognize the old applied state nor bridge it to the squash — that environment's `migrate` breaks with an inconsistent history. Fix: keep old files and `replaces` until every environment has migrated past the squash, then delete in a subsequent release.

**Complex — wrong**
```python
from django.db import migrations


class Migration(migrations.Migration):
    replaces = [
        ("shop", "0041_squashed_0060_pricing"),
    ]
    dependencies = [("shop", "0040_squashed_0001_base")]
    operations = [migrations.RunSQL("UPDATE shop_price SET currency = 'USD' WHERE currency = ''")]
```
Why it fails: this re-squashes a migration (`0041_squashed_0060_pricing`) that is itself still an unretired squash — some environments have applied the individual `0041..0060` files, others the first squash. Re-squashing before that transition completes produces a history no single environment can linearize, and `migrate` fails on the ones caught mid-transition. Also, the inline `RunSQL` blocks squash optimization because it is not marked `elidable`. Fix: finish retiring the first squash across all environments before creating a second; mark the `RunSQL` `elidable=True` only when it is safe to elide.

**Complex — right**
```python
from django.db import migrations


class Migration(migrations.Migration):
    replaces = [
        ("shop", "0001_initial"),
        ("shop", "0002_price"),
        ("shop", "0003_price_currency"),
    ]
    dependencies = []
    operations = [
        migrations.RunSQL(
            "UPDATE shop_price SET currency = 'USD' WHERE currency = ''",
            reverse_sql=migrations.RunSQL.noop,
            elidable=True,
        ),
    ]
```
This first-generation squash keeps `replaces` pointing at the still-present originals, and its data-`RunSQL` is `elidable=True` so a future squash can optimize it away — but the originals stay on disk and the `replaces` mapping stays until every environment is past this migration.

### §6 — Large data migrations set Migration.atomic=False and batch internally

**Simple — right**
```python
from django.db import migrations


def normalize_emails(apps, schema_editor):
    User = apps.get_model("accounts", "User")
    qs = User.objects.exclude(email="")
    for user in qs.iterator(chunk_size=5000):
        lowered = user.email.lower()
        if lowered != user.email:
            User.objects.filter(pk=user.pk).update(email=lowered)


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("accounts", "0018_user_email_index")]
    operations = [migrations.RunPython(normalize_emails, migrations.RunPython.noop)]
```

**Simple — wrong** — violates: "Large data migrations on PostgreSQL run inside one DDL transaction by default — set `Migration.atomic = False` and batch internally for big tables"
```python
from django.db import migrations


def normalize_emails(apps, schema_editor):
    User = apps.get_model("accounts", "User")
    for user in User.objects.exclude(email=""):
        user.email = user.email.lower()
        user.save(update_fields=["email"])


class Migration(migrations.Migration):
    dependencies = [("accounts", "0018_user_email_index")]
    operations = [migrations.RunPython(normalize_emails, migrations.RunPython.noop)]
```
Why it fails: `atomic` defaults to `True`, so on PostgreSQL the whole table rewrite runs in one transaction — every updated row stays locked and the dead tuples accumulate until commit, producing a long lock window and table bloat on a large table. The unbounded queryset also loads all rows into memory. Fix: set `Migration.atomic = False` and update in bounded chunks (`iterator(chunk_size=...)`, keyset/`pk`-ranged batches).

**Complex — right**
```python
from django.db import migrations


def backfill_search_vector(apps, schema_editor):
    Document = apps.get_model("search", "Document")
    last_pk = 0
    batch = 2000
    while True:
        rows = list(
            Document.objects.filter(pk__gt=last_pk, search_vector__isnull=True)
            .order_by("pk")
            .values_list("pk", "body")[:batch]
        )
        if not rows:
            break
        for pk, body in rows:
            Document.objects.filter(pk=pk).update(search_vector=body[:1000])
        last_pk = rows[-1][0]


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("search", "0031_document_search_vector")]
    operations = [migrations.RunPython(backfill_search_vector, migrations.RunPython.noop)]
```
`atomic = False` lets each keyset batch commit independently, so locks are released between chunks and a mid-run failure leaves the already-processed batches durably committed for a resumable retry.

**Complex — wrong**
```python
from django.db import migrations


def backfill_search_vector(apps, schema_editor):
    Document = apps.get_model("search", "Document")
    for doc in Document.objects.filter(search_vector__isnull=True):
        doc.search_vector = doc.body[:1000]
        doc.save(update_fields=["search_vector"])


class Migration(migrations.Migration):
    dependencies = [("search", "0031_document_search_vector")]
    operations = [migrations.RunPython(backfill_search_vector, migrations.RunPython.noop)]
```
Why it fails: with the implicit `atomic = True`, all million-row updates run in a single PostgreSQL transaction — every touched row is row-locked until the end, blocking concurrent writers, and the accumulated dead tuples bloat the table; a failure near the end rolls back the entire hours-long run with nothing salvaged. Fix: `Migration.atomic = False` plus pk-keyset batching so each chunk commits and releases its locks.

### §7 — Functions referenced by field options must be kept importable forever

**Simple — right**
```python
from django.db import models


def avatar_upload_to(instance, filename):
    return f"avatars/{instance.pk}/{filename}"


class Profile(models.Model):
    avatar = models.ImageField(upload_to=avatar_upload_to)
```

**Simple — wrong** — violates: "Functions referenced by field options (`upload_to`, `limit_choices_to`) ... are serialized into migrations — they must be kept importable forever or old migrations break"
```python
from django.db import models


class Profile(models.Model):
    avatar = models.ImageField(upload_to=lambda instance, filename: f"avatars/{instance.pk}/{filename}")
```
Why it fails: `upload_to` is serialized into the migration, and a lambda cannot be serialized — `makemigrations` raises `ValueError: Cannot serialize function: lambda`, and even a renamed/deleted module-level function would break replay of the old migration that still imports it by dotted path. Fix: use a named module-level `def` and keep it importable forever.

**Complex — right**
```python
from django.core import checks
from django.db import models


def contract_upload_to(instance, filename):
    return f"contracts/{instance.account_id}/{filename}"


def active_vendors():
    return {"is_active": True}


class Contract(models.Model):
    document = models.FileField(upload_to=contract_upload_to)
    vendor = models.ForeignKey(
        "vendors.Vendor",
        on_delete=models.PROTECT,
        limit_choices_to=active_vendors,
        related_name="contracts",
    )
```
Both `contract_upload_to` and `active_vendors` are named, module-level, and serialized by dotted path into migration `000N_contract`; they stay importable across the codebase's life, so replaying that migration on a fresh DB always resolves them.

**Complex — wrong**
```python
from django.db import models


def contract_upload_to(instance, filename):
    return f"contracts/{instance.account_id}/{filename}"


class Contract(models.Model):
    document = models.FileField(upload_to=contract_upload_to)
    vendor = models.ForeignKey(
        "vendors.Vendor",
        on_delete=models.PROTECT,
        limit_choices_to={"is_active": True},
        related_name="contracts",
    )


def _later_cleanup_removes_contract_upload_to():
    """A subsequent refactor deletes contract_upload_to and inlines the path in the view,
    forgetting migration 000N_contract still imports contracts.models.contract_upload_to."""
    raise NotImplementedError
```
Why it fails: once `contract_upload_to` is deleted (the refactor above), the historical migration that serialized `upload_to=contracts.models.contract_upload_to` can no longer import it — a from-zero `migrate` dies with `ImportError`/`ModuleNotFoundError`, even though the running app works because it never replays old migrations. Fix: keep the referenced function importable forever; if it must go, deprecate it with `system_check_deprecated_details` rather than deleting it.
