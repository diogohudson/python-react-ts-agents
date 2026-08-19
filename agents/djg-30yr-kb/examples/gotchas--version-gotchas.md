# djg-30yr examples — gotchas.md § Version gotchas
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Deprecation cadence: feature deprecated in N removed
**Simple — right**
```python  # Django 5.2 (current LTS): zero-tolerance CI gate
import subprocess


def check_deprecations() -> None:
    subprocess.run(
        ["python", "-W", "error", "manage.py", "check"],
        check=True,
    )
    subprocess.run(
        ["python", "-W", "error", "manage.py", "test"],
        check=True,
    )
```

**Simple — wrong** — violates: "Enforce zero deprecation warnings on the CURRENT LTS before upgrading"
```python  # Django 5.2 -> attempting 6.0 upgrade with warnings ignored
import subprocess


def check_deprecations() -> None:
    subprocess.run(["python", "manage.py", "check"], check=True)
    subprocess.run(["python", "manage.py", "test"], check=True)
```
Why it fails: without `-W error`, each `RemovedInDjango60Warning` prints and passes; the deprecated API is silently used right up to the upgrade, then vanishes. Fix: run `python -W error manage.py check && python -W error manage.py test` so any deprecation warning fails CI.

**Complex — right**
```python  # Django 5.2: models + queryset + settings all use post-deprecation APIs
from django.db import models
from django.db.models import Q


class InvoiceLine(models.Model):
    order_id = models.PositiveIntegerField()
    sku = models.CharField(max_length=64)
    amount_cents = models.PositiveIntegerField()

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["order_id", "sku"], name="uniq_order_sku"
            )
        ]
        indexes = [models.Index(fields=["order_id", "sku"])]


class InvoiceLineQuerySet(models.QuerySet):
    def for_order(self, order_id: int) -> "InvoiceLineQuerySet":
        return self.filter(Q(order_id=order_id))
```

**Complex — wrong**
```python  # Django 4.2 (pre-upgrade) -> fails to import on Django 5.2
from django.db import models
from django.utils.timezone import utc


class InvoiceLine(models.Model):
    order_id = models.PositiveIntegerField()
    sku = models.CharField(max_length=64)
    amount_cents = models.PositiveIntegerField()

    class Meta:
        index_together = [("order_id", "sku")]
```
Why it fails: `index_together` was deprecated in 4.2 and removed in 5.1 (its `RemovedInDjango51Warning` is a real deprecation, so `-W error` would surface it before the upgrade); `django.utils.timezone.utc` is different — it was changed to an alias of `datetime.timezone.utc` as a backwards-incompatible change in 4.0 with no deprecation warning and removed outright in 5.0, so on 5.0+ the import line itself raises `ImportError`, not a swallowed warning. Fix: replace with `UniqueConstraint`/`Index` and `datetime.timezone.utc`, and gate CI on `python -W error manage.py test`.

### §2 — Historical migrations referencing since-removed APIs break fresh installs
**Simple — right**
```bash  # scratch DB per target version: prove from-zero migrate works
createdb scratch_v52
DATABASE_URL=postgres:///scratch_v52 python manage.py migrate
DATABASE_URL=postgres:///scratch_v52 python manage.py makemigrations --check --dry-run
```

**Simple — wrong** — violates: "always test a from-zero migrate on the new version"
```bash  # only migrates the existing already-applied DB after upgrade
python manage.py migrate  # DB is already at head; applies nothing
```
Why it fails: an already-migrated DB records the historical migrations as applied and never re-executes them, so a migration that imports a removed API is never run — the break only detonates on a fresh install months later. Fix: run `migrate` from an empty scratch DB on the new version in CI.

**Complex — right**
```python  # 0042_backfill.py — self-contained: historical model + reversible RunPython
from django.db import migrations


def backfill_display_name(apps, schema_editor):
    Account = apps.get_model("billing", "Account")
    for account in Account.objects.filter(display_name="").iterator(chunk_size=500):
        account.display_name = f"{account.first_name} {account.last_name}".strip()
        account.save(update_fields=["display_name"])


class Migration(migrations.Migration):
    dependencies = [("billing", "0041_account_display_name")]
    operations = [
        migrations.RunPython(
            backfill_display_name, migrations.RunPython.noop
        )
    ]
```

**Complex — wrong**
```python  # 0042_backfill.py — imports a live symbol later removed on upgrade
from django.db import migrations
from django.utils.encoding import force_text  # removed in Django 4.0

from billing.models import Account  # live import, not apps.get_model


def backfill_display_name(apps, schema_editor):
    for account in Account.objects.filter(display_name=""):
        account.display_name = force_text(account.first_name)
        account.save(update_fields=["display_name"])


class Migration(migrations.Migration):
    dependencies = [("billing", "0041_account_display_name")]
    operations = [migrations.RunPython(backfill_display_name)]
```
Why it fails: `django.utils.encoding.force_text` was removed in Django 4.0, so importing this migration file during a from-zero `migrate` on a newer version raises `ImportError` before any operation runs; the running app never notices because the migration is already recorded as applied. Fix: use `apps.get_model` plus current APIs (`force_str`), and verify with a from-zero `migrate` on the target version in CI.
