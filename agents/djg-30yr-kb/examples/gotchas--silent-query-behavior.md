# djg-30yr examples — gotchas.md § Silent query behavior
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every .values(...).annotate(...) aggregation MUST end with explicit .order_by()
**Simple — right**
```python
from django.db.models import Count

rows = (
    Order.objects.values("customer_id")
    .annotate(total=Count("id"))
    .order_by()
)
```
**Simple — wrong** — violates: "Every `.values(...).annotate(...)` aggregation MUST end with an explicit `.order_by()`"
```python
from django.db.models import Count

rows = (
    Order.objects.values("customer_id")
    .annotate(total=Count("id"))
    .order_by("created_at")
)
```
Why it fails: `created_at` is a non-grouped column, so it is injected into the GROUP BY; identical customers on different timestamps split into separate rows and the counts fragment. Fix: append a bare `.order_by()` (or order only by grouped fields).

**Complex — right**
```python
from django.db import models
from django.db.models import Count


class Order(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.PROTECT, related_name="orders")
    created_at = models.DateTimeField(auto_now_add=True)


class OrderReportQuerySet(models.QuerySet):
    def totals_by_customer(self):
        return (
            self.values("customer_id")
            .annotate(order_count=Count("id"))
            .order_by("customer_id")
        )


def build_customer_report(queryset):
    return list(queryset.totals_by_customer())
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import Count


class Order(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.PROTECT, related_name="orders")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]


class OrderReportQuerySet(models.QuerySet):
    def totals_by_customer(self):
        return self.values("customer_id").annotate(order_count=Count("id"))


def build_customer_report(queryset):
    return list(queryset.totals_by_customer())
```
Why it fails: the group-by builder never clears ordering; the annotate chain inherits ordering pressure and dashboard counts inflate silently. Fix: end `totals_by_customer` with `.order_by("customer_id")` (grouped field only) or bare `.order_by()`.

### §2 — Meta.ordering adds ORDER BY to every single query on model
**Simple — right**
```python
from django.db import models


class AuditEvent(models.Model):
    created_at = models.DateTimeField(auto_now_add=True)


latest = AuditEvent.objects.order_by("-created_at").first()
```
**Simple — wrong** — violates: "`Meta.ordering` adds an ORDER BY to every single query on the model forever ... treat it as a per-query tax"
```python
from django.db import models


class AuditEvent(models.Model):
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
```
Why it fails: every `.get()`, subquery, and existence probe on `AuditEvent` now carries an ORDER BY, and no index covers `created_at`, so hot-path reads sort unnecessarily. Fix: drop `Meta.ordering`, order explicitly at call sites, and index any column you keep ordering on.

**Complex — right**
```python
from django.db import models


class Notification(models.Model):
    recipient = models.ForeignKey("User", on_delete=models.CASCADE, related_name="notifications")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        indexes = [models.Index(fields=["recipient", "-created_at"], name="notif_recip_created_idx")]


class NotificationQuerySet(models.QuerySet):
    def inbox(self, recipient_id):
        return self.filter(recipient_id=recipient_id).order_by("-created_at")

    def unread_exists(self, recipient_id):
        return self.filter(recipient_id=recipient_id, read=False).exists()
```
**Complex — wrong**
```python
from django.db import models


class Notification(models.Model):
    recipient = models.ForeignKey("User", on_delete=models.CASCADE, related_name="notifications")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]


class NotificationQuerySet(models.QuerySet):
    def inbox(self, recipient_id):
        return self.filter(recipient_id=recipient_id)

    def unread_exists(self, recipient_id):
        return self.filter(recipient_id=recipient_id, read=False).exists()
```
Why it fails: `unread_exists` issues an existence probe that still sorts the whole match by `created_at` because of `Meta.ordering`, and no index matches the sort. Fix: remove `Meta.ordering`, order only in `inbox`, and add the covering index.

### §3 — .distinct() + order_by on related model is documented trap
**Simple — right**
```python
authors = Author.objects.filter(books__genre="sci-fi").distinct()
```
**Simple — wrong** — violates: ".distinct() + order_by on a related model ... may make otherwise duplicate rows appear to be distinct"
```python
authors = (
    Author.objects.filter(books__genre="sci-fi")
    .order_by("books__published_on")
    .distinct()
)
```
Why it fails: the related `books__published_on` column is added to the SELECT list so DISTINCT operates on `(author, published_on)`; authors with multiple matching books survive de-duplication. Fix: never pair plain `.distinct()` with related-field ordering — order by own columns or use `.distinct("pk")` under DISTINCT ON rules.

**Complex — right**
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    genre = models.CharField(max_length=50)
    published_on = models.DateField()


class AuthorQuerySet(models.QuerySet):
    def with_genre(self, genre):
        return self.filter(books__genre=genre).order_by("name").distinct()


def author_names_for_catalog(genre):
    return list(AuthorQuerySet(Author).with_genre(genre).values_list("name", flat=True))
```
**Complex — wrong**
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    genre = models.CharField(max_length=50)
    published_on = models.DateField()


class AuthorQuerySet(models.QuerySet):
    def with_genre(self, genre):
        return self.filter(books__genre=genre).order_by("books__published_on").distinct()


def author_names_for_catalog(genre):
    return list(AuthorQuerySet(Author).with_genre(genre).values_list("name", flat=True))
```
Why it fails: ordering on `books__published_on` pulls that related column into SELECT, so DISTINCT keys off it and the catalog lists the same author once per matching book. Fix: order by `name` (an own column) so DISTINCT collapses on the author row.

### §4 — PostgreSQL DISTINCT ON: fields in .distinct('a','b') must be leading order_by fields
**Simple — right**
```python
latest_per_author = (
    Book.objects.order_by("author_id", "-published_on")
    .distinct("author_id")
)
```
**Simple — wrong** — violates: "fields in `.distinct('a','b')` must be the leading fields of `.order_by()`, same order"
```python
latest_per_author = (
    Book.objects.order_by("-published_on")
    .distinct("author_id")
)
```
Why it fails: PostgreSQL requires the DISTINCT ON expression to prefix ORDER BY; with `author_id` absent from the leading order key, Django raises when the SQL is compiled. Fix: lead `.order_by()` with the exact distinct fields in the same order.

**Complex — right**
```python
from django.db import models


class Book(models.Model):
    author = models.ForeignKey("Author", on_delete=models.CASCADE, related_name="books")
    published_on = models.DateField()


class BookQuerySet(models.QuerySet):
    def latest_per_author(self):
        return self.order_by("author_id", "-published_on").distinct("author_id")


def newest_titles():
    return list(BookQuerySet(Book).latest_per_author())
```
**Complex — wrong**
```python
from django.db import models


class Book(models.Model):
    author = models.ForeignKey("Author", on_delete=models.CASCADE, related_name="books")
    published_on = models.DateField()


class BookQuerySet(models.QuerySet):
    def latest_per_author(self):
        return self.distinct("author_id").order_by("-published_on")


def newest_titles():
    return list(BookQuerySet(Book).latest_per_author())
```
Why it fails: the distinct field `author_id` is not the leading `.order_by()` field, so the query blows up at evaluation on PostgreSQL. Fix: order by `("author_id", "-published_on")` so the DISTINCT ON prefix matches.

### §5 — QuerySet caches results only when fully evaluated
**Simple — right**
```python
recent = list(Article.objects.filter(published=True))
first_two = recent[:2]
```
**Simple — wrong** — violates: "Indexing (`qs[0]`) or slicing an unevaluated queryset runs a NEW LIMIT query each time and does NOT populate the cache"
```python
qs = Article.objects.filter(published=True)
first = qs[0]
second = qs[1]
```
Why it fails: neither index populates the cache, so each subscript issues its own `LIMIT` query — two round trips for two rows. Fix: evaluate once with `list(qs)` (or `qs = list(qs)`) then index the Python list.

**Complex — right**
```python
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey("Account", on_delete=models.PROTECT, related_name="invoices")
    amount = models.DecimalField(max_digits=10, decimal_places=2)


def summarize_top_invoices(account_id):
    invoices = list(
        Invoice.objects.filter(account_id=account_id).order_by("-amount")
    )
    highest = invoices[0]
    runner_up = invoices[1] if len(invoices) > 1 else None
    return highest, runner_up
```
**Complex — wrong**
```python
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey("Account", on_delete=models.PROTECT, related_name="invoices")
    amount = models.DecimalField(max_digits=10, decimal_places=2)


def summarize_top_invoices(account_id):
    invoices = Invoice.objects.filter(account_id=account_id).order_by("-amount")
    highest = invoices[0]
    runner_up = invoices[1]
    return highest, runner_up
```
Why it fails: `invoices` is never evaluated as a whole, so `[0]` and `[1]` each run a fresh `LIMIT` query and `assertNumQueries` on this path is non-deterministic across refactors. Fix: materialize with `list(...)` before indexing.

### §6 — Every chaining call returns a CLONE with empty result cache
**Simple — right**
```python
comments = list(post.comments.all())
for comment in comments:
    process(comment)
```
**Simple — wrong** — violates: "`obj.related_set.all()` inside a loop re-queries even if you 'already fetched it'"
```python
for _ in range(3):
    for comment in post.comments.all():
        process(comment)
```
Why it fails: `post.comments.all()` returns a fresh clone with an empty cache on every iteration, so the relation is re-queried each pass. Fix: evaluate once into a variable, or use `prefetch_related`.

**Complex — right**
```python
from django.db import models


class Post(models.Model):
    title = models.CharField(max_length=200)


class Comment(models.Model):
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="comments")
    body = models.TextField()


def render_threads(post_ids):
    posts = Post.objects.filter(id__in=post_ids).prefetch_related("comments")
    return {
        post.id: [c.body for c in post.comments.all()]
        for post in posts
    }
```
**Complex — wrong**
```python
from django.db import models


class Post(models.Model):
    title = models.CharField(max_length=200)


class Comment(models.Model):
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="comments")
    body = models.TextField()


def render_threads(post_ids):
    posts = Post.objects.filter(id__in=post_ids)
    return {
        post.id: [c.body for c in post.comments.all()]
        for post in posts
    }
```
Why it fails: without `prefetch_related`, each `post.comments.all()` is a fresh clone that queries per post — a classic N+1. Fix: add `.prefetch_related("comments")` so the relation is fetched in one extra query and served from cache.

### §7 — After .update()/save(), an already-evaluated queryset serves stale cached objects
**Simple — right**
```python
Task.objects.filter(id=task_id).update(status="done")
refreshed = Task.objects.get(id=task_id)
assert refreshed.status == "done"
```
**Simple — wrong** — violates: "an already-evaluated queryset still serves stale cached objects — re-fetch explicitly"
```python
tasks = list(Task.objects.filter(project_id=project_id))
Task.objects.filter(project_id=project_id).update(status="done")
first_status = tasks[0].status
```
Why it fails: `tasks` was evaluated before the `.update()`, so its cached objects still carry the pre-update `status`; the write bypassed the in-memory list entirely. Fix: re-fetch (or `.refresh_from_db()` each object) after the bulk write.

**Complex — right**
```python
from django.db import models


class Shipment(models.Model):
    batch = models.ForeignKey("Batch", on_delete=models.CASCADE, related_name="shipments")
    status = models.CharField(max_length=20, default="pending")


def dispatch_batch(batch_id):
    Shipment.objects.filter(batch_id=batch_id).update(status="dispatched")
    dispatched = list(Shipment.objects.filter(batch_id=batch_id))
    return [s.status for s in dispatched]
```
**Complex — wrong**
```python
from django.db import models


class Shipment(models.Model):
    batch = models.ForeignKey("Batch", on_delete=models.CASCADE, related_name="shipments")
    status = models.CharField(max_length=20, default="pending")


def dispatch_batch(batch_id):
    shipments = list(Shipment.objects.filter(batch_id=batch_id))
    Shipment.objects.filter(batch_id=batch_id).update(status="dispatched")
    return [s.status for s in shipments]
```
Why it fails: the returned statuses come from `shipments`, which was materialized before the `.update()`; the caller sees stale `"pending"` values. Fix: re-query after the update (or call `.update()` before evaluating).

### §8 — iterator() skips result cache; with prefetch_related only works if chunk_size provided
**Simple — right**
```python  # Django 5.0+
for author in Author.objects.prefetch_related("books").iterator(chunk_size=500):
    handle(author)
```
**Simple — wrong** — violates: "since Django 5.0 `chunk_size` is REQUIRED on prefetched querysets"
```python  # Django 5.0+
for author in Author.objects.prefetch_related("books").iterator():
    handle(author)
```
Why it fails: on Django 5.0+ calling `iterator()` on a prefetched queryset without `chunk_size` raises; pre-5.0 the prefetch was silently skipped, reintroducing N+1. Fix: pass an explicit `chunk_size` whenever you combine `prefetch_related` with `iterator()`.

**Complex — right**
```python  # Django 5.0+
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")


def export_catalog(writer):
    queryset = Author.objects.prefetch_related("books")
    for author in queryset.iterator(chunk_size=1000):
        writer.write(author.name, [b.id for b in author.books.all()])
```
**Complex — wrong**
```python  # Django 5.0+
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")


def export_catalog(writer):
    queryset = Author.objects.prefetch_related("books")
    for author in queryset.iterator():
        writer.write(author.name, [b.id for b in author.books.all()])
```
Why it fails: `iterator()` with a prefetch but no `chunk_size` raises on 5.0+, and even on older versions the prefetch is discarded so `author.books.all()` fires one query per author. Fix: supply `chunk_size` so the prefetch is honored batch by batch.

### §9 — bool(qs)/if qs: executes the full query — for existence use .exists()
**Simple — right**
```python
if Order.objects.filter(customer_id=customer_id).exists():
    notify(customer_id)
```
**Simple — wrong** — violates: "for existence checks use `.exists()`; ... never `len(qs)`"
```python
orders = Order.objects.filter(customer_id=customer_id)
if orders:
    notify(customer_id)
```
Why it fails: `if orders:` calls `bool(qs)`, which evaluates and caches the entire result set just to test emptiness — a full fetch where a `SELECT 1 ... LIMIT 1` would do. Fix: use `.exists()` for presence and `.count()` for counting.

**Complex — right**
```python
from django.db import models


class Subscription(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE, related_name="subscriptions")
    active = models.BooleanField(default=True)


def gate_feature(account_id):
    has_active = Subscription.objects.filter(account_id=account_id, active=True).exists()
    if not has_active:
        raise PermissionError("no active subscription")
    return True
```
**Complex — wrong**
```python
from django.db import models


class Subscription(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE, related_name="subscriptions")
    active = models.BooleanField(default=True)


def gate_feature(account_id):
    active_subs = Subscription.objects.filter(account_id=account_id, active=True)
    if len(active_subs) == 0:
        raise PermissionError("no active subscription")
    return True
```
Why it fails: `len(active_subs)` materializes every active subscription just to compare the count to zero, loading rows the gate never uses. Fix: replace with `.exists()` (or `.count()` if the number is needed).

### §10 — Mutable default in model field default= must be a callable
**Simple — right**
```python
from django.db import models


class Profile(models.Model):
    settings = models.JSONField(default=dict)
    tags = models.JSONField(default=list)
```
**Simple — wrong** — violates: "`Field.default` can't be a mutable object ... always pass a callable"
```python
from django.db import models


class Profile(models.Model):
    settings = models.JSONField(default={})
    tags = models.JSONField(default=[])
```
Why it fails: the single `{}`/`[]` instance is shared as the default across every row created in the process; one request mutating it in place bleeds into later rows. Fix: pass the callable `default=dict` / `default=list`, never a literal instance.

**Complex — right**
```python
from django.db import models


def default_feature_flags():
    return {"beta": False, "notifications": True}


class Workspace(models.Model):
    name = models.CharField(max_length=200)
    feature_flags = models.JSONField(default=default_feature_flags)


def enable_beta(workspace):
    workspace.feature_flags["beta"] = True
    workspace.save(update_fields=["feature_flags"])
```
**Complex — wrong**
```python
from django.db import models


class Workspace(models.Model):
    name = models.CharField(max_length=200)
    feature_flags = models.JSONField(default={"beta": False, "notifications": True})


def enable_beta(workspace):
    workspace.feature_flags["beta"] = True
    workspace.save(update_fields=["feature_flags"])
```
Why it fails: every new `Workspace` references the same dict object; `enable_beta` mutating one instance's `feature_flags` in place flips `beta` for other freshly-created instances that share the default — cross-tenant data bleed. Fix: use a module-level callable that returns a fresh dict.

### §11 — Lambdas forbidden as field defaults
**Simple — right**
```python
from django.db import models


def default_priority():
    return 5


class Ticket(models.Model):
    priority = models.IntegerField(default=default_priority)
```
**Simple — wrong** — violates: "lambdas can't be used for field options like default because they can't be serialized by migrations"
```python
from django.db import models


class Ticket(models.Model):
    priority = models.IntegerField(default=lambda: 5)
```
Why it fails: `makemigrations` cannot serialize a lambda into a migration file, so migration generation errors out. Fix: replace the lambda with a named module-level `def`.

**Complex — right**
```python
from django.db import models
from django.utils.crypto import get_random_string


def default_api_token():
    return get_random_string(40)


class ApiKey(models.Model):
    owner = models.ForeignKey("User", on_delete=models.CASCADE, related_name="api_keys")
    token = models.CharField(max_length=40, default=default_api_token)
```
**Complex — wrong**
```python
from django.db import models
from django.utils.crypto import get_random_string


class ApiKey(models.Model):
    owner = models.ForeignKey("User", on_delete=models.CASCADE, related_name="api_keys")
    token = models.CharField(max_length=40, default=lambda: get_random_string(40))
```
Why it fails: the lambda default cannot be serialized, so `makemigrations` fails and the field can never be migrated. Fix: hoist it to a named `default_api_token` function referenced by name.

### §12 — Field(initial=[]) shares one object across ALL form instances
**Simple — right**
```python
from django import forms


class TagForm(forms.Form):
    tags = forms.MultipleChoiceField(initial=list, choices=[])
```
**Simple — wrong** — violates: "`Field(initial=[])` / `initial={}` shares one object across ALL form instances of the process; pass a callable"
```python
from django import forms


class TagForm(forms.Form):
    tags = forms.MultipleChoiceField(initial=[], choices=[])
```
Why it fails: the same list object is the initial for every `TagForm` instantiated in the process; a handler mutating `form.initial["tags"]` in place leaks the change into subsequent forms. Fix: pass a callable such as `initial=list`.

**Complex — right**
```python
from django import forms


def default_recipients():
    return []


class CampaignForm(forms.Form):
    subject = forms.CharField(max_length=200)
    recipients = forms.MultipleChoiceField(initial=default_recipients, choices=[])

    def prime(self, extra):
        self.initial["recipients"].append(extra)
```
**Complex — wrong**
```python
from django import forms


class CampaignForm(forms.Form):
    subject = forms.CharField(max_length=200)
    recipients = forms.MultipleChoiceField(initial=[], choices=[])

    def prime(self, extra):
        self.initial["recipients"].append(extra)
```
Why it fails: every `CampaignForm` shares the one `[]`, so each `prime()` appends to the process-global list; recipients from one request surface on unrelated forms. Fix: give a callable initial (`default_recipients`) so each form gets its own list.

### §13 — Multiple aggregates in one annotate() multiply over joins
**Simple — right**
```python
from django.db.models import Count

stores = Store.objects.annotate(
    book_count=Count("books", distinct=True),
    staff_count=Count("staff", distinct=True),
)
```
**Simple — wrong** — violates: "Multiple aggregates in one `annotate()` multiply over joins ... use `Count('authors', distinct=True)`"
```python
from django.db.models import Count

stores = Store.objects.annotate(
    book_count=Count("books"),
    staff_count=Count("staff"),
)
```
Why it fails: joining both `books` and `staff` produces a cross-product of rows, so each `Count` returns `books × staff` instead of the real per-relation totals. Fix: add `distinct=True` to each `Count` across independent joins.

**Complex — right**
```python
from django.db import models
from django.db.models import Count


class Store(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    store = models.ForeignKey(Store, on_delete=models.CASCADE, related_name="books")


class Staff(models.Model):
    store = models.ForeignKey(Store, on_delete=models.CASCADE, related_name="staff")


class StoreQuerySet(models.QuerySet):
    def with_counts(self):
        return self.annotate(
            book_count=Count("books", distinct=True),
            staff_count=Count("staff", distinct=True),
        )
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import Count


class Store(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    store = models.ForeignKey(Store, on_delete=models.CASCADE, related_name="books")


class Staff(models.Model):
    store = models.ForeignKey(Store, on_delete=models.CASCADE, related_name="staff")


class StoreQuerySet(models.QuerySet):
    def with_counts(self):
        return self.annotate(
            book_count=Count("books"),
            staff_count=Count("staff"),
        )
```
Why it fails: the two joins fan out into a cross-product, so a store with 3 books and 4 staff reports `book_count=12` and `staff_count=12` — plausible, inflated numbers that ship to dashboards unnoticed. Fix: add `distinct=True` to both `Count` calls.
