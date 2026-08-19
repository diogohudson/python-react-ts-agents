# djg-30yr examples — djg-30yr.md § Architecture

Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Boundary rule: app dependencies point one direction
**Simple — right**
```python
# inventory/apps.py declares the dependency explicitly; ordering is a hard error
from django.apps import AppConfig


class InventoryConfig(AppConfig):
    name = "inventory"
    # inventory may depend on catalog, never the reverse

# inventory/views.py imports across the single direction
from catalog.models import Product


def recent_shipments(request, product_id):
    product = Product.objects.only("name").get(pk=product_id)
    return {"product": product.name}
```
**Simple — wrong** — violates: "app dependencies point one direction"
```python
# catalog/views.py
from inventory.models import Warehouse  # catalog pulls inventory back in -> cycle

# inventory/models.py
from catalog.models import Product  # and inventory pulls catalog forward


class Warehouse(models.Model):
    name = models.CharField(max_length=64)


class Product(models.Model):
    name = models.CharField(max_length=128)
```
Why it fails: import resolution works only because Python permits deferred model imports, but the load-time graph has catalog -> inventory -> catalog, so the app fails with AppRegistryNotReady at import time depending on ordering, and the two apps can no longer be deployed or tested independently. Fix: pick one owner; put the cross-app relation on the lower app and have the higher app import that, never the reverse.

**Complex — right**
```python
# catalog owns Product; inventory depends on catalog only.
# inventory/models.py imports catalog for its one cross-app FK.
from django.conf import settings
from django.db import models


class Warehouse(models.Model):
    name = models.CharField(max_length=64)
    primary_supplier = models.ForeignKey(
        "catalog.Product",
        on_delete=models.PROTECT,
        related_name="+",
    )


class ShipmentLine(models.Model):
    warehouse = models.ForeignKey("self", on_delete=models.CASCADE, related_name="lines")
    quantity = models.PositiveIntegerField()
    unit_cost = models.DecimalField(max_digits=9, decimal_places=2)
```
```python
# inventory/migrations/0004_add_shipment_lines.py — dependency points only at catalog
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [
        ("inventory", "0003_warehouse_supplier"),
        ("catalog", "0012_product_supplier_code"),
    ]

    operations = [
        migrations.AddField(
            model_name="shipmentline",
            name="warehouse",
            field=models.ForeignKey(
                to="inventory.warehouse", on_delete=models.CASCADE, related_name="lines"
            ),
        ),
    ]
```
**Complex — wrong** — violates: "an inter-app cycle is a blocking defect"
```python
# catalog/models.py imports inventory for reverse FK lookups (avoids the cycle only accidentally)
from inventory.models import Warehouse


class Product(models.Model):
    name = models.CharField(max_length=128)
    preferred_warehouse = models.ForeignKey(
        "inventory.Warehouse", on_delete=models.SET_NULL, null=True, related_name="products"
    )


# inventory/models.py imports catalog for the forward side
from catalog.models import Product


class Warehouse(models.Model):
    name = models.CharField(max_length=64)
```
Why it fails: catalog depends on inventory and inventory depends on catalog, forming a two-node import cycle; the second app's model class body executes while the first's is only partially loaded, throwing FieldDoesNotExist or AppRegistryNotReady on a fresh project. Fix: import the FK target with a string app label everywhere (`"inventory.Warehouse"`), keep runtime imports one-directional, and add the cross-app field only on the app that owns the dependency arrow.

### §2 — Layering rule: ORM query logic lives in managers/querysets
**Simple — right**
```python
# order logic lives on the model manager, not in the view
from django.db import models
from django.utils import timezone


class Order(models.Model):
    placed_at = models.DateTimeField()
    status = models.CharField(max_length=16)


class OrderQuerySet(models.QuerySet):
    def fulfilled_in_last_30_days(self):
        cutoff = timezone.now() - timezone.timedelta(days=30)
        return self.filter(placed_at__gte=cutoff, status="fulfilled")


class OrderManager(models.Manager):
    def get_queryset(self):
        return OrderQuerySet(self.model, using=self._db)
```
```python
# views.py — thin, delegates composition to the queryset
from django.http import JsonResponse
from orders.models import Order


def fulfilled_recent(request):
    orders = Order.objects.fulfilled_in_last_30_days().values("id", "placed_at")
    return JsonResponse(list(orders), safe=False)
```
**Simple — wrong** — violates: "Business rules never live in serializers"
```python
# serializers.py — date arithmetic and filtering live in the serializer
from rest_framework import serializers
from django.utils import timezone

from orders.models import Order


class RecentOrderSerializer(serializers.ModelSerializer):
    is_recent = serializers.SerializerMethodField()

    def get_is_recent(self, obj):
        cutoff = timezone.now() - timezone.timedelta(days=30)
        return obj.placed_at >= cutoff and obj.status == "fulfilled"

    class Meta:
        model = Order
        fields = ["id", "placed_at", "is_recent"]
```
Why it fails: the serialization layer executes business rules (recency threshold, status membership) that every other caller — views, celery tasks, admin, scripts — must duplicate or miss, and the query still returns all rows and filters after fetch. Fix: move the predicate into an `OrderQuerySet` method and have the view/serializer consume the already-filtered queryset.

**Complex — right**
```python
# invoices/models.py — query logic on the manager with reusable, indexed filters
from django.db import models
from django.utils import timezone


class Invoice(models.Model):
    account_id = models.PositiveBigIntegerField(db_index=True)
    period_end = models.DateField(db_index=True)
    status = models.CharField(max_length=16, db_index=True)
    total = models.DecimalField(max_digits=12, decimal_places=2)


class InvoiceQuerySet(models.QuerySet):
    def for_account(self, account_id):
        return self.filter(account_id=account_id)

    def open_before(self, when):
        return self.filter(period_end__lt=when, status__in=("draft", "sent"))


class InvoiceManager(models.Manager):
    def get_queryset(self):
        return InvoiceQuerySet(self.model, using=self._db)
```
```python
# invoices/views.py reuses the composite; no re-implementation of the filter
from django.http import JsonResponse
from django.utils import timezone
from invoices.models import Invoice


def open_totals(request, account_id):
    qs = Invoice.objects.for_account(account_id).open_before(timezone.now().date())
    total = qs.aggregate(models.Sum("total"))["total__sum"] or 0
    return JsonResponse({"total": total})
```
**Complex — wrong** — violates: "Views stay thin"
```python
# invoices/views.py — the view hand-builds the filter and the aggregation
from datetime import date
from decimal import Decimal

from django.http import JsonResponse
from django.db.models import Sum
from invoices.models import Invoice


def open_totals(request, account_id):
    rows = Invoice.objects.raw(
        "SELECT * FROM invoices_invoice "
        "WHERE account_id = %s AND status IN ('draft','sent') "
        "AND period_end < %s",
        [account_id, date.today()],
    )
    total = sum((r.total for r in rows), Decimal("0"))
    return JsonResponse({"total": total})
```
Why it fails: business rules (which statuses count as "open", the cutoff date) are embedded in the view where they cannot be reused and are not covered by model tests, and the orphaned `Sum` import plus raw SQL foot-gun duplicate manager logic. Fix: delete the raw query and the view body in favor of `Invoice.objects.for_account(account_id).open_before(date.today()).aggregate(Sum("total"))`.

### §3 — Zero-downtime rule: every change evaluated old/new code simultaneously
**Simple — right**
```python
# Step 1: EXPAND. Ship the nullable column along this release.
from django.db import migrations


def temp_assign(apps, schema_editor):
    Customer = apps.get_model("customers", "Customer")
    Customer.objects.filter(channel="").update(channel="manual")


class Migration(migrations.Migration):
    dependencies = [
        ("customers", "0010_previous"),
    ]

    operations = [
        migrations.AddField(
            model_name="customer",
            name="channel",
            field=models.CharField(max_length=16, null=True, blank=True),
        ),
        migrations.RunPython(temp_assign, reverse_code=migrations.RunPython.noop),
    ]
```
```python
# Step 2: CONTRACT. Backfill completes in its own release while readers still tolerate NULL.
from django.db import models


def backfill_channel(apps, schema_editor):
    Customer = apps.get_model("customers", "Customer")
    Customer.objects.filter(channel__isnull=True).update(channel="manual")


class Migration(migrations.Migration):
    dependencies = [("customers", "0011_add_channel_nullable")]

    operations = [
        migrations.RunPython(
            code=backfill_channel,
            reverse_code=migrations.RunPython.noop,
        ),
    ]
```
**Simple — wrong** — violates: "no drop in the same release that stops reading"
```python
# One release removes the column and the reader that stops covering it.
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("customers", "0010_previous")]

    operations = [
        migrations.RemoveField(model_name="customer", name="legacy_code"),
    ]
```
```python
# Same release: old worker still reads legacy_code on every login.
class CustomerQuerySet(models.QuerySet):
    def with_legacy(self):
        return self.values("id", "legacy_code")  # FK exists at deploy start
```
Why it fails: between the code deploy and the migration, an old worker instance (already running) executes `values("legacy_code")` while the schema no longer has the column, raising `ProgrammingError: column "legacy_code" does not exist` on a live request. Fix: never drop a column in the same release a reader still references it; remove the read first, ship that, then drop the column in a later release.

**Complex — right**
```python
# invoices/migrations/0015 ... 0017 — expand-contract split across three releases.
from django.db import migrations


# R1: add a parallel column, dual-write, keep old reader serving reads.
class Migration(migrations.Migration):
    dependencies = [("invoices", "0014_previous")]
    operations = [
        migrations.AddField(
            model_name="invoice",
            name="amount_cents_new",
            field=models.BigIntegerField(null=True, blank=True),
        ),
    ]


# R2: backfill amount_cents_new from amount_cents; dual-write flipped to new.
class Migration(migrations.Migration):
    dependencies = [("invoices", "0015_add_new_column")]
    operations = [
        migrations.RunPython(
            lambda apps, _: apps.get_model("invoices", "Invoice").objects.update(
                amount_cents_new=models.F("amount_cents")
            ),
            reverse_code=migrations.RunPython.noop,
        ),
    ]


# R3: old column dropped only after no reader touches it.
class Migration(migrations.Migration):
    dependencies = [("invoices", "0016_backfill_new_column")]
    operations = [
        migrations.RemoveField(model_name="invoice", name="amount_cents"),
    ]
```
**Complex — wrong** — violates: "backward-compatible Celery task signatures"
```python
# R1 ships a task whose producer and consumer change in the same release, on_commit intact.
# A queued job from an old worker arrives with the OLD two-arg signature.
@shared_task(name="invoices.compute_totals", bind=True, max_retries=5)
def compute_totals(self, invoice_id):
    invoice = Invoice.objects.get(pk=invoice_id)
    invoice.total = sum(line.amount for line in invoice.lines.all())
    invoice.save()
```
```python
# R1 also changed producers to send one positional arg instead of invoice_id.
class Invoice(models.Model):
    ...

    def enqueue_compute(self):
        transaction.on_commit(lambda: compute_totals.delay(self.lines.count()))
```
Why it fails: jobs already on the broker were enqueued with the old argument shape; when the new consumer runs them it passes the wrong positional into `compute_totals`, either raising `TypeError` or, if the extra/lost arg is tolerated, computing against the wrong invoice — the task signature is not backward compatible across the deploy window. Fix: keep the producer/consumer signature identical across the release (same arg count and types), and only change it after the broker has drained old messages.

### §4 — Side-effect architecture: Celery tasks idempotent, on_commit, take IDs
**Simple — right**
```python
# Task takes an ID, is idempotent, and updates via the ORM guarded by a status check.
from celery import shared_task
from django.db.models import F


@shared_task(bind=True, max_retries=5, default_retry_delay=60)
def settle_invoice(self, invoice_id):
    from invoices.models import Invoice

    updated = Invoice.objects.filter(pk=invoice_id, status="open").update(
        status="settled", settled_amount=F("amount")
    )
    if updated == 0:
        return  # already settled or missing: idempotent no-op
```
```python
# Enqueued only after commit, taking the ID string so it survives serialization.
from django.db import transaction
from invoices.tasks import settle_invoice


def close_invoice(invoice_id):
    transaction.on_commit(lambda: settle_invoice.delay(invoice_id))
```
**Simple — wrong** — violates: "take IDs not objects"
```python
from celery import shared_task


@shared_task(bind=True, max_retries=3)
def settle_invoice(self, invoice):
    # serialized form of the live object snapshot is stale by run time
    invoice.status = "settled"
    invoice.save()
```
```python
# Enqueued before commit with the object, not the ID.
from invoices.models import Invoice
from invoices.tasks import settle_invoice


def close_invoice(invoice_id):
    invoice = Invoice.objects.get(pk=invoice_id)
    settle_invoice.delay(invoice)  # runs before the surrounding commit, and carries an object
```
Why it fails: the task receives a serialized snapshot of an ORM object (bloated, stale, and with related-object locks lifted), and the enqueue happens before the surrounding transaction commits, so the worker can run against a state that is rolled back or absent — the update is neither idempotent nor on_commit-safe. Fix: enqueue via `transaction.on_commit(lambda: settle_invoice.delay(invoice_id))` and have the task accept the integer ID, looking the object up inside the task.

**Complex — right**
```python
# billing/tasks.py — idempotent by unique constraint + status guard, IDs only.
from celery import shared_task
from django.db import transaction
from django.db.models import F


@shared_task(bind=True, max_retries=6, default_retry_delay=30, autoretry_for=(Exception,))
def charge_invoice(self, invoice_id):
    from billing.models import Charge
    from billing.services import gateway  # side effects isolated in a service

    updated = Charge.objects.filter(
        invoice_id=invoice_id, state="pending"
    ).update(state="authorizing")
    if updated == 0:
        return  # another run already authorized: idempotent
    gateway.authorize(Charge.objects.get(invoice_id=invoice_id, state="authorizing"))
    Charge.objects.filter(invoice_id=invoice_id, state="authorizing").update(
        state="captured", captured_amount=F("amount")
    )


def enqueue_charge(invoice_id):
    transaction.on_commit(lambda: charge_invoice.delay(invoice_id))
```
**Complex — wrong** — violates: "take IDs not objects" and "carry explicit retry/backoff policies"
```python
# billing/tasks.py — passes objects, no retry policy, no status guard.
@shared_task()
def charge_invoice(invoice):
    from billing.services import gateway

    if invoice.state == "captured":
        return
    gateway.authorize(invoice)  # receives a stale ORM snapshot
    invoice.state = "captured"
    invoice.save()  # last-writer-wins overwrites any concurrent change
```
```python
# billing/views.py — enqueues pre-commit with a live object.
from billing.models import Invoice
from billing.tasks import charge_invoice


def charge(request, invoice_id):
    invoice = Invoice.objects.get(pk=invoice_id)
    charge_invoice.delay(invoice)
    invoice.state = "pending"
    invoice.save()  # worker can run before this commits -> races with save()
```
Why it fails: without `on_commit`, `@shared_task`'s `max_retries`/`autoretry_for`, or a status guard, the worker runs from a BOF that is not yet committed and mutates a passed-in object snapshot, so retries double-charge and no retry/backoff exists when the gateway is down. Fix: enqueue IDs only inside `transaction.on_commit`, guard the transition with an atomic `filter(state=...).update(state=...)` state check, and declare `max_retries`/`default_retry_delay`/`autoretry_for` on the task so transient failures back off instead of halting.
