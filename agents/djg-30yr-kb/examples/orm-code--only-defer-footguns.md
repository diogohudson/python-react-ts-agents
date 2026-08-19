# djg-30yr examples — orm-code.md § only()/defer() footguns
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Treat only()/defer() as last-resort for wide

**Simple — right**
```python
from django.db import models


class Article(models.Model):
    headline = models.CharField(max_length=200)
    body = models.TextField()
    raw_payload = models.JSONField()


def list_headlines():
    return list(Article.objects.only("headline"))
```

**Simple — wrong** — violates: "last-resort optimizations for wide text/JSON columns only ... ONE EXTRA QUERY PER INSTANCE"
```python
from django.db import models


class Article(models.Model):
    headline = models.CharField(max_length=200)
    body = models.TextField()
    raw_payload = models.JSONField()


def render_summaries():
    articles = Article.objects.only("headline")
    return [f"{a.headline}: {a.body[:80]}" for a in articles]
```

Why it fails: `body` was deferred, so touching `a.body` in the loop issues one SELECT per row — a self-inflicted N+1. Fix: drop `only()` here, or include `body` in the `only()` list.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets


class NewsArticle(models.Model):
    headline = models.CharField(max_length=200)
    summary = models.CharField(max_length=500)
    full_text = models.TextField()
    embedding = models.JSONField(default=dict)

    class Meta:
        db_table = "news_article"


class ArticleCardSerializer(serializers.ModelSerializer):
    class Meta:
        model = NewsArticle
        fields = ["id", "headline", "summary"]


class ArticleCardViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleCardSerializer

    def get_queryset(self):
        return NewsArticle.objects.only("headline", "summary").order_by("-id")
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class NewsArticle(models.Model):
    headline = models.CharField(max_length=200)
    summary = models.CharField(max_length=500)
    full_text = models.TextField()
    embedding = models.JSONField(default=dict)

    class Meta:
        db_table = "news_article"


class ArticleCardSerializer(serializers.ModelSerializer):
    class Meta:
        model = NewsArticle
        fields = ["id", "headline", "summary", "full_text"]


class ArticleCardViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleCardSerializer

    def get_queryset(self):
        return NewsArticle.objects.only("headline", "summary").order_by("-id")
```

Why it fails: the serializer exposes `full_text` but the queryset defers it via `only()`, so each serialized row re-queries the deferred column — a page of 25 becomes 26 queries. Fix: align the `only()` list with the serializer's declared fields (add `full_text` or drop it from the serializer).

### §2 — When adding only(), enumerate every field downstream

**Simple — right**
```python
from django.db import models


class Product(models.Model):
    name = models.CharField(max_length=120)
    sku = models.CharField(max_length=40)
    description = models.TextField()

    def get_absolute_url(self):
        return f"/products/{self.sku}/"


def linkable_names():
    return [(p.name, p.get_absolute_url()) for p in Product.objects.only("name", "sku")]
```

**Simple — wrong** — violates: "enumerate every field the downstream code touches — including fields used by ... get_absolute_url"
```python
from django.db import models


class Product(models.Model):
    name = models.CharField(max_length=120)
    sku = models.CharField(max_length=40)
    description = models.TextField()

    def get_absolute_url(self):
        return f"/products/{self.sku}/"


def linkable_names():
    return [(p.name, p.get_absolute_url()) for p in Product.objects.only("name")]
```

Why it fails: `get_absolute_url()` reads `self.sku`, which is not in the `only("name")` list, so every `get_absolute_url()` call reloads `sku` — one query per row. Fix: `only("name", "sku")` so the method's field is loaded up front.

**Complex — right**
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Invoice(models.Model):
    number = models.CharField(max_length=30)
    status = models.CharField(max_length=20)
    total_cents = models.IntegerField()
    notes = models.TextField(blank=True)

    class Meta:
        db_table = "invoice"


@receiver(post_save, sender=Invoice, dispatch_uid="invoice.audit_total")
def audit_total(sender, instance, **kwargs):
    AuditEntry.objects.create(number=instance.number, amount=instance.total_cents)


class AuditEntry(models.Model):
    number = models.CharField(max_length=30)
    amount = models.IntegerField()


def mark_all_sent():
    for invoice in Invoice.objects.only("number", "status", "total_cents"):
        invoice.status = "sent"
        invoice.save(update_fields=["status"])
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Invoice(models.Model):
    number = models.CharField(max_length=30)
    status = models.CharField(max_length=20)
    total_cents = models.IntegerField()
    notes = models.TextField(blank=True)

    class Meta:
        db_table = "invoice"


@receiver(post_save, sender=Invoice, dispatch_uid="invoice.audit_total")
def audit_total(sender, instance, **kwargs):
    AuditEntry.objects.create(number=instance.number, amount=instance.total_cents)


class AuditEntry(models.Model):
    number = models.CharField(max_length=30)
    amount = models.IntegerField()


def mark_all_sent():
    for invoice in Invoice.objects.only("number", "status"):
        invoice.status = "sent"
        invoice.save(update_fields=["status"])
```

Why it fails: the `post_save` receiver reads `instance.total_cents`, deferred by `only("number", "status")`, so each of the N saves fires an extra SELECT for `total_cents` inside the signal. Fix: include every signal-touched field in the `only()` list (`only("number", "status", "total_cents")`).

### §3 — only()/defer() chains don't accumulate as expected

**Simple — right**
```python
from django.db import models


class Post(models.Model):
    headline = models.CharField(max_length=200)
    body = models.TextField()
    footnotes = models.TextField()


def load_headline_and_body():
    return list(Post.objects.only("headline", "body"))
```

**Simple — wrong** — violates: ".only('body').only('headline') loads ONLY headline"
```python
from django.db import models


class Post(models.Model):
    headline = models.CharField(max_length=200)
    body = models.TextField()
    footnotes = models.TextField()


def load_headline_and_body():
    return list(Post.objects.only("body").only("headline"))
```

Why it fails: chained `only()` calls do not union — the last `only("headline")` replaces the set, so `body` is deferred and any later `.body` access re-queries. Fix: pass all wanted fields to a single `only("headline", "body")`.

**Complex — right**
```python
from django.db import models


class Document(models.Model):
    title = models.CharField(max_length=200)
    abstract = models.TextField()
    content = models.TextField()

    class Meta:
        db_table = "document"


class DocumentQuerySet(models.QuerySet):
    def index_fields(self):
        return self.only("title", "abstract")


def build_index():
    return [
        {"title": doc.title, "abstract": doc.abstract}
        for doc in Document.objects.all().index_fields()
    ]
```

**Complex — wrong**
```python
from django.db import models


class Document(models.Model):
    title = models.CharField(max_length=200)
    abstract = models.TextField()
    content = models.TextField()

    class Meta:
        db_table = "document"


class DocumentQuerySet(models.QuerySet):
    def index_fields(self):
        return self.only("title", "abstract").defer("abstract")


def build_index():
    return [
        {"title": doc.title, "abstract": doc.abstract}
        for doc in Document.objects.all().index_fields()
    ]
```

Why it fails: `.only("title", "abstract").defer("abstract")` reduces the loaded set to `title` only, so reading `doc.abstract` in the comprehension re-queries per row. Fix: read the chain literally and drop the contradicting `.defer("abstract")`.

### §4 — save() on deferred instance updates only loaded fields

**Simple — right**
```python
from django.db import models


class Contact(models.Model):
    email = models.EmailField()
    display_name = models.CharField(max_length=120)
    bio = models.TextField()


def set_display_name(pk, new_name):
    Contact.objects.filter(pk=pk).update(display_name=new_name)
```

**Simple — wrong** — violates: "save() on a deferred instance updates only loaded fields"
```python
from django.db import models


class Contact(models.Model):
    email = models.EmailField()
    display_name = models.CharField(max_length=120)
    bio = models.TextField()


def set_display_name(pk, new_name):
    contact = Contact.objects.only("id", "email").get(pk=pk)
    contact.display_name = new_name
    contact.save()
```

Why it fails: `contact` was loaded with `only("id", "email")`, so `display_name` is a deferred field; `save()` writes only the loaded columns, so the new `display_name` is omitted from the UPDATE and never persisted. Fix: use `Contact.objects.filter(pk=pk).update(display_name=new_name)` to target the column explicitly, or include `display_name` in the `only()` list.

**Complex — right**
```python
from django.db import models


class Webhook(models.Model):
    url = models.URLField()
    secret = models.CharField(max_length=200)
    revoked_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "webhook_config"


def rotate_secret(webhook_id, new_secret):
    Webhook.objects.filter(id=webhook_id).update(secret=new_secret)
```

**Complex — wrong**
```python
from django.db import models


class Webhook(models.Model):
    url = models.URLField()
    secret = models.CharField(max_length=200)
    revoked_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "webhook_config"


def rotate_secret(webhook_id, new_secret):
    webhook = Webhook.objects.only("id", "url").get(id=webhook_id)
    webhook.secret = new_secret
    webhook.save()
```

Why it fails: `secret` is deferred by the `only("id", "url")`; `save()` persists only loaded columns, so the rotated `secret` is silently dropped while the task reports success. Fix: use `Webhook.objects.filter(id=webhook_id).update(secret=new_secret)` so the write targets the deferred column directly.

### §5 — In async contexts, touching deferred field raises

**Simple — right**
```python
from django.db import models


class Report(models.Model):
    title = models.CharField(max_length=200)
    body = models.TextField()


async def load_titles():
    titles = []
    async for report in Report.objects.only("title"):
        titles.append(report.title)
    return titles
```

**Simple — wrong** — violates: "In async contexts, touching a deferred field raises SynchronousOnlyOperation instead of lazily loading"
```python
from django.db import models


class Report(models.Model):
    title = models.CharField(max_length=200)
    body = models.TextField()


async def load_bodies():
    bodies = []
    async for report in Report.objects.only("title"):
        bodies.append(report.body)
    return bodies
```

Why it fails: `body` is deferred; in an async context the implicit lazy reload for `report.body` cannot run and raises `SynchronousOnlyOperation` instead of silently querying. Fix: load the field up front (`only("title", "body")`) or read it inside `sync_to_async`.

**Complex — right**
```python
from asgiref.sync import sync_to_async
from django.db import models
from django.http import JsonResponse


class Task(models.Model):
    name = models.CharField(max_length=120)
    state = models.CharField(max_length=20)
    result_blob = models.JSONField(default=dict)

    class Meta:
        db_table = "task"


async def task_states_view(request):
    rows = await sync_to_async(list)(Task.objects.values("name", "state"))
    return JsonResponse({"tasks": rows})
```

**Complex — wrong**
```python
from asgiref.sync import sync_to_async
from django.db import models
from django.http import JsonResponse


class Task(models.Model):
    name = models.CharField(max_length=120)
    state = models.CharField(max_length=20)
    result_blob = models.JSONField(default=dict)

    class Meta:
        db_table = "task"


async def task_states_view(request):
    tasks = await sync_to_async(list)(Task.objects.only("name", "state"))
    payload = [{"name": t.name, "state": t.state, "result": t.result_blob} for t in tasks]
    return JsonResponse({"tasks": payload})
```

Why it fails: the queryset defers `result_blob`; reading `t.result_blob` inside the async view triggers an implicit reload that raises `SynchronousOnlyOperation`. Fix: select the column instead of deferring it — `values("name", "state", "result_blob")` loads everything eagerly with no lazy access in async code.
