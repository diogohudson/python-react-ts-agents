# djg-30yr examples — orm-code.md § Signals discipline
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Default stance: NO signals for same-app logic
**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    total = models.DecimalField(max_digits=10, decimal_places=2)
    is_paid = models.BooleanField(default=False)

    def mark_paid(self):
        self.is_paid = True
        self.save(update_fields=['is_paid'])
        record_payment_ledger(self)


def record_payment_ledger(invoice):
    LedgerEntry.objects.create(invoice=invoice, amount=invoice.total)


class LedgerEntry(models.Model):
    invoice = models.ForeignKey(Invoice, on_delete=models.CASCADE, related_name='ledger_entries')
    amount = models.DecimalField(max_digits=10, decimal_places=2)
```

**Simple — wrong** — violates: "If sender and receiver are in code you own, call the function explicitly"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Invoice(models.Model):
    total = models.DecimalField(max_digits=10, decimal_places=2)
    is_paid = models.BooleanField(default=False)


class LedgerEntry(models.Model):
    invoice = models.ForeignKey(Invoice, on_delete=models.CASCADE, related_name='ledger_entries')
    amount = models.DecimalField(max_digits=10, decimal_places=2)


@receiver(post_save, sender=Invoice)
def write_ledger(sender, instance, **kwargs):
    if instance.is_paid:
        LedgerEntry.objects.create(invoice=instance, amount=instance.total)
```
Why it fails: sender and receiver live in the same app you own, so the signal only hides the call site and fires on EVERY `Invoice.save()` (including drafts), duplicating ledger rows. Fix: delete the receiver and call `record_payment_ledger(invoice)` from an explicit `mark_paid()` service method.

**Complex — right**
```python
from django.db import models, transaction


class Order(models.Model):
    status = models.CharField(max_length=20, default='pending')
    warehouse = models.ForeignKey('Warehouse', on_delete=models.PROTECT, related_name='orders')


class Warehouse(models.Model):
    name = models.CharField(max_length=120)


class OrderQuerySet(models.QuerySet):
    def pending_for_warehouse(self, warehouse_id):
        return self.filter(status='pending', warehouse_id=warehouse_id)


class FulfillmentService:
    @staticmethod
    def fulfill(order):
        with transaction.atomic():
            order.status = 'fulfilled'
            order.save(update_fields=['status'])
            ShipmentLog.objects.create(order=order)
            transaction.on_commit(lambda: enqueue_carrier_notification(order.pk))


class ShipmentLog(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name='shipment_logs')


def enqueue_carrier_notification(order_id):
    notify_carrier.delay(order_id)
```

**Complex — wrong**
```python
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Order(models.Model):
    status = models.CharField(max_length=20, default='pending')
    warehouse = models.ForeignKey('Warehouse', on_delete=models.PROTECT, related_name='orders')


class Warehouse(models.Model):
    name = models.CharField(max_length=120)


class ShipmentLog(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name='shipment_logs')


class FulfillmentService:
    @staticmethod
    def fulfill(order):
        with transaction.atomic():
            order.status = 'fulfilled'
            order.save(update_fields=['status'])


@receiver(post_save, sender=Order)
def on_order_saved(sender, instance, **kwargs):
    if instance.status == 'fulfilled':
        ShipmentLog.objects.create(order=instance)
        notify_carrier.delay(instance.pk)
```
Why it fails: the fulfillment workflow and its logging/notification live in the same app, so routing them through `post_save` means every unrelated `Order.save()` (status changes, admin edits) re-evaluates the branch, and the receiver hides the workflow from readers of `FulfillmentService`. Fix: move the log write and the `on_commit` enqueue into the service method and drop the receiver.

### §2 — Signal receivers run SYNCHRONOUSLY inside caller's save()
**Simple — right**
```python
from django.db import models


class Profile(models.Model):
    user_id = models.IntegerField()
    display_name = models.CharField(max_length=120)

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        SearchIndexRow.objects.update_or_create(
            profile_id=self.pk,
            defaults={'name': self.display_name},
        )


class SearchIndexRow(models.Model):
    profile_id = models.IntegerField(unique=True)
    name = models.CharField(max_length=120)
```

**Simple — wrong** — violates: "a receiver that does 3 queries turns every save() into 4 queries"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Profile(models.Model):
    user_id = models.IntegerField()
    display_name = models.CharField(max_length=120)


class SearchIndexRow(models.Model):
    profile_id = models.IntegerField(unique=True)
    name = models.CharField(max_length=120)


@receiver(post_save, sender=Profile)
def reindex_profile(sender, instance, **kwargs):
    SearchIndexRow.objects.filter(profile_id=instance.pk).delete()
    row = SearchIndexRow(profile_id=instance.pk, name=instance.display_name)
    row.save()
    AuditRow.objects.create(profile_id=instance.pk)
```
Why it fails: the receiver runs synchronously inside `Profile.save()` and issues three extra queries (delete, insert, audit insert), so one save costs four queries and a loop of N saves costs 4N — an unaudited hot-path tax. Fix: collapse to a single `update_or_create` inside an overridden `save()` and defer auditing.

**Complex — right**
```python
from django.db import models


class Subscription(models.Model):
    plan = models.CharField(max_length=40)
    seats = models.IntegerField()


class SubscriptionQuerySet(models.QuerySet):
    def active(self):
        return self.filter(plan__in=['pro', 'enterprise'])


class BillingService:
    @staticmethod
    def change_plan(subscription, plan, seats):
        subscription.plan = plan
        subscription.seats = seats
        subscription.save(update_fields=['plan', 'seats'])
        UsageSnapshot.objects.create(
            subscription=subscription,
            seats=seats,
        )


class UsageSnapshot(models.Model):
    subscription = models.ForeignKey(Subscription, on_delete=models.CASCADE, related_name='usage_snapshots')
    seats = models.IntegerField()
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Subscription(models.Model):
    plan = models.CharField(max_length=40)
    seats = models.IntegerField()


class UsageSnapshot(models.Model):
    subscription = models.ForeignKey(Subscription, on_delete=models.CASCADE, related_name='usage_snapshots')
    seats = models.IntegerField()


class Tier(models.Model):
    subscription = models.OneToOneField(Subscription, on_delete=models.CASCADE, related_name='tier')
    label = models.CharField(max_length=40)


@receiver(post_save, sender=Subscription)
def snapshot_usage(sender, instance, **kwargs):
    tier = Tier.objects.get(subscription=instance)
    UsageSnapshot.objects.create(subscription=instance, seats=instance.seats)
    UsageSnapshot.objects.filter(subscription=instance).count()
    instance.tier.label = 'synced'
```
Why it fails: the receiver fires inside the caller's transaction and does a `Tier.get`, an insert, a count, and a related traversal — four extra queries per save that no `assertNumQueries` around the service ever accounts for. Fix: compute the snapshot in `BillingService.change_plan` where the query cost is visible and testable.

### §3 — Signals silently don't run for bulk paths
**Simple — right**
```python
from django.db import models, transaction


class Tag(models.Model):
    name = models.CharField(max_length=60)
    slug = models.SlugField(unique=True)


def create_tags(names):
    tags = [Tag(name=name, slug=name.lower().replace(' ', '-')) for name in names]
    with transaction.atomic():
        created = Tag.objects.bulk_create(tags, batch_size=500)
        rebuild_tag_search_index([t.slug for t in created])
    return created


def rebuild_tag_search_index(slugs):
    for slug in slugs:
        TagIndex.objects.update_or_create(slug=slug)


class TagIndex(models.Model):
    slug = models.SlugField(unique=True)
```

**Simple — wrong** — violates: "Signals-based logic silently does not run for bulk paths: bulk_create"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Tag(models.Model):
    name = models.CharField(max_length=60)
    slug = models.SlugField(unique=True)


class TagIndex(models.Model):
    slug = models.SlugField(unique=True)


@receiver(post_save, sender=Tag)
def index_tag(sender, instance, **kwargs):
    TagIndex.objects.update_or_create(slug=instance.slug)


def create_tags(names):
    tags = [Tag(name=name, slug=name.lower().replace(' ', '-')) for name in names]
    return Tag.objects.bulk_create(tags, batch_size=500)
```
Why it fails: `bulk_create` does not call `save()` and does not fire `post_save`, so the index-maintaining receiver never runs for bulk-created tags and the `TagIndex` invariant is silently broken. Fix: call the index builder explicitly after the bulk write (or enforce it with a DB trigger/constraint).

**Complex — right**
```python
from django.db import models, transaction


class Account(models.Model):
    balance = models.IntegerField(default=0)
    is_flagged = models.BooleanField(default=False)


class AccountQuerySet(models.QuerySet):
    def overdrawn(self):
        return self.filter(balance__lt=0)


class ComplianceService:
    @staticmethod
    def flag_overdrawn():
        with transaction.atomic():
            overdrawn = list(Account.objects.overdrawn().values_list('pk', flat=True))
            Account.objects.filter(pk__in=overdrawn).update(is_flagged=True)
            AuditEvent.objects.bulk_create(
                [AuditEvent(account_id=pk, kind='overdrawn') for pk in overdrawn],
                batch_size=500,
            )


class AuditEvent(models.Model):
    account_id = models.IntegerField()
    kind = models.CharField(max_length=40)
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.signals import pre_save
from django.dispatch import receiver


class Account(models.Model):
    balance = models.IntegerField(default=0)
    is_flagged = models.BooleanField(default=False)


class AuditEvent(models.Model):
    account_id = models.IntegerField()
    kind = models.CharField(max_length=40)


@receiver(pre_save, sender=Account)
def flag_and_audit(sender, instance, **kwargs):
    if instance.balance < 0:
        instance.is_flagged = True
        AuditEvent.objects.create(account_id=instance.pk, kind='overdrawn')


class ComplianceService:
    @staticmethod
    def flag_overdrawn():
        Account.objects.filter(balance__lt=0).update(is_flagged=True)
```
Why it fails: the flag-and-audit invariant is maintained only in a `pre_save` receiver, but `ComplianceService.flag_overdrawn` uses `QuerySet.update()`, which bypasses `save()` entirely — no row gets flagged through the receiver and no `AuditEvent` is written. Fix: perform the flag and audit-event writes explicitly in the service alongside the bulk `update()`.

### §4 — A receiver that raises inside atomic block poisons the transaction
**Simple — right**
```python
from django.db import models, transaction


class Comment(models.Model):
    body = models.TextField()

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        transaction.on_commit(lambda: push_moderation_webhook(self.pk))


def push_moderation_webhook(comment_id):
    try:
        _post_to_moderator(comment_id)
    except ConnectionError:
        pass


def _post_to_moderator(comment_id):
    ...
```

**Simple — wrong** — violates: "Receivers must not raise for non-fatal conditions"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Comment(models.Model):
    body = models.TextField()


@receiver(post_save, sender=Comment)
def moderate(sender, instance, **kwargs):
    response = _post_to_moderator(instance.pk)
    if response.status_code != 200:
        raise RuntimeError('moderation service rejected')


def _post_to_moderator(comment_id):
    ...
```
Why it fails: the receiver runs inside the caller's `atomic` block, and raising for a non-fatal moderation hiccup marks the transaction for rollback so any further query raises `TransactionManagementError`. Fix: never raise for non-fatal conditions in a receiver, and move the external call into a `transaction.on_commit` handler.

**Complex — right**
```python
from functools import partial
from django.db import models, transaction


class Document(models.Model):
    title = models.CharField(max_length=200)
    version = models.IntegerField(default=1)


class DocumentQuerySet(models.QuerySet):
    def published(self):
        return self.filter(version__gte=1)


class PublishService:
    @staticmethod
    def publish(document):
        with transaction.atomic():
            document.version += 1
            document.save(update_fields=['version'])
            Revision.objects.create(document=document, number=document.version)
            transaction.on_commit(partial(reindex_document, document.pk))


class Revision(models.Model):
    document = models.ForeignKey(Document, on_delete=models.CASCADE, related_name='revisions')
    number = models.IntegerField()


def reindex_document(document_id):
    try:
        _search_upsert(document_id)
    except TimeoutError:
        _schedule_retry(document_id)


def _search_upsert(document_id):
    ...


def _schedule_retry(document_id):
    ...
```

**Complex — wrong**
```python
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Document(models.Model):
    title = models.CharField(max_length=200)
    version = models.IntegerField(default=1)


class Revision(models.Model):
    document = models.ForeignKey(Document, on_delete=models.CASCADE, related_name='revisions')
    number = models.IntegerField()


@receiver(post_save, sender=Document)
def reindex(sender, instance, **kwargs):
    if not _search_upsert(instance.pk):
        raise RuntimeError('search index refused document')


class PublishService:
    @staticmethod
    def publish(document):
        with transaction.atomic():
            document.version += 1
            document.save(update_fields=['version'])
            Revision.objects.create(document=document, number=document.version)


def _search_upsert(document_id):
    ...
```
Why it fails: `_search_upsert` runs synchronously in the receiver inside the still-open `atomic` block, and raising on a transient index refusal poisons the transaction so the following `Revision.objects.create` in the same block raises `TransactionManagementError` and the whole publish rolls back. Fix: defer the index call to `transaction.on_commit` and handle transient failures without raising.

### §5 — post_save receivers calling instance.save() re-fire post_save
**Simple — right**
```python
from django.db import models


class Article(models.Model):
    title = models.CharField(max_length=200)
    slug = models.SlugField(blank=True)

    def save(self, *args, **kwargs):
        if not self.slug:
            self.slug = self.title.lower().replace(' ', '-')
        super().save(*args, **kwargs)
```

**Simple — wrong** — violates: "post_save receivers that call instance.save() re-fire post_save"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Article(models.Model):
    title = models.CharField(max_length=200)
    slug = models.SlugField(blank=True)


@receiver(post_save, sender=Article)
def set_slug(sender, instance, **kwargs):
    if not instance.slug:
        instance.slug = instance.title.lower().replace(' ', '-')
        instance.save()
```
Why it fails: the receiver's `instance.save()` fires `post_save` again; the guard re-checks `slug`, which is now set, so it stops — but the pattern writes the row twice and one forgotten guard makes it infinite recursion. Fix: derive the slug in an overridden `save()` before `super().save()`, so there is no second save at all.

**Complex — right**
```python
from django.db import models


class Ticket(models.Model):
    priority = models.IntegerField(default=0)
    escalated = models.BooleanField(default=False)
    sla_breaches = models.IntegerField(default=0)

    def record_breach(self):
        self.sla_breaches += 1
        if self.sla_breaches >= 3 and not self.escalated:
            self.escalated = True
        self.save(update_fields=['sla_breaches', 'escalated'])


class TicketQuerySet(models.QuerySet):
    def escalated(self):
        return self.filter(escalated=True)
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Ticket(models.Model):
    priority = models.IntegerField(default=0)
    escalated = models.BooleanField(default=False)
    sla_breaches = models.IntegerField(default=0)


@receiver(post_save, sender=Ticket)
def escalate(sender, instance, **kwargs):
    if instance.sla_breaches >= 3 and not instance.escalated:
        instance.escalated = True
        instance.save()
```
Why it fails: the receiver saves the instance inside `post_save`, which re-enters `escalate`; the second pass sees `escalated=True` and stops, but each real breach writes two rows, and any change that leaves the escalation condition true recurses without bound. Fix: fold the escalation decision into a `record_breach()` method that saves once, or if a signal is unavoidable guard the resave with an `update_fields` check on the disconnected field.

### §6 — Always connect with dispatch_uid to prevent duplicate registration
**Simple — right**
```python
from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver


class MediaAsset(models.Model):
    storage_key = models.CharField(max_length=255)


@receiver(post_delete, sender=MediaAsset, dispatch_uid='media.purge_storage')
def purge_storage(sender, instance, **kwargs):
    delete_from_object_store(instance.storage_key)


def delete_from_object_store(key):
    ...
```

**Simple — wrong** — violates: "Always connect with dispatch_uid to prevent duplicate registration on double import"
```python
from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver


class MediaAsset(models.Model):
    storage_key = models.CharField(max_length=255)


@receiver(post_delete, sender=MediaAsset)
def purge_storage(sender, instance, **kwargs):
    delete_from_object_store(instance.storage_key)


def delete_from_object_store(key):
    ...
```
Why it fails: without `dispatch_uid`, a double import of the module (a common occurrence with `models.py` vs an `apps.py` re-import) registers the receiver twice, so the object-store delete runs twice per `MediaAsset` deletion. Fix: pass `dispatch_uid='media.purge_storage'` so re-registration is idempotent.

**Complex — right**
```python
from django.apps import AppConfig
from django.db import models
from django.db.models.signals import post_save


class Membership(models.Model):
    is_active = models.BooleanField(default=True)
    team_id = models.IntegerField()


def sync_seat_count(sender, instance, **kwargs):
    Team.objects.filter(pk=instance.team_id).update(
        seat_count=Membership.objects.filter(team_id=instance.team_id, is_active=True).count()
    )


class Team(models.Model):
    seat_count = models.IntegerField(default=0)


class TeamsConfig(AppConfig):
    name = 'teams'

    def ready(self):
        post_save.connect(
            sync_seat_count,
            sender=Membership,
            dispatch_uid='teams.sync_seat_count',
        )
```

**Complex — wrong**
```python
from django.apps import AppConfig
from django.db import models
from django.db.models.signals import post_save


class Membership(models.Model):
    is_active = models.BooleanField(default=True)
    team_id = models.IntegerField()


def sync_seat_count(sender, instance, **kwargs):
    Team.objects.filter(pk=instance.team_id).update(
        seat_count=Membership.objects.filter(team_id=instance.team_id, is_active=True).count()
    )


class Team(models.Model):
    seat_count = models.IntegerField(default=0)


class TeamsConfig(AppConfig):
    name = 'teams'

    def ready(self):
        post_save.connect(sync_seat_count, sender=Membership)
```
Why it fails: `AppConfig.ready` can execute more than once across import paths, and `connect` without `dispatch_uid` registers `sync_seat_count` twice, so every membership save runs the seat-count recompute twice per save. Fix: pass `dispatch_uid='teams.sync_seat_count'` to `connect`.

### §7 — Signals fire per instance; management command saving 10k rows
**Simple — right**
```python
from django.db import models


class Reading(models.Model):
    sensor_id = models.IntegerField()
    value = models.FloatField()
    normalized = models.FloatField(null=True)


def backfill_normalized(readings):
    for reading in readings:
        reading.normalized = reading.value / 100.0
    Reading.objects.bulk_update(readings, ['normalized'], batch_size=1000)
```

**Simple — wrong** — violates: "a management command saving 10k rows runs the receiver 10k times"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Reading(models.Model):
    sensor_id = models.IntegerField()
    value = models.FloatField()
    normalized = models.FloatField(null=True)


class Sensor(models.Model):
    label = models.CharField(max_length=80)


@receiver(post_save, sender=Reading)
def touch_sensor(sender, instance, **kwargs):
    Sensor.objects.filter(pk=instance.sensor_id).update(last_reading=instance.value)


def backfill_normalized(readings):
    for reading in readings:
        reading.normalized = reading.value / 100.0
        reading.save(update_fields=['normalized'])
```
Why it fails: the loop saves each of 10k rows individually, and the `post_save` receiver fires per instance — 10k extra `Sensor.update` queries injected into the backfill. Fix: set the field in a loop then `bulk_update` once, which does not fire signals, and touch sensors in one aggregate query.

**Complex — right**
```python
from django.db import models


class Order(models.Model):
    customer = models.ForeignKey('Customer', on_delete=models.CASCADE, related_name='orders')
    total = models.DecimalField(max_digits=10, decimal_places=2)


class Customer(models.Model):
    name = models.CharField(max_length=120)
    lifetime_value = models.DecimalField(max_digits=12, decimal_places=2, default=0)


class OrderImporter:
    @staticmethod
    def import_batch(rows):
        orders = [Order(customer_id=r['customer_id'], total=r['total']) for r in rows]
        Order.objects.bulk_create(orders, batch_size=1000)
        customer_ids = {r['customer_id'] for r in rows}
        for customer in Customer.objects.filter(pk__in=customer_ids):
            OrderImporter._recompute_ltv(customer)

    @staticmethod
    def _recompute_ltv(customer):
        from django.db.models import Sum
        total = customer.orders.aggregate(s=Sum('total'))['s'] or 0
        Customer.objects.filter(pk=customer.pk).update(lifetime_value=total)
```

**Complex — wrong**
```python
from django.db import models
from django.db.models import Sum
from django.db.models.signals import post_save
from django.dispatch import receiver


class Order(models.Model):
    customer = models.ForeignKey('Customer', on_delete=models.CASCADE, related_name='orders')
    total = models.DecimalField(max_digits=10, decimal_places=2)


class Customer(models.Model):
    name = models.CharField(max_length=120)
    lifetime_value = models.DecimalField(max_digits=12, decimal_places=2, default=0)


@receiver(post_save, sender=Order)
def recompute_ltv(sender, instance, **kwargs):
    total = instance.customer.orders.aggregate(s=Sum('total'))['s'] or 0
    Customer.objects.filter(pk=instance.customer_id).update(lifetime_value=total)


class OrderImporter:
    @staticmethod
    def import_batch(rows):
        for r in rows:
            Order.objects.create(customer_id=r['customer_id'], total=r['total'])
```
Why it fails: the importer creates orders one at a time, firing `recompute_ltv` per instance; the receiver also traverses `instance.customer.orders` (a fresh FK fetch plus an aggregate) so a 10k-row import runs the receiver 10k times, each injecting an N+1 through the `customer` relation. Fix: `bulk_create` the orders (no signals fire) and recompute each affected customer's lifetime value once over the distinct customer set.
