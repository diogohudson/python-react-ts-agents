# djg-30yr examples — orm-code.md § QuerySet evaluation semantics
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — QuerySets evaluate on: iteration, list(), len(), bool()

**Simple — right**
```python
from django.db import models


class Article(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)


def build_chain():
    qs = Article.objects.filter(is_published=True).order_by("headline")
    qs = qs.exclude(headline="")
    return qs
```

**Simple — wrong** — violates: "`len(qs)` when rows are needed anyway; `.count()` when only the number is needed."
```python
from django.db import models


class Article(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)


def has_published():
    qs = Article.objects.filter(is_published=True)
    if len(qs) > 0:
        return True
    return False
```
Why it fails: `len(qs)` is an evaluation trigger — it pulls every row's full instance into `_result_cache` just to learn a count. Fix: use `qs.exists()` when only presence matters and the rows are unused.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets
from rest_framework.response import Response


class Campaign(models.Model):
    name = models.CharField(max_length=200)
    is_live = models.BooleanField(default=False)


class CampaignSerializer(serializers.ModelSerializer):
    class Meta:
        model = Campaign
        fields = ["id", "name"]


class CampaignViewSet(viewsets.ViewSet):
    def list(self, request):
        qs = Campaign.objects.filter(is_live=True).order_by("name")
        rows = list(qs)
        return Response(CampaignSerializer(rows, many=True).data)
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets
from rest_framework.response import Response


class Campaign(models.Model):
    name = models.CharField(max_length=200)
    is_live = models.BooleanField(default=False)


class CampaignSerializer(serializers.ModelSerializer):
    class Meta:
        model = Campaign
        fields = ["id", "name"]


class CampaignViewSet(viewsets.ViewSet):
    def list(self, request):
        qs = Campaign.objects.filter(is_live=True).order_by("name")
        live_count = qs.count()
        rows = list(qs)
        recent = list(qs.filter(id__lte=100))
        if live_count and len(rows) < 500:
            return Response(CampaignSerializer(recent, many=True).data)
        return Response([])
```
Why it fails: each tail is a separate, unevaluated query — `qs.count()` is terminal, `list(qs)` triggers a full scan, and `qs.filter(...)` builds an unrelated fresh queryset that runs its own query. None of them reuse another's `_result_cache`, so this page issues three independent round trips. Fix: materialize once with `rows = list(qs)` and derive count, length, and the serialized subset all from that same list.

### §2 — After full evaluation _result_cache reused; qs.all() CLONES

**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    amount = models.DecimalField(max_digits=10, decimal_places=2)


def summarize():
    invoices = list(Invoice.objects.all())
    total = sum(i.amount for i in invoices)
    count = len(invoices)
    return total, count
```

**Simple — wrong** — violates: "`qs.all()` CLONES and re-queries — never 're-fetch' by calling `.all()` on an evaluated queryset unless fresh data is intentional."
```python
from django.db import models


class Invoice(models.Model):
    amount = models.DecimalField(max_digits=10, decimal_places=2)


def summarize():
    invoices = Invoice.objects.all()
    total = sum(i.amount for i in invoices)
    count = invoices.all().count()
    return total, count
```
Why it fails: the second `invoices.all()` returns a fresh clone with an empty `_result_cache`, so `.count()` issues a new `SELECT COUNT(*)` instead of reusing the rows already in memory. Fix: iterate/count over `list(invoices)` materialized once.

**Complex — right**
```python
from django.db import models
from celery import shared_task


class Shipment(models.Model):
    tracking = models.CharField(max_length=64)
    is_delivered = models.BooleanField(default=False)


@shared_task
def audit_pending():
    pending = list(Shipment.objects.filter(is_delivered=False))
    ids = [s.id for s in pending]
    total = len(pending)
    return {"count": total, "ids": ids}
```

**Complex — wrong**
```python
from django.db import models
from celery import shared_task


class Shipment(models.Model):
    tracking = models.CharField(max_length=64)
    is_delivered = models.BooleanField(default=False)


@shared_task
def audit_pending():
    pending = Shipment.objects.filter(is_delivered=False)
    ids = [s.id for s in pending]
    total = pending.all().count()
    return {"count": total, "ids": ids}
```
Why it fails: iterating `pending` fills the cache once, but `pending.all()` clones the queryset, discarding that cache, so `.count()` runs a second independent query — and if a row was delivered between the two statements, `total` disagrees with `len(ids)`. Fix: bind `rows = list(qs)` and derive both `ids` and the count from `rows`.

### §3 — Indexing unevaluated queryset qs[0] runs fresh LIMIT each time

**Simple — right**
```python
from django.db import models


class Ticket(models.Model):
    priority = models.IntegerField()


def top_three_ids():
    tickets = list(Ticket.objects.order_by("priority"))
    return [tickets[i].id for i in range(min(3, len(tickets)))]
```

**Simple — wrong** — violates: "`qs[0]` in a loop is a per-iteration query. Evaluate once (`objs = list(qs)`) then index the list."
```python
from django.db import models


class Ticket(models.Model):
    priority = models.IntegerField()


def top_three_ids():
    qs = Ticket.objects.order_by("priority")
    return [qs[i].id for i in range(3)]
```
Why it fails: indexing an unevaluated queryset builds a fresh `LIMIT 1 OFFSET i` query on every `qs[i]` and never populates the cache — three iterations means three queries. Fix: `objs = list(qs)` once, then index the Python list.

**Complex — right**
```python
from django.db import models


class Reading(models.Model):
    sensor_id = models.IntegerField()
    value = models.FloatField()


def top_values_per_sensor(sensor_ids, n):
    result = {}
    for sensor_id in sensor_ids:
        rows = list(
            Reading.objects.filter(sensor_id=sensor_id).order_by("-id")
        )
        result[sensor_id] = [rows[i].value for i in range(min(n, len(rows)))]
    return result
```

**Complex — wrong**
```python
from django.db import models


class Reading(models.Model):
    sensor_id = models.IntegerField()
    value = models.FloatField()


def top_values_per_sensor(sensor_ids, n):
    result = {}
    for sensor_id in sensor_ids:
        qs = Reading.objects.filter(sensor_id=sensor_id).order_by("-id")
        result[sensor_id] = [qs[i].value for i in range(n)]
    return result
```
Why it fails: `qs` is never evaluated, and indexing an unevaluated queryset with `qs[i]` issues a fresh `LIMIT 1 OFFSET i` query per index without populating `_result_cache` — indexing the same handle `n` times means `n` round trips per sensor. Fix: `rows = list(qs)` once, then index the materialized list.

### §4 — exists() vs bool(): use qs.exists() ONLY when you won't use rows

**Simple — right**
```python
from django.db import models


class Order(models.Model):
    is_paid = models.BooleanField(default=False)


def any_unpaid():
    return Order.objects.filter(is_paid=False).exists()
```

**Simple — wrong** — violates: "If you also iterate, `if qs:` + iteration = 1 query total; `exists()` + iteration = 2 queries."
```python
from django.db import models


class Order(models.Model):
    is_paid = models.BooleanField(default=False)


def process_unpaid():
    qs = Order.objects.filter(is_paid=False)
    if qs.exists():
        for order in qs:
            order.is_paid = True
            order.save(update_fields=["is_paid"])
```
Why it fails: `qs.exists()` runs a `SELECT 1 ... LIMIT 1` that does not populate the cache, then the `for` loop issues a second full query — two round trips when the rows are needed anyway. Fix: use `if qs:` so the bool fills the cache and the following iteration reuses it (1 query).

**Complex — right**
```python
from django.db import models
from rest_framework import viewsets
from rest_framework.response import Response


class Notification(models.Model):
    recipient_id = models.IntegerField()
    is_read = models.BooleanField(default=False)


class NotificationViewSet(viewsets.ViewSet):
    def unread(self, request):
        qs = Notification.objects.filter(
            recipient_id=request.user.id, is_read=False
        )
        if qs:
            payload = [{"id": n.id} for n in qs]
            return Response({"unread": payload})
        return Response({"unread": []})
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import viewsets
from rest_framework.response import Response


class Notification(models.Model):
    recipient_id = models.IntegerField()
    is_read = models.BooleanField(default=False)


class NotificationViewSet(viewsets.ViewSet):
    def unread(self, request):
        qs = Notification.objects.filter(
            recipient_id=request.user.id, is_read=False
        )
        if qs.exists():
            payload = [{"id": n.id} for n in qs]
            return Response({"unread": payload})
        return Response({"unread": []})
```
Why it fails: the endpoint both checks presence and consumes the rows, but `exists()` cannot cache them, so the list comprehension re-queries — every request pays two queries. Fix: gate on `if qs:` (bool fills `_result_cache`) so the comprehension iterates the cached rows for a single query.

### §5 — Model-instance attribute caching: entry.blog cached; entry.authors.all() NOT cached

**Simple — right**
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=100)


class Entry(models.Model):
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE)


def blog_name_twice(entry):
    first = entry.blog.name
    second = entry.blog.name
    return first, second
```

**Simple — wrong** — violates: "`entry.authors.all()` is NOT [cached] (callable) — hence the `{% with %}` rule in templates and fetch-once locals in Python."
```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=100)


class Entry(models.Model):
    authors = models.ManyToManyField(Author)


def author_report(entry):
    count = entry.authors.all().count()
    names = [a.name for a in entry.authors.all()]
    return count, names
```
Why it fails: each `entry.authors.all()` is a fresh call on the related manager that is never cached on the instance, so the count and the comprehension each issue their own query. Fix: bind `authors = list(entry.authors.all())` once and derive both count and names from the local list.

**Complex — right**
```python
from django.db import models


class Team(models.Model):
    name = models.CharField(max_length=100)


class Member(models.Model):
    team = models.ForeignKey(Team, related_name="members", on_delete=models.CASCADE)
    email = models.EmailField()


def digest(teams):
    lines = []
    for team in teams:
        members = list(team.members.all())
        lines.append(f"{team.name}: {len(members)} members")
        lines.extend(m.email for m in members)
    return lines
```

**Complex — wrong**
```python
from django.db import models


class Team(models.Model):
    name = models.CharField(max_length=100)


class Member(models.Model):
    team = models.ForeignKey(Team, related_name="members", on_delete=models.CASCADE)
    email = models.EmailField()


def digest(teams):
    lines = []
    for team in teams:
        lines.append(f"{team.name}: {team.members.all().count()} members")
        lines.extend(m.email for m in team.members.all())
    return lines
```
Why it fails: within one loop pass `team.members.all()` is called twice, and callable related-manager access is never memoized on the instance, so each team costs two queries (one for the count, one for the iteration). Fix: materialize `members = list(team.members.all())` per team and reuse it for both count and iteration.

### §6 — repr() in shells/debuggers evaluates queryset with LIMIT 21

**Simple — right**
```python
import logging
from django.db import models

logger = logging.getLogger(__name__)


class Event(models.Model):
    label = models.CharField(max_length=100)


def log_event_count():
    qs = Event.objects.filter(label="signup")
    logger.info("matched %d events", qs.count())
```

**Simple — wrong** — violates: "log statements that interpolate querysets fire real queries in production."
```python
import logging
from django.db import models

logger = logging.getLogger(__name__)


class Event(models.Model):
    label = models.CharField(max_length=100)


def log_event_count():
    qs = Event.objects.filter(label="signup")
    logger.info(f"matched events: {qs}")
```
Why it fails: the f-string calls `repr(qs)`, which evaluates the queryset with a `LIMIT 21` query to render the preview — a real DB hit fired purely to build a log line. Fix: log a scalar you already need (`qs.count()`) or `list(qs)` only if the rows are used, never the queryset object itself.

**Complex — right**
```python
import logging
from django.db import models
from celery import shared_task

logger = logging.getLogger(__name__)


class SyncJob(models.Model):
    external_id = models.CharField(max_length=64)
    is_stale = models.BooleanField(default=False)


@shared_task
def reconcile():
    stale = list(SyncJob.objects.filter(is_stale=True))
    logger.info("reconciling %d stale jobs", len(stale))
    for job in stale:
        job.is_stale = False
        job.save(update_fields=["is_stale"])
```

**Complex — wrong**
```python
import logging
from django.db import models
from celery import shared_task

logger = logging.getLogger(__name__)


class SyncJob(models.Model):
    external_id = models.CharField(max_length=64)
    is_stale = models.BooleanField(default=False)


@shared_task
def reconcile():
    stale = SyncJob.objects.filter(is_stale=True)
    logger.debug("reconciling jobs: %s", stale)
    for job in stale:
        job.is_stale = False
        job.save(update_fields=["is_stale"])
```
Why it fails: `%s` formatting of `stale` triggers `repr()` (a `LIMIT 21` query) even at `DEBUG` level when that logger is enabled, then the `for` loop re-queries because the repr slice never fills the full cache — an extra query the log line was never meant to cost. Fix: bind `stale = list(qs)` first and log `len(stale)`, then iterate the materialized list.

### §7 — count()/exists() short-circuit to result cache when already fully populated

**Simple — right**
```python
from django.db import models


class Comment(models.Model):
    post_id = models.IntegerField()


def comment_stats(qs):
    rows = list(qs)
    return {"total": qs.count(), "has_any": qs.exists()}
```

**Simple — wrong** — violates: "calling them [`.count()`/`.exists()`] on a fresh manager always hits the DB."
```python
from django.db import models


class Post(models.Model):
    title = models.CharField(max_length=200)


class Comment(models.Model):
    post = models.ForeignKey(Post, related_name="comments", on_delete=models.CASCADE)


def render_posts(posts):
    out = []
    for post in posts:
        n = post.comments.filter(post_id=post.id).count()
        out.append((post.title, n))
    return out
```
Why it fails: `post.comments.filter(...)` builds a brand-new queryset off the manager, so `.count()` bypasses any populated cache and issues a fresh `SELECT COUNT(*)` per post — the short-circuit only fires when the *same* queryset is already fully evaluated. Fix: `prefetch_related("comments")` on `posts` and call `post.comments.count()` (no re-filter), which then reads the populated cache for free.

**Complex — right**
```python
from django.db import models


class Course(models.Model):
    title = models.CharField(max_length=200)


class Enrollment(models.Model):
    course = models.ForeignKey(
        Course, related_name="enrollments", on_delete=models.CASCADE
    )


def course_dashboard():
    courses = Course.objects.prefetch_related("enrollments")
    return [
        {
            "title": c.title,
            "count": c.enrollments.count(),
            "has_any": c.enrollments.exists(),
        }
        for c in courses
    ]
```

**Complex — wrong**
```python
from django.db import models


class Course(models.Model):
    title = models.CharField(max_length=200)


class Enrollment(models.Model):
    course = models.ForeignKey(
        Course, related_name="enrollments", on_delete=models.CASCADE
    )


def course_dashboard():
    courses = Course.objects.prefetch_related("enrollments")
    return [
        {
            "title": c.title,
            "count": c.enrollments.count(),
            "has_any": c.enrollments.filter(course_id=c.id).exists(),
        }
        for c in courses
    ]
```
Why it fails: the prefetch populated `c.enrollments`'s result cache, but `.filter(...)` builds a fresh queryset off the manager, bypassing that cache, so `.exists()` runs a new `SELECT 1 ... LIMIT 1` per course — the prefetch is silently wasted for the existence check. The `.count()` call stays free because it reads the populated cache. Fix: drop the `.filter(...)` re-query and call `c.enrollments.exists()` directly, which short-circuits to the prefetched cache.
