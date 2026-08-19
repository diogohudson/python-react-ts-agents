# djg-30yr examples — orm-code.md § Bulk operations
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — N inserts → one bulk_create(objs, batch_size=...)
**Simple — right**
```python
from django.db import models


class Tag(models.Model):
    name = models.CharField(max_length=50)


def import_tags(names):
    Tag.objects.bulk_create([Tag(name=n) for n in names], batch_size=500)
```
**Simple — wrong** — violates: "Always pass batch_size — batch_size=None sends ONE statement with all rows"
```python
from django.db import models


class Tag(models.Model):
    name = models.CharField(max_length=50)


def import_tags(names):
    for n in names:
        Tag.objects.create(name=n)
```
Why it fails: N round-trips instead of one; each `create()` is its own INSERT plus per-row overhead. Fix: build a list and call `bulk_create(objs, batch_size=500)`.

**Complex — right**
```python
from django.db import models, transaction
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.response import Response


class Subscriber(models.Model):
    email = models.EmailField(unique=True)
    list_id = models.IntegerField()


class SubscriberBatchSerializer(serializers.Serializer):
    emails = serializers.ListField(child=serializers.EmailField())
    list_id = serializers.IntegerField()


class SubscriberViewSet(viewsets.ViewSet):
    @action(detail=False, methods=["post"])
    def import_batch(self, request):
        data = SubscriberBatchSerializer(data=request.data)
        data.is_valid(raise_exception=True)
        rows = [
            Subscriber(email=e, list_id=data.validated_data["list_id"])
            for e in data.validated_data["emails"]
        ]
        with transaction.atomic():
            Subscriber.objects.bulk_create(
                rows, batch_size=1000, ignore_conflicts=True
            )
        return Response({"submitted": len(rows)}, status=201)
```
**Complex — wrong**
```python
from django.db import models, transaction
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.response import Response


class Subscriber(models.Model):
    email = models.EmailField(unique=True)
    list_id = models.IntegerField()


class SubscriberBatchSerializer(serializers.Serializer):
    emails = serializers.ListField(child=serializers.EmailField())
    list_id = serializers.IntegerField()


class SubscriberViewSet(viewsets.ViewSet):
    @action(detail=False, methods=["post"])
    def import_batch(self, request):
        data = SubscriberBatchSerializer(data=request.data)
        data.is_valid(raise_exception=True)
        created = 0
        with transaction.atomic():
            for email in data.validated_data["emails"]:
                Subscriber.objects.create(
                    email=email, list_id=data.validated_data["list_id"]
                )
                created += 1
        return Response({"submitted": created}, status=201)
```
Why it fails: one INSERT per email inside the request; a duplicate email raises `IntegrityError` and aborts the whole transaction instead of being skipped. Fix: `bulk_create(rows, batch_size=1000, ignore_conflicts=True)`.

### §2 — N saves of existing rows → bulk_update
**Simple — right**
```python
from django.db import models
from django.utils import timezone


class Invoice(models.Model):
    total = models.DecimalField(max_digits=10, decimal_places=2)
    updated_at = models.DateTimeField(auto_now=True)


def apply_discount(invoices):
    now = timezone.now()
    for inv in invoices:
        inv.total *= 1
        inv.updated_at = now
    Invoice.objects.bulk_update(invoices, ["total", "updated_at"], batch_size=500)
```
**Simple — wrong** — violates: "does NOT touch auto_now fields (set them manually)"
```python
from django.db import models


class Invoice(models.Model):
    total = models.DecimalField(max_digits=10, decimal_places=2)
    updated_at = models.DateTimeField(auto_now=True)


def apply_discount(invoices):
    for inv in invoices:
        inv.total *= 1
    Invoice.objects.bulk_update(invoices, ["total"], batch_size=500)
```
Why it fails: `bulk_update` bypasses `Model.save()`, so `auto_now` never fires and `updated_at` goes stale. Fix: set `updated_at` manually and include it in the fields list.

**Complex — right**
```python
from django.db import models
from django.utils import timezone
from celery import shared_task


class Shipment(models.Model):
    status = models.CharField(max_length=20)
    tracking = models.CharField(max_length=40, blank=True)
    updated_at = models.DateTimeField(auto_now=True)


class ShipmentQuerySet(models.QuerySet):
    def pending(self):
        return self.filter(status="pending")


@shared_task
def sync_tracking(id_to_tracking):
    now = timezone.now()
    rows = list(Shipment.objects.filter(pk__in=id_to_tracking))
    for s in rows:
        s.tracking = id_to_tracking[s.pk]
        s.status = "in_transit"
        s.updated_at = now
    Shipment.objects.bulk_update(
        rows, ["tracking", "status", "updated_at"], batch_size=200
    )
```
**Complex — wrong**
```python
from django.db import models
from celery import shared_task


class Shipment(models.Model):
    status = models.CharField(max_length=20)
    tracking = models.CharField(max_length=40, blank=True)
    updated_at = models.DateTimeField(auto_now=True)


class ShipmentQuerySet(models.QuerySet):
    def pending(self):
        return self.filter(status="pending")


@shared_task
def sync_tracking(id_to_tracking):
    rows = list(Shipment.objects.filter(pk__in=id_to_tracking))
    for s in rows:
        s.tracking = id_to_tracking[s.pk]
        s.status = "in_transit"
    Shipment.objects.bulk_update(rows, ["tracking", "status"], batch_size=200)
```
Why it fails: `updated_at` is `auto_now` but omitted; `bulk_update` never runs `save()`, so downstream freshness checks read a stale timestamp. Fix: stamp `updated_at = timezone.now()` and add it to the field list.

### §3 — Same-value mass updates → QuerySet.update()
**Simple — right**
```python
from django.db import models


class Session(models.Model):
    is_active = models.BooleanField(default=True)


def expire_all():
    Session.objects.filter(is_active=True).update(is_active=False)
```
**Simple — wrong** — violates: "Same-value mass updates → QuerySet.update(field=value) (single SQL UPDATE)"
```python
from django.db import models


class Session(models.Model):
    is_active = models.BooleanField(default=True)


def expire_all():
    for s in Session.objects.filter(is_active=True):
        s.is_active = False
        s.save()
```
Why it fails: it loads every row and issues one UPDATE apiece for a value that is identical across all rows. Fix: `Session.objects.filter(is_active=True).update(is_active=False)`.

**Complex — right**
```python
from django.db import models, transaction
from rest_framework import viewsets
from rest_framework.decorators import action
from rest_framework.response import Response


class Notification(models.Model):
    recipient_id = models.IntegerField()
    read = models.BooleanField(default=False)


class NotificationViewSet(viewsets.ViewSet):
    @action(detail=False, methods=["post"])
    def mark_all_read(self, request):
        with transaction.atomic():
            updated = (
                Notification.objects.filter(
                    recipient_id=request.user.id, read=False
                ).update(read=True)
            )
        return Response({"updated": updated})
```
**Complex — wrong**
```python
from django.db import models, transaction
from rest_framework import viewsets
from rest_framework.decorators import action
from rest_framework.response import Response


class Notification(models.Model):
    recipient_id = models.IntegerField()
    read = models.BooleanField(default=False)


class NotificationViewSet(viewsets.ViewSet):
    @action(detail=False, methods=["post"])
    def mark_all_read(self, request):
        updated = 0
        with transaction.atomic():
            for n in Notification.objects.filter(
                recipient_id=request.user.id, read=False
            ):
                n.read = True
                n.save()
                updated += 1
        return Response({"updated": updated})
```
Why it fails: a per-row read then per-row `save()` for a constant assignment; a large unread count means thousands of statements per request. Fix: replace the loop with `.update(read=True)` on the filtered queryset.

### §4 — Single-instance partial writes → instance.save(update_fields=[...])
**Simple — right**
```python
from django.db import models


class Profile(models.Model):
    bio = models.TextField(blank=True)
    last_seen = models.DateTimeField(null=True)


def touch_bio(profile, text):
    profile.bio = text
    profile.save(update_fields=["bio"])
```
**Simple — wrong** — violates: "instance.save(update_fields=['x','y']): avoids clobbering concurrently-updated columns"
```python
from django.db import models


class Profile(models.Model):
    bio = models.TextField(blank=True)
    last_seen = models.DateTimeField(null=True)


def touch_bio(profile, text):
    profile.bio = text
    profile.save()
```
Why it fails: a bare `save()` writes every column from the possibly-stale in-memory instance, overwriting `last_seen` that another request updated after this instance was loaded. Fix: `save(update_fields=["bio"])` writes only the changed column.

**Complex — right**
```python
from django.db import models
from celery import shared_task


class Order(models.Model):
    status = models.CharField(max_length=20)
    total = models.DecimalField(max_digits=10, decimal_places=2)
    fulfilled_at = models.DateTimeField(null=True)


@shared_task
def mark_paid(order_id):
    order = Order.objects.get(pk=order_id)
    order.status = "paid"
    order.save(update_fields=["status"])
```
**Complex — wrong**
```python
from django.db import models
from celery import shared_task


class Order(models.Model):
    status = models.CharField(max_length=20)
    total = models.DecimalField(max_digits=10, decimal_places=2)
    fulfilled_at = models.DateTimeField(null=True)


@shared_task
def mark_paid(order_id):
    order = Order.objects.get(pk=order_id)
    order.status = "paid"
    order.save()
```
Why it fails: the task loaded the row, then a concurrent fulfillment worker set `fulfilled_at`; the bare `save()` writes back the stale `fulfilled_at=None` alongside `status`, silently reverting it. Fix: `save(update_fields=["status"])`.

### §5 — M2M: band.members.add(a,b,c) is one query
**Simple — right**
```python
from django.db import models


class Member(models.Model):
    name = models.CharField(max_length=50)


class Band(models.Model):
    members = models.ManyToManyField(Member)


def enroll(band, members):
    band.members.add(*members)
```
**Simple — wrong** — violates: "never loop .add()"
```python
from django.db import models


class Member(models.Model):
    name = models.CharField(max_length=50)


class Band(models.Model):
    members = models.ManyToManyField(Member)


def enroll(band, members):
    for m in members:
        band.members.add(m)
```
Why it fails: each `.add(m)` is a separate INSERT round-trip; `.add(*members)` batches them into one statement. Fix: `band.members.add(*members)`.

**Complex — right**
```python
from django.db import models, transaction
from rest_framework import viewsets
from rest_framework.decorators import action
from rest_framework.response import Response


class Skill(models.Model):
    label = models.CharField(max_length=50)


class Course(models.Model):
    skills = models.ManyToManyField(Skill, related_name="courses")


class CourseViewSet(viewsets.ViewSet):
    @action(detail=True, methods=["post"])
    def attach_skills(self, request, pk=None):
        course = Course.objects.get(pk=pk)
        skills = Skill.objects.filter(pk__in=request.data["skill_ids"])
        with transaction.atomic():
            course.skills.add(*skills)
        return Response({"attached": skills.count()})
```
**Complex — wrong**
```python
from django.db import models, transaction
from rest_framework import viewsets
from rest_framework.decorators import action
from rest_framework.response import Response


class Skill(models.Model):
    label = models.CharField(max_length=50)


class Course(models.Model):
    skills = models.ManyToManyField(Skill, related_name="courses")


class CourseViewSet(viewsets.ViewSet):
    @action(detail=True, methods=["post"])
    def attach_skills(self, request, pk=None):
        course = Course.objects.get(pk=pk)
        skills = Skill.objects.filter(pk__in=request.data["skill_ids"])
        with transaction.atomic():
            for skill in skills:
                course.skills.add(skill)
        return Response({"attached": skills.count()})
```
Why it fails: the loop issues one INSERT per skill inside the request transaction, holding it open across N round-trips. Fix: `course.skills.add(*skills)` in a single query.

### §6 — QuerySet.delete() cascades fetch related objects to emit signals
**Simple — right**
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=50)


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE)


def purge_author(author):
    Article.objects.filter(author=author).delete()
    Author.objects.filter(pk=author.pk).delete()
```
**Simple — wrong** — violates: "deleting millions of rows via ORM cascade loads them; delete children first"
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=50)


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE)


def purge_author(author):
    author.delete()
```
Why it fails: the ORM cascade fetches every `Article` into memory to run its deletion collector and emit signals before deleting the author. Fix: delete the child queryset first, then the parent.

**Complex — right**
```python
from django.db import models, transaction
from celery import shared_task


class Campaign(models.Model):
    name = models.CharField(max_length=80)


class Event(models.Model):
    campaign = models.ForeignKey(Campaign, on_delete=models.CASCADE)


class EventQuerySet(models.QuerySet):
    def for_campaign(self, campaign_id):
        return self.filter(campaign_id=campaign_id)


@shared_task
def purge_campaign(campaign_id):
    with transaction.atomic():
        Event.objects.for_campaign(campaign_id)._raw_delete(
            Event.objects.for_campaign(campaign_id).db
        )
        Campaign.objects.filter(pk=campaign_id).delete()
```
**Complex — wrong**
```python
from django.db import models, transaction
from celery import shared_task


class Campaign(models.Model):
    name = models.CharField(max_length=80)


class Event(models.Model):
    campaign = models.ForeignKey(Campaign, on_delete=models.CASCADE)


class EventQuerySet(models.QuerySet):
    def for_campaign(self, campaign_id):
        return self.filter(campaign_id=campaign_id)


@shared_task
def purge_campaign(campaign_id):
    with transaction.atomic():
        Campaign.objects.filter(pk=campaign_id).delete()
```
Why it fails: at millions of events per campaign, the cascade collector pulls every child row into memory to fire signals, spiking memory and lock hold time. Fix: bulk-delete the children first (`_raw_delete` when no signals are needed), then delete the parent.

### §7 — update_or_create on Django <4.2 saved ALL columns
**Simple — right**
```python
from django.db import models


class Counter(models.Model):
    key = models.CharField(max_length=40, unique=True)
    value = models.IntegerField(default=0)
    note = models.CharField(max_length=80, blank=True)


def bump(key, value):
    Counter.objects.update_or_create(key=key, defaults={"value": value})
```
**Simple — wrong** — violates: "check the running Django version before trusting it"
```python  # Django <4.2
from django.db import models


class Counter(models.Model):
    key = models.CharField(max_length=40, unique=True)
    value = models.IntegerField(default=0)
    note = models.CharField(max_length=80, blank=True)


def bump(key, value):
    Counter.objects.update_or_create(key=key, defaults={"value": value})
```
Why it fails: on Django <4.2 `update_or_create` calls `save()` with no `update_fields`, writing `note` back too and clobbering a concurrent writer's `note`. Fix: upgrade to ≥4.2 (saves only `defaults` fields) or guard with `save(update_fields=...)` under lock.

**Complex — right**
```python  # Django 4.2+
from django.db import models, transaction
from celery import shared_task


class SyncState(models.Model):
    source = models.CharField(max_length=40, unique=True)
    cursor = models.CharField(max_length=64)
    owner = models.CharField(max_length=40, blank=True)


@shared_task
def advance_cursor(source, cursor):
    with transaction.atomic():
        SyncState.objects.update_or_create(
            source=source, defaults={"cursor": cursor}
        )
```
**Complex — wrong**
```python  # Django <4.2
from django.db import models, transaction
from celery import shared_task


class SyncState(models.Model):
    source = models.CharField(max_length=40, unique=True)
    cursor = models.CharField(max_length=64)
    owner = models.CharField(max_length=40, blank=True)


@shared_task
def advance_cursor(source, cursor):
    with transaction.atomic():
        SyncState.objects.update_or_create(
            source=source, defaults={"cursor": cursor}
        )
```
Why it fails: on Django <4.2 this saves all columns including `owner`; a concurrent task that just claimed `owner` has its value overwritten with the stale blank read. Fix: run on Django ≥4.2, or select_for_update and `save(update_fields=["cursor"])`.

### §8 — bulk_create defeats signal-based cache invalidation silently
**Simple — right**
```python
from django.db import models
from django.core.cache import cache
from django.db.models.signals import post_save
from django.dispatch import receiver


class Page(models.Model):
    slug = models.CharField(max_length=60)


@receiver(post_save, sender=Page)
def drop_page_cache(sender, instance, **kwargs):
    cache.delete(f"page:{instance.slug}")


def import_pages(slugs):
    Page.objects.bulk_create([Page(slug=s) for s in slugs], batch_size=500)
    cache.delete_many([f"page:{s}" for s in slugs])
```
**Simple — wrong** — violates: "grep receivers for the model before converting a loop to bulk"
```python
from django.db import models
from django.core.cache import cache
from django.db.models.signals import post_save
from django.dispatch import receiver


class Page(models.Model):
    slug = models.CharField(max_length=60)


@receiver(post_save, sender=Page)
def drop_page_cache(sender, instance, **kwargs):
    cache.delete(f"page:{instance.slug}")


def import_pages(slugs):
    Page.objects.bulk_create([Page(slug=s) for s in slugs], batch_size=500)
```
Why it fails: `bulk_create` never fires `post_save`, so `drop_page_cache` never runs and stale page cache entries survive the import. Fix: invalidate explicitly after the bulk write (`cache.delete_many([...])`).

**Complex — right**
```python
from django.db import models, transaction
from django.core.cache import cache
from django.db.models.signals import post_save
from django.dispatch import receiver
from celery import shared_task


class Listing(models.Model):
    region = models.CharField(max_length=40)
    price = models.IntegerField()


@receiver(post_save, sender=Listing)
def bust_region_cache(sender, instance, **kwargs):
    cache.delete(f"region_feed:{instance.region}")


@shared_task
def load_listings(payload):
    rows = [Listing(region=r["region"], price=r["price"]) for r in payload]
    with transaction.atomic():
        Listing.objects.bulk_create(rows, batch_size=1000)
    cache.delete_many({f"region_feed:{r.region}" for r in rows})
```
**Complex — wrong**
```python
from django.db import models, transaction
from django.core.cache import cache
from django.db.models.signals import post_save
from django.dispatch import receiver
from celery import shared_task


class Listing(models.Model):
    region = models.CharField(max_length=40)
    price = models.IntegerField()


@receiver(post_save, sender=Listing)
def bust_region_cache(sender, instance, **kwargs):
    cache.delete(f"region_feed:{instance.region}")


@shared_task
def load_listings(payload):
    rows = [Listing(region=r["region"], price=r["price"]) for r in payload]
    with transaction.atomic():
        Listing.objects.bulk_create(rows, batch_size=1000)
```
Why it fails: the `bust_region_cache` receiver relies on `post_save`, which `bulk_create` skips; region feeds keep serving pre-import data indefinitely. Fix: after the bulk insert, explicitly `cache.delete_many` the affected region keys.
