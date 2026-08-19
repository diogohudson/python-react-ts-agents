# djg-30yr examples — gotchas.md § Fields, forms & requests
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Avoid null=True on string-based CharField/TextField
**Simple — right**
```python
from django.db import models


class Author(models.Model):
    bio = models.TextField(blank=True)
    nickname = models.CharField(max_length=50, blank=True)
```
**Simple — wrong** — violates: "Avoid using null on string-based fields such as CharField and TextField"
```python
from django.db import models


class Author(models.Model):
    bio = models.TextField(null=True, blank=True)
    nickname = models.CharField(max_length=50, null=True, blank=True)
```
Why it fails: two representations of "no data" (NULL and `''`) coexist, so `.exclude(nickname='')` keeps the NULL rows and `.filter(nickname='')` misses them — SQL treats NULL as not-equal to everything. Fix: drop `null=True`; use `blank=True` alone and store the empty string.

**Complex — right**
```python
from django.db import models


class Article(models.Model):
    slug = models.SlugField(max_length=200, unique=True, blank=True, null=True)
    summary = models.TextField(blank=True)


class ArticleQuerySet(models.QuerySet):
    def with_summary(self):
        return self.exclude(summary="")


def backfill_summaries(rows):
    Article.objects.bulk_update(
        [Article(pk=r.pk, summary=r.summary or "") for r in rows],
        ["summary"],
    )
```
**Complex — wrong**
```python
from django.db import models


class Article(models.Model):
    slug = models.SlugField(max_length=200, unique=True, blank=True)
    summary = models.TextField(blank=True, null=True)


class ArticleQuerySet(models.QuerySet):
    def with_summary(self):
        return self.exclude(summary="")


def backfill_summaries(rows):
    Article.objects.bulk_update(
        [Article(pk=r.pk, summary=r.summary) for r in rows],
        ["summary"],
    )
```
Why it fails: `summary=None` writes land as NULL, and `with_summary()`'s `.exclude(summary='')` returns those NULL rows because NULL never equals `''` — an off-by-N leak; separately the `unique=True, blank=True` slug omits the required `null=True`, so a second blank slug collides on the unique index. Fix: make `summary` `blank=True` only (coerce `None`→`''`), and add `null=True` to the unique blank slug.

### §2 — Remember blank vs null: null is DB-related, blank is validation-related
**Simple — right**
```python
from django.db import models


class Profile(models.Model):
    website = models.URLField(blank=True)
    headline = models.CharField(max_length=120, blank=True)
```
**Simple — wrong** — violates: "null is purely database-related, whereas blank is validation-related"
```python
from django.db import models


class Profile(models.Model):
    website = models.URLField(null=True)
    headline = models.CharField(max_length=120, null=True)
```
Why it fails: `null=True` alone loosens the DB column but leaves the form/admin required (validation still rejects blank), and it introduces the NULL-vs-`''` string ambiguity — the field needed `blank=True` for the "optional" intent, not `null`. Fix: use `blank=True` (no `null`) for optional string input.

**Complex — right**
```python
from django import forms
from django.db import models


class Listing(models.Model):
    title = models.CharField(max_length=200)
    notes = models.TextField(blank=True)
    priority = models.IntegerField(null=True, blank=True)


class ListingForm(forms.ModelForm):
    class Meta:
        model = Listing
        fields = ["title", "notes", "priority"]
```
**Complex — wrong**
```python
from django import forms
from django.db import models


class Listing(models.Model):
    title = models.CharField(max_length=200)
    notes = models.TextField(null=True)
    priority = models.IntegerField(null=True)


class ListingForm(forms.ModelForm):
    class Meta:
        model = Listing
        fields = ["title", "notes", "priority"]
```
Why it fails: `notes` got `null=True` (DB layer) but no `blank=True`, so `ListingForm` still marks it required and rejects an empty textarea; `priority` (a numeric field where NULL is legitimate) correctly needs `null=True` but also needs `blank=True` to be optional in the form. Fix: strings take `blank=True` only; nullable non-strings take `null=True, blank=True`.

### §3 — form.save(commit=False) does NOT save many-to-many data
**Simple — right**
```python
def create_post(form, author):
    post = form.save(commit=False)
    post.author = author
    post.save()
    form.save_m2m()
    return post
```
**Simple — wrong** — violates: "you must call form.save_m2m() after saving the instance; skipping it silently drops all m2m selections"
```python
def create_post(form, author):
    post = form.save(commit=False)
    post.author = author
    post.save()
    return post
```
Why it fails: `commit=False` defers m2m persistence into `save_m2m`; without calling it, the instance saves but every m2m selection (tags, categories) is silently discarded. Fix: call `form.save_m2m()` after `post.save()`.

**Complex — right**
```python
from django import forms
from django.db import models, transaction


class Campaign(models.Model):
    name = models.CharField(max_length=200)
    audiences = models.ManyToManyField("Audience", related_name="campaigns")


class Audience(models.Model):
    label = models.CharField(max_length=100)


class CampaignForm(forms.ModelForm):
    class Meta:
        model = Campaign
        fields = ["name", "audiences"]


def save_campaign(form, owner_id):
    with transaction.atomic():
        campaign = form.save(commit=False)
        campaign.owner_id = owner_id
        campaign.save()
        form.save_m2m()
    return campaign
```
**Complex — wrong**
```python
from django import forms
from django.db import models, transaction


class Campaign(models.Model):
    name = models.CharField(max_length=200)
    audiences = models.ManyToManyField("Audience", related_name="campaigns")


class Audience(models.Model):
    label = models.CharField(max_length=100)


class CampaignForm(forms.ModelForm):
    class Meta:
        model = Campaign
        fields = ["name", "audiences"]


def save_campaign(form, owner_id):
    with transaction.atomic():
        campaign = form.save(commit=False)
        campaign.owner_id = owner_id
        campaign.save()
    return campaign
```
Why it fails: the `owner_id` write forced `commit=False`, and the missing `form.save_m2m()` means `audiences` selections never hit the through-table — scalar-only tests pass while "audiences randomly disappear when edited" in the field. Fix: add `form.save_m2m()` inside the same atomic block after `campaign.save()`.

### §4 — m2m assignment requires a saved instance with a pk
**Simple — right**
```python
def attach_tags(article, tag_ids):
    article.save()
    article.tags.set(tag_ids)
    return article
```
**Simple — wrong** — violates: "setting m2m before the initial save raises"
```python
def attach_tags(article, tag_ids):
    article.tags.set(tag_ids)
    article.save()
    return article
```
Why it fails: `tags.set(...)` needs the instance's pk to write through-table rows; calling it before the first `save()` raises `ValueError` ("needs to have a value for field 'id' before this many-to-many relationship can be used"). Fix: `save()` the instance first, then `.set()`.

**Complex — right**
```python
from django.db import models, transaction


class Product(models.Model):
    sku = models.CharField(max_length=40, unique=True)
    channels = models.ManyToManyField("Channel", related_name="products")


class Channel(models.Model):
    code = models.CharField(max_length=20, unique=True)


def import_products(payload, channel_ids):
    with transaction.atomic():
        products = Product.objects.bulk_create(
            [Product(sku=row["sku"]) for row in payload]
        )
        for product in products:
            product.channels.set(channel_ids)
    return products
```
**Complex — wrong**
```python
from django.db import models, transaction


class Product(models.Model):
    sku = models.CharField(max_length=40, unique=True)
    channels = models.ManyToManyField("Channel", related_name="products")


class Channel(models.Model):
    code = models.CharField(max_length=20, unique=True)


def import_products(payload, channel_ids):
    with transaction.atomic():
        products = [Product(sku=row["sku"]) for row in payload]
        for product in products:
            product.channels.set(channel_ids)
        Product.objects.bulk_create(products)
    return products
```
Why it fails: `bulk_create` does not handle m2m and the unsaved instances have no pk, so `channels.set(...)` on them raises before the rows even exist. Fix: `bulk_create` first, then loop the returned saved instances calling `.set()` in a second pass.

### §5 — m2m_changed side effects fire at .set()/.add() time, after post_save
**Simple — right**
```python
from django.db.models.signals import m2m_changed
from django.dispatch import receiver

from myapp.models import Order


@receiver(m2m_changed, sender=Order.items.through)
def recalc_total(sender, instance, action, **kwargs):
    if action in {"post_add", "post_remove", "post_clear"}:
        instance.recalculate_total()
```
**Simple — wrong** — violates: "signal receivers that read m2m state in post_save see the OLD relations; move such logic to m2m_changed"
```python
from django.db.models.signals import post_save
from django.dispatch import receiver

from myapp.models import Order


@receiver(post_save, sender=Order)
def recalc_total(sender, instance, **kwargs):
    instance.recalculate_total()
```
Why it fails: in the ModelForm flow `post_save` runs before `save_m2m()`, so the receiver reads the pre-edit `items` set and computes a stale total. Fix: recompute in an `m2m_changed` receiver on the through model, gated on the `post_*` actions.

**Complex — right**
```python
from django.db import models
from django.db.models.signals import m2m_changed
from django.dispatch import receiver


class Invoice(models.Model):
    number = models.CharField(max_length=30, unique=True)
    line_items = models.ManyToManyField("LineItem", related_name="invoices")
    total_cents = models.IntegerField(default=0)

    def recompute_total(self):
        total = sum(li.amount_cents for li in self.line_items.all())
        Invoice.objects.filter(pk=self.pk).update(total_cents=total)


class LineItem(models.Model):
    amount_cents = models.IntegerField()


@receiver(m2m_changed, sender=Invoice.line_items.through)
def on_line_items_changed(sender, instance, action, **kwargs):
    if action in {"post_add", "post_remove", "post_clear"}:
        instance.recompute_total()
```
**Complex — wrong**
```python
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Invoice(models.Model):
    number = models.CharField(max_length=30, unique=True)
    line_items = models.ManyToManyField("LineItem", related_name="invoices")
    total_cents = models.IntegerField(default=0)

    def recompute_total(self):
        total = sum(li.amount_cents for li in self.line_items.all())
        Invoice.objects.filter(pk=self.pk).update(total_cents=total)


class LineItem(models.Model):
    amount_cents = models.IntegerField()


@receiver(post_save, sender=Invoice)
def on_invoice_saved(sender, instance, **kwargs):
    instance.recompute_total()
```
Why it fails: editing an invoice via a ModelForm saves the instance (firing `post_save` → recompute over the OLD `line_items`) and only afterward runs `save_m2m()` to update the relations — so `total_cents` reflects the state before the edit. Fix: attach the recompute to `m2m_changed` on `Invoice.line_items.through`, which fires after `.set()` applies.

### §6 — Request stream consumed once; reading request.body before the view breaks uploads
**Simple — right**
```python
class RequestLogMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.content_type == "application/json":
            _log(request.body)
        return self.get_response(request)
```
**Simple — wrong** — violates: "Accessing the body attribute after reading the request with either of these I/O stream methods [read()/readline()] will produce a RawPostDataException"
```python
class RequestLogMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        _log(request.read())
        return self.get_response(request)
```
Why it fails: `request.read()` consumes the stream unbuffered; the view's later `request.body` / `request.data` parse then raises `RawPostDataException`, turning every multipart upload into a 500. Fix: read `request.body` (which buffers) instead of `request.read()`, and skip multipart content types.

**Complex — right**
```python
import json


class AuditMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.method == "POST" and request.content_type == "application/json":
            try:
                payload = json.loads(request.body or b"{}")
            except json.JSONDecodeError:
                payload = {}
            request.audit_keys = sorted(payload.keys())
        return self.get_response(request)


def upload_view(request):
    handle = request.FILES["attachment"]
    return _store(handle)
```
**Complex — wrong**
```python
class AuditMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.method == "POST":
            request.audit_keys = sorted(request.POST.keys())
        return self.get_response(request)


def create_item_view(request):
    data = json.loads(request.body or b"")
    item = Item.objects.create(**data)
    return _store(item)
```
Why it fails: touching `request.POST` on a non-form body parses the stream as form data and caches that parsed form on the request, so the view's later `request.body` / `request.data` reuse the form-parsed result (or find an already-consumed stream), silently breaking JSON payload parsing. Fix: gate on `content_type == 'application/json'` and read the buffered `request.body`; never touch `request.POST` for non-form bodies in middleware.

### §7 — Don't use `if request.POST` to check the POST method
**Simple — right**
```python
def submit_view(request):
    if request.method == "POST":
        return _process(request)
    return _render_form()
```
**Simple — wrong** — violates: "You shouldn't use `if request.POST` to check for use of the POST method; instead, use `if request.method == 'POST'`"
```python
def submit_view(request):
    if request.POST:
        return _process(request)
    return _render_form()
```
Why it fails: `request.POST` is falsy when the POST body is empty (a form with no fields, or a JSON/multipart-only body), so a genuine POST is misrouted to the GET branch. Fix: branch on `request.method == 'POST'`.

**Complex — right**
```python
from django.http import JsonResponse


def toggle_flag_view(request):
    if request.method != "POST":
        return JsonResponse({"detail": "method not allowed"}, status=405)
    flag = _load_flag(request.user)
    flag.enabled = not flag.enabled
    flag.save(update_fields=["enabled"])
    return JsonResponse({"enabled": flag.enabled})
```
**Complex — wrong**
```python
from django.http import JsonResponse


def toggle_flag_view(request):
    if not request.POST:
        return JsonResponse({"detail": "method not allowed"}, status=405)
    flag = _load_flag(request.user)
    flag.enabled = not flag.enabled
    flag.save(update_fields=["enabled"])
    return JsonResponse({"enabled": flag.enabled})
```
Why it fails: this endpoint is a bodyless toggle, so a valid `POST` with no form fields makes `request.POST` empty and falsy — the request is rejected with 405 despite using the right method. Fix: test `request.method != 'POST'` for the method guard.

### §8 — get_or_create atomic ONLY if lookup kwargs are covered by a DB uniqueness constraint
**Simple — right**
```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField(unique=True)
    label = models.CharField(max_length=50)


def ensure_tag(slug, label):
    return Tag.objects.get_or_create(slug=slug, defaults={"label": label})
```
**Simple — wrong** — violates: "If the fields used in the keyword arguments do not have a uniqueness constraint, concurrent calls to this method may result in multiple rows with the same parameters being inserted"
```python
from django.db import models


class Tag(models.Model):
    slug = models.SlugField()
    label = models.CharField(max_length=50)


def ensure_tag(slug, label):
    return Tag.objects.get_or_create(slug=slug, defaults={"label": label})
```
Why it fails: `slug` has no unique constraint, so two concurrent requests both miss the SELECT and both INSERT — the DB has no guard, producing duplicate rows that surface later as `MultipleObjectsReturned`. Fix: add `unique=True` (or a `UniqueConstraint`) on the lookup field `slug`.

**Complex — right**
```python
from django.db import models


class Membership(models.Model):
    org_id = models.IntegerField()
    user_id = models.IntegerField()
    role = models.CharField(max_length=20, default="member")

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["org_id", "user_id"], name="uniq_membership_org_user"
            )
        ]


def enroll(org_id, user_id):
    return Membership.objects.get_or_create(
        org_id=org_id, user_id=user_id, defaults={"role": "member"}
    )
```
**Complex — wrong**
```python
from django.db import models


class Membership(models.Model):
    org_id = models.IntegerField()
    user_id = models.IntegerField()
    role = models.CharField(max_length=20, default="member")


def enroll(org_id, user_id):
    return Membership.objects.get_or_create(
        org_id=org_id, user_id=user_id, defaults={"role": "member"}
    )
```
Why it fails: the `(org_id, user_id)` lookup pair has no matching `UniqueConstraint`, so concurrent enrollments race past the SELECT and both INSERT — a duplicate-membership factory under load, with the failure appearing weeks later in an unrelated `.get()`. Fix: add a `UniqueConstraint(fields=['org_id', 'user_id'])` covering exactly the lookup kwargs.

### §9 — Since Django 4.2, update_or_create passes update_fields to save()
**Complex — right**
```python  # Django 4.2+
from django.db import models
from django.utils.text import slugify


class Snippet(models.Model):
    key = models.CharField(max_length=40, unique=True)
    body = models.TextField()
    slug = models.SlugField()

    def save(self, *args, update_fields=None, **kwargs):
        self.slug = slugify(self.key)
        if update_fields is not None:
            update_fields = {*update_fields, "slug"}
        super().save(*args, update_fields=update_fields, **kwargs)


def upsert_snippet(key, body):
    return Snippet.objects.update_or_create(key=key, defaults={"body": body})
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import models
from django.utils.text import slugify


class Snippet(models.Model):
    key = models.CharField(max_length=40, unique=True)
    body = models.TextField()
    slug = models.SlugField()

    def save(self, *args, **kwargs):
        self.slug = slugify(self.key)
        super().save(*args, **kwargs)


def upsert_snippet(key, body):
    return Snippet.objects.update_or_create(key=key, defaults={"body": body})
```
Why it fails: on the update branch `update_or_create` calls `save(update_fields=['body'])`; the override sets `self.slug` but never adds `"slug"` to `update_fields`, so the recomputed slug is silently excluded from the UPDATE and never persisted. Fix: capture `update_fields` in the `save()` signature and add every extra attribute the override writes before calling `super().save()`.

**Simple — right**
```python  # Django 4.2+
from django.db import models


class Counter(models.Model):
    name = models.CharField(max_length=40, unique=True)
    hits = models.IntegerField(default=0)
    touched = models.BooleanField(default=False)

    def save(self, *args, update_fields=None, **kwargs):
        self.touched = True
        if update_fields is not None:
            update_fields = {*update_fields, "touched"}
        super().save(*args, update_fields=update_fields, **kwargs)
```
**Simple — wrong** — violates: "custom save() overrides that set extra attributes MUST add them to update_fields before super()"
```python  # Django 4.2+
from django.db import models


class Counter(models.Model):
    name = models.CharField(max_length=40, unique=True)
    hits = models.IntegerField(default=0)
    touched = models.BooleanField(default=False)

    def save(self, *args, **kwargs):
        self.touched = True
        super().save(*args, **kwargs)
```
Why it fails: when `update_or_create` updates an existing row it passes `update_fields`, and the override's `self.touched = True` is dropped from the UPDATE because `"touched"` was never added to that set. Fix: accept `update_fields`, and when it is not None add `"touched"` before delegating to `super().save()`.
