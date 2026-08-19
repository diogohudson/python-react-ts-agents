# djg-30yr examples — orm-code.md § __in vs Exists
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Rewrite every .filter(x__in=<queryset>) as correlated Exists()

**Simple — right**
```python
from django.db.models import Exists, OuterRef
from catalog.models import Product, OrderLine

active_ordered = Product.objects.filter(
    Exists(OrderLine.objects.filter(product=OuterRef('pk'), status='active'))
)
```

**Simple — wrong** — violates: "rewrite every `.filter(x__in=<queryset>)` as a correlated `Exists()`"
```python
from catalog.models import Product, OrderLine

active_ordered = Product.objects.filter(
    pk__in=OrderLine.objects.filter(status='active').values('product_id')
)
```
Why it fails: the `__in` subquery executes as a plain `IN (SELECT ...)`, which the planner scans fully instead of stopping at the first matching child row; a correlated `Exists` semi-join terminates evaluation on the first match per outer row. Fix: `Product.objects.filter(Exists(OrderLine.objects.filter(product=OuterRef('pk'), status='active')))`.

**Complex — right**
```python  # api/billing/services.py
from django.db.models import Exists, OuterRef, QuerySet
from billing.models import Account, Invoice


def accounts_with_overdue_invoices() -> QuerySet[Account]:
    overdue = Invoice.objects.filter(
        account=OuterRef('pk'),
        status='overdue',
    )
    return (
        Account.objects.filter(Exists(overdue))
        .select_related('owner')
        .order_by('name')
    )
```

**Complex — wrong**
```python  # api/billing/services.py
from django.db.models import QuerySet
from billing.models import Account, Invoice


def accounts_with_overdue_invoices() -> QuerySet[Account]:
    overdue_account_ids = Invoice.objects.filter(status='overdue').values('account_id')
    return (
        Account.objects.filter(pk__in=overdue_account_ids)
        .select_related('owner')
        .order_by('name')
    )
```
Why it fails: `pk__in=<queryset>` compiles to an uncorrelated `IN` subquery that the database evaluates in full before joining, forfeiting the early-termination the semi-join gives; on a large `Invoice` table this is a full scan per request. Fix: pass the correlated subquery to `Exists()` with `OuterRef('pk')` inside `filter()`.

### §2 — Exists in filter vs annotate: put Exists in filter not annotate when the flag is unused in output

**Simple — right**
```python
from django.db.models import Exists, OuterRef
from catalog.models import Author, Book

published_authors = Author.objects.filter(
    Exists(Book.objects.filter(author=OuterRef('pk'), is_published=True))
)
```

**Simple — wrong** — violates: "put `Exists` in `filter(Exists(...))` rather than `annotate(x=Exists(...)).filter(x=True)` when the flag is not needed in output"
```python
from django.db.models import Exists, OuterRef
from catalog.models import Author, Book

published_authors = Author.objects.annotate(
    has_published=Exists(Book.objects.filter(author=OuterRef('pk'), is_published=True))
).filter(has_published=True)
```
Why it fails: the `annotate` form adds the subquery to the `SELECT` column list and computes the boolean for every outer row even though the caller only filters on it; `filter(Exists(...))` keeps the subquery out of `SELECT`. Fix: move the `Exists` directly into `filter()` and drop the annotation.

**Complex — right**
```python  # api/reporting/queryset.py
from django.db.models import Exists, OuterRef, QuerySet
from reporting.models import Organization, AuditEvent


def organizations_with_recent_audit(since) -> QuerySet[Organization]:
    recent_events = AuditEvent.objects.filter(
        organization=OuterRef('pk'),
        created_at__gte=since,
    )
    return (
        Organization.objects.filter(Exists(recent_events))
        .only('id', 'name')
        .order_by('name')
    )
```

**Complex — wrong**
```python  # api/reporting/queryset.py
from django.db.models import Exists, OuterRef, QuerySet
from reporting.models import Organization, AuditEvent


def organizations_with_recent_audit(since) -> QuerySet[Organization]:
    recent_events = AuditEvent.objects.filter(
        organization=OuterRef('pk'),
        created_at__gte=since,
    )
    return (
        Organization.objects.annotate(has_recent=Exists(recent_events))
        .filter(has_recent=True)
        .only('id', 'name')
        .order_by('name')
    )
```
Why it fails: `has_recent` is never serialized or returned, yet the annotation forces the correlated subquery into the `SELECT` clause and evaluates it per row purely to satisfy `filter(has_recent=True)`. Fix: filter on the bare `Exists()` so the subquery only drives the `WHERE` and stays out of the projection.

### §3 — Negation: use ~Exists(...) for NOT EXISTS; exclude with nullable column is a trap

**Simple — right**
```python
from django.db.models import Exists, OuterRef
from catalog.models import Author, Book

authors_without_books = Author.objects.filter(
    ~Exists(Book.objects.filter(author=OuterRef('pk')))
)
```

**Simple — wrong** — violates: "`exclude(pk__in=subquery_with_nullable_column)` maps to NOT IN; a single NULL in the IN list makes NOT IN match nothing"
```python
from catalog.models import Author, Book

authors_without_books = Author.objects.exclude(
    pk__in=Book.objects.values('author_id')
)
```
Why it fails: `author_id` is nullable, so the `NOT IN` list can contain a NULL; SQL `NOT IN (..., NULL, ...)` evaluates to UNKNOWN for every row and the query silently returns zero rows. Fix: `Author.objects.filter(~Exists(Book.objects.filter(author=OuterRef('pk'))))`, which is NULL-safe.

**Complex — right**
```python  # api/crm/services.py
from django.db.models import Exists, OuterRef, QuerySet
from crm.models import Company, Deal


def companies_without_open_deals() -> QuerySet[Company]:
    open_deals = Deal.objects.filter(
        company=OuterRef('pk'),
        stage='open',
    )
    return (
        Company.objects.filter(~Exists(open_deals))
        .select_related('region')
        .order_by('name')
    )
```

**Complex — wrong**
```python  # api/crm/services.py
from django.db.models import QuerySet
from crm.models import Company, Deal


def companies_without_open_deals() -> QuerySet[Company]:
    open_company_ids = Deal.objects.filter(stage='open').values('company_id')
    return (
        Company.objects.exclude(pk__in=open_company_ids)
        .select_related('region')
        .order_by('name')
    )
```
Why it fails: `Deal.company_id` is nullable (an unassigned deal), so as soon as one open deal has a NULL company the `NOT IN` predicate goes UNKNOWN for all rows and the endpoint returns an empty list instead of every company without an open deal. Fix: negate a correlated subquery with `~Exists(...)` so NULLs in the child column cannot poison the result.

### §4 — Never materialize IDs in Python to feed __in: 2 round-trips and a huge IN literal

**Simple — right**
```python
from django.db.models import Exists, OuterRef
from catalog.models import Customer, Order

customers_with_orders = Customer.objects.filter(
    Exists(Order.objects.filter(customer=OuterRef('pk')))
)
```

**Simple — wrong** — violates: "Never materialize IDs in Python to feed `__in`: `filter(id__in=list(qs.values_list('id', flat=True)))` forces 2 round-trips and a potentially megabytes-long IN literal"
```python
from catalog.models import Customer, Order

order_customer_ids = list(Order.objects.values_list('customer_id', flat=True))
customers_with_orders = Customer.objects.filter(id__in=order_customer_ids)
```
Why it fails: `list(...)` drags every id back to Python (round-trip one), then the second query embeds them as a literal `IN (1, 2, 3, ...)` that can reach megabytes, stressing the SQL parser and busting the plan cache. Fix: pass the correlated subquery to `Exists()` — one SQL statement, no Python id list.

**Complex — right**
```python  # api/notifications/tasks.py
from celery import shared_task
from django.db.models import Exists, OuterRef
from notifications.models import Subscriber, Bounce


@shared_task
def suppress_bounced_subscribers():
    recent_bounce = Bounce.objects.filter(
        subscriber=OuterRef('pk'),
        hard=True,
    )
    Subscriber.objects.filter(
        Exists(recent_bounce),
        is_active=True,
    ).update(is_active=False)
```

**Complex — wrong**
```python  # api/notifications/tasks.py
from celery import shared_task
from notifications.models import Subscriber, Bounce


@shared_task
def suppress_bounced_subscribers():
    bounced_ids = list(
        Bounce.objects.filter(hard=True).values_list('subscriber_id', flat=True)
    )
    Subscriber.objects.filter(
        id__in=bounced_ids,
        is_active=True,
    ).update(is_active=False)
```
Why it fails: `bounced_ids` pulls the entire hard-bounce set into the worker (round-trip one and unbounded memory), then the `UPDATE ... WHERE id IN (...)` ships a parameter list that can exceed backend limits and defeats plan reuse across runs. Fix: drive the `UPDATE` from a correlated `Exists()` subquery so the id set never leaves the database.

### §5 — Inside Exists, columns and ordering are discarded — do not force .values() or order_by

**Simple — right**
```python
from django.db.models import Exists, OuterRef
from catalog.models import Author, Book

active_authors = Author.objects.filter(
    Exists(Book.objects.filter(author=OuterRef('pk')))
)
```

**Simple — wrong** — violates: "Inside `Exists`, columns and ordering are discarded automatically — do not force `.values()` or `order_by` on it"
```python
from django.db.models import Exists, OuterRef
from catalog.models import Author, Book

active_authors = Author.objects.filter(
    Exists(
        Book.objects.filter(author=OuterRef('pk'))
        .values('id')
        .order_by('-created_at')
    )
)
```
Why it fails: `Exists` compiles to `EXISTS (SELECT 1 ...)` and strips both the projected columns and the `ORDER BY`; the `.values('id')` and `.order_by(...)` are dead code that only mislead the next reader into thinking the ordering matters. Fix: pass the plain filtered queryset to `Exists()` with no `.values()`/`order_by`.

**Complex — right**
```python  # api/inventory/serializers.py
from rest_framework import serializers
from django.db.models import Exists, OuterRef
from inventory.models import Warehouse, StockItem


class WarehouseSerializer(serializers.ModelSerializer):
    class Meta:
        model = Warehouse
        fields = ('id', 'name', 'has_low_stock')

    has_low_stock = serializers.BooleanField(read_only=True)

    @staticmethod
    def setup_eager_loading(queryset):
        low_stock = StockItem.objects.filter(
            warehouse=OuterRef('pk'),
            quantity__lt=10,
        )
        return queryset.annotate(has_low_stock=Exists(low_stock))
```

**Complex — wrong**
```python  # api/inventory/serializers.py
from rest_framework import serializers
from django.db.models import Exists, OuterRef
from inventory.models import Warehouse, StockItem


class WarehouseSerializer(serializers.ModelSerializer):
    class Meta:
        model = Warehouse
        fields = ('id', 'name', 'has_low_stock')

    has_low_stock = serializers.BooleanField(read_only=True)

    @staticmethod
    def setup_eager_loading(queryset):
        low_stock = (
            StockItem.objects.filter(warehouse=OuterRef('pk'), quantity__lt=10)
            .values('sku', 'quantity')
            .order_by('quantity')
        )
        return queryset.annotate(has_low_stock=Exists(low_stock))
```
Why it fails: the `.values('sku', 'quantity')` and `.order_by('quantity')` are silently thrown away by the `Exists` wrapper, so the added SQL clauses cost review confusion with zero effect on the emitted `EXISTS (SELECT 1 ...)`. Fix: hand `Exists()` the bare filtered `StockItem` queryset without column selection or ordering.

### §6 — Subquery correctness: must return exactly ONE column and ONE row; [:1] not optional

**Simple — right**
```python
from django.db.models import Subquery, OuterRef
from catalog.models import Author, Book

authors = Author.objects.annotate(
    latest_book_title=Subquery(
        Book.objects.filter(author=OuterRef('pk'))
        .order_by('-published_at')
        .values('title')[:1]
    )
)
```

**Simple — wrong** — violates: "`Subquery(qs.values('col')[:1])` … must return exactly ONE column (`.values('col')`) and ONE row (`[:1]`) … the `[:1]` slice is not optional"
```python
from django.db.models import Subquery, OuterRef
from catalog.models import Author, Book

authors = Author.objects.annotate(
    latest_book_title=Subquery(
        Book.objects.filter(author=OuterRef('pk'))
        .order_by('-published_at')
        .values('title')
    )
)
```
Why it fails: without the `[:1]` slice the subquery can return many `Book` rows per author, and the database raises "more than one row returned by a subquery used as an expression" at execution time. Fix: append `[:1]` so the subquery yields exactly one row.

**Complex — right**
```python  # api/support/queryset.py
from django.db.models import Subquery, OuterRef, QuerySet
from support.models import Ticket, TicketComment


def tickets_with_last_comment() -> QuerySet[Ticket]:
    last_comment = (
        TicketComment.objects.filter(ticket=OuterRef('pk'))
        .order_by('-created_at')
        .values('body')[:1]
    )
    return Ticket.objects.annotate(last_comment_body=Subquery(last_comment))
```

**Complex — wrong**
```python  # api/support/queryset.py
from django.db.models import Subquery, OuterRef, QuerySet
from support.models import Ticket, TicketComment


def tickets_with_last_comment() -> QuerySet[Ticket]:
    last_comment = (
        TicketComment.objects.filter(ticket=OuterRef('pk'))
        .order_by('-created_at')
        .values('body', 'author_id')
    )
    return Ticket.objects.annotate(last_comment_body=Subquery(last_comment))
```
Why it fails: the subquery selects two columns (`body`, `author_id`) and is unsliced, so it violates both the one-column and one-row requirements; the multi-column projection is rejected by the expression compiler and, even reduced to one column, the missing `[:1]` yields "more than one row returned by a subquery used as an expression". Fix: project a single column with `.values('body')` and cap it to one row with `[:1]`.
