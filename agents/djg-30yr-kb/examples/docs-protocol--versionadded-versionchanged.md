# djg-30yr examples — docs-protocol.md § versionadded/versionchanged
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Django removes version annotations after two releases

**Simple — right**
```bash  # Django 5.0 project
# GeneratedField was New in Django 5.0. Verify against the INTRODUCING
# release notes (immutable), not the current-stable page whose banner is gone.
curl -s https://docs.djangoproject.com/en/5.0/releases/5.0/ | grep -i GeneratedField
```

**Simple — wrong** — violates: "Absence of a 'New in' banner is NOT evidence the API is old"
```bash
# Reasoning "the /en/6.1/ page has no 'New in Django X.Y' banner for
# GeneratedField, therefore it is ancient and safe on any version."
curl -s https://docs.djangoproject.com/en/6.1/ref/models/fields/ | grep -i 'New in Django'
```
Why it fails: Django keeps `.. versionadded::` annotations for only two releases, then strips them; the 6.1 page dropped the "New in 5.0" note for `GeneratedField` even though the API is 5.0+. Fix: date the API from its introducing release notes (`/releases/5.0/`), which never lose the fact.

**Complex — right**
```python  # Django 5.0 project, verified via /releases/5.0/
from django.db import models


class Invoice(models.Model):
    quantity = models.IntegerField()
    unit_price = models.DecimalField(max_digits=10, decimal_places=2)
    total = models.GeneratedField(
        expression=models.F("quantity") * models.F("unit_price"),
        output_field=models.DecimalField(max_digits=12, decimal_places=2),
        db_persist=True,
    )


class InvoiceQuerySet(models.QuerySet):
    def high_value(self):
        return self.filter(total__gte=10_000)
```

**Complex — wrong**
```python  # asserted "safe everywhere" because current docs show no version banner
from django.db import models


class Invoice(models.Model):
    quantity = models.IntegerField()
    unit_price = models.DecimalField(max_digits=10, decimal_places=2)
    total = models.GeneratedField(
        expression=models.F("quantity") * models.F("unit_price"),
        output_field=models.DecimalField(max_digits=12, decimal_places=2),
        db_persist=True,
    )


class Migration(models.Migration):
    dependencies = []
    operations = [models.Index]
```
Why it fails: approving `GeneratedField` for a 4.2 project because the current-stable page carries no "New in" banner ignores the two-release stripping policy; `GeneratedField` does not exist in 4.2 and the migration fails to build. Fix: confirm the introducing version from immutable release notes before trusting the current page's silence.

### §2 — Correct feature-existence check: open same doc path under /en/X.Y/

**Simple — right**
```bash  # project pinned to Django 4.2
# Edit ONLY the version segment and grep the anchor on the project's page.
curl -s https://docs.djangoproject.com/en/4.2/ref/models/fields/ | grep -i 'db_default'
```

**Simple — wrong** — violates: "Open the same doc path under /en/X.Y/ — if the class/argument/section is missing, it does not exist in that version"
```bash
# Checking the current-stable page instead of the project's version segment.
curl -s https://docs.djangoproject.com/en/stable/ref/models/fields/ | grep -i 'db_default'
```
Why it fails: `/en/stable/` resolves to the newest series and shows `db_default` (a 5.0+ API), so the grep succeeds and falsely confirms the argument for a 4.2 project. Fix: swap the version segment to `/en/4.2/` and grep there — a missing anchor proves the API is absent in that version.

**Complex — right**
```python  # Django 4.2 project; feature confirmed present at /en/4.2/ path
from django.db import models


class Shipment(models.Model):
    tracking_code = models.CharField(max_length=32)
    metadata = models.JSONField(default=dict)


class ShipmentQuerySet(models.QuerySet):
    def by_carrier(self, carrier):
        return self.annotate(
            carrier=models.expressions.KT("metadata__carrier"),
        ).filter(carrier=carrier)
```

**Complex — wrong**
```python  # 4.2 project; create_defaults confirmed only on the wrong doc version
from django.db import models


class ShipmentManager(models.Manager):
    def touch(self, tracking_code, **updates):
        return self.update_or_create(
            tracking_code=tracking_code,
            defaults=updates,
            create_defaults={"metadata": {"origin": "import"}},
        )


class Shipment(models.Model):
    tracking_code = models.CharField(max_length=32)
    metadata = models.JSONField(default=dict)
    objects = ShipmentManager()
```
Why it fails: `create_defaults=` on `update_or_create()` was verified against a newer doc path, not `/en/4.2/`; the argument does not exist in 4.2 and the call raises `TypeError` at runtime. Fix: open the identical path under `/en/4.2/` — the missing `create_defaults` anchor there is proof it must not be used.

### §3 — versionchanged is as dangerous as versionadded: argument may exist with different behavior

**Simple — right**
```python  # Django 4.2: update_fields now flows into save(), so include mutated fields
from django.db import models
from django.utils import timezone


class Account(models.Model):
    balance = models.IntegerField(default=0)
    updated_at = models.DateTimeField(null=True)

    def save(self, *args, update_fields=None, **kwargs):
        self.updated_at = timezone.now()
        if update_fields is not None:
            update_fields = {*update_fields, "updated_at"}
        super().save(*args, update_fields=update_fields, **kwargs)
```

**Simple — wrong** — violates: "an argument may exist in the old version but with different behavior"
```python  # relying on pre-4.2 behavior where update_or_create ignored update_fields
from django.db import models
from django.utils import timezone


class Account(models.Model):
    balance = models.IntegerField(default=0)
    updated_at = models.DateTimeField(null=True)

    def save(self, *args, **kwargs):
        self.updated_at = timezone.now()
        super().save(*args, **kwargs)
```
Why it fails: on 4.2 `QuerySet.update_or_create()` passes `update_fields` into `save()`; a custom `save()` that mutates `updated_at` without adding it to `update_fields` has that write silently dropped. Fix: read the `versionchanged:: 4.2` note on the project's own docs and add the mutated field to `update_fields`.

**Complex — right**
```python  # Django 4.2; save() reconciles update_fields per the 4.2 versionchanged note
from django.db import models
from django.utils import timezone


class Subscription(models.Model):
    external_id = models.CharField(max_length=64, unique=True)
    status = models.CharField(max_length=16)
    synced_at = models.DateTimeField(null=True)

    def save(self, *args, update_fields=None, **kwargs):
        self.synced_at = timezone.now()
        if update_fields is not None:
            update_fields = {*update_fields, "synced_at"}
        super().save(*args, update_fields=update_fields, **kwargs)


class SubscriptionManager(models.Manager):
    def upsert(self, external_id, status):
        return self.update_or_create(
            external_id=external_id,
            defaults={"status": status},
        )
```

**Complex — wrong**
```python  # 4.2 code that quotes the LATEST docs, missing the 4.2 behavior change
from django.db import models
from django.utils import timezone


class Subscription(models.Model):
    external_id = models.CharField(max_length=64, unique=True)
    status = models.CharField(max_length=16)
    synced_at = models.DateTimeField(null=True)

    def save(self, *args, **kwargs):
        self.synced_at = timezone.now()
        super().save(*args, **kwargs)


class SubscriptionManager(models.Manager):
    def upsert(self, external_id, status):
        return self.update_or_create(
            external_id=external_id,
            defaults={"status": status},
        )
```
Why it fails: the `upsert()` path calls `update_or_create()`, which on 4.2 forwards a scoped `update_fields` into `save()`; because `synced_at` is never added to that set, the timestamp write is discarded on the update branch. Fix: quote the `versionchanged:: 4.2` note from the project's own doc version and reconcile `update_fields` inside `save()`.

### §4 — Pitfall: agent reading only current-stable docs will recommend APIs not available in project version

**Simple — right**
```python  # Django 4.2 project: use the 4.2-era config, not a 5.1 pool option
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 60,
        "OPTIONS": {"server_side_binding": True},
    }
}
```

**Simple — wrong** — violates: "an agent reading only current-stable docs will readily recommend db_default or fetch_mode() to a 4.2 project because no version banner warns it"
```python  # 4.2 project handed a 5.1 connection-pool option copied from current docs
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "OPTIONS": {"pool": {"min_size": 2, "max_size": 4}},
    }
}
```
Why it fails: `{'pool': ...}` is native pooling introduced in 5.1 and unavailable on 4.2; the current-stable page carries no version banner steering the reader back, so the option is copied into a project that cannot honor it. Fix: pin every recommendation to `/en/4.2/` and confirm the anchor exists there before suggesting it.

**Complex — right**
```python  # Django 4.2 service layer using only 4.2-available expressions
from django.db import models
from django.db.models.functions import Now


class AuditLog(models.Model):
    actor_id = models.IntegerField()
    payload = models.JSONField(default=dict)
    recorded_at = models.DateTimeField(null=True)


def flag_recent_actor_logs(actor_id):
    return (
        AuditLog.objects.filter(actor_id=actor_id)
        .annotate(action=models.expressions.KT("payload__action"))
        .filter(action="login")
        .update(recorded_at=Now())
    )
```

**Complex — wrong**
```python  # 4.2 service layer sprinkled with 5.0/6.1 APIs from current-stable docs
from django.db import models


class AuditLog(models.Model):
    actor_id = models.IntegerField()
    payload = models.JSONField(default=dict)
    recorded_at = models.DateTimeField(db_default=models.functions.Now())


def flag_recent_actor_logs(actor_id):
    return (
        AuditLog.objects.filter(actor_id=actor_id)
        .fetch_mode(models.FETCH_PEERS)
        .filter(payload__action="login")
        .update(recorded_at=models.functions.Now())
    )
```
Why it fails: `db_default` is 5.0+ and `fetch_mode(FETCH_PEERS)` is 6.1+; reading only current-stable docs (no version banner) let both leak into a 4.2 model and queryset that cannot resolve either symbol. Fix: run every cited API through the `/en/4.2/` existence check so no newer-version symbol survives into 4.2 code.
