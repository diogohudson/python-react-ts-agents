# djg-30yr examples — architecture.md § ORM layering
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Reusable chainable filters go on a QuerySet subclass, exposed via as_manager()

**Simple — right**
```python
from django.db import models


class ArticleQuerySet(models.QuerySet):
    def published(self):
        return self.filter(status="published")


class Article(models.Model):
    status = models.CharField(max_length=20)

    objects = ArticleQuerySet.as_manager()
```

**Simple — wrong** — violates: "Reusable chainable filters go on a `models.QuerySet` subclass"
```python
from django.db import models


class ArticleManager(models.Manager):
    def published(self):
        return self.filter(status="published")


class Article(models.Model):
    status = models.CharField(max_length=20)

    objects = ArticleManager()
```
Why it fails: a `Manager` method returns a queryset, but the method is not defined on the queryset, so `Article.objects.published().by_author(a)` breaks — `published()` returns a plain `QuerySet` with no `by_author`, killing chainability. Fix: define the filters on a `QuerySet` subclass and expose via `as_manager()`.

**Complex — right**
```python
from django.db import models


class InvoiceQuerySet(models.QuerySet):
    def paid(self):
        return self.filter(paid_at__isnull=False)

    def for_customer(self, customer):
        return self.filter(customer=customer)


class InvoiceManager(models.Manager.from_queryset(InvoiceQuerySet)):
    def total_outstanding(self, customer):
        return (
            self.for_customer(customer)
            .filter(paid_at__isnull=True)
            .aggregate(total=models.Sum("amount_cents"))["total"]
            or 0
        )


class Invoice(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE, related_name="invoices")
    amount_cents = models.PositiveIntegerField()
    paid_at = models.DateTimeField(null=True, blank=True)

    objects = InvoiceManager()


class Customer(models.Model):
    name = models.CharField(max_length=200)


def customer_dashboard(customer):
    return {
        "paid": Invoice.objects.for_customer(customer).paid(),
        "outstanding_cents": Invoice.objects.total_outstanding(customer),
    }
```

**Complex — wrong**
```python
from django.db import models


class InvoiceManager(models.Manager):
    def paid(self):
        return self.filter(paid_at__isnull=False)

    def for_customer(self, customer):
        return self.filter(customer=customer)

    def total_outstanding(self, customer):
        return (
            self.for_customer(customer)
            .filter(paid_at__isnull=True)
            .aggregate(total=models.Sum("amount_cents"))["total"]
            or 0
        )


class Invoice(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE, related_name="invoices")
    amount_cents = models.PositiveIntegerField()
    paid_at = models.DateTimeField(null=True, blank=True)

    objects = InvoiceManager()


class Customer(models.Model):
    name = models.CharField(max_length=200)


def customer_dashboard(customer):
    return {
        "paid": Invoice.objects.for_customer(customer).paid(),
        "outstanding_cents": Invoice.objects.total_outstanding(customer),
    }
```
Why it fails: `for_customer()` returns a bare `QuerySet`, so `Invoice.objects.for_customer(customer).paid()` raises `AttributeError` — the chainable filters live on the manager, not the queryset, so they are only reachable from the manager and never chain past the first hop. Fix: put `paid`/`for_customer` on a `QuerySet` subclass and build the manager with `from_queryset`, reserving the manager class for the non-chaining aggregate.

### §2 — Named queryset methods encode domain vocabulary; raw .filter() chains repeated are a defect

**Simple — right**
```python
from django.db import models


class OrderQuerySet(models.QuerySet):
    def awaiting_fulfilment(self):
        return self.filter(status="paid", shipped_at__isnull=True)


class Order(models.Model):
    status = models.CharField(max_length=20)
    shipped_at = models.DateTimeField(null=True)

    objects = OrderQuerySet.as_manager()


def fulfilment_queue():
    return Order.objects.awaiting_fulfilment()
```

**Simple — wrong** — violates: "Raw `.filter(status='published', ...)` chains repeated across the codebase are a defect"
```python
from django.db import models


class Order(models.Model):
    status = models.CharField(max_length=20)
    shipped_at = models.DateTimeField(null=True)


def fulfilment_queue():
    return Order.objects.filter(status="paid", shipped_at__isnull=True)


def fulfilment_count():
    return Order.objects.filter(status="paid", shipped_at__isnull=True).count()
```
Why it fails: the same literal predicate is copied into two call sites; when the rule changes (e.g. add `cancelled_at__isnull=True`), one site is updated and the other silently diverges. Fix: name the predicate once as `awaiting_fulfilment()` and call it from both sites.

**Complex — right**
```python
from django.db import models
from django.utils import timezone


class SubscriptionQuerySet(models.QuerySet):
    def active(self):
        return self.filter(cancelled_at__isnull=True)

    def renewing_before(self, when):
        return self.active().filter(renews_at__lte=when)


class Subscription(models.Model):
    plan = models.CharField(max_length=40)
    renews_at = models.DateTimeField()
    cancelled_at = models.DateTimeField(null=True, blank=True)

    objects = SubscriptionQuerySet.as_manager()


def dunning_report():
    cutoff = timezone.now() + timezone.timedelta(days=3)
    upcoming = Subscription.objects.renewing_before(cutoff)
    return {"count": upcoming.count(), "rows": list(upcoming)}


def renewal_reminder_targets():
    cutoff = timezone.now() + timezone.timedelta(days=3)
    return Subscription.objects.renewing_before(cutoff)
```

**Complex — wrong**
```python
from django.db import models
from django.utils import timezone


class Subscription(models.Model):
    plan = models.CharField(max_length=40)
    renews_at = models.DateTimeField()
    cancelled_at = models.DateTimeField(null=True, blank=True)


def dunning_report():
    cutoff = timezone.now() + timezone.timedelta(days=3)
    upcoming = Subscription.objects.filter(cancelled_at__isnull=True, renews_at__lte=cutoff)
    return {"count": upcoming.count(), "rows": list(upcoming)}


def renewal_reminder_targets():
    cutoff = timezone.now() + timezone.timedelta(days=3)
    return Subscription.objects.filter(renews_at__lte=cutoff)
```
Why it fails: the "renewing soon" concept is re-expressed by hand in two places and `renewal_reminder_targets` forgot the `cancelled_at__isnull=True` term, so cancelled subscribers get dunning reminders — exactly the drift the rule names. Fix: express the domain concept once as `renewing_before()` on the queryset and call it from both sites.

### §3 — Always declare objects FIRST on model — first declared manager becomes _default_manager

**Simple — right**
```python
from django.db import models


class ArticleQuerySet(models.QuerySet):
    def live(self):
        return self.filter(is_live=True)


class Article(models.Model):
    is_live = models.BooleanField(default=False)

    objects = models.Manager()
    live_articles = ArticleQuerySet.as_manager()
```

**Simple — wrong** — violates: "Always declare `objects` FIRST on the model — the first declared manager becomes `_default_manager`"
```python
from django.db import models


class ArticleQuerySet(models.QuerySet):
    def live(self):
        return self.filter(is_live=True)


class Article(models.Model):
    is_live = models.BooleanField(default=False)

    live_articles = ArticleQuerySet.as_manager()
    objects = models.Manager()
```
Why it fails: the first-declared `live_articles` becomes `_default_manager`, so admin, `dumpdata`, and related-descriptor defaults only ever see live rows — drafts vanish everywhere invisibly. Fix: declare the unfiltered `objects = models.Manager()` first.

**Complex — right**
```python
from django.db import models


class ProductQuerySet(models.QuerySet):
    def visible(self):
        return self.filter(is_archived=False)


class Product(models.Model):
    sku = models.CharField(max_length=32, unique=True)
    is_archived = models.BooleanField(default=False)

    objects = models.Manager()
    catalog = ProductQuerySet.as_manager()

    class Meta:
        base_manager_name = "objects"


class OrderLine(models.Model):
    product = models.ForeignKey(Product, on_delete=models.PROTECT, related_name="order_lines")
    quantity = models.PositiveIntegerField()


def storefront_listing():
    return Product.catalog.visible()


def admin_export():
    return Product.objects.all()
```

**Complex — wrong**
```python
from django.db import models


class ProductQuerySet(models.QuerySet):
    def visible(self):
        return self.filter(is_archived=False)


class Product(models.Model):
    sku = models.CharField(max_length=32, unique=True)
    is_archived = models.BooleanField(default=False)

    catalog = ProductQuerySet.as_manager()
    objects = models.Manager()


class OrderLine(models.Model):
    product = models.ForeignKey(Product, on_delete=models.PROTECT, related_name="order_lines")
    quantity = models.PositiveIntegerField()


def storefront_listing():
    return Product.catalog.visible()


def admin_export():
    return Product.objects.all()
```
Why it fails: `catalog` is declared first, so it becomes `_default_manager`; `admin_export()` reaches `Product.objects` explicitly, but admin changelists, `dumpdata`, and `OrderLine.product` default access all route through `_default_manager` and never show archived products, so an export silently omits them. Fix: declare `objects` first (and pin `base_manager_name = "objects"`) so the unfiltered manager is the default.

### §4 — Related-object traversal uses Model._base_manager, NOT default manager

**Simple — right**
```python
from django.db import models


class CommentQuerySet(models.QuerySet):
    def approved(self):
        return self.filter(is_approved=True)


class Comment(models.Model):
    post = models.ForeignKey("Post", on_delete=models.CASCADE, related_name="comments")
    is_approved = models.BooleanField(default=False)

    objects = models.Manager()
    published = CommentQuerySet.as_manager()


class Post(models.Model):
    title = models.CharField(max_length=200)


def approved_comments(post):
    return post.comments.approved()
```

**Simple — wrong** — violates: "Related-object traversal uses `Model._base_manager`, NOT the default manager — a filtered default manager does not protect related access"
```python
from django.db import models


class CommentQuerySet(models.QuerySet):
    def approved(self):
        return self.filter(is_approved=True)


class Comment(models.Model):
    post = models.ForeignKey("Post", on_delete=models.CASCADE, related_name="comments")
    is_approved = models.BooleanField(default=False)

    published = CommentQuerySet.as_manager()


class Post(models.Model):
    title = models.CharField(max_length=200)


def approved_comments(post):
    return post.comments.all()
```
Why it fails: making the filtered `published` the only/default manager does not make `post.comments` return only approved rows — related managers traverse `_base_manager`, so `post.comments.all()` still returns unapproved comments. Fix: keep an explicit `.approved()` filter at the call site instead of trusting a filtered default manager to protect related access.

**Complex — right**
```python
from django.db import models


class MembershipQuerySet(models.QuerySet):
    def active(self):
        return self.filter(revoked_at__isnull=True)


class Membership(models.Model):
    team = models.ForeignKey("Team", on_delete=models.CASCADE, related_name="memberships")
    user = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="memberships")
    revoked_at = models.DateTimeField(null=True, blank=True)

    objects = MembershipQuerySet.as_manager()


class Team(models.Model):
    name = models.CharField(max_length=120)


def active_members(team):
    return team.memberships.active()
```

**Complex — wrong**
```python
from django.db import models


class ActiveMembershipManager(models.Manager):
    def get_queryset(self):
        return super().get_queryset().filter(revoked_at__isnull=True)


class Membership(models.Model):
    team = models.ForeignKey("Team", on_delete=models.CASCADE, related_name="memberships")
    user = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="memberships")
    revoked_at = models.DateTimeField(null=True, blank=True)

    objects = ActiveMembershipManager()


class Team(models.Model):
    name = models.CharField(max_length=120)


def active_members(team):
    return team.memberships.all()
```
Why it fails: the code relies on a filtered default manager to make `team.memberships.all()` hide revoked members, but reverse related access goes through `_base_manager` (an unfiltered vanilla manager), so revoked memberships leak into `active_members`. Fix: express activeness as an explicit `.active()` queryset method and call `team.memberships.active()`, never leaning on the default manager for related traversal.

### §5 — Soft-delete via filtered default manager: prefer explicit .active() queryset method

**Simple — right**
```python
from django.db import models


class DocumentQuerySet(models.QuerySet):
    def active(self):
        return self.filter(deleted_at__isnull=True)


class Document(models.Model):
    title = models.CharField(max_length=200)
    deleted_at = models.DateTimeField(null=True, blank=True)

    objects = DocumentQuerySet.as_manager()


def live_documents():
    return Document.objects.active()
```

**Simple — wrong** — violates: "Prefer an explicit `.active()` queryset method over a filtered default manager"
```python
from django.db import models


class DocumentManager(models.Manager):
    def get_queryset(self):
        return super().get_queryset().filter(deleted_at__isnull=True)


class Document(models.Model):
    title = models.CharField(max_length=200)
    deleted_at = models.DateTimeField(null=True, blank=True)

    objects = DocumentManager()


def live_documents():
    return Document.objects.all()
```
Why it fails: a filtered default manager hides deleted rows from `.objects`, but related descriptors, admin raw lookups, and `.filter(fk__in=...)` joins still see them, so the soft-delete is enforced inconsistently and leaks through joins. Fix: leave the default manager unfiltered and gate visibility with an explicit `.active()` queryset method at every read site.

**Complex — right**
```python
from django.db import models
from django.utils import timezone


class FileQuerySet(models.QuerySet):
    def active(self):
        return self.filter(deleted_at__isnull=True)

    def soft_delete(self):
        return self.update(deleted_at=timezone.now())


class File(models.Model):
    folder = models.ForeignKey("Folder", on_delete=models.CASCADE, related_name="files")
    name = models.CharField(max_length=255)
    deleted_at = models.DateTimeField(null=True, blank=True)

    objects = FileQuerySet.as_manager()


class Folder(models.Model):
    name = models.CharField(max_length=255)


def folder_size(folder):
    return folder.files.active().count()


def purge_expired(folder_ids):
    return File.objects.filter(folder_id__in=folder_ids).active().soft_delete()
```

**Complex — wrong**
```python
from django.db import models
from django.utils import timezone


class LiveFileManager(models.Manager):
    def get_queryset(self):
        return super().get_queryset().filter(deleted_at__isnull=True)


class File(models.Model):
    folder = models.ForeignKey("Folder", on_delete=models.CASCADE, related_name="files")
    name = models.CharField(max_length=255)
    deleted_at = models.DateTimeField(null=True, blank=True)

    objects = LiveFileManager()


class Folder(models.Model):
    name = models.CharField(max_length=255)


def folder_size(folder):
    return folder.files.count()


def purge_expired(folder_ids):
    return File.objects.filter(folder_id__in=folder_ids).update(deleted_at=timezone.now())
```
Why it fails: `folder.files.count()` traverses `_base_manager`, so soft-deleted files still inflate `folder_size`, and `purge_expired` re-stamps already-deleted rows because the reverse/`fk__in` paths never applied the manager's filter. Fix: keep an unfiltered manager and require `.active()` explicitly wherever deleted rows must be excluded.

### §6 — Queryset construction lives in manager/queryset or selector layer; not in serializer methods

**Simple — right**
```python
from django.db import models
from rest_framework import serializers


class AuthorQuerySet(models.QuerySet):
    def with_books(self):
        return self.prefetch_related("books")


class Author(models.Model):
    name = models.CharField(max_length=200)

    objects = AuthorQuerySet.as_manager()


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    title = models.CharField(max_length=200)


class AuthorSerializer(serializers.ModelSerializer):
    book_titles = serializers.SerializerMethodField()

    class Meta:
        model = Author
        fields = ["name", "book_titles"]

    def get_book_titles(self, author):
        return [b.title for b in author.books.all()]
```

**Simple — wrong** — violates: "Serializer methods that lazily traverse relations are the canonical N+1 source"
```python
from django.db import models
from rest_framework import serializers


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    title = models.CharField(max_length=200)


class AuthorSerializer(serializers.ModelSerializer):
    book_titles = serializers.SerializerMethodField()

    class Meta:
        model = Author
        fields = ["name", "book_titles"]

    def get_book_titles(self, author):
        return list(Book.objects.filter(author=author).values_list("title", flat=True))
```
Why it fails: the serializer method issues a fresh query per author because construction lives in the serializer with no `prefetch_related`, so serializing N authors runs N+1 queries. Fix: move relation loading into the selector/queryset (`with_books()` prefetch) and let the method read the already-loaded relation.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets


class OrganizationQuerySet(models.QuerySet):
    def for_serialization(self):
        return self.select_related("owner").prefetch_related("projects")


class Organization(models.Model):
    name = models.CharField(max_length=200)
    owner = models.ForeignKey("auth.User", on_delete=models.PROTECT, related_name="owned_orgs")

    objects = OrganizationQuerySet.as_manager()


class Project(models.Model):
    organization = models.ForeignKey(Organization, on_delete=models.CASCADE, related_name="projects")
    name = models.CharField(max_length=200)


def list_organizations():
    return Organization.objects.for_serialization()


class OrganizationSerializer(serializers.ModelSerializer):
    owner_name = serializers.CharField(source="owner.username", read_only=True)
    project_names = serializers.SerializerMethodField()

    class Meta:
        model = Organization
        fields = ["name", "owner_name", "project_names"]

    def get_project_names(self, org):
        return [p.name for p in org.projects.all()]


class OrganizationViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = OrganizationSerializer

    def get_queryset(self):
        return list_organizations()
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Organization(models.Model):
    name = models.CharField(max_length=200)
    owner = models.ForeignKey("auth.User", on_delete=models.PROTECT, related_name="owned_orgs")


class Project(models.Model):
    organization = models.ForeignKey(Organization, on_delete=models.CASCADE, related_name="projects")
    name = models.CharField(max_length=200)


class OrganizationSerializer(serializers.ModelSerializer):
    owner_name = serializers.SerializerMethodField()
    project_names = serializers.SerializerMethodField()

    class Meta:
        model = Organization
        fields = ["name", "owner_name", "project_names"]

    def get_owner_name(self, org):
        return org.owner.username

    def get_project_names(self, org):
        return [p.name for p in Project.objects.filter(organization=org)]


class OrganizationViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = OrganizationSerializer
    queryset = Organization.objects.all()
```
Why it fails: the viewset queryset has no `select_related`/`prefetch_related`, and the serializer methods lazily traverse `org.owner` and re-query `Project` per row, so each serialized organization emits an owner fetch plus a projects query — N+1 on both relations. Fix: own the exact serialization shape in a selector (`for_serialization()` with `select_related`/`prefetch_related`) that the viewset calls, and have the serializer read only already-loaded relations.
