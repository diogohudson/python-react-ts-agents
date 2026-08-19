# djg-30yr examples — architecture.md § Fat models vs service layer
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Project convention wins — follow the established style; never switch styles mid-codebase

**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    amount_cents = models.PositiveIntegerField()
    is_paid = models.BooleanField(default=False)

    def mark_paid(self):
        self.is_paid = True
        self.save(update_fields=["is_paid"])
```

**Simple — wrong** — violates: "never switch styles mid-codebase"
```python
from django.db import models


class Invoice(models.Model):
    amount_cents = models.PositiveIntegerField()
    is_paid = models.BooleanField(default=False)

    def mark_paid(self):
        self.is_paid = True
        self.save(update_fields=["is_paid"])


def invoice_mark_paid(*, invoice: Invoice) -> Invoice:
    invoice.is_paid = True
    invoice.full_clean()
    invoice.save(update_fields=["is_paid"])
    return invoice
```
Why it fails: the same transition now exists as a model method and a service function, so half the codebase calls one and half the other. Fix: pick the style already established (here, fat models) and delete the second write path.

**Complex — right**
```python
from django.db import models


class OrderQuerySet(models.QuerySet):
    def open(self):
        return self.filter(status="open")


class Order(models.Model):
    status = models.CharField(max_length=16, default="open")
    total_cents = models.PositiveIntegerField()

    objects = OrderQuerySet.as_manager()

    def cancel(self):
        self.status = "cancelled"
        self.save(update_fields=["status"])


class OrderAdmin:
    def cancel_action(self, request, queryset):
        for order in queryset:
            order.cancel()
```

**Complex — wrong**
```python
from django.db import models


class OrderQuerySet(models.QuerySet):
    def open(self):
        return self.filter(status="open")


class Order(models.Model):
    status = models.CharField(max_length=16, default="open")
    total_cents = models.PositiveIntegerField()

    objects = OrderQuerySet.as_manager()

    def cancel(self):
        self.status = "cancelled"
        self.save(update_fields=["status"])


def order_cancel(*, order: Order) -> Order:
    order.status = "cancelled"
    order.full_clean()
    order.save(update_fields=["status"])
    return order


class OrderAdmin:
    def cancel_action(self, request, queryset):
        for order in queryset:
            order_cancel(order=order)
```
Why it fails: admin now routes through a new `order_cancel` service while the model still exposes `Order.cancel`, so the codebase carries two competing conventions for one transition. Fix: keep the existing model-method style and call `order.cancel()` from admin.

### §2 — Single-model CRUD → model/manager method; 3+ models or external side effects → service function

**Simple — right**
```python
from django.db import models


class Comment(models.Model):
    body = models.TextField()
    is_hidden = models.BooleanField(default=False)

    def hide(self):
        self.is_hidden = True
        self.save(update_fields=["is_hidden"])
```

**Simple — wrong** — violates: "single-model CRUD-adjacent logic → model/manager method"
```python
from django.core.mail import send_mail
from django.db import models


class Comment(models.Model):
    body = models.TextField()
    is_hidden = models.BooleanField(default=False)


def comment_hide(*, comment: Comment) -> Comment:
    comment.is_hidden = True
    comment.save(update_fields=["is_hidden"])
    send_mail("Hidden", "A comment was hidden", "a@x.io", ["b@x.io"])
    return comment
```
Why it fails: a pure single-model flag flip is pushed into a service and then gains an email side effect the trivial CRUD did not need. Fix: keep the one-field toggle as `Comment.hide()`; only promote to a service when the operation actually spans models or fires external effects.

**Complex — right**
```python
from django.core.mail import send_mail
from django.db import models, transaction


class Account(models.Model):
    balance_cents = models.IntegerField(default=0)


class LedgerEntry(models.Model):
    account = models.ForeignKey(Account, on_delete=models.CASCADE, related_name="entries")
    delta_cents = models.IntegerField()


class AuditRecord(models.Model):
    action = models.CharField(max_length=64)


def account_debit(*, account: Account, amount_cents: int) -> Account:
    with transaction.atomic():
        account.balance_cents -= amount_cents
        account.full_clean()
        account.save(update_fields=["balance_cents"])
        LedgerEntry.objects.create(account=account, delta_cents=-amount_cents)
        AuditRecord.objects.create(action="debit")
    transaction.on_commit(
        lambda: send_mail("Debited", "Your account was debited", "a@x.io", ["b@x.io"])
    )
    return account
```

**Complex — wrong**
```python
from django.core.mail import send_mail
from django.db import models, transaction


class Account(models.Model):
    balance_cents = models.IntegerField(default=0)

    def debit(self, amount_cents: int) -> "Account":
        with transaction.atomic():
            self.balance_cents -= amount_cents
            self.save(update_fields=["balance_cents"])
            LedgerEntry.objects.create(account=self, delta_cents=-amount_cents)
            AuditRecord.objects.create(action="debit")
        send_mail("Debited", "Your account was debited", "a@x.io", ["b@x.io"])
        return self


class LedgerEntry(models.Model):
    account = models.ForeignKey(Account, on_delete=models.CASCADE, related_name="entries")
    delta_cents = models.IntegerField()


class AuditRecord(models.Model):
    action = models.CharField(max_length=64)
```
Why it fails: a three-model, email-sending, multi-step invariant is crammed into a model method, so the model reaches across two sibling tables and fires mail — exactly what the service tier is for. Fix: move the cross-model orchestration into `account_debit(*, account, amount_cents)`.

### §3 — Write path invariant: given state transition exists in exactly one function/method

**Simple — right**
```python
from django.db import models


class Subscription(models.Model):
    status = models.CharField(max_length=16, default="active")

    def cancel(self):
        self.status = "cancelled"
        self.save(update_fields=["status"])


def cancel_from_view(subscription: Subscription):
    subscription.cancel()


def cancel_from_task(subscription: Subscription):
    subscription.cancel()
```

**Simple — wrong** — violates: "a given state transition exists in exactly one function/method"
```python
from django.db import models


class Subscription(models.Model):
    status = models.CharField(max_length=16, default="active")


def cancel_from_view(subscription: Subscription):
    subscription.status = "cancelled"
    subscription.save(update_fields=["status"])


def cancel_from_task(subscription: Subscription):
    subscription.status = "cancelled"
    subscription.save(update_fields=["status"])
```
Why it fails: the cancel transition is written twice, so one call site can drift (add a `cancelled_at` stamp in one, forget it in the other). Fix: define the transition once and have both callers invoke it.

**Complex — right**
```python
from django.db import models, transaction
from django.utils import timezone


class Shipment(models.Model):
    status = models.CharField(max_length=16, default="pending")
    shipped_at = models.DateTimeField(null=True, blank=True)


class ShipmentEvent(models.Model):
    shipment = models.ForeignKey(Shipment, on_delete=models.CASCADE, related_name="events")
    kind = models.CharField(max_length=32)


def shipment_mark_shipped(*, shipment: Shipment) -> Shipment:
    with transaction.atomic():
        shipment.status = "shipped"
        shipment.shipped_at = timezone.now()
        shipment.full_clean()
        shipment.save(update_fields=["status", "shipped_at"])
        ShipmentEvent.objects.create(shipment=shipment, kind="shipped")
    return shipment


def api_ship(shipment: Shipment):
    return shipment_mark_shipped(shipment=shipment)


def nightly_autoship(shipment: Shipment):
    return shipment_mark_shipped(shipment=shipment)
```

**Complex — wrong**
```python
from django.db import models, transaction
from django.utils import timezone


class Shipment(models.Model):
    status = models.CharField(max_length=16, default="pending")
    shipped_at = models.DateTimeField(null=True, blank=True)


class ShipmentEvent(models.Model):
    shipment = models.ForeignKey(Shipment, on_delete=models.CASCADE, related_name="events")
    kind = models.CharField(max_length=32)


def api_ship(shipment: Shipment):
    with transaction.atomic():
        shipment.status = "shipped"
        shipment.shipped_at = timezone.now()
        shipment.save(update_fields=["status", "shipped_at"])
        ShipmentEvent.objects.create(shipment=shipment, kind="shipped")
    return shipment


def nightly_autoship(shipment: Shipment):
    shipment.status = "shipped"
    shipment.save(update_fields=["status"])
```
Why it fails: the "ship" transition is implemented in two places; the nightly path forgets `shipped_at` and the `ShipmentEvent` row, so batch-shipped records are missing the timestamp and audit event. Fix: collapse both into one `shipment_mark_shipped` service the view and the job call.

### §4 — Validation placement: multi-field in Model.clean(); single-row invariants as DB constraints

**Simple — right**
```python
from django.core.exceptions import ValidationError
from django.db import models


class Event(models.Model):
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()

    class Meta:
        constraints = [
            models.CheckConstraint(
                check=models.Q(ends_at__gt=models.F("starts_at")),
                name="event_ends_after_starts",
            ),
        ]

    def clean(self):
        if self.ends_at <= self.starts_at:
            raise ValidationError("ends_at must be after starts_at")
```

**Simple — wrong** — violates: "single-row invariants as models.CheckConstraint/UniqueConstraint in Meta.constraints"
```python
from django.core.exceptions import ValidationError
from django.db import models


class Event(models.Model):
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()

    def save(self, *args, **kwargs):
        if self.ends_at <= self.starts_at:
            raise ValidationError("ends_at must be after starts_at")
        super().save(*args, **kwargs)
```
Why it fails: the single-row invariant lives only in `save()`, so `bulk_create` and `.update()` write rows where `ends_at <= starts_at`. Fix: enforce it with a `CheckConstraint` in `Meta.constraints` (and mirror in `clean()` for form-level messages).

**Complex — right**
```python
from django.core.exceptions import ValidationError
from django.db import models


class Coupon(models.Model):
    code = models.CharField(max_length=32)
    campaign = models.ForeignKey(
        "promo.Campaign", on_delete=models.CASCADE, related_name="coupons"
    )
    percent_off = models.PositiveIntegerField()
    max_percent = models.PositiveIntegerField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["campaign", "code"], name="uniq_campaign_code"),
        ]

    def clean(self):
        if self.percent_off > self.max_percent:
            raise ValidationError("percent_off exceeds max_percent")


def coupon_create(*, campaign, code: str, percent_off: int, max_percent: int) -> Coupon:
    coupon = Coupon(
        campaign=campaign, code=code, percent_off=percent_off, max_percent=max_percent
    )
    coupon.full_clean()
    coupon.save()
    return coupon
```

**Complex — wrong**
```python
from django.db import models


class Coupon(models.Model):
    code = models.CharField(max_length=32, unique=True)
    campaign = models.ForeignKey(
        "promo.Campaign", on_delete=models.CASCADE, related_name="coupons"
    )
    percent_off = models.PositiveIntegerField()
    max_percent = models.PositiveIntegerField()

    def save(self, *args, **kwargs):
        if self.percent_off > self.max_percent:
            raise ValueError("percent_off exceeds max_percent")
        super().save(*args, **kwargs)


def coupon_create(*, campaign, code: str, percent_off: int, max_percent: int) -> Coupon:
    return Coupon.objects.create(
        campaign=campaign, code=code, percent_off=percent_off, max_percent=max_percent
    )
```
Why it fails: `code` is globally `unique` instead of unique per `campaign` (a `UniqueConstraint(fields=["campaign","code"])`), and the multi-field `percent_off <= max_percent` rule is buried in `save()` where `bulk_create` skips it. Fix: put the pair-uniqueness in `Meta.constraints`, the cross-field rule in `clean()`, and call `full_clean()` from the service.

### §5 — Never override Model.save() with business logic — bypassed by bulk_create/bulk_update/update()

**Simple — right**
```python
from django.db import models


class Article(models.Model):
    title = models.CharField(max_length=200)
    slug = models.SlugField()


def article_create(*, title: str, slug: str) -> Article:
    article = Article(title=title, slug=slug)
    article.full_clean()
    article.save()
    return article
```

**Simple — wrong** — violates: "Never override Model.save() with business logic"
```python
from django.core.mail import send_mail
from django.db import models


class Article(models.Model):
    title = models.CharField(max_length=200)
    slug = models.SlugField()

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        send_mail("New article", self.title, "a@x.io", ["b@x.io"])
```
Why it fails: the notify-on-create side effect in `save()` is skipped by `Article.objects.bulk_create(...)`, so batch-created articles never send mail. Fix: move the side effect into a service that owns both the write and the notification.

**Complex — right**
```python
from django.db import models, transaction


class Product(models.Model):
    name = models.CharField(max_length=120)
    price_cents = models.PositiveIntegerField()


class PriceHistory(models.Model):
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name="price_history")
    price_cents = models.PositiveIntegerField()


def product_reprice(*, product: Product, price_cents: int) -> Product:
    with transaction.atomic():
        product.price_cents = price_cents
        product.full_clean()
        product.save(update_fields=["price_cents"])
        PriceHistory.objects.create(product=product, price_cents=price_cents)
    return product


def bulk_reprice(*, price_cents: int) -> None:
    with transaction.atomic():
        products = list(Product.objects.all())
        for product in products:
            product.price_cents = price_cents
        Product.objects.bulk_update(products, ["price_cents"])
        PriceHistory.objects.bulk_create(
            [PriceHistory(product=p, price_cents=price_cents) for p in products]
        )
```

**Complex — wrong**
```python
from django.db import models


class Product(models.Model):
    name = models.CharField(max_length=120)
    price_cents = models.PositiveIntegerField()

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        PriceHistory.objects.create(product=self, price_cents=self.price_cents)


class PriceHistory(models.Model):
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name="price_history")
    price_cents = models.PositiveIntegerField()


def bulk_reprice(*, price_cents: int) -> None:
    Product.objects.update(price_cents=price_cents)
```
Why it fails: the `PriceHistory` write lives in `save()`, and `bulk_reprice` uses `.update()`, which never calls `save()` — so a mass reprice produces zero history rows and the audit trail silently breaks. Fix: put the history write in a service the single and bulk paths both use, and have the bulk path emit history rows explicitly.
