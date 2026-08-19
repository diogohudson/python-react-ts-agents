# djg-30yr examples — gotchas.md § Deletion & cascades
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — on_delete doesn't create SQL constraint — Django emulates CASCADE in Python

**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey("Account", on_delete=models.PROTECT)


def delete_account(account):
    account.delete()
```

**Simple — wrong** — violates: "on_delete doesn't create an SQL constraint in the database"
```sql
DELETE FROM billing_account WHERE id = 42;
```
Why it fails: the raw DELETE bypasses the ORM, and because there is no DB-level FK constraint, `billing_invoice.account_id = 42` rows are left dangling — no ON DELETE CASCADE fires. Fix: delete through the ORM (`account.delete()`) so Django's Python-level emulation cascades, or add a DB constraint.

**Complex — right**
```python
from django.db import migrations


def dedupe_orphaned_invoices(apps, schema_editor):
    Invoice = apps.get_model("billing", "Invoice")
    Account = apps.get_model("billing", "Account")
    live_ids = set(Account.objects.values_list("id", flat=True))
    Invoice.objects.exclude(account_id__in=live_ids).delete()


class Migration(migrations.Migration):
    dependencies = [("billing", "0007_account")]
    operations = [
        migrations.RunPython(dedupe_orphaned_invoices, migrations.RunPython.noop),
    ]
```

**Complex — wrong**
```python
from django.db import connection


def purge_expired_accounts(cutoff):
    with connection.cursor() as cursor:
        cursor.execute("DELETE FROM billing_account WHERE closed_at < %s", [cutoff])
```
Why it fails: the raw SQL purge deletes accounts without touching `billing_invoice`, and since `on_delete=CASCADE` lives only in Python, the invoices are orphaned with no error. Fix: iterate the doomed queryset and call `.delete()` on the ORM so cascades run, or manage a DB FK with ON DELETE CASCADE.

### §2 — Default to on_delete=models.PROTECT for FKs to reference/tenant data

**Simple — right**
```python
from django.db import models


class Membership(models.Model):
    tenant = models.ForeignKey("Tenant", on_delete=models.PROTECT)
```

**Simple — wrong** — violates: "Default to on_delete=models.PROTECT ... for FKs to reference/tenant data"
```python
from django.db import models


class Membership(models.Model):
    tenant = models.ForeignKey("Tenant", on_delete=models.CASCADE)
```
Why it fails: `CASCADE` on a tenant FK means deleting one tenant silently wipes every membership under it with no `ProtectedError` guardrail. Fix: use `on_delete=models.PROTECT` for reference/tenant FKs; reserve `CASCADE` for genuinely worthless child data.

**Complex — right**
```python
from django.db import models
from django.db.models.deletion import ProtectedError
from rest_framework import status
from rest_framework.response import Response
from rest_framework.views import APIView


class Organization(models.Model):
    name = models.CharField(max_length=200)


class Project(models.Model):
    organization = models.ForeignKey(Organization, on_delete=models.PROTECT)


class OrganizationDeleteView(APIView):
    def delete(self, request, pk):
        org = Organization.objects.get(pk=pk)
        try:
            org.delete()
        except ProtectedError:
            return Response(
                {"detail": "Organization has projects; archive them first."},
                status=status.HTTP_409_CONFLICT,
            )
        return Response(status=status.HTTP_204_NO_CONTENT)
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import status
from rest_framework.response import Response
from rest_framework.views import APIView


class Organization(models.Model):
    name = models.CharField(max_length=200)


class Project(models.Model):
    organization = models.ForeignKey(Organization, on_delete=models.CASCADE)


class OrganizationDeleteView(APIView):
    def delete(self, request, pk):
        Organization.objects.get(pk=pk).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
```
Why it fails: the `CASCADE` FK to tenant-scoped `Organization` turns one `DELETE /orgs/{pk}/` into a silent bulk wipe of every `Project`, with no `ProtectedError` to catch. Fix: declare `on_delete=models.PROTECT` and let the view surface the `ProtectedError` as a 409.

### §3 — Deleting parent fetches ALL doomed descendants into memory; fast-delete only with no signals

**Simple — right**
```python
from django.db import models


class Event(models.Model):
    payload = models.JSONField()


def prune_events(before):
    Event.objects.filter(created_at__lt=before).delete()
```

**Simple — wrong** — violates: "merely registering a post_delete receiver on a model turns mass deletes into memory bombs"
```python
from django.db.models.signals import post_delete
from django.dispatch import receiver

from myapp.models import Event


@receiver(post_delete, sender=Event)
def log_event_deletion(sender, instance, **kwargs):
    pass
```
Why it fails: registering any `post_delete` receiver disqualifies the no-SELECT fast-delete path, so a mass delete now SELECTs every doomed row into memory to dispatch signals. Fix: drop the per-row receiver and do cleanup in a single bulk step, or gate deletes through batching.

**Complex — right**
```python
from celery import shared_task
from django.db import models


class AuditRecord(models.Model):
    created_at = models.DateTimeField()

    class Meta:
        indexes = [models.Index(fields=["created_at"])]


@shared_task
def prune_audit_records(cutoff, batch_size=5000):
    while True:
        batch_ids = list(
            AuditRecord.objects.filter(created_at__lt=cutoff)
            .values_list("id", flat=True)[:batch_size]
        )
        if not batch_ids:
            break
        AuditRecord.objects.filter(id__in=batch_ids).delete()
```

**Complex — wrong**
```python
from celery import shared_task
from django.db.models.signals import post_delete
from django.dispatch import receiver

from myapp.models import AuditRecord


@receiver(post_delete, sender=AuditRecord)
def emit_audit_metric(sender, instance, **kwargs):
    pass


@shared_task
def prune_audit_records(cutoff):
    AuditRecord.objects.filter(created_at__lt=cutoff).delete()
```
Why it fails: the `post_delete` receiver forces Django off the fast-delete path, so the unbatched `.delete()` fetches millions of doomed `AuditRecord` rows into worker memory to dispatch per-row signals. Fix: remove the per-row receiver and delete in id-keyed batches so no signal-driven SELECT explodes.

### §4 — Cascade deletes send pre_delete/post_delete but never call Model.delete() on related models

**Simple — right**
```python
from django.db.models.signals import post_delete
from django.dispatch import receiver

from myapp.models import Attachment


@receiver(post_delete, sender=Attachment)
def remove_blob(sender, instance, **kwargs):
    instance.file.storage.delete(instance.file.name)
```

**Simple — wrong** — violates: "Cascade deletes ... never call Model.delete() on related models — don't put file/S3 cleanup in delete() overrides"
```python
from django.db import models


class Attachment(models.Model):
    file = models.FileField()

    def delete(self, *args, **kwargs):
        self.file.storage.delete(self.file.name)
        super().delete(*args, **kwargs)
```
Why it fails: when the parent cascades, Django deletes the `Attachment` rows without calling their `delete()`, so this override never runs and blobs leak. Fix: move blob cleanup into a `post_delete` receiver, which fires for cascaded objects.

**Complex — right**
```python
from django.db import models
from django.db.models.signals import post_delete
from django.dispatch import receiver


class Document(models.Model):
    title = models.CharField(max_length=200)


class RenderedPage(models.Model):
    document = models.ForeignKey(Document, on_delete=models.CASCADE)
    image = models.FileField()


@receiver(post_delete, sender=RenderedPage)
def delete_rendered_image(sender, instance, **kwargs):
    if instance.image:
        instance.image.storage.delete(instance.image.name)


def delete_document(document_id):
    Document.objects.get(pk=document_id).delete()
```

**Complex — wrong**
```python
from django.db import models


class Document(models.Model):
    title = models.CharField(max_length=200)


class RenderedPage(models.Model):
    document = models.ForeignKey(Document, on_delete=models.CASCADE)
    image = models.FileField()

    def delete(self, *args, **kwargs):
        if self.image:
            self.image.storage.delete(self.image.name)
        super().delete(*args, **kwargs)


def delete_document(document_id):
    Document.objects.get(pk=document_id).delete()
```
Why it fails: `Document.delete()` cascades to `RenderedPage` rows without invoking their `delete()`, so `delete_rendered_image` cleanup is skipped and the S3 images are orphaned. Fix: relocate the storage cleanup to a `post_delete` receiver, which cascades honor.

### §5 — GFKs cannot be queried with filter()/exclude(); filter on (content_type, object_id)

**Simple — right**
```python
from django.contrib.contenttypes.models import ContentType

from myapp.models import TaggedItem


def tags_for(obj):
    ct = ContentType.objects.get_for_model(obj)
    return TaggedItem.objects.filter(content_type=ct, object_id=obj.pk)
```

**Simple — wrong** — violates: "you cannot use such fields directly with filters (filter() and exclude() ...)"
```python
from myapp.models import TaggedItem


def tags_for(obj):
    return TaggedItem.objects.filter(content_object=obj)
```
Why it fails: `content_object` is a `GenericForeignKey`, which is not a real DB column, so the ORM cannot translate `filter(content_object=obj)` into SQL and raises. Fix: filter on the concrete `content_type` and `object_id` columns.

**Complex — right**
```python
from django.contrib.contenttypes.models import ContentType
from rest_framework.response import Response
from rest_framework.views import APIView

from myapp.models import Comment, Article


class ArticleCommentsView(APIView):
    def get(self, request, article_id):
        article = Article.objects.get(pk=article_id)
        ct = ContentType.objects.get_for_model(Article)
        comments = Comment.objects.filter(
            content_type=ct, object_id=article.pk
        ).order_by("created_at")
        return Response({"count": comments.count()})
```

**Complex — wrong**
```python
from rest_framework.response import Response
from rest_framework.views import APIView

from myapp.models import Comment, Article


class ArticleCommentsView(APIView):
    def get(self, request, article_id):
        article = Article.objects.get(pk=article_id)
        comments = Comment.objects.filter(content_object=article).order_by(
            "created_at"
        )
        return Response({"count": comments.count()})
```
Why it fails: `Comment.content_object` is a GFK with no backing column, so `filter(content_object=article)` cannot compile to SQL and raises before the view returns. Fix: resolve the `ContentType` and filter on `content_type` + `object_id`.

### §6 — Database index NOT automatically created on GenericForeignKey; declare composite Meta.indexes

**Simple — right**
```python
from django.contrib.contenttypes.fields import GenericForeignKey
from django.contrib.contenttypes.models import ContentType
from django.db import models


class TaggedItem(models.Model):
    content_type = models.ForeignKey(ContentType, on_delete=models.CASCADE)
    object_id = models.PositiveIntegerField()
    content_object = GenericForeignKey("content_type", "object_id")

    class Meta:
        indexes = [models.Index(fields=["content_type", "object_id"])]
```

**Simple — wrong** — violates: "A database index is NOT automatically created on the GenericForeignKey ... MUST declare Meta.indexes"
```python
from django.contrib.contenttypes.fields import GenericForeignKey
from django.contrib.contenttypes.models import ContentType
from django.db import models


class TaggedItem(models.Model):
    content_type = models.ForeignKey(ContentType, on_delete=models.CASCADE)
    object_id = models.PositiveIntegerField()
    content_object = GenericForeignKey("content_type", "object_id")
```
Why it fails: Django creates no index on the GFK's `(content_type, object_id)` pair, so every lookup that filters both columns seq-scans the table. Fix: add `Meta.indexes = [models.Index(fields=["content_type", "object_id"])]`.

**Complex — right**
```python
from django.contrib.contenttypes.fields import GenericForeignKey
from django.contrib.contenttypes.models import ContentType
from django.db import migrations, models


class Activity(models.Model):
    content_type = models.ForeignKey(ContentType, on_delete=models.CASCADE)
    object_id = models.PositiveIntegerField()
    subject = GenericForeignKey("content_type", "object_id")

    class Meta:
        indexes = [
            models.Index(
                fields=["content_type", "object_id"], name="activity_gfk_idx"
            )
        ]


class Migration(migrations.Migration):
    dependencies = [("feed", "0003_activity")]
    operations = [
        migrations.AddIndex(
            "activity",
            models.Index(
                fields=["content_type", "object_id"], name="activity_gfk_idx"
            ),
        ),
    ]
```

**Complex — wrong**
```python
from django.contrib.contenttypes.fields import GenericForeignKey
from django.contrib.contenttypes.models import ContentType
from django.db import models


class Activity(models.Model):
    content_type = models.ForeignKey(ContentType, on_delete=models.CASCADE)
    object_id = models.PositiveIntegerField()
    subject = GenericForeignKey("content_type", "object_id")


def activities_for(obj):
    ct = ContentType.objects.get_for_model(obj)
    return Activity.objects.filter(content_type=ct, object_id=obj.pk)
```
Why it fails: `Activity` has no composite `(content_type, object_id)` index, so `activities_for` seq-scans the whole table on every call once the feed grows. Fix: declare `Meta.indexes` with the composite index and ship the matching `AddIndex` migration.

### §7 — GFK: no FK constraint and no on_delete; deleting target leaves dangling rows unless GenericRelation

**Simple — right**
```python
from django.contrib.contenttypes.fields import GenericRelation
from django.db import models


class Photo(models.Model):
    caption = models.CharField(max_length=200)
    tags = GenericRelation("TaggedItem")
```

**Simple — wrong** — violates: "There is no FK constraint and no on_delete: deleting the target leaves dangling GFK rows UNLESS the target model declares a GenericRelation"
```python
from django.db import models


class Photo(models.Model):
    caption = models.CharField(max_length=200)
```
Why it fails: without a `GenericRelation`, deleting a `Photo` leaves its `TaggedItem` GFK rows pointing at a now-missing `object_id`, and no constraint or `on_delete` cleans them up. Fix: declare `tags = GenericRelation("TaggedItem")` on the target so its GFK rows cascade — or accept and sweep the dangling rows deliberately.

**Complex — right**
```python
from django.contrib.contenttypes.fields import (
    GenericForeignKey,
    GenericRelation,
)
from django.contrib.contenttypes.models import ContentType
from django.db import models


class Reaction(models.Model):
    content_type = models.ForeignKey(ContentType, on_delete=models.CASCADE)
    object_id = models.PositiveIntegerField()
    target = GenericForeignKey("content_type", "object_id")

    class Meta:
        indexes = [models.Index(fields=["content_type", "object_id"])]


class Post(models.Model):
    body = models.TextField()
    reactions = GenericRelation(Reaction)


def delete_post(post_id):
    Post.objects.get(pk=post_id).delete()
```

**Complex — wrong**
```python
from django.contrib.contenttypes.fields import GenericForeignKey
from django.contrib.contenttypes.models import ContentType
from django.db import models


class Reaction(models.Model):
    content_type = models.ForeignKey(ContentType, on_delete=models.CASCADE)
    object_id = models.PositiveIntegerField()
    target = GenericForeignKey("content_type", "object_id")

    class Meta:
        indexes = [models.Index(fields=["content_type", "object_id"])]


class Post(models.Model):
    body = models.TextField()


def delete_post(post_id):
    Post.objects.get(pk=post_id).delete()
```
Why it fails: `Post` declares no `GenericRelation`, so `delete_post` removes the post while its `Reaction` GFK rows keep pointing at the vanished `object_id` — no constraint reaps them. Fix: add `reactions = GenericRelation(Reaction)` to `Post` so its GFK rows are deleted with it.

### §8 — For heterogeneous targets use prefetch_related with GenericPrefetch; naive = query per row

**Simple — right**
```python  # Django 5.0+
from django.contrib.contenttypes.prefetch import GenericPrefetch

from ecomm.models import Review, Book, Album


def labels_for_reviews():
    prefetch = GenericPrefetch(
        "content_object",
        [Book.objects.all(), Album.objects.only("title")],
    )
    reviews = Review.objects.prefetch_related(prefetch).all()
    return [str(review.content_object) for review in reviews]
```

**Simple — wrong** — violates: "naive iteration over gfk.content_object is one query per row"
```python
from ecomm.models import Review


def labels_for_reviews():
    reviews = Review.objects.all()
    return [str(review.content_object) for review in reviews]
```
Why it fails: each `review.content_object` access performs its own SELECT to resolve the GFK, so iterating N `Review` rows issues N extra queries. Fix: prefetch with `GenericPrefetch` (Django 5.0+), supplying one queryset per target `ContentType`.

**Complex — right**
```python  # Django 5.0+
from django.contrib.contenttypes.prefetch import GenericPrefetch
from rest_framework.response import Response
from rest_framework.views import APIView

from myapp.models import TaggedItem, Bookmark, Animal


class TagFeedView(APIView):
    def get(self, request):
        prefetch = GenericPrefetch(
            "content_object",
            [Bookmark.objects.all(), Animal.objects.only("name")],
        )
        items = TaggedItem.objects.prefetch_related(prefetch).all()
        labels = [str(item.content_object) for item in items]
        return Response({"labels": labels})
```

**Complex — wrong** — violates: "naive iteration over gfk.content_object is one query per row"
```python
from rest_framework.response import Response
from rest_framework.views import APIView

from myapp.models import TaggedItem


class TagFeedView(APIView):
    def get(self, request):
        items = TaggedItem.objects.all()
        labels = [str(item.content_object) for item in items]
        return Response({"labels": labels})
```
Why it fails: each `item.content_object` access resolves the GFK with its own SELECT, so iterating N `TaggedItem` rows fires N extra queries. Fix: prefetch the GFK with `GenericPrefetch` (Django 5.0+), passing one queryset per target `ContentType`.

### §9 — object_id is typically text/char while targets have int/uuid pks — implicit casts kill index usage

**Simple — right**
```sql
SELECT g.id
FROM feed_activity g
JOIN blog_post t ON t.id = g.object_id::int
WHERE g.content_type_id = 7;
```

**Simple — wrong** — violates: "implicit casts kill index usage on the join you hand-write"
```sql
SELECT g.id
FROM feed_activity g
JOIN blog_post t ON CAST(t.id AS text) = g.object_id
WHERE g.content_type_id = 7;
```
Why it fails: casting the indexed integer `t.id` to text to match the char `object_id` makes the planner ignore `blog_post`'s pk index and seq-scan. Fix: cast the char `object_id` to the target pk type (`g.object_id::int`) so the join hits the indexed side.

**Complex — right**
```sql
SELECT count(*)
FROM feed_activity g
LEFT JOIN blog_post t ON t.id = g.object_id::int
WHERE g.content_type_id = 7
  AND t.id IS NULL;
```

**Complex — wrong**
```sql
SELECT count(*)
FROM feed_activity g
LEFT JOIN blog_post t ON t.id::text = g.object_id
WHERE g.content_type_id = 7
  AND t.id IS NULL;
```
Why it fails: the dangling-reference sweep casts every `blog_post.id` to text to compare against the char `object_id`, defeating the pk index and forcing a full scan on a large table. Fix: convert the char `object_id` to the pk type (`g.object_id::int`) so the join uses `blog_post`'s integer index.
