# djg-30yr examples — gotchas.md § Signal surprises
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — bulk_create(), QuerySet.update(), and bulk_update() send NO pre_save/post_save

**Simple — right**

```python
from django.db import models


class Invoice(models.Model):
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    total_cents = models.IntegerField(default=0)

    def save(self, *args, **kwargs):
        self.total_cents = int(self.amount * 100)
        super().save(*args, **kwargs)


def import_invoices(rows):
    objs = [Invoice(amount=r["amount"]) for r in rows]
    for obj in objs:
        obj.total_cents = int(obj.amount * 100)
    Invoice.objects.bulk_create(objs)
```

**Simple — wrong** — violates: "any invariant maintained in a signal or overridden `save()` silently breaks at every bulk call site"

```python
from django.db import models


class Invoice(models.Model):
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    total_cents = models.IntegerField(default=0)

    def save(self, *args, **kwargs):
        self.total_cents = int(self.amount * 100)
        super().save(*args, **kwargs)


def import_invoices(rows):
    objs = [Invoice(amount=r["amount"]) for r in rows]
    Invoice.objects.bulk_create(objs)
```

Why it fails: `bulk_create()` inserts rows without calling `save()`, so `total_cents` stays at its default 0 for every imported invoice. Fix: replicate the derived-field computation inline before the bulk call (or ban `bulk_create` on this model).

**Complex — right**

```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Subscription(models.Model):
    status = models.CharField(max_length=20)
    search_blob = models.TextField(default="")


@receiver(post_save, sender=Subscription)
def refresh_search_blob(sender, instance, **kwargs):
    Subscription.objects.filter(pk=instance.pk).update(
        search_blob=f"{instance.status}".lower()
    )


def expire_stale_subscriptions(cutoff):
    stale = Subscription.objects.filter(status="active", updated_before=cutoff)
    ids = list(stale.values_list("pk", flat=True))
    stale.update(status="expired")
    for pk in ids:
        Subscription.objects.filter(pk=pk).update(search_blob="expired")
```

**Complex — wrong**

```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Subscription(models.Model):
    status = models.CharField(max_length=20)
    search_blob = models.TextField(default="")


@receiver(post_save, sender=Subscription)
def refresh_search_blob(sender, instance, **kwargs):
    Subscription.objects.filter(pk=instance.pk).update(
        search_blob=f"{instance.status}".lower()
    )


def expire_stale_subscriptions(cutoff):
    Subscription.objects.filter(
        status="active", updated_before=cutoff
    ).update(status="expired")
```

Why it fails: `QuerySet.update()` issues one UPDATE and sends no `post_save`, so `refresh_search_blob` never runs and `search_blob` still reads "active" for every expired row. Fix: recompute the denormalized field in the same code path (loop-update by pk, or a follow-up `update()`).

### §2 — queryset.delete() sends pre_delete/post_delete but Model.delete() not called on related

**Simple — right**

```python
from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver


class Attachment(models.Model):
    blob_key = models.CharField(max_length=200)


@receiver(post_delete, sender=Attachment)
def purge_blob(sender, instance, **kwargs):
    delete_object_storage(instance.blob_key)


def delete_object_storage(key):
    pass
```

**Simple — wrong** — violates: "cleanup living in an overridden `delete()` is skipped for cascades and bulk deletes"

```python
from django.db import models


class Attachment(models.Model):
    blob_key = models.CharField(max_length=200)

    def delete(self, *args, **kwargs):
        delete_object_storage(self.blob_key)
        super().delete(*args, **kwargs)


def delete_object_storage(key):
    pass


def clear_attachments(post_id):
    Attachment.objects.filter(post_id=post_id).delete()
```

Why it fails: `queryset.delete()` never calls the model's overridden `delete()`, so the blob purge is skipped and object storage leaks for every bulk-deleted attachment. Fix: move the cleanup into a `post_delete` receiver, which DOES fire on cascades and bulk deletes.

**Complex — right**

```python
from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver


class Document(models.Model):
    title = models.CharField(max_length=200)


class Page(models.Model):
    document = models.ForeignKey(
        Document, on_delete=models.CASCADE, related_name="pages"
    )
    thumbnail_key = models.CharField(max_length=200)


@receiver(post_delete, sender=Page)
def purge_thumbnail(sender, instance, **kwargs):
    delete_object_storage(instance.thumbnail_key)


def delete_object_storage(key):
    pass


def delete_document(document_id):
    Document.objects.filter(pk=document_id).delete()
```

**Complex — wrong**

```python
from django.db import models


class Document(models.Model):
    title = models.CharField(max_length=200)


class Page(models.Model):
    document = models.ForeignKey(
        Document, on_delete=models.CASCADE, related_name="pages"
    )
    thumbnail_key = models.CharField(max_length=200)

    def delete(self, *args, **kwargs):
        delete_object_storage(self.thumbnail_key)
        super().delete(*args, **kwargs)


def delete_object_storage(key):
    pass


def delete_document(document_id):
    Document.objects.filter(pk=document_id).delete()
```

Why it fails: deleting the `Document` cascades to its `Page` rows via the FK, but `Model.delete()` is not called on cascaded related objects, so `Page.delete()` and its thumbnail purge never run. Fix: put per-object cleanup in a `post_delete` receiver on `Page`, not in an overridden `delete()`.

### §3 — Every post_save/pre_save receiver MUST start with if raw: return

**Simple — right**

```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Account(models.Model):
    owner_id = models.IntegerField()


class Profile(models.Model):
    account = models.OneToOneField(Account, on_delete=models.CASCADE)


@receiver(post_save, sender=Account)
def ensure_profile(sender, instance, created, raw, **kwargs):
    if raw:
        return
    if created:
        Profile.objects.create(account=instance)
```

**Simple — wrong** — violates: "Every `post_save`/`pre_save` receiver MUST start with `if raw: return`"

```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Account(models.Model):
    owner_id = models.IntegerField()


class Profile(models.Model):
    account = models.OneToOneField(Account, on_delete=models.CASCADE)


@receiver(post_save, sender=Account)
def ensure_profile(sender, instance, created, **kwargs):
    if created:
        Profile.objects.create(account=instance)
```

Why it fails: during `loaddata`, `raw=True` and the DB may be inconsistent; the receiver creates a `Profile` even when the fixture already contains one, causing `IntegrityError` or duplicate-driven flakiness in fixture-loading tests. Fix: guard every `post_save`/`pre_save` receiver with `if raw: return`.

**Complex — right**

```python
from django.db import models
from django.db.models.signals import pre_save
from django.dispatch import receiver
from django.utils.text import slugify


class Article(models.Model):
    title = models.CharField(max_length=200)
    slug = models.SlugField(unique=True)


@receiver(pre_save, sender=Article)
def assign_slug(sender, instance, raw, **kwargs):
    if raw:
        return
    if not instance.slug:
        instance.slug = slugify(instance.title)


def load_seed_fixtures():
    from django.core.management import call_command

    call_command("loaddata", "articles.json")
```

**Complex — wrong**

```python
from django.db import models
from django.db.models.signals import pre_save
from django.dispatch import receiver
from django.utils.text import slugify


class Article(models.Model):
    title = models.CharField(max_length=200)
    slug = models.SlugField(unique=True)


@receiver(pre_save, sender=Article)
def assign_slug(sender, instance, **kwargs):
    instance.slug = slugify(instance.title)


def load_seed_fixtures():
    from django.core.management import call_command

    call_command("loaddata", "articles.json")
```

Why it fails: `loaddata` fires `pre_save` with `raw=True`, so this receiver runs during fixture loading and unconditionally replaces every slug with a fresh slugify of the title, silently rewriting the fixture-provided `slug` values that were intended to be inserted verbatim. Fix: start `assign_slug` with `if raw: return` so fixture data is inserted verbatim.

### §4 — m2m_changed semantics asymmetric: pk_set may be subset; receivers must not treat as ground truth

**Simple — right**

```python
from django.db import models
from django.db.models.signals import m2m_changed
from django.dispatch import receiver


class Tag(models.Model):
    name = models.CharField(max_length=50)


class Post(models.Model):
    tags = models.ManyToManyField(Tag, related_name="posts")
    tag_count = models.IntegerField(default=0)


@receiver(m2m_changed, sender=Post.tags.through)
def sync_tag_count(sender, instance, action, **kwargs):
    if action in ("post_add", "post_remove", "post_clear"):
        instance.tag_count = instance.tags.count()
        instance.save(update_fields=["tag_count"])
```

**Simple — wrong** — violates: "receivers must not treat `pk_set` as ground truth of change"

```python
from django.db import models
from django.db.models.signals import m2m_changed
from django.dispatch import receiver


class Tag(models.Model):
    name = models.CharField(max_length=50)


class Post(models.Model):
    tags = models.ManyToManyField(Tag, related_name="posts")
    tag_count = models.IntegerField(default=0)


@receiver(m2m_changed, sender=Post.tags.through)
def sync_tag_count(sender, instance, action, pk_set, **kwargs):
    if action == "post_add":
        instance.tag_count += len(pk_set)
        instance.save(update_fields=["tag_count"])
    elif action == "post_remove":
        instance.tag_count -= len(pk_set)
        instance.save(update_fields=["tag_count"])
```

Why it fails: on `post_add`, `pk_set` is filtered to newly added rows and may be a subset of what was submitted, so adding an already-attached tag undercounts and the running total drifts; on `post_remove`, `pk_set` contains submitted pks even when they had no effect, so removing a tag that was never attached over-subtracts. The receiver also ignores `post_clear` entirely (it falls through both branches), so `clear()` leaves `tag_count` stale. Fix: recompute the count from the relation itself on every mutating action instead of trusting `pk_set` sizes.

**Complex — right**

```python
from django.db import models
from django.db.models.signals import m2m_changed
from django.dispatch import receiver


class Permission(models.Model):
    code = models.CharField(max_length=50)


class Role(models.Model):
    permissions = models.ManyToManyField(Permission, related_name="roles")


class AccessCacheEntry(models.Model):
    role = models.OneToOneField(Role, on_delete=models.CASCADE)
    codes_csv = models.TextField(default="")


@receiver(m2m_changed, sender=Role.permissions.through)
def rebuild_access_cache(sender, instance, action, **kwargs):
    if action not in ("post_add", "post_remove", "post_clear"):
        return
    codes = list(instance.permissions.values_list("code", flat=True))
    AccessCacheEntry.objects.update_or_create(
        role=instance, defaults={"codes_csv": ",".join(codes)}
    )
```

**Complex — wrong**

```python
from django.db import models
from django.db.models.signals import m2m_changed
from django.dispatch import receiver


class Permission(models.Model):
    code = models.CharField(max_length=50)


class Role(models.Model):
    permissions = models.ManyToManyField(Permission, related_name="roles")


class AccessCacheEntry(models.Model):
    role = models.OneToOneField(Role, on_delete=models.CASCADE)
    codes_csv = models.TextField(default="")


@receiver(m2m_changed, sender=Role.permissions.through)
def rebuild_access_cache(sender, instance, action, pk_set, **kwargs):
    if action == "post_add":
        added = Permission.objects.filter(pk__in=pk_set)
        entry, _ = AccessCacheEntry.objects.get_or_create(role=instance)
        existing = entry.codes_csv.split(",") if entry.codes_csv else []
        entry.codes_csv = ",".join(existing + [p.code for p in added])
        entry.save(update_fields=["codes_csv"])
```

Why it fails: `pk_set` on `post_add` excludes permissions already attached, so re-adding a mixed set undercounts; the receiver also ignores `post_remove`/`post_clear` (`pk_set=None`), leaving the cache stale after any removal. Fix: rebuild the cached value from `instance.permissions` on every mutating action rather than diffing `pk_set`.

### §5 — Signal handlers connected as local functions are weakly referenced — pass weak=False

**Simple — right**

```python
from django.db import models
from django.db.models.signals import post_save


class Ledger(models.Model):
    balance = models.IntegerField(default=0)


def register_audit_hook(audit_sink):
    def on_save(sender, instance, **kwargs):
        audit_sink.record(instance.pk)

    post_save.connect(on_save, sender=Ledger, weak=False)
    return on_save
```

**Simple — wrong** — violates: "Signal handlers connected as local functions are weakly referenced and can be garbage-collected mid-run ... pass `weak=False`"

```python
from django.db import models
from django.db.models.signals import post_save


class Ledger(models.Model):
    balance = models.IntegerField(default=0)


def register_audit_hook(audit_sink):
    def on_save(sender, instance, **kwargs):
        audit_sink.record(instance.pk)

    post_save.connect(on_save, sender=Ledger)
```

Why it fails: `on_save` is a local function held only by the default weak reference; once `register_audit_hook` returns and the closure is garbage-collected, the receiver silently stops firing. Fix: pass `weak=False` (and keep a reference to the handler).

**Complex — right**

```python
from django.apps import AppConfig
from django.db.models.signals import post_save


class BillingConfig(AppConfig):
    name = "billing"

    def ready(self):
        from billing.models import Payment

        def notify_settlement(sender, instance, created, **kwargs):
            if created:
                enqueue_settlement(instance.pk)

        self._settlement_receiver = notify_settlement
        post_save.connect(
            notify_settlement, sender=Payment, weak=False,
            dispatch_uid="billing.notify_settlement",
        )


def enqueue_settlement(pk):
    pass
```

**Complex — wrong**

```python
from django.apps import AppConfig
from django.db.models.signals import post_save


class BillingConfig(AppConfig):
    name = "billing"

    def ready(self):
        from billing.models import Payment

        def notify_settlement(sender, instance, created, **kwargs):
            if created:
                enqueue_settlement(instance.pk)

        post_save.connect(
            notify_settlement, sender=Payment,
            dispatch_uid="billing.notify_settlement",
        )


def enqueue_settlement(pk):
    pass
```

Why it fails: `notify_settlement` is a nested function connected weakly with no surviving strong reference; after `ready()` returns it becomes eligible for garbage collection, so settlement notifications fire in dev but "sometimes don't fire" once the closure is collected. Fix: connect with `weak=False` and retain a reference on the AppConfig instance.

### §6 — If you override __init__/save/delete you must call super() or signals stop being sent

**Simple — right**

```python
from django.db import models


class Ticket(models.Model):
    title = models.CharField(max_length=200)
    normalized_title = models.CharField(max_length=200, blank=True)

    def save(self, *args, **kwargs):
        self.normalized_title = self.title.strip().lower()
        super().save(*args, **kwargs)
```

**Simple — wrong** — violates: "If you override `__init__`/`save`/`delete` you must call `super()` or the signals stop being sent entirely"

```python
from django.db import models


class Ticket(models.Model):
    title = models.CharField(max_length=200)
    normalized_title = models.CharField(max_length=200, blank=True)

    def save(self, *args, **kwargs):
        self.normalized_title = self.title.strip().lower()
        models.Model.objects  # no super().save() call
```

Why it fails: the override never calls `super().save()`, so the row is never written and neither `pre_save` nor `post_save` fires; downstream receivers silently go dark. Fix: always call `super().save(*args, **kwargs)` from the override.

**Complex — right**

```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Order(models.Model):
    reference = models.CharField(max_length=40, blank=True)
    placed = models.BooleanField(default=False)

    def save(self, *args, **kwargs):
        if not self.reference:
            self.reference = f"ORD-{self.pk or 'new'}"
        super().save(*args, **kwargs)


@receiver(post_save, sender=Order)
def index_order(sender, instance, raw, **kwargs):
    if raw:
        return
    push_to_search_index(instance.pk)


def push_to_search_index(pk):
    pass
```

**Complex — wrong**

```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Order(models.Model):
    reference = models.CharField(max_length=40, blank=True)
    placed = models.BooleanField(default=False)

    def save(self, *args, **kwargs):
        if not self.reference:
            self.reference = f"ORD-{self.pk or 'new'}"
        for field in kwargs.get("update_fields", []):
            setattr(self, field, getattr(self, field))


@receiver(post_save, sender=Order)
def index_order(sender, instance, raw, **kwargs):
    if raw:
        return
    push_to_search_index(instance.pk)


def push_to_search_index(pk):
    pass
```

Why it fails: the overridden `save()` mutates `reference` in memory but never calls `super().save()`, so the row is never written and `post_save` never dispatches for `Order`; `index_order` never runs and the search index drifts out of sync. Fix: call `super().save(*args, **kwargs)` as the last line of the override.

### §7 — Since Django 5.1, admin delete_selected logs via bulk_create; no pre_save/post_save for LogEntry

**Simple — right**

```python  # Django 5.1+
from django.contrib.admin.models import LogEntry


def count_recent_admin_deletions(since):
    return LogEntry.objects.filter(
        action_flag=3, action_time__gte=since
    ).count()
```

**Simple — wrong** — violates: "no `pre_save`/`post_save` fire for `LogEntry` on bulk admin deletions"

```python  # Django 5.1+
from django.contrib.admin.models import LogEntry
from django.db.models.signals import post_save
from django.dispatch import receiver


@receiver(post_save, sender=LogEntry)
def mirror_admin_action(sender, instance, created, **kwargs):
    if created and instance.action_flag == 3:
        mirror_to_audit_stream(instance.object_id)


def mirror_to_audit_stream(object_id):
    pass
```

Why it fails: since Django 5.1 the admin's `delete_selected` writes `LogEntry` rows via `bulk_create`, which sends no `post_save`, so bulk admin deletions are never mirrored to the audit stream. Fix: hook the deletion event via a `post_delete` receiver on the deleted model or override `ModelAdmin.log_deletions`, not `post_save` on `LogEntry`.

**Complex — right**

```python  # Django 5.1+
from django.contrib import admin
from django.db import models


class Campaign(models.Model):
    name = models.CharField(max_length=200)


class AuditRecord(models.Model):
    object_id = models.CharField(max_length=40)
    kind = models.CharField(max_length=20)


@admin.register(Campaign)
class CampaignAdmin(admin.ModelAdmin):
    def log_deletions(self, request, queryset):
        entries = super().log_deletions(request, queryset)
        AuditRecord.objects.bulk_create(
            [AuditRecord(object_id=str(obj.pk), kind="delete") for obj in queryset]
        )
        return entries
```

**Complex — wrong**

```python  # Django 5.1+
from django.contrib import admin
from django.contrib.admin.models import LogEntry
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Campaign(models.Model):
    name = models.CharField(max_length=200)


class AuditRecord(models.Model):
    object_id = models.CharField(max_length=40)
    kind = models.CharField(max_length=20)


@admin.register(Campaign)
class CampaignAdmin(admin.ModelAdmin):
    pass


@receiver(post_save, sender=LogEntry)
def build_audit_record(sender, instance, created, **kwargs):
    if created and instance.action_flag == 3:
        AuditRecord.objects.create(
            object_id=str(instance.object_id), kind="delete"
        )
```

Why it fails: relying on `post_save` for `LogEntry` captures single-object admin deletes but misses every bulk `delete_selected` action, because Django 5.1 records those log rows through `bulk_create` (no `post_save`) — the audit trail loses all bulk deletions. Fix: override `ModelAdmin.log_deletions` (or use the model's `post_delete`) so bulk admin deletes are captured.
