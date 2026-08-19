# djg-30yr examples — dba.md § ORM query-shape red flags
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — count() on large tables is full scan

**Simple — right**
```python
from django.db import connection


def approximate_row_count(table_name):
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT reltuples::bigint FROM pg_class WHERE relname = %s",
            [table_name],
        )
        return cursor.fetchone()[0]
```

**Simple — wrong** — violates: "`count()` on large tables is a full scan"
```python
from myapp.models import Event


def unread_badge():
    return Event.objects.filter(is_read=False).count()
```
Why it fails: `COUNT(*)` scans every matching heap row (or a full index) on each badge render; on a large table that is O(rows) per request. Fix: serve UI badges from `pg_class.reltuples` or a cached count.

**Complex — right**
```python
from django.core.paginator import Paginator
from django.db import connection
from django.db.models import QuerySet


class EstimatedCountPaginator(Paginator):
    @property
    def count(self):
        query = self.object_list.query
        if query.where:
            return super().count
        table = self.object_list.model._meta.db_table
        with connection.cursor() as cursor:
            cursor.execute(
                "SELECT reltuples::bigint FROM pg_class WHERE relname = %s",
                [table],
            )
            return cursor.fetchone()[0]


def list_audit_entries(request, object_list: QuerySet):
    return EstimatedCountPaginator(object_list, per_page=50)
```

**Complex — wrong**
```python
from django.core.paginator import Paginator
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response

from myapp.models import AuditEntry


class AuditPagination(PageNumberPagination):
    page_size = 50

    def paginate_queryset(self, queryset, request, view=None):
        self.paginator = Paginator(queryset, self.page_size)
        return list(self.paginator.get_page(request.query_params.get("page", 1)))

    def get_paginated_response(self, data):
        return Response({"count": self.paginator.count, "results": data})


def audit_feed(request):
    return AuditPagination().paginate_queryset(AuditEntry.objects.all(), request)
```
Why it fails: DRF's paginator reads `paginator.count`, which issues `COUNT(*)` over the whole table on every page view. Fix: override the paginator's `count` to return `reltuples` (or a cached total) for the unfiltered case.

### §2 — Large OFFSET pagination is O(offset)

**Simple — right**
```python
from myapp.models import Post


def page_after(cursor_created_at, cursor_id, limit=20):
    return list(
        Post.objects.filter(
            created_at__lt=cursor_created_at,
        )
        .exclude(created_at=cursor_created_at, id__gte=cursor_id)
        .order_by("-created_at", "-id")[:limit]
    )
```

**Simple — wrong** — violates: "Large OFFSET pagination is O(offset)"
```python
from myapp.models import Post


def deep_page(page_number, page_size=20):
    offset = page_number * page_size
    return list(Post.objects.order_by("-created_at", "-id")[offset:offset + page_size])
```
Why it fails: `OFFSET n` makes PostgreSQL fetch and discard `n` rows before returning the page, so latency grows linearly with depth. Fix: use keyset/seek pagination on `(created_at, id)` with an index covering the full sort key.

**Complex — right**
```python
from django.db import models
from django.db.models import Q
from rest_framework.response import Response
from rest_framework.views import APIView


class Notification(models.Model):
    created_at = models.DateTimeField(db_index=False)
    recipient_id = models.BigIntegerField()

    class Meta:
        indexes = [
            models.Index(fields=["recipient_id", "-created_at", "-id"], name="notif_seek_idx"),
        ]


class NotificationFeed(APIView):
    def get(self, request):
        qs = Notification.objects.filter(recipient_id=request.user.id).order_by("-created_at", "-id")
        after_ts = request.query_params.get("after_ts")
        after_id = request.query_params.get("after_id")
        if after_ts and after_id:
            qs = qs.filter(
                Q(created_at__lt=after_ts)
                | Q(created_at=after_ts, id__lt=after_id)
            )
        rows = list(qs[:20])
        return Response({"results": [r.id for r in rows]})
```

**Complex — wrong**
```python
from django.db import models
from rest_framework.response import Response
from rest_framework.views import APIView


class Notification(models.Model):
    created_at = models.DateTimeField()
    recipient_id = models.BigIntegerField()

    class Meta:
        indexes = [
            models.Index(fields=["recipient_id", "-created_at", "-id"], name="notif_seek_idx"),
        ]


class NotificationFeed(APIView):
    def get(self, request):
        page = int(request.query_params.get("page", 0))
        qs = Notification.objects.filter(recipient_id=request.user.id).order_by("-created_at", "-id")
        start = page * 20
        rows = list(qs[start:start + 20])
        return Response({"results": [r.id for r in rows]})
```
Why it fails: the seek index exists but the view slices with a computed offset, so deep pages (`page=5000` → OFFSET 100000) still walk and discard 100k rows before the LIMIT. Fix: drive the query with `WHERE (created_at, id) < (?, ?)` cursor params instead of a slice offset.

### §3 — __in with huge Python lists explodes into giant IN clauses

**Simple — right**
```python
from django.db.models import Exists, OuterRef

from myapp.models import Order, Customer


def customers_with_orders():
    has_order = Order.objects.filter(customer_id=OuterRef("pk"))
    return Customer.objects.filter(Exists(has_order))
```

**Simple — wrong** — violates: "`__in` with huge Python lists explodes into giant IN clauses"
```python
from myapp.models import Order, Customer


def customers_with_orders():
    customer_ids = list(Order.objects.values_list("customer_id", flat=True))
    return Customer.objects.filter(id__in=customer_ids)
```
Why it fails: materializing every `customer_id` into Python and re-embedding it as a literal `IN (...)` list transfers the ids over the wire twice and produces a multi-thousand-element IN clause the planner handles poorly. Fix: rewrite as a correlated `Exists()` so the subquery stays server-side.

**Complex — right**
```python
from django.db.models import Exists, OuterRef, QuerySet

from myapp.models import Invoice, LineItem


def invoices_with_overdue_items(as_of) -> QuerySet:
    overdue = LineItem.objects.filter(
        invoice_id=OuterRef("pk"),
        due_date__lt=as_of,
        settled=False,
    )
    return Invoice.objects.filter(Exists(overdue)).order_by("-issued_at")


def overdue_invoice_report(as_of):
    return [
        {"id": inv.id, "issued_at": inv.issued_at}
        for inv in invoices_with_overdue_items(as_of)
    ]
```

**Complex — wrong**
```python
from django.db.models import QuerySet

from myapp.models import Invoice, LineItem


def invoices_with_overdue_items(as_of) -> QuerySet:
    overdue_invoice_ids = (
        LineItem.objects.filter(due_date__lt=as_of, settled=False)
        .values_list("invoice_id", flat=True)
    )
    return Invoice.objects.filter(id__in=list(overdue_invoice_ids)).order_by("-issued_at")


def overdue_invoice_report(as_of):
    return [
        {"id": inv.id, "issued_at": inv.issued_at}
        for inv in invoices_with_overdue_items(as_of)
    ]
```
Why it fails: wrapping the subquery in `list(...)` forces evaluation and ships potentially hundreds of thousands of invoice ids back as an inline IN clause. Fix: drop the `list()` and express membership as `Exists(LineItem.objects.filter(invoice_id=OuterRef("pk"), ...))`.

### §4 — DISTINCT to hide join fan-out is a defect

**Simple — right**
```python
from django.db.models import Exists, OuterRef

from myapp.models import Author, Book


def authors_with_books():
    published = Book.objects.filter(author_id=OuterRef("pk"), status="published")
    return Author.objects.filter(Exists(published))
```

**Simple — wrong** — violates: "DISTINCT to hide join fan-out is a defect"
```python
from myapp.models import Author


def authors_with_books():
    return Author.objects.filter(books__status="published").distinct()
```
Why it fails: the join to `books` fans out one author row per matching book; `.distinct()` masks the duplication by forcing a sort-and-dedup instead of removing the fan-out. Fix: test existence with `Exists()`/`OuterRef` so no duplicate rows are produced.

**Complex — right**
```python
from django.db import models
from django.db.models import Exists, OuterRef


class Contract(models.Model):
    company = models.ForeignKey("Company", on_delete=models.CASCADE, related_name="contracts")
    region = models.TextField()
    active = models.BooleanField()


class CompanyQuerySet(models.QuerySet):
    def with_active_contract_in(self, region):
        active_here = Contract.objects.filter(
            company_id=OuterRef("pk"),
            region=region,
            active=True,
        )
        return self.filter(Exists(active_here))


class Company(models.Model):
    name = models.TextField()

    objects = CompanyQuerySet.as_manager()


def report(region):
    return list(Company.objects.with_active_contract_in(region).values("id", "name"))
```

**Complex — wrong**
```python
from django.db import models


class Contract(models.Model):
    company = models.ForeignKey("Company", on_delete=models.CASCADE, related_name="contracts")
    region = models.TextField()
    active = models.BooleanField()


class CompanyQuerySet(models.QuerySet):
    def with_active_contract_in(self, region):
        return self.filter(
            contracts__region=region,
            contracts__active=True,
        ).distinct()


class Company(models.Model):
    name = models.TextField()

    objects = CompanyQuerySet.as_manager()


def report(region):
    return list(Company.objects.with_active_contract_in(region).values("id", "name"))
```
Why it fails: filtering across the `contracts` reverse relation multiplies each company by its matching contracts, and the trailing `.distinct()` pays a full sort to collapse them. Fix: replace the multi-valued join + `.distinct()` with `filter(Exists(Contract.objects.filter(company_id=OuterRef("pk"), ...)))`.

### §5 — Q(...) | Q(...) across columns compiles to OR

**Simple — right**
```python
from myapp.models import Ticket


def open_or_recently_closed(cutoff):
    open_qs = Ticket.objects.filter(status="open")
    closed_qs = Ticket.objects.filter(closed_at__gte=cutoff)
    return open_qs.union(closed_qs)
```

**Simple — wrong** — violates: "`Q(...) | Q(...)` across different columns compiles to OR — check whether two indexes + BitmapOr appears in EXPLAIN"
```python
from django.db.models import Q

from myapp.models import Ticket


def open_or_recently_closed(cutoff):
    return Ticket.objects.filter(Q(status="open") | Q(closed_at__gte=cutoff))
```
Why it fails: the OR spans two different columns, so PostgreSQL cannot use a single composite index; without a confirmed `BitmapOr` of two indexes in EXPLAIN it falls back to a seq scan. Fix: verify the BitmapOr plan against per-column indexes, or rewrite the branches as a `UNION`.

**Complex — right**
```python
from django.db import models


class Alert(models.Model):
    severity = models.SmallIntegerField()
    acknowledged = models.BooleanField()

    class Meta:
        indexes = [
            models.Index(fields=["severity"], name="alert_sev_idx"),
            models.Index(fields=["acknowledged"], name="alert_ack_idx"),
        ]


class AlertQuerySet(models.QuerySet):
    def actionable(self):
        critical = self.filter(severity__gte=8)
        unacked = self.filter(acknowledged=False)
        return critical.union(unacked)


def actionable_alert_ids():
    return list(AlertQuerySet(Alert).actionable().values_list("id", flat=True))
```

**Complex — wrong**
```python
from django.db import models
from django.db.models import Q


class Alert(models.Model):
    severity = models.SmallIntegerField()
    acknowledged = models.BooleanField()

    class Meta:
        indexes = [
            models.Index(fields=["severity"], name="alert_sev_idx"),
            models.Index(fields=["acknowledged"], name="alert_ack_idx"),
        ]


class AlertQuerySet(models.QuerySet):
    def actionable(self):
        return self.filter(Q(severity__gte=8) | Q(acknowledged=False))


def actionable_alert_ids():
    return list(AlertQuerySet(Alert).actionable().values_list("id", flat=True))
```
Why it fails: both single-column indexes exist, but the cross-column `Q | Q` gives the planner no guarantee it will pick a `BitmapOr` of both; on skewed stats it collapses to a seq scan. Fix: express the two arms as separate querysets joined with `.union()`, or confirm the BitmapOr plan with `explain(analyze=True)` before shipping.

### §6 — iexact/annotated-function filters need matching expression indexes

**Simple — right**
```python
from django.db import models
from django.db.models.functions import Upper


class Account(models.Model):
    email = models.TextField()

    class Meta:
        indexes = [
            models.Index(Upper("email"), name="account_email_upper_idx"),
        ]


def find_by_email(value):
    return Account.objects.filter(email__iexact=value)
```

**Simple — wrong** — violates: "`iexact`/annotated-function filters (`Lower(col)=...`) need matching expression indexes"
```python
from django.db import models


class Account(models.Model):
    email = models.TextField()


def find_by_email(value):
    return Account.objects.filter(email__iexact=value)
```
Why it fails: `email__iexact` compiles to `UPPER(email) = UPPER(%s)`, which no plain B-tree on `email` can serve, so it seq-scans. Fix: add a matching expression index on `Upper("email")` because `iexact` folds the column with `UPPER(...)`; a `Lower("email")` index would only serve an explicit `Lower("email") = ...` filter, never the `UPPER`-folded `iexact` predicate.

**Complex — right**
```python
from django.db import models
from django.db.models.functions import Upper
from rest_framework.response import Response
from rest_framework.views import APIView


class Membership(models.Model):
    slug = models.TextField()
    org_id = models.BigIntegerField()

    class Meta:
        indexes = [
            models.Index("org_id", Upper("slug"), name="membership_org_slug_upper_idx"),
        ]


class MembershipLookup(APIView):
    def get(self, request, org_id, slug):
        row = (
            Membership.objects.filter(org_id=org_id)
            .filter(slug__iexact=slug)
            .first()
        )
        return Response({"found": row is not None})
```

**Complex — wrong**
```python
from django.db import models
from rest_framework.response import Response
from rest_framework.views import APIView


class Membership(models.Model):
    slug = models.TextField()
    org_id = models.BigIntegerField()

    class Meta:
        indexes = [
            models.Index(fields=["org_id", "slug"], name="membership_org_slug_idx"),
        ]


class MembershipLookup(APIView):
    def get(self, request, org_id, slug):
        row = (
            Membership.objects.filter(org_id=org_id)
            .filter(slug__iexact=slug)
            .first()
        )
        return Response({"found": row is not None})
```
Why it fails: the composite index stores raw `slug`, but `slug__iexact` compiles to `UPPER(slug) = UPPER(%s)`; the case-folded predicate cannot use the plain-`slug` column, so within each org the scan degrades to a filter. Fix: index `(org_id, Upper("slug"))` so the expression matches the `UPPER`-folded `iexact` predicate byte-for-byte.

### §7 — .values()/.only()/.defer() on tables with big text/jsonb avoids detoasting I/O

**Simple — right**
```python
from myapp.models import Document


def document_titles():
    return list(Document.objects.values("id", "title"))
```

**Simple — wrong** — violates: "`.values()`/`.only()`/`.defer()` on tables with big text/jsonb (TOAST) columns avoids detoasting I/O that an index can't fix"
```python
from myapp.models import Document


def document_titles():
    return [(doc.id, doc.title) for doc in Document.objects.all()]
```
Why it fails: loading full model instances pulls the wide `body`/`payload` TOAST columns for every row, decompressing documents that are never read. Fix: project only the needed columns with `.values("id", "title")` or `.only("id", "title")` to skip detoasting.

**Complex — right**
```python
from django.db import models
from rest_framework.response import Response
from rest_framework.views import APIView


class Article(models.Model):
    headline = models.TextField()
    body = models.TextField()
    metadata = models.JSONField()
    published_at = models.DateTimeField()

    class Meta:
        indexes = [models.Index(fields=["-published_at"], name="article_pub_idx")]


class ArticleList(APIView):
    def get(self, request):
        rows = (
            Article.objects.order_by("-published_at")
            .only("id", "headline", "published_at")[:50]
        )
        return Response(
            [{"id": a.id, "headline": a.headline} for a in rows]
        )
```

**Complex — wrong**
```python
from django.db import models
from rest_framework.response import Response
from rest_framework.views import APIView


class Article(models.Model):
    headline = models.TextField()
    body = models.TextField()
    metadata = models.JSONField()
    published_at = models.DateTimeField()

    class Meta:
        indexes = [models.Index(fields=["-published_at"], name="article_pub_idx")]


class ArticleList(APIView):
    def get(self, request):
        rows = Article.objects.order_by("-published_at")[:50]
        return Response(
            [{"id": a.id, "headline": a.headline} for a in rows]
        )
```
Why it fails: the list view renders only `id` and `headline`, but hydrating full instances detoasts `body` and `metadata` for all 50 rows every request — I/O no index removes. Fix: add `.only("id", "headline", "published_at")` (or `.defer("body", "metadata")`) so the wide columns are never fetched.

### §8 — get_or_create/update_or_create under concurrency require real unique constraint

**Simple — right**
```python
from django.db import models


class UserPreference(models.Model):
    user_id = models.BigIntegerField()
    key = models.TextField()
    value = models.TextField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["user_id", "key"], name="uniq_user_pref_key"),
        ]
```

**Simple — wrong** — violates: "`get_or_create`/`update_or_create` under concurrency require a real unique constraint — without it they race and create duplicates"
```python
from django.db import models


class UserPreference(models.Model):
    user_id = models.BigIntegerField()
    key = models.TextField()
    value = models.TextField()


def set_pref(user_id, key, value):
    return UserPreference.objects.get_or_create(
        user_id=user_id, key=key, defaults={"value": value}
    )
```
Why it fails: `get_or_create` does SELECT-then-INSERT with no DB-level guard, so two concurrent callers both miss the SELECT and both INSERT — duplicate rows. Fix: add a `UniqueConstraint(fields=["user_id", "key"])` so the second INSERT raises and the retry path fetches the winner.

**Complex — right**
```python
from django.db import models
from django.db.models import F


class Counter(models.Model):
    scope = models.TextField()
    bucket = models.DateField()
    hits = models.BigIntegerField(default=0)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["scope", "bucket"], name="uniq_counter_scope_bucket"),
        ]


def increment(scope, bucket):
    obj, _ = Counter.objects.get_or_create(scope=scope, bucket=bucket)
    Counter.objects.filter(pk=obj.pk).update(hits=F("hits") + 1)
    return obj.pk
```

**Complex — wrong**
```python
from django.db import models
from django.db.models import F


class Counter(models.Model):
    scope = models.TextField()
    bucket = models.DateField()
    hits = models.BigIntegerField(default=0)

    class Meta:
        indexes = [
            models.Index(fields=["scope", "bucket"], name="counter_scope_bucket_idx"),
        ]


def increment(scope, bucket):
    obj, _ = Counter.objects.get_or_create(scope=scope, bucket=bucket)
    Counter.objects.filter(pk=obj.pk).update(hits=F("hits") + 1)
    return obj.pk
```
Why it fails: a non-unique `Index` on `(scope, bucket)` speeds the lookup but enforces nothing; under concurrent first-hits both `get_or_create` calls INSERT, splitting the count across duplicate counter rows. Fix: make `(scope, bucket)` a `UniqueConstraint`, not a plain index.

### §9 — Pitfall: str(qs.query) prints approximate SQL

**Simple — right**
```python
from myapp.models import Sale


def inspect_plan():
    qs = Sale.objects.filter(region="west").order_by("-closed_at")
    return qs.explain(analyze=True, buffers=True)
```

**Simple — wrong** — violates: "`str(qs.query)` prints approximate SQL without proper parameter quoting"
```python
from django.db import connection

from myapp.models import Sale


def inspect_plan():
    qs = Sale.objects.filter(region="west").order_by("-closed_at")
    with connection.cursor() as cursor:
        cursor.execute("EXPLAIN ANALYZE " + str(qs.query))
        return cursor.fetchall()
```
Why it fails: `str(qs.query)` renders parameters without correct quoting/casts, so the SQL you EXPLAIN differs from what Django actually sends and can misreport the plan (or fail to parse). Fix: use `qs.explain(analyze=True, buffers=True)`, or capture the real statement from `pg_stat_statements`/the query log.

**Complex — right**
```python
import logging

from django.db.models import QuerySet

from myapp.models import Shipment

logger = logging.getLogger(__name__)


def diagnose_slow_shipments(qs: QuerySet) -> str:
    plan = qs.explain(analyze=True, buffers=True)
    logger.info("shipment_plan", extra={"plan": plan})
    return plan


def run_diagnosis(region):
    qs = Shipment.objects.filter(region=region, delivered=False).order_by("-created_at")
    return diagnose_slow_shipments(qs)
```

**Complex — wrong**
```python
import logging

from django.db import connection
from django.db.models import QuerySet

from myapp.models import Shipment

logger = logging.getLogger(__name__)


def diagnose_slow_shipments(qs: QuerySet) -> str:
    raw_sql = str(qs.query)
    with connection.cursor() as cursor:
        cursor.execute("EXPLAIN (ANALYZE, BUFFERS) " + raw_sql)
        plan = "\n".join(row[0] for row in cursor.fetchall())
    logger.info("shipment_plan", extra={"plan": plan})
    return plan


def run_diagnosis(region):
    qs = Shipment.objects.filter(region=region, delivered=False).order_by("-created_at")
    return diagnose_slow_shipments(qs)
```
Why it fails: concatenating `str(qs.query)` into an EXPLAIN string inlines parameters without Django's binding, so casts and quoting drift from the executed query and the logged plan describes SQL production never runs. Fix: call `qs.explain(analyze=True, buffers=True)` on the queryset itself, which EXPLAINs the exact parameterized statement.
