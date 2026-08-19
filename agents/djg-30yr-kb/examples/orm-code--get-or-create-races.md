# djg-30yr examples — orm-code.md § get_or_create races
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — get_or_create atomic ONLY if DB enforces uniqueness on lookup kwargs

**Simple — right**

```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["slug"], name="uniq_tag_slug"),
        ]


def ensure_tag(slug):
    tag, _created = Tag.objects.get_or_create(slug=slug)
    return tag
```

**Simple — wrong** — violates: "every `get_or_create` lookup key set MUST map to a DB unique constraint"

```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField()


def ensure_tag(slug):
    tag, _created = Tag.objects.get_or_create(slug=slug)
    return tag
```

Why it fails: with no `UniqueConstraint`/`unique=True` on `slug`, two concurrent callers both fail the `get()`, both run the `create()`, and both succeed — the DB has nothing to reject the second insert, so duplicate rows accumulate. Fix: add a `UniqueConstraint(fields=["slug"])` (with a data-dedupe migration first) so the create leg is DB-enforced.

**Complex — right**

```python
from django.db import models


class Organization(models.Model):
    name = models.CharField(max_length=200)


class Membership(models.Model):
    organization = models.ForeignKey(
        Organization, on_delete=models.CASCADE, related_name="memberships"
    )
    user_id = models.IntegerField()
    role = models.CharField(max_length=32, default="member")

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["organization", "user_id"],
                name="uniq_membership_org_user",
            ),
        ]


class MembershipQuerySet(models.QuerySet):
    def enroll(self, organization, user_id, role):
        membership, _created = self.get_or_create(
            organization=organization,
            user_id=user_id,
            defaults={"role": role},
        )
        return membership
```

**Complex — wrong**

```python
from django.db import models


class Organization(models.Model):
    name = models.CharField(max_length=200)


class Membership(models.Model):
    organization = models.ForeignKey(
        Organization, on_delete=models.CASCADE, related_name="memberships"
    )
    user_id = models.IntegerField()
    role = models.CharField(max_length=32, default="member")


class MembershipQuerySet(models.QuerySet):
    def enroll(self, organization, user_id, role):
        membership, _created = self.get_or_create(
            organization=organization,
            user_id=user_id,
            defaults={"role": role},
        )
        return membership
```

Why it fails: the `(organization, user_id)` pair the `get()` filters on has no matching `UniqueConstraint`/`unique_together`, so two simultaneous enrollments for the same user both miss the `get()` and both insert — one user ends up with two `Membership` rows. Fix: add `UniqueConstraint(fields=["organization", "user_id"])` on the model so the create leg races into a DB rejection instead of a duplicate.

### §2 — With constraint, residual race surfaces as IntegrityError; handle by retrying the get

**Simple — right**

```python
from django.db import IntegrityError, models


class Tag(models.Model):
    slug = models.SlugField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["slug"], name="uniq_tag_slug"),
        ]


def ensure_tag(slug):
    try:
        tag, _created = Tag.objects.get_or_create(slug=slug)
    except IntegrityError:
        tag = Tag.objects.get(slug=slug)
    return tag
```

**Simple — wrong** — violates: "handle it by retrying the get"

```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["slug"], name="uniq_tag_slug"),
        ]


def ensure_tag(slug):
    tag, _created = Tag.objects.get_or_create(slug=slug)
    return tag
```

Why it fails: the constraint is present, so a losing concurrent caller's create leg raises `IntegrityError` on the unique index instead of silently duplicating — but nothing catches it, so the request 500s on the row that another transaction just inserted. Fix: wrap the call and on `IntegrityError` re-run `Tag.objects.get(slug=slug)`.

**Complex — right**

```python
from django.db import IntegrityError, models


class Currency(models.Model):
    code = models.CharField(max_length=3)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["code"], name="uniq_currency_code"),
        ]


class ExchangeRate(models.Model):
    currency = models.ForeignKey(
        Currency, on_delete=models.CASCADE, related_name="rates"
    )
    as_of = models.DateField()
    rate = models.DecimalField(max_digits=12, decimal_places=6)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["currency", "as_of"], name="uniq_rate_currency_date"
            ),
        ]


def upsert_rate(currency, as_of, rate):
    try:
        obj, _created = ExchangeRate.objects.get_or_create(
            currency=currency, as_of=as_of, defaults={"rate": rate}
        )
    except IntegrityError:
        obj = ExchangeRate.objects.get(currency=currency, as_of=as_of)
    return obj
```

**Complex — wrong**

```python
from django.db import models


class Currency(models.Model):
    code = models.CharField(max_length=3)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["code"], name="uniq_currency_code"),
        ]


class ExchangeRate(models.Model):
    currency = models.ForeignKey(
        Currency, on_delete=models.CASCADE, related_name="rates"
    )
    as_of = models.DateField()
    rate = models.DecimalField(max_digits=12, decimal_places=6)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["currency", "as_of"], name="uniq_rate_currency_date"
            ),
        ]


def upsert_rate(currency, as_of, rate):
    obj, _created = ExchangeRate.objects.get_or_create(
        currency=currency, as_of=as_of, defaults={"rate": rate}
    )
    return obj
```

Why it fails: under a nightly-import burst two workers request the same `(currency, as_of)` at once; both miss the `get()`, the loser's `create()` hits `uniq_rate_currency_date` and raises `IntegrityError`, which propagates uncaught and aborts that import row. Fix: catch `IntegrityError` around the `get_or_create` and re-`get` the now-present row.

### §3 — Never hand-roll if not exists/create — same race without built-in retry

**Simple — right**

```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["slug"], name="uniq_tag_slug"),
        ]


def ensure_tag(slug):
    tag, _created = Tag.objects.get_or_create(slug=slug)
    return tag
```

**Simple — wrong** — violates: "Never hand-roll `if not M.objects.filter(...).exists(): M.objects.create(...)`"

```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["slug"], name="uniq_tag_slug"),
        ]


def ensure_tag(slug):
    if not Tag.objects.filter(slug=slug).exists():
        Tag.objects.create(slug=slug)
    return Tag.objects.get(slug=slug)
```

Why it fails: the `exists()` check and the `create()` are two separate statements with a window between them; two callers both see "not exists" and both `create()`, and this hand-rolled form has none of `get_or_create`'s `IntegrityError`-retry, so one insert raises and the request 500s. Fix: replace the check-then-create with `get_or_create` (or `bulk_create(update_conflicts=True)`).

**Complex — right**

```python
from django.db import IntegrityError, models


class Device(models.Model):
    serial = models.CharField(max_length=64)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["serial"], name="uniq_device_serial"),
        ]


class DeviceRegistrar:
    def register(self, serial):
        try:
            device, _created = Device.objects.get_or_create(serial=serial)
        except IntegrityError:
            device = Device.objects.get(serial=serial)
        return device
```

**Complex — wrong**

```python
from django.db import models


class Device(models.Model):
    serial = models.CharField(max_length=64)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["serial"], name="uniq_device_serial"),
        ]


class DeviceRegistrar:
    def register(self, serial):
        if not Device.objects.filter(serial=serial).exists():
            Device.objects.create(serial=serial)
        return Device.objects.get(serial=serial)
```

Why it fails: two heartbeat requests for the same `serial` both run the `exists()` check while the row is absent, both call `create()`, and the second insert hits `uniq_device_serial` and raises `IntegrityError` — this hand-rolled form carries none of `get_or_create`'s built-in retry, so the second heartbeat 500s. Fix: collapse the read-then-create into `get_or_create` and catch `IntegrityError` to re-`get`.

### §4 — Put non-identity fields in defaults=, never in lookup kwargs

**Simple — right**

```python
from django.db import models


class Profile(models.Model):
    user_id = models.IntegerField()
    display_name = models.CharField(max_length=120)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["user_id"], name="uniq_profile_user"),
        ]


def ensure_profile(user_id, display_name):
    profile, _created = Profile.objects.get_or_create(
        user_id=user_id, defaults={"display_name": display_name}
    )
    return profile
```

**Simple — wrong** — violates: "Put non-identity fields in `defaults=`, never in the lookup kwargs"

```python
from django.db import models


class Profile(models.Model):
    user_id = models.IntegerField()
    display_name = models.CharField(max_length=120)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["user_id"], name="uniq_profile_user"),
        ]


def ensure_profile(user_id, display_name):
    profile, _created = Profile.objects.get_or_create(
        user_id=user_id, display_name=display_name
    )
    return profile
```

Why it fails: `display_name` is a lookup kwarg, so it joins the `get()` predicate — when the stored name differs from the passed one the `get()` misses, the create leg fires against the `uniq_profile_user` index, and it raises `IntegrityError` (or, absent the constraint, duplicates). Fix: move `display_name` into `defaults={...}` so only the identity field `user_id` drives matching.

**Complex — right**

```python
from django.db import models
from django.utils import timezone


class Account(models.Model):
    email = models.EmailField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["email"], name="uniq_account_email"),
        ]


class LoginRecord(models.Model):
    account = models.ForeignKey(
        Account, on_delete=models.CASCADE, related_name="logins"
    )
    session_day = models.DateField()
    last_seen = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["account", "session_day"], name="uniq_login_account_day"
            ),
        ]


def touch_login(account, session_day):
    record, _created = LoginRecord.objects.get_or_create(
        account=account,
        session_day=session_day,
        defaults={"last_seen": timezone.now()},
    )
    return record
```

**Complex — wrong**

```python
from django.db import models
from django.utils import timezone


class Account(models.Model):
    email = models.EmailField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["email"], name="uniq_account_email"),
        ]


class LoginRecord(models.Model):
    account = models.ForeignKey(
        Account, on_delete=models.CASCADE, related_name="logins"
    )
    session_day = models.DateField()
    last_seen = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["account", "session_day"], name="uniq_login_account_day"
            ),
        ]


def touch_login(account, session_day):
    record, _created = LoginRecord.objects.get_or_create(
        account=account,
        session_day=session_day,
        last_seen=timezone.now(),
    )
    return record
```

Why it fails: `last_seen=timezone.now()` sits in the lookup kwargs, so the `get()` filters on an exact timestamp that never matches an earlier row; every call misses, drives the create leg into `uniq_login_account_day`, and raises `IntegrityError` on the second touch of the same day. Fix: pass `last_seen` inside `defaults={...}` and keep only `account`+`session_day` as the lookup.

### §5 — update_or_create on Django <4.2 wrote ALL columns on update leg

**Simple — right**

```python  # Django 4.2+
from django.db import models


class Counter(models.Model):
    key = models.CharField(max_length=64)
    hits = models.IntegerField(default=0)
    note = models.TextField(default="")

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["key"], name="uniq_counter_key"),
        ]


def bump(key, hits):
    obj, _created = Counter.objects.update_or_create(
        key=key, defaults={"hits": hits}
    )
    return obj
```

**Simple — wrong** — violates: "`update_or_create` on Django <4.2 wrote ALL columns on the update leg"

```python  # Django <4.2 — update_or_create's update leg is a full-column save
from django.db import models


class Counter(models.Model):
    key = models.CharField(max_length=64)
    hits = models.IntegerField(default=0)
    note = models.TextField(default="")

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["key"], name="uniq_counter_key"),
        ]


def bump(key, hits):
    obj, _created = Counter.objects.update_or_create(
        key=key, defaults={"hits": hits}
    )
    return obj
```

Why it fails: on Django <4.2 the update leg of `update_or_create` calls `save()` WITHOUT `update_fields` (the fix in ticket #26804 landed in 4.2), so it persists every column of the in-memory fetched instance — `note` is rewritten to whatever value the instance holds even though this call never touched it, clobbering any change another transaction committed to that column. Note also that `get_or_create` is only atomic across its own internal read+create; a separate `.save()` after it (the pre-fix idiom) is a distinct statement with no enclosing transaction unless you wrap both in `transaction.atomic()`. Fix: run Django ≥4.2, which restricts the UPDATE to the `defaults` keys, or call `save(update_fields=["hits"])` under an explicit `select_for_update()` lock.

**Complex — right**

```python  # Django 4.2+
from django.db import models, transaction


class Inventory(models.Model):
    sku = models.CharField(max_length=64)
    quantity = models.IntegerField(default=0)
    warehouse_note = models.TextField(default="")

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["sku"], name="uniq_inventory_sku"),
        ]


class InventoryService:
    def set_quantity(self, sku, quantity):
        with transaction.atomic():
            obj, _created = Inventory.objects.update_or_create(
                sku=sku, defaults={"quantity": quantity}
            )
        return obj
```

**Complex — wrong**

```python  # Django <4.2
from django.db import models, transaction


class Inventory(models.Model):
    sku = models.CharField(max_length=64)
    quantity = models.IntegerField(default=0)
    warehouse_note = models.TextField(default="")

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["sku"], name="uniq_inventory_sku"),
        ]


class InventoryService:
    def set_quantity(self, sku, quantity):
        with transaction.atomic():
            obj, _created = Inventory.objects.update_or_create(
                sku=sku, defaults={"quantity": quantity}
            )
        return obj
```

Why it fails: on Django <4.2 the update leg calls `obj.save(using=self.db)` with no `update_fields`, issuing one unconditional full-row UPDATE. The row's in-memory fields — fetched by the update leg's locking `select_for_update().get()` (the read IS the lock, so there is no read-to-write window for another transaction to slip through) — are all persisted, so `warehouse_note` is rewritten even though only `quantity` was passed in `defaults`. Any change another transaction committed to `warehouse_note` before this call's lock was acquired, or any in-memory drift, is clobbered by the stale value the fetched instance holds; the defect is the over-broad write, not a lost race. Fix: upgrade to Django ≥4.2, which restricts the UPDATE to the `defaults` keys (the 4.2 release-note change), or use `select_for_update()` and `save(update_fields=["quantity"])` for field-level precision.

### §6 — Uniqueness enforced only in Python does NOT close the race — only DB constraint

**Simple — right**

```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["slug"], name="uniq_tag_slug"),
        ]


def ensure_tag(slug):
    tag, _created = Tag.objects.get_or_create(slug=slug)
    return tag
```

**Simple — wrong** — violates: "Uniqueness enforced only in Python ... does NOT close the race — only a DB constraint does"

```python
from django.core.exceptions import ValidationError
from django.db import models


class Tag(models.Model):
    slug = models.SlugField(unique=False)

    def validate_unique(self, exclude=None):
        super().validate_unique(exclude=exclude)
        if Tag.objects.exclude(pk=self.pk).filter(slug=self.slug).exists():
            raise ValidationError("slug already exists")


def ensure_tag(slug):
    tag = Tag(slug=slug)
    tag.full_clean()
    tag.save()
    return tag
```

Why it fails: `validate_unique` runs a `SELECT ... exists()` in Python before `save()`, but two concurrent callers both pass the check in their own window and both insert — with no DB unique index there is nothing to reject the second row, so the "unique" slug duplicates. Fix: add a `UniqueConstraint(fields=["slug"])` so uniqueness is enforced at the database, not only in `validate_unique`.

**Complex — right**

```python
from rest_framework import serializers

from django.db import models


class Coupon(models.Model):
    code = models.CharField(max_length=32)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["code"], name="uniq_coupon_code"),
        ]


class CouponSerializer(serializers.ModelSerializer):
    class Meta:
        model = Coupon
        fields = ["id", "code"]
```

**Complex — wrong**

```python
from rest_framework import serializers

from django.db import models


class Coupon(models.Model):
    code = models.CharField(max_length=32)


class CouponSerializer(serializers.ModelSerializer):
    def validate_code(self, value):
        if Coupon.objects.filter(code=value).exists():
            raise serializers.ValidationError("code already taken")
        return value

    class Meta:
        model = Coupon
        fields = ["id", "code"]
```

Why it fails: the serializer's `validate_code` check-then-create closes the race only within one request; the model carries no `UniqueConstraint`, so two POSTs with the same `code` both pass validation in their own windows and both insert duplicate coupons. Fix: add `UniqueConstraint(fields=["code"])` to `Coupon.Meta` — the DB constraint is what actually enforces uniqueness (the serializer validator layered on top is fine, but is not the guarantee).
