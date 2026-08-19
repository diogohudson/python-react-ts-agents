# djg-30yr examples — docs-protocol.md § Release notes & deprecations
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Before approving new code, check deprecation timeline for next two feature releases

**Simple — right**

```python  # Django 5.2+
from django.contrib.postgres.aggregates import ArrayAgg
from django.db import models


class ArrayAggReport(models.Model):
    def tag_list(self, tags_qs):
        return tags_qs.aggregate(
            tags=ArrayAgg("name", order_by="name"),
        )
```

**Simple — wrong** — violates: "anything the PR introduces that appears there is dead-on-arrival code"

```python  # Django 5.2+
from django.contrib.postgres.aggregates import ArrayAgg


def tag_list(tags_qs):
    return tags_qs.aggregate(
        tags=ArrayAgg("name", ordering="name"),
    )
```

Why it fails: `ordering=` on `ArrayAgg` is deprecated in 5.2 and removed in 6.1; it appears in the deprecation timeline for the next feature release, so approving it introduces dead-on-arrival code. Fix: use the sanctioned `order_by=` argument.

**Complex — right**

```python  # Django 5.2+
from django.contrib.postgres.aggregates import JSONBAgg
from django.db import models
from rest_framework import serializers


class Territory(models.Model):
    region = models.CharField(max_length=64)

    class TerritoryQuerySet(models.QuerySet):
        def with_office_payloads(self):
            return self.annotate(
                offices=JSONBAgg("office__payload", order_by="office__opened_on"),
            )

    objects = TerritoryQuerySet.as_manager()


class TerritorySerializer(serializers.Serializer):
    region = serializers.CharField()
    offices = serializers.JSONField()
```

**Complex — wrong**

```python  # Django 5.2+
from django.contrib.postgres.aggregates import JSONBAgg
from django.db import models
from rest_framework import serializers


class Territory(models.Model):
    region = models.CharField(max_length=64)

    class TerritoryQuerySet(models.QuerySet):
        def with_office_payloads(self):
            return self.annotate(
                offices=JSONBAgg("office__payload", ordering="office__opened_on"),
            )

    objects = TerritoryQuerySet.as_manager()


class TerritorySerializer(serializers.Serializer):
    region = serializers.CharField()
    offices = serializers.JSONField()
```

Why it fails: `ordering=` on `JSONBAgg` is on the 6.1 removal timeline; the queryset builder ships an API that breaks the next feature release, and the reviewer never opened `/en/dev/internals/deprecation/`. Fix: grep the timeline sections for the next two feature releases before approving, and switch to `order_by=`.

### §2 — Deprecation policy: shim exists through two feature releases; warning class encodes removal version

**Simple — right**

```python  # Django 5.1+
from django.db import models

# grep -rn 'RemovedInDjango' --include='*.py' .
# RemovedInDjango60Warning => removed in 6.0, present through 5.1 and 5.2
constraint = models.CheckConstraint(
    condition=models.Q(amount__gte=0),
    name="amount_non_negative",
)
```

**Simple — wrong** — violates: "The warning class name encodes the removal version"

```python  # Django 5.1+
from django.db import models

# treated RemovedInDjango60Warning as a generic nag, kept the old kwarg
constraint = models.CheckConstraint(
    check=models.Q(amount__gte=0),
    name="amount_non_negative",
)
```

Why it fails: `CheckConstraint(check=...)` raises `RemovedInDjango60Warning`; the class name pins the removal to 6.0, so the shim is gone two feature releases out — reading the class name as a generic warning hides the exact deadline. Fix: decode the version from the warning class and migrate to `condition=` before 6.0.

**Complex — right**

```python  # Django 5.1+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("billing", "0007_invoice")]

    operations = [
        migrations.AddConstraint(
            model_name="invoice",
            constraint=models.CheckConstraint(
                condition=models.Q(total__gte=models.F("subtotal")),
                name="invoice_total_gte_subtotal",
            ),
        ),
    ]
```

**Complex — wrong**

```python  # Django 5.1+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("billing", "0007_invoice")]

    operations = [
        migrations.AddConstraint(
            model_name="invoice",
            constraint=models.CheckConstraint(
                check=models.Q(total__gte=models.F("subtotal")),
                name="invoice_total_gte_subtotal",
            ),
        ),
    ]
```

Why it fails: the migration bakes `check=` into recorded state; the `RemovedInDjango60Warning` class name states the removal series, and a migration authored on 5.1 hard-fails when the project reaches 6.0 because the shim only spans two feature releases. Fix: author the constraint with `condition=` so the recorded migration survives the removal.

### §3 — DeprecationWarning is silent by default — must run with -Wa to surface deprecation debt

**Simple — right**

```bash
python -Wa manage.py test 2>&1 | grep -E 'RemovedInDjango[0-9]+Warning' | sort | uniq -c | sort -rn
```

**Simple — wrong** — violates: "a green test suite proves nothing about deprecation debt unless run with -Wa/-Wd or PYTHONWARNINGS"

```bash
python manage.py test && echo "no deprecation debt"
```

Why it fails: `DeprecationWarning` is silent by default in Python, so a green run without `-Wa` never emits `RemovedInDjango…Warning` lines; the "no debt" conclusion is unsupported. Fix: run the suite with `-Wa` (or `PYTHONWARNINGS=always`) and grep for the warning classes.

**Complex — right**

```python  # Django 4.2+
import warnings

from django.test import TestCase
from django.test.utils import override_settings


@override_settings(USE_TZ=True)
class DeprecationAuditTest(TestCase):
    def test_index_together_is_not_reintroduced(self):
        with warnings.catch_warnings(record=True) as captured:
            warnings.simplefilter("always")
            from myapp.models import LegacyRecord  # noqa: F401

            offenders = [
                w for w in captured
                if w.category.__name__.startswith("RemovedInDjango")
            ]
        self.assertEqual(offenders, [], msg=[str(w.message) for w in offenders])
```

**Complex — wrong**

```python  # Django 4.2+
from django.test import TestCase
from django.test.utils import override_settings


@override_settings(USE_TZ=True)
class DeprecationAuditTest(TestCase):
    def test_index_together_is_not_reintroduced(self):
        from myapp.models import LegacyRecord

        self.assertTrue(LegacyRecord._meta.indexes is not None)
```

Why it fails: the test never enables `always` warning capture, so any `RemovedInDjango…Warning` emitted while importing the model is silenced by Python's default filter and the assertion passes with the deprecation still present. Fix: wrap the import in `warnings.catch_warnings` with `simplefilter("always")` and assert zero `RemovedInDjango…` records.

### §4 — Upgrades must be incremental through each feature release using latest patch of each

**Simple — right**

```bash
pip install 'django==5.0.14' && python -Wa manage.py test
pip install 'django==5.1.15' && python -Wa manage.py test
pip install 'django==5.2.17' && python -Wa manage.py test
```

**Simple — wrong** — violates: "Upgrades must be incremental through each feature release (2.0→2.1→2.2, never 2.0→2.2)"

```bash
pip install 'django==5.2.17' && python manage.py test
```

Why it fails: jumping 5.0 straight to 5.2 skips the 5.1 feature release, so 4.2-era removals that land in 5.1 (e.g. `index_together`) and 5.0-era removals never get a dedicated `-Wa` gate; breakage surfaces as a hard failure with no isolating step. Fix: step through 5.0 → 5.1 → 5.2, latest patch of each, clearing `-Wa` warnings at every stop.

**Complex — right**

```python  # Django 5.1+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0012_alter_product")]

    operations = [
        migrations.RenameIndex(
            model_name="product",
            new_name="product_sku_region_idx",
            old_fields=("sku", "region"),
        ),
        migrations.AddIndex(
            model_name="product",
            index=models.Index(fields=["sku", "region"], name="product_sku_region_idx"),
        ),
    ]
```

**Complex — wrong**

```python  # Django 5.1+
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("catalog", "0012_alter_product")]

    operations = [
        migrations.AlterIndexTogether(
            name="product",
            index_together={("sku", "region")},
        ),
    ]
```

Why it fails: `AlterIndexTogether`/`index_together` was removed in 5.1; a team that upgraded 5.0 → 5.2 in one hop never ran the 5.1 step where this operation stops existing, so the migration import fails after deploy instead of at an incremental gate. Fix: upgrade one feature release at a time and convert `index_together` to `models.Index` via `RenameIndex` at the 5.1 stop.
