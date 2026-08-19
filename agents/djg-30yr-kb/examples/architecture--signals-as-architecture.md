# djg-30yr examples — architecture.md § Signals as architecture
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Signals are for decoupled cross-cutting concerns across app boundaries

**Simple — right**
```python
from django.db.models.signals import post_save
from django.dispatch import receiver
from django.contrib.auth import get_user_model


@receiver(post_save, sender=get_user_model(), dispatch_uid="audit_user_write")
def record_user_audit(sender, instance, created, **kwargs):
    from auditlog.utils import write_entry
    write_entry(model="user", pk=instance.pk, action="created" if created else "updated")
```

**Simple — wrong** — violates: "NEVER for core business logic in your own module"
```python
from django.db.models.signals import post_save
from django.dispatch import receiver
from django.db import models


class Invoice(models.Model):
    total = models.DecimalField(max_digits=12, decimal_places=2)
    balance = models.DecimalField(max_digits=12, decimal_places=2)


@receiver(post_save, sender=Invoice)
def charge_customer_on_invoice(sender, instance, created, **kwargs):
    if created:
        from billing.gateway import charge
        charge(amount=instance.total)
        instance.balance = 0
        instance.save(update_fields=["balance"])
```

Why it fails: charging is core billing logic living in the same module — reading `invoice_create` tells you nothing about the charge, and the flow is untraceable. Fix: call `charge()` from the `invoice_create` service, delete the receiver.

**Complex — right**
```python
from django.apps import AppConfig
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Subscription(models.Model):
    account_id = models.IntegerField()
    status = models.CharField(max_length=20)


class SubscriptionQuerySet(models.QuerySet):
    def active(self):
        return self.filter(status="active")


class Subscription(models.Model):  # noqa: F811 (illustrative single-file layout)
    account_id = models.IntegerField()
    status = models.CharField(max_length=20)
    objects = SubscriptionQuerySet.as_manager()


def subscription_activate(*, subscription_id: int) -> None:
    with transaction.atomic():
        sub = Subscription.objects.select_for_update().get(pk=subscription_id)
        sub.status = "active"
        sub.save(update_fields=["status"])


class BillingConfig(AppConfig):
    name = "billing"

    def ready(self):
        from search.indexing import reindex_account

        @receiver(post_save, sender=Subscription, dispatch_uid="reindex_on_subscription")
        def _reindex(sender, instance, **kwargs):
            transaction.on_commit(lambda: reindex_account.delay(instance.account_id))
```

**Complex — wrong**
```python
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Subscription(models.Model):
    account_id = models.IntegerField()
    status = models.CharField(max_length=20)


class SubscriptionQuerySet(models.QuerySet):
    def active(self):
        return self.filter(status="active")


def subscription_activate(*, subscription_id: int) -> None:
    with transaction.atomic():
        sub = Subscription.objects.get(pk=subscription_id)
        sub.status = "active"
        sub.save(update_fields=["status"])


@receiver(post_save, sender=Subscription)
def prorate_and_invoice(sender, instance, **kwargs):
    if instance.status == "active":
        from billing.services import invoice_create
        invoice_create(account_id=instance.account_id, amount=proration(instance))
```

Why it fails: proration+invoicing is the module's own core write path, hidden behind a `post_save` in the same app; `subscription_activate` reads as a status flip but silently bills. Fix: put the invoice call inside `subscription_activate` after the save, remove the receiver.

### §2 — A signal receiver must be registered in AppConfig.ready() with dispatch_uid

**Simple — right**
```python
from django.apps import AppConfig
from django.db.models.signals import post_save
from django.dispatch import receiver


class NotificationsConfig(AppConfig):
    name = "notifications"

    def ready(self):
        from django.contrib.auth import get_user_model

        @receiver(post_save, sender=get_user_model(), dispatch_uid="welcome_on_user_create")
        def _welcome(sender, instance, created, **kwargs):
            if created:
                from django.db import transaction
                from notifications.tasks import send_welcome
                transaction.on_commit(lambda: send_welcome.delay(instance.pk))
```

**Simple — wrong** — violates: "registered in `AppConfig.ready()` with `dispatch_uid`"
```python
from django.db.models.signals import post_save
from django.dispatch import receiver
from django.contrib.auth import get_user_model
from notifications.emails import send_welcome_email


@receiver(post_save, sender=get_user_model())
def welcome(sender, instance, created, **kwargs):
    if created:
        send_welcome_email(instance)
```

Why it fails: no `dispatch_uid` and registered at module import — reimporting the module double-connects the receiver, so the email sends twice, and the heavy send runs inline in the receiver. Fix: move into `ready()`, add `dispatch_uid`, defer the send via `on_commit`+Celery.

**Complex — right**
```python
from django.apps import AppConfig
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Order(models.Model):
    account_id = models.IntegerField()
    fulfilled = models.BooleanField(default=False)


def order_fulfill(*, order_id: int) -> None:
    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order_id)
        order.fulfilled = True
        order.save(update_fields=["fulfilled"])


class WarehouseConfig(AppConfig):
    name = "warehouse"

    def ready(self):
        from warehouse.tasks import decrement_inventory

        @receiver(post_save, sender=Order, dispatch_uid="decrement_inventory_on_order")
        def _decrement(sender, instance, created, **kwargs):
            if instance.fulfilled:
                transaction.on_commit(lambda: decrement_inventory.delay(instance.pk))
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver
from warehouse.inventory import decrement_now


class Order(models.Model):
    account_id = models.IntegerField()
    fulfilled = models.BooleanField(default=False)


@receiver(post_save, sender=Order)
def decrement_inventory(sender, instance, created, **kwargs):
    if instance.fulfilled:
        decrement_now(instance.pk)
```

Why it fails: no `dispatch_uid`, connected at module top, and the inventory decrement runs synchronously inside the receiver holding the save's transaction. Fix: register in `WarehouseConfig.ready()` with `dispatch_uid` and push the decrement to `on_commit`+Celery.

### §3 — post_save receivers do NOT fire on queryset.update(), bulk_create, or raw SQL

**Simple — right**
```python
from django.db import models


class Membership(models.Model):
    account_id = models.IntegerField()
    tier = models.CharField(max_length=10)

    class Meta:
        constraints = [
            models.CheckConstraint(
                check=models.Q(tier__in=["free", "pro", "enterprise"]),
                name="membership_tier_valid",
            )
        ]
```

**Simple — wrong** — violates: "any invariant enforced only in a signal is unenforced on bulk paths"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver
from django.core.exceptions import ValidationError


class Membership(models.Model):
    account_id = models.IntegerField()
    tier = models.CharField(max_length=10)


@receiver(post_save, sender=Membership)
def enforce_tier(sender, instance, **kwargs):
    if instance.tier not in ("free", "pro", "enterprise"):
        raise ValidationError("bad tier")
```

Why it fails: `Membership.objects.filter(...).update(tier="platinum")` and `bulk_create` skip `post_save`, so the invariant never runs on those paths and bad rows land. Fix: encode it as a `CheckConstraint` in `Meta.constraints`.

**Complex — right**
```python
from django.db import migrations, models


class Account(models.Model):
    normalized_email = models.EmailField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["normalized_email"], name="account_email_unique")
        ]


def account_bulk_import(rows) -> None:
    Account.objects.bulk_create(
        [Account(normalized_email=r["email"].strip().lower()) for r in rows]
    )


class Migration(migrations.Migration):
    dependencies = [("accounts", "0001_initial")]
    operations = [
        migrations.AddConstraint(
            model_name="account",
            constraint=models.UniqueConstraint(
                fields=["normalized_email"], name="account_email_unique"
            ),
        )
    ]
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.signals import pre_save
from django.dispatch import receiver
from django.core.exceptions import ValidationError


class Account(models.Model):
    normalized_email = models.EmailField()


@receiver(pre_save, sender=Account)
def enforce_unique_email(sender, instance, **kwargs):
    if Account.objects.filter(normalized_email=instance.normalized_email).exists():
        raise ValidationError("duplicate email")


def account_bulk_import(rows) -> None:
    Account.objects.bulk_create(
        [Account(normalized_email=r["email"].strip().lower()) for r in rows]
    )
```

Why it fails: `bulk_create` does not emit `pre_save`, so the uniqueness check is skipped on the import path and duplicate emails persist (the check is also race-prone even on single saves). Fix: enforce uniqueness with a `UniqueConstraint` migration, not a signal.

### §4 — Exception in signal receiver propagates into caller's transaction and rolls back save

**Simple — right**
```python
import logging
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver

logger = logging.getLogger(__name__)


class Ticket(models.Model):
    subject = models.CharField(max_length=200)


@receiver(post_save, sender=Ticket, dispatch_uid="notify_on_ticket")
def notify_external(sender, instance, **kwargs):
    try:
        from integrations.pager import page
        page(ticket_id=instance.pk)
    except Exception:
        logger.exception("pager notify failed for ticket %s", instance.pk)
```

**Simple — wrong** — violates: "receivers touching external systems must catch/route errors deliberately"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Ticket(models.Model):
    subject = models.CharField(max_length=200)


@receiver(post_save, sender=Ticket, dispatch_uid="notify_on_ticket")
def notify_external(sender, instance, **kwargs):
    from integrations.pager import page
    page(ticket_id=instance.pk)
```

Why it fails: an unhandled exception from the external pager propagates into the save's transaction and rolls back the ticket write — a third-party outage now blocks ticket creation. Fix: wrap the external call, log/route failures, and prefer deferring it to `on_commit`+Celery.

**Complex — right**
```python
import logging
from django.apps import AppConfig
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver

logger = logging.getLogger(__name__)


class Payment(models.Model):
    account_id = models.IntegerField()
    amount = models.DecimalField(max_digits=12, decimal_places=2)


class LedgerConfig(AppConfig):
    name = "ledger"

    def ready(self):
        from ledger.tasks import sync_to_accounting

        @receiver(post_save, sender=Payment, dispatch_uid="sync_payment_to_accounting")
        def _sync(sender, instance, created, **kwargs):
            if created:
                transaction.on_commit(lambda: sync_to_accounting.delay(instance.pk))
```

**Complex — wrong**
```python
from django.apps import AppConfig
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Payment(models.Model):
    account_id = models.IntegerField()
    amount = models.DecimalField(max_digits=12, decimal_places=2)


class LedgerConfig(AppConfig):
    name = "ledger"

    def ready(self):
        import requests

        @receiver(post_save, sender=Payment, dispatch_uid="sync_payment_to_accounting")
        def _sync(sender, instance, created, **kwargs):
            if created:
                requests.post("https://accounting.example/api/entries", json={"pk": instance.pk})
```

Why it fails: the synchronous `requests.post` runs inside the payment's transaction; a 5xx or timeout raises, propagates, and rolls back the payment write — external latency becomes payment failure. Fix: defer the sync to `on_commit`+Celery so the commit never depends on the external system.

### §5 — When reviewing: every receiver must answer why this is not a direct call in the service

**Simple — right**
```python
from django.apps import AppConfig
from django.db.models.signals import post_save
from django.dispatch import receiver


class CoreConfig(AppConfig):
    name = "core"

    def ready(self):
        from django.contrib.auth import get_user_model
        from analytics.tracking import identify

        @receiver(post_save, sender=get_user_model(), dispatch_uid="identify_on_user_write")
        def _identify(sender, instance, created, **kwargs):
            identify(user_id=instance.pk, created=created)
```

**Simple — wrong** — violates: "Acceptable answers are dependency-direction ... or third-party model ownership"
```python
from django.apps import AppConfig
from django.db.models.signals import post_save
from django.dispatch import receiver


class OrdersConfig(AppConfig):
    name = "orders"

    def ready(self):
        from orders.models import Order
        from orders.services import recompute_totals

        @receiver(post_save, sender=Order, dispatch_uid="recompute_on_order")
        def _recompute(sender, instance, **kwargs):
            recompute_totals(order_id=instance.pk)
```

Why it fails: `orders` owns `Order` and `recompute_totals` — there is no dependency-direction or third-party reason for the signal; it just hides a direct call and re-triggers on every save. Fix: call `recompute_totals` directly inside the `orders` service that writes the order.

**Complex — right**
```python
from django.apps import AppConfig
from django.db import transaction
from django.db.models.signals import post_save
from django.dispatch import receiver
from allauth.account.models import EmailAddress


class ProfileConfig(AppConfig):
    name = "profile"

    def ready(self):
        from profile.tasks import backfill_profile_from_email

        @receiver(post_save, sender=EmailAddress, dispatch_uid="profile_on_email_verified")
        def _backfill(sender, instance, **kwargs):
            if instance.verified:
                transaction.on_commit(lambda: backfill_profile_from_email.delay(instance.pk))
```

**Complex — wrong**
```python
from django.apps import AppConfig
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Order(models.Model):
    account_id = models.IntegerField()
    status = models.CharField(max_length=20)


def order_ship(*, order_id: int) -> None:
    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order_id)
        order.status = "shipped"
        order.save(update_fields=["status"])


class ShippingConfig(AppConfig):
    name = "shipping"

    def ready(self):
        from shipping.services import generate_shipping_label

        @receiver(post_save, sender=Order, dispatch_uid="label_on_order_shipped")
        def _label(sender, instance, **kwargs):
            if instance.status == "shipped":
                generate_shipping_label(order_id=instance.pk)
```

Why it fails: `shipping` owns both `Order` and `generate_shipping_label`; the receiver has no dependency-direction or ownership justification and label generation runs inline on every save where status is shipped. Fix: call `generate_shipping_label` directly at the end of `order_ship`.

### §6 — Pitfall: signal chains create hidden recursion; receivers at module import don't fire in all entrypoints

**Simple — right**
```python
from django.apps import AppConfig
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Node(models.Model):
    depth = models.IntegerField(default=0)
    parent = models.ForeignKey("self", null=True, on_delete=models.CASCADE, related_name="children")


class TreeConfig(AppConfig):
    name = "tree"

    def ready(self):
        @receiver(post_save, sender=Node, dispatch_uid="set_depth_on_node")
        def _set_depth(sender, instance, **kwargs):
            new_depth = (instance.parent.depth + 1) if instance.parent_id else 0
            if instance.depth != new_depth:
                Node.objects.filter(pk=instance.pk).update(depth=new_depth)
```

**Simple — wrong** — violates: "signal chains ... create hidden recursion"
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Node(models.Model):
    depth = models.IntegerField(default=0)
    parent = models.ForeignKey("self", null=True, on_delete=models.CASCADE, related_name="children")


@receiver(post_save, sender=Node, dispatch_uid="set_depth_on_node")
def set_depth(sender, instance, **kwargs):
    instance.depth = (instance.parent.depth + 1) if instance.parent_id else 0
    instance.save()
```

Why it fails: calling `instance.save()` inside a `post_save` receiver re-fires `post_save`, and the receiver never converges — unbounded recursion. Fix: write back with `queryset.update()` (which does not re-emit `post_save`), not `instance.save()`.

**Complex — right**
```python
from django.apps import AppConfig
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Comment(models.Model):
    thread_id = models.IntegerField()
    body = models.TextField()


class FeedConfig(AppConfig):
    name = "feed"

    def ready(self):
        from feed.tasks import fanout_comment

        @receiver(post_save, sender=Comment, dispatch_uid="fanout_on_comment")
        def _fanout(sender, instance, created, **kwargs):
            if created:
                transaction.on_commit(lambda: fanout_comment.delay(instance.pk))
```

**Complex — wrong**
```python
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Comment(models.Model):
    thread_id = models.IntegerField()
    body = models.TextField()


@receiver(post_save, sender=Comment, dispatch_uid="fanout_on_comment")
def fanout(sender, instance, created, **kwargs):
    if created:
        from feed.tasks import fanout_comment
        transaction.on_commit(lambda: fanout_comment.delay(instance.pk))
```

Why it fails: the receiver is connected only when this module is imported; the Celery worker entrypoint that creates comments never imports it, so fanout silently does not fire there while it does under the web entrypoint. Fix: register the receiver in `FeedConfig.ready()`, which runs for every entrypoint.
