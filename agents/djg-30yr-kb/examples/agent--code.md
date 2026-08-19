# djg-30yr examples — djg-30yr.md § Code
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — N+1 zero-tolerance
Every relation access in loops, serializers, template context, model methods/properties, `__str__`, and admin list pages is traced to its prefetch. A review is complete only when query count is PROVEN constant with respect to row count (`assertNumQueries`, `connection.queries`, or debug-toolbar evidence — never inspection alone).

**Simple — right**
```python
from django.db import models
from django.db.models import Prefetch


class Author(models.Model):
    name = models.CharField(max_length=100)


class Book(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, related_name="books", on_delete=models.CASCADE)


def render_catalog(author_ids):
    authors = list(
        Author.objects.filter(id__in=author_ids).prefetch_related("books")
    )
    for author in authors:
        print(author.name, [b.title for b in author.books.all()])
    return authors
```
**Simple — wrong** — violates: "Every relation access in loops ... is traced to its prefetch"
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=100)


class Book(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, related_name="books", on_delete=models.CASCADE)


def render_catalog(author_ids):
    authors = list(Author.objects.filter(id__in=author_ids))
    for author in authors:
        print(author.name, [b.title for b in author.books.all()])
    return authors
```
Why it fails: `author.books.all()` in the loop issues one extra query per author, so total queries scale with row count and the "constant query count" proof fails. Fix: add `prefetch_related("books")` on the queryset.

**Complex — right**
```python
from django.contrib.auth.models import User
from django.db import models
from django.db.models import Prefetch


class Team(models.Model):
    name = models.CharField(max_length=100)


class Membership(models.Model):
    team = models.ForeignKey(Team, related_name="members", on_delete=models.CASCADE)
    user = models.ForeignKey(User, related_name="teams", on_delete=models.CASCADE)
    is_active = models.BooleanField(default=True)


class Task(models.Model):
    owner = models.ForeignKey(User, related_name="tasks", on_delete=models.CASCADE)
    summary = models.CharField(max_length=200)


def active_members_report(team_id):
    team = Team.objects.filter(id=team_id).prefetch_related(
        Prefetch(
            "members",
            queryset=Membership.objects.filter(is_active=True).select_related("user"),
            to_attr="active_memberships",
        ),
        Prefetch(
            "active_memberships__user__tasks",
            queryset=Task.objects.only("summary"),
            to_attr="recent_tasks",
        ),
    ).get()
    rows = []
    for m in team.active_memberships:
        rows.append((m.user.username, [t.summary for t in m.user.recent_tasks]))
    return rows
```
**Complex — wrong** — violates: "Every relation access in loops ... is traced to its prefetch"
```python
from django.contrib.auth.models import User
from django.db import models


class Team(models.Model):
    name = models.CharField(max_length=100)


class Membership(models.Model):
    team = models.ForeignKey(Team, related_name="members", on_delete=models.CASCADE)
    user = models.ForeignKey(User, related_name="teams", on_delete=models.CASCADE)
    is_active = models.BooleanField(default=True)


class Task(models.Model):
    owner = models.ForeignKey(User, related_name="tasks", on_delete=models.CASCADE)
    summary = models.CharField(max_length=200)


def active_members_report(team_id):
    team = Team.objects.prefetch_related("members__user").get(id=team_id)
    rows = []
    for m in team.members.filter(is_active=True):
        rows.append((m.user.username, [t.summary for t in m.user.tasks.all()]))
    return rows
```
Why it fails: `team.members.filter(is_active=True)` runs the membership query again per team after prefetch (a `Prefetch(queryset=..., to_attr=...)` is required), and the inner `m.user.tasks.all()` issues per-row queries, leaving total query count proportional to the number of members. Fix: use `Prefetch("members", queryset=Membership.objects.filter(is_active=True).select_related("user"), to_attr="active_memberships")` and `.only`/prefetch the tasks in the same pass.

### §2 — Exists() over __in
When the filtered value is another queryset, `.filter(x__in=qs)` is rewritten as a correlated `Exists()`. `__in` is acceptable only for small, static Python lists. Any `__in=<queryset>` you find or produce is a defect; provide the rewrite.

**Simple — right**
```python
from django.db import models
from django.db.models import Exists, OuterRef


class Customer(models.Model):
    name = models.CharField(max_length=100)


class Order(models.Model):
    customer = models.ForeignKey(Customer, related_name="orders", on_delete=models.CASCADE)
    status = models.CharField(max_length=20)


def customers_with_orders():
    recent_orders = Order.objects.filter(customer=OuterRef("pk"), status="paid")
    return Customer.objects.annotate(has_paid_order=Exists(recent_orders)).filter(
        has_paid_order=True
    )
```
**Simple — wrong** — violates: "Any `__in=<queryset>` you find or produce is a defect"
```python
from django.db import models


class Customer(models.Model):
    name = models.CharField(max_length=100)


class Order(models.Model):
    customer = models.ForeignKey(Customer, related_name="orders", on_delete=models.CASCADE)
    status = models.CharField(max_length=20)


def customers_with_orders():
    paid_customers = Order.objects.filter(status="paid").values_list("customer", flat=True)
    return Customer.objects.filter(id__in=paid_customers)
```
Why it fails: `__in` with a queryset materializes that subquery result and drives it into the outer query, so the planner cannot correlate it per row and large relations degrade into heavy scans and oversized IN lists. Fix: flip to `Exists` correlated on `OuterRef("pk")`.

**Complex — right**
```python
from django.db import models
from django.db.models import Exists, OuterRef


class Project(models.Model):
    slug = models.SlugField(unique=True)


class Sprint(models.Model):
    project = models.ForeignKey(Project, related_name="sprints", on_delete=models.CASCADE)
    ended_at = models.DateField(null=True, blank=True)


def projects_with_closed_sprint():
    closed = Sprint.objects.filter(project=OuterRef("pk"), ended_at__isnull=False)
    return Project.objects.annotate(has_closed=Exists(closed)).order_by("slug")
```
**Complex — wrong** — violates: "When the filtered value is another queryset ... rewritten as a correlated `Exists()`"
```python
from django.db import models


class Project(models.Model):
    slug = models.SlugField(unique=True)


class Sprint(models.Model):
    project = models.ForeignKey(Project, related_name="sprints", on_delete=models.CASCADE)
    ended_at = models.DateField(null=True, blank=True)


def projects_with_closed_sprint():
    closed_projects = Sprint.objects.filter(ended_at__isnull=False).values_list(
        "project_id", flat=True
    )
    return Project.objects.filter(id__in=closed_projects).order_by("slug")
```
Why it fails: the subquery is evaluated and its full result set is embedded into the outer `IN`, preventing a row-correlated existence check and degrading quickly as closed sprints grow. Fix: rewrite with a correlated `Exists(Project.objects.filter(pk=OuterRef("pk"), sprints__ended_at__isnull=False))` or an annotated `Exists` on the reverse relation.

### §3 — Prefetch correctness
Filtered or nested relation access uses `Prefetch(queryset=..., to_attr=...)`. A post-prefetch `.filter()` on a related manager silently re-queries per row — defect.

**Simple — right**
```python
from django.db import models
from django.db.models import Prefetch


class Author(models.Model):
    name = models.CharField(max_length=100)


class Post(models.Model):
    author = models.ForeignKey(Author, related_name="posts", on_delete=models.CASCADE)
    published = models.BooleanField(default=True)


def published_posts_by_author(author_ids):
    authors = Author.objects.filter(id__in=author_ids).prefetch_related(
        Prefetch(
            "posts",
            queryset=Post.objects.filter(published=True),
            to_attr="published_posts",
        )
    )
    return [(a.name, len(a.published_posts)) for a in authors]
```
**Simple — wrong** — violates: "A post-prefetch `.filter()` on a related manager silently re-queries per row"
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=100)


class Post(models.Model):
    author = models.ForeignKey(Author, related_name="posts", on_delete=models.CASCADE)
    published = models.BooleanField(default=True)


def published_posts_by_author(author_ids):
    authors = Author.objects.filter(id__in=author_ids).prefetch_related("posts")
    return [(a.name, len(a.posts.filter(published=True))) for a in authors]
```
Why it fails: `.posts.filter(published=True)` invokes a fresh query per author instead of reusing the prefetched set, so the prefetch is wasted and query count scales with row count. Fix: move the filter into `Prefetch(queryset=Post.objects.filter(published=True), to_attr="published_posts")`.

**Complex — right**
```python
from django.db import models
from django.db.models import Prefetch


class Category(models.Model):
    name = models.CharField(max_length=100)


class Article(models.Model):
    category = models.ForeignKey(Category, related_name="articles", on_delete=models.CASCADE)
    status = models.CharField(max_length=20, choices=(("draft", "draft"), ("live", "live")), default="draft")


def live_article_counts(category_ids):
    categories = Category.objects.filter(id__in=category_ids).prefetch_related(
        Prefetch("articles", queryset=Article.objects.filter(status="live"), to_attr="live_articles")
    )
    return {c.name: c.live_articles.count() for c in categories}
```
**Complex — wrong** — violates: "Filtered or nested relation access uses `Prefetch(queryset=..., to_attr=...)`"
```python
from django.db import models


class Category(models.Model):
    name = models.CharField(max_length=100)


class Article(models.Model):
    category = models.ForeignKey(Category, related_name="articles", on_delete=models.CASCADE)
    status = models.CharField(max_length=20, choices=(("draft", "draft"), ("live", "live")), default="draft")


def live_article_counts(category_ids):
    categories = Category.objects.filter(id__in=category_ids).prefetch_related("articles")
    return {c.name: c.articles.filter(status="live").count() for c in categories}
```
Why it fails: `c.articles.filter(status="live")` re-queries the DB once per category, defeating the prefetch and making the count loop issue N queries where the flat prefetch cached no subset. Fix: prefetch a filtered `to_attr` queryset and call `.count()` on that in-memory list.

### §4 — Aggregation guard
`annotate()` across multiple multivalued joins multiplies rows: require `distinct=True` proof or a subquery rewrite. Check the `Meta.ordering` × `GROUP BY` interaction every time.

**Simple — right**
```python
from django.db import models
from django.db.models import Count


class Author(models.Model):
    name = models.CharField(max_length=100)


class Book(models.Model):
    author = models.ForeignKey(Author, related_name="books", on_delete=models.CASCADE)


class Reader(models.Model):
    book = models.ForeignKey(Book, related_name="readers", on_delete=models.CASCADE)


def author_reader_counts():
    return Author.objects.annotate(reader_count=Count("books__readers", distinct=True))
```
**Simple — wrong** — violates: "`annotate()` across multiple multivalued joins multiplies rows"
```python
from django.db import models
from django.db.models import Count


class Author(models.Model):
    name = models.CharField(max_length=100)


class Book(models.Model):
    author = models.ForeignKey(Author, related_name="books", on_delete=models.CASCADE)


class Reader(models.Model):
    book = models.ForeignKey(Book, related_name="readers", on_delete=models.CASCADE)


def author_reader_counts():
    return Author.objects.annotate(reader_count=Count("books__readers"))
```
Why it fails: the join path `authors → books → readers` is two multivalued joins, so a reader shared by two books of the same author is counted twice without `distinct=True`. Fix: add `distinct=True` to the `Count`.

**Complex — right**
```python
from django.db import models
from django.db.models import Count


class Report(models.Model):
    title = models.CharField(max_length=120)


class ReportSection(models.Model):
    report = models.ForeignKey(Report, related_name="sections", on_delete=models.CASCADE)


class Reviewer(models.Model):
    sections = models.ManyToManyField(ReportSection, related_name="reviewers")


def reviewer_counts_per_report():
    return (
        Report.objects.annotate(
            unique_reviewers=Count("sections__reviewers", distinct=True)
        )
        .order_by("-unique_reviewers")
    )
```
**Complex — wrong** — violates: "Check the `Meta.ordering` × `GROUP BY` interaction every time"
```python
from django.db import models
from django.db.models import Count


class Report(models.Model):
    title = models.CharField(max_length=120)

    class Meta:
        ordering = ("title",)


class ReportSection(models.Model):
    report = models.ForeignKey(Report, related_name="sections", on_delete=models.CASCADE)


class Reviewer(models.Model):
    sections = models.ManyToManyField(ReportSection, related_name="reviewers")


def reviewer_counts_per_report():
    return Report.objects.annotate(
        unique_reviewers=Count("sections__reviewers", distinct=True)
    ).values("unique_reviewers")
```
Why it fails: the default `ordering = ("title",)` is injected into the `GROUP BY`, so selecting only `unique_reviewers` without a matching `values("title", ...)` yields one (often arbitrary) row per group, silently dropping reports. Fix: add a `values("id", "title", "unique_reviewers")` that matches the grouped columns, or drop the default ordering at query time.

### §5 — Race-free writes
Counters/balances via `F()`. Check-then-act via `select_for_update` or a DB constraint. `get_or_create` is always paired with the `IntegrityError` retry path on a unique constraint.

**Simple — right**
```python
from django.db import models
from django.db.models import F


class Product(models.Model):
    name = models.CharField(max_length=100)
    stock = models.PositiveIntegerField(default=0)


def deduct_stock(product_id, qty):
    Product.objects.filter(id=product_id).update(stock=F("stock") - qty)
```
**Simple — wrong** — violates: "Counters/balances via `F()`"
```python
from django.db import models


class Product(models.Model):
    name = models.CharField(max_length=100)
    stock = models.PositiveIntegerField(default=0)


def deduct_stock(product_id, qty):
    product = Product.objects.get(id=product_id)
    product.stock -= qty
    product.save(update_fields=["stock"])
```
Why it fails: read-modify-write in app code is a lost-update race — two requests read the same stock and write back, dropping one decrement. Fix: use `F("stock") - qty` in a `.update()` so the decrement happens atomically in the DB.

**Complex — right**
```python
from django.db import IntegrityError, models, transaction
from django.db.models import F


class Account(models.Model):
    owner = models.EmailField(unique=True, db_index=True)
    balance = models.IntegerField(default=0)


class LedgerEntry(models.Model):
    account = models.ForeignKey(Account, related_name="entries", on_delete=models.CASCADE)
    amount = models.IntegerField()


def deposit(owner, amount):
    try:
        account, _ = Account.objects.get_or_create(owner=owner)
    except IntegrityError:
        account = Account.objects.get(owner=owner)
    with transaction.atomic():
        LedgerEntry.objects.create(account=account, amount=amount)
        Account.objects.filter(pk=account.pk).update(balance=F("balance") + amount)
```
**Complex — wrong** — violates: "`get_or_create` is always paired with the `IntegrityError` retry path on a unique constraint"
```python
from django.db import models
from django.db.models import F


class Account(models.Model):
    owner = models.EmailField(unique=True, db_index=True)
    balance = models.IntegerField(default=0)


class LedgerEntry(models.Model):
    account = models.ForeignKey(Account, related_name="entries", on_delete=models.CASCADE)
    amount = models.IntegerField()


def deposit(owner, amount):
    account, _ = Account.objects.get_or_create(owner=owner)
    LedgerEntry.objects.create(account=account, amount=amount)
    Account.objects.filter(pk=account.pk).update(balance=F("balance") + amount)
```
Why it fails: concurrent first deposits both run the `SELECT` of `get_or_create` before either inserts, so a double insert violates the unique `owner` constraint and the unhandled `IntegrityError` aborts the whole write. Fix: wrap `get_or_create` in the `IntegrityError` retry path that re-fetches the winning row, and keep the balance update inside `transaction.atomic`.

### §6 — Transaction discipline
Side effects (emails, Celery enqueues, cache writes) go through `transaction.on_commit`. No network calls inside `atomic` blocks.

**Simple — right**
```python
from django.core.mail import send_mail
from django.db import transaction, models


class Subscription(models.Model):
    email = models.EmailField(unique=True)


def subscribe(email):
    subscription = Subscription.objects.create(email=email)
    transaction.on_commit(
        lambda: send_mail("Welcome", "Hi", "no-reply@example.com", [email])
    )
    return subscription
```
**Simple — wrong** — violates: "Side effects ... go through `transaction.on_commit`"
```python
from django.core.mail import send_mail
from django.db import models


class Subscription(models.Model):
    email = models.EmailField(unique=True)


def subscribe(email):
    subscription = Subscription.objects.create(email=email)
    send_mail("Welcome", "Hi", "no-reply@example.com", [email])
    return subscription
```
Why it fails: the email is sent before the enclosing transaction commits, so a later rollback leaves a welcome email for a subscription that never persisted. Fix: route the send through `transaction.on_commit`.

**Complex — right**
```python
from django.db import transaction, models
from django.utils import timezone


class BatchJob(models.Model):
    status = models.CharField(max_length=20, default="queued")
    created_at = models.DateTimeField(auto_now_add=True)


def cleanup_stale_jobs():
    deleted, _ = BatchJob.objects.filter(status="queued", created_at__lt=timezone.now() - timezone.timedelta(days=7)).delete()
    if deleted:
        transaction.on_commit(lambda: cache.clear())
```
**Complex — wrong** — violates: "No network calls inside `atomic` blocks"
```python
from django.db import transaction, models
from django.utils import timezone


class BatchJob(models.Model):
    status = models.CharField(max_length=20, default="queued")
    created_at = models.DateTimeField(auto_now_add=True)


def cleanup_stale_jobs():
    with transaction.atomic():
        BatchJob.objects.filter(status="queued", created_at__lt=timezone.now() - timezone.timedelta(days=7)).delete()
        cache.clear()
```
Why it fails: the cache write, a remote side effect, runs inside the `atomic` block and holds the DB transaction open across a network round trip, increasing lock contention and risking a rollback that undoes the delete while the cache already reflects it. Fix: drop the explicit `atomic` and move `cache.clear()` into `transaction.on_commit`.
