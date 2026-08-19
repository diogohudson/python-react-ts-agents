# djg-30yr examples — orm-code.md § Aggregation traps
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — NEVER combine two aggregations over DIFFERENT multi-valued relations

**Simple — right**

```python
from django.db.models import Count, OuterRef, Subquery

author_count = Subquery(
    Author.objects.filter(book=OuterRef("pk")).values("book").annotate(c=Count("pk")).values("c")
)
store_count = Subquery(
    Store.objects.filter(books=OuterRef("pk")).values("books").annotate(c=Count("pk")).values("c")
)
books = Book.objects.annotate(n_authors=author_count, n_stores=store_count)
```

**Simple — wrong** — violates: "NEVER combine two aggregations over DIFFERENT multi-valued relations in one `annotate()`"

```python
from django.db.models import Count

books = Book.objects.annotate(n_authors=Count("authors"), n_stores=Count("store"))
```

Why it fails: both `Count`s share one query whose JOIN over `authors` and `store` is a Cartesian product; 2 authors × 3 stores yields 6 rows, so both counts return 6 (ticket #10060). Fix: compute each count in its own correlated `Subquery`.

**Complex — right**

```python
from django.db import models
from django.db.models import Count, OuterRef, Subquery


class Author(models.Model):
    name = models.CharField(max_length=200)


class Store(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    title = models.CharField(max_length=200)
    authors = models.ManyToManyField(Author, related_name="books")
    stores = models.ManyToManyField(Store, related_name="books")


class BookQuerySet(models.QuerySet):
    def with_reach_counts(self):
        return self.annotate(
            author_count=Subquery(
                Author.objects.filter(books=OuterRef("pk"))
                .values("books")
                .annotate(c=Count("pk"))
                .values("c")
            ),
            store_count=Subquery(
                Store.objects.filter(books=OuterRef("pk"))
                .values("books")
                .annotate(c=Count("pk"))
                .values("c")
            ),
        )


class Book2(Book):
    class Meta:
        proxy = True

    objects = BookQuerySet.as_manager()
```

**Complex — wrong**

```python
from django.db import models
from django.db.models import Count


class Author(models.Model):
    name = models.CharField(max_length=200)


class Store(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    title = models.CharField(max_length=200)
    authors = models.ManyToManyField(Author, related_name="books")
    stores = models.ManyToManyField(Store, related_name="books")


class BookQuerySet(models.QuerySet):
    def with_reach_counts(self):
        return self.annotate(
            author_count=Count("authors"),
            store_count=Count("stores"),
        )


class Book2(Book):
    class Meta:
        proxy = True

    objects = BookQuerySet.as_manager()
```

Why it fails: the two multi-valued M2M JOINs multiply, so a book with 2 authors and 3 stores reports `author_count=6` and `store_count=6`. Fix: replace each `Count` with a per-relation correlated `Subquery` aggregate.

### §2 — Count(distinct=True) only in-place fix for Count; for Sum/Avg no distinct fix

**Simple — right**

```python
from django.db.models import Count

books = Book.objects.annotate(
    n_authors=Count("authors", distinct=True),
    n_stores=Count("store", distinct=True),
)
```

**Simple — wrong** — violates: "for `Sum`/`Avg` over multiple multivalued relations there is NO distinct fix — split into separate queries or use `Subquery` aggregates"

```python
from django.db.models import Sum

books = Book.objects.annotate(
    author_pay=Sum("authors__royalty", distinct=True),
    store_rev=Sum("store__sales", distinct=True),
)
```

Why it fails: the Cartesian JOIN duplicates each `royalty` and `sales` row; `distinct=True` on `Sum` only dedupes identical values, so equal amounts collapse and unequal ones stay inflated — the total is still wrong. Fix: compute each `Sum` in its own `Subquery` or separate query.

**Complex — right**

```python
from django.db import models
from django.db.models import OuterRef, Subquery, Sum


class Author(models.Model):
    royalty = models.DecimalField(max_digits=10, decimal_places=2)


class Store(models.Model):
    sales = models.DecimalField(max_digits=12, decimal_places=2)


class Book(models.Model):
    title = models.CharField(max_length=200)
    authors = models.ManyToManyField(Author, related_name="books")
    stores = models.ManyToManyField(Store, related_name="books")


def annotate_totals(queryset):
    author_pay = Subquery(
        Author.objects.filter(books=OuterRef("pk"))
        .values("books")
        .annotate(total=Sum("royalty"))
        .values("total")
    )
    store_rev = Subquery(
        Store.objects.filter(books=OuterRef("pk"))
        .values("books")
        .annotate(total=Sum("sales"))
        .values("total")
    )
    return queryset.annotate(author_pay=author_pay, store_rev=store_rev)
```

**Complex — wrong**

```python
from django.db import models
from django.db.models import Sum


class Author(models.Model):
    royalty = models.DecimalField(max_digits=10, decimal_places=2)


class Store(models.Model):
    sales = models.DecimalField(max_digits=12, decimal_places=2)


class Book(models.Model):
    title = models.CharField(max_length=200)
    authors = models.ManyToManyField(Author, related_name="books")
    stores = models.ManyToManyField(Store, related_name="books")


def annotate_totals(queryset):
    return queryset.annotate(
        author_pay=Sum("authors__royalty", distinct=True),
        store_rev=Sum("stores__sales", distinct=True),
    )
```

Why it fails: `distinct=True` is powerless on `Sum` over two multivalued JOINs — the JOIN fan-out double-counts distinct amounts and `distinct` silently drops equal amounts, so every reported total is wrong. Fix: split each `Sum` into its own correlated `Subquery`.

### §3 — filter() and annotate() NOT commutative: order matters against intended semantics

**Simple — right**

```python
from django.db.models import Count

authors = Author.objects.filter(books__pubdate__year=2024).annotate(n=Count("books"))
```

**Simple — wrong** — violates: "`filter()` and `annotate()` are NOT commutative ... Review order against intended semantics every time."

```python
from django.db.models import Count

authors = Author.objects.annotate(n=Count("books")).filter(books__pubdate__year=2024)
```

Why it fails: annotate-before-filter counts ALL of each author's books first, then the trailing `filter` adds a second `books` JOIN — the `n` reflects the pre-filter total, not the 2024 subset the query intended. Fix: filter before annotate so the aggregate only counts the restricted rows.

**Complex — right**

```python
from django.db import models
from django.db.models import Count


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    pubdate = models.DateField()


class AuthorReportView:
    def recent_book_counts(self, year):
        return (
            Author.objects.filter(books__pubdate__year=year)
            .annotate(recent_count=Count("books"))
            .order_by("name")
        )
```

**Complex — wrong**

```python
from django.db import models
from django.db.models import Count


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    pubdate = models.DateField()


class AuthorReportView:
    def recent_book_counts(self, year):
        return (
            Author.objects.annotate(recent_count=Count("books"))
            .filter(books__pubdate__year=year)
            .order_by("name")
        )
```

Why it fails: the `Count` is evaluated over every book before the year filter runs, and the trailing filter introduces a second JOIN — `recent_count` is the author's lifetime total, so the "recent" report over-reports. Fix: move the `filter` before the `annotate`.

### §4 — values().annotate() GROUP BY MUST end with explicit .order_by()

**Simple — right**

```python
from django.db.models import Count

rows = Author.objects.values("name").annotate(n=Count("id")).order_by()
```

**Simple — wrong** — violates: "Any `values().annotate()` GROUP BY query MUST end with an explicit `.order_by()`"

```python
from django.db.models import Count

rows = Author.objects.values("name").annotate(n=Count("id"))
```

Why it fails: `Meta.ordering` (or any earlier `order_by`) injects its fields into the GROUP BY, so grouping is silently done by `(name, <ordering fields>)` instead of `name` alone — the counts fragment. Fix: append `.order_by()` to clear ordering and the GROUP BY pollution.

**Complex — right**

```python
from django.db import models
from django.db.models import Count


class Author(models.Model):
    name = models.CharField(max_length=200)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["created_at"]


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")


def books_per_author_name():
    return (
        Book.objects.values("author__name")
        .annotate(total=Count("id"))
        .order_by("author__name")
    )
```

**Complex — wrong**

```python
from django.db import models
from django.db.models import Count


class Author(models.Model):
    name = models.CharField(max_length=200)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["created_at"]


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")


def books_per_author_name():
    return Book.objects.values("author__name").annotate(total=Count("id"))
```

Why it fails: `Author.Meta.ordering = ["created_at"]` propagates `author__created_at` into the GROUP BY, so rows group by `(name, created_at)` — the same name splits into multiple rows with partial totals. Fix: end the chain with an explicit `.order_by("author__name")` (or bare `.order_by()`).

### §5 — Prefer conditional aggregation Count('id', filter=Q(...)) over Case/When

**Simple — right**

```python
from django.db.models import Count, Q

rows = Author.objects.aggregate(active=Count("id", filter=Q(is_active=True)))
```

**Simple — wrong** — violates: "Prefer conditional aggregation `Count('id', filter=Q(is_active=True))` (SQL `FILTER (WHERE ...)`) over `Case`/`When` for per-condition counts"

```python
from django.db.models import Case, Count, IntegerField, When

rows = Author.objects.aggregate(
    active=Count(Case(When(is_active=True, then=1), output_field=IntegerField()))
)
```

Why it fails: the `Case`/`When` form is the discouraged alternative — it counts non-NULL `Case` outputs rather than using the direct SQL `FILTER (WHERE ...)` clause, and is more error-prone (a wrong `then`/`output_field` silently miscounts). Fix: use `Count('id', filter=Q(...))`.

**Complex — right**

```python
from django.db import models
from django.db.models import Count, Q


class Order(models.Model):
    STATUS_CHOICES = [("paid", "Paid"), ("refunded", "Refunded")]
    status = models.CharField(max_length=20, choices=STATUS_CHOICES)


def order_status_breakdown():
    return Order.objects.aggregate(
        paid=Count("id", filter=Q(status="paid")),
        refunded=Count("id", filter=Q(status="refunded")),
    )
```

**Complex — wrong**

```python
from django.db import models
from django.db.models import Case, Count, IntegerField, When


class Order(models.Model):
    STATUS_CHOICES = [("paid", "Paid"), ("refunded", "Refunded")]
    status = models.CharField(max_length=20, choices=STATUS_CHOICES)


def order_status_breakdown():
    return Order.objects.aggregate(
        paid=Count(Case(When(status="paid", then=1), output_field=IntegerField())),
        refunded=Count(Case(When(status="refunded", then=1), output_field=IntegerField())),
    )
```

Why it fails: the `Case`/`When` counters are the discouraged construct where the section prescribes `Count(..., filter=Q(...))`; they are verbose and a stray default branch or missing `output_field` silently distorts the count. Fix: rewrite each as `Count("id", filter=Q(status=...))`.

### §6 — aggregate() is terminal; annotate() is per-row

**Simple — right**

```python
from django.db.models import Sum

total = Order.objects.aggregate(revenue=Sum("amount"))
```

**Simple — wrong** — violates: "using `annotate` when one summary row is needed does a pointless GROUP BY over all rows"

```python
from django.db.models import Sum

total = Order.objects.annotate(revenue=Sum("amount")).values("revenue").first()
```

Why it fails: `annotate` is per-row and chainable, so this adds a GROUP BY across every row and then throws all but one away — a needless grouped scan when a single summary dict was wanted. Fix: use terminal `aggregate()`.

**Complex — right**

```python
from django.db import models
from django.db.models import Sum


class Order(models.Model):
    amount = models.DecimalField(max_digits=10, decimal_places=2)


class RevenueReport:
    def grand_total(self):
        result = Order.objects.aggregate(total=Sum("amount"))
        return result["total"] or 0
```

**Complex — wrong**

```python
from django.db import models
from django.db.models import Sum


class Order(models.Model):
    amount = models.DecimalField(max_digits=10, decimal_places=2)


class RevenueReport:
    def grand_total(self):
        row = Order.objects.annotate(total=Sum("amount")).values("total").first()
        return (row or {}).get("total") or 0
```

Why it fails: `annotate(Sum(...))` forces a per-row GROUP BY over the whole `Order` table only to discard every row but the first — a pointless grouped scan for a single-number summary. Fix: replace with terminal `aggregate(total=Sum("amount"))`.

### §7 — .distinct() after joins to fix duplicates is smell

**Simple — right**

```python
from django.db.models import Exists, OuterRef

authors = Author.objects.filter(
    Exists(Book.objects.filter(author=OuterRef("pk"), pubdate__year=2024))
)
```

**Simple — wrong** — violates: "A `.distinct()` bolted on after joins to 'fix duplicates' is a smell ... replace the join with `filter(Exists(sub))` which never duplicates rows."

```python
authors = Author.objects.filter(books__pubdate__year=2024).distinct()
```

Why it fails: the multivalued `books` JOIN fans each author out to one row per matching book; `.distinct()` masks the duplication at extra dedupe cost instead of removing its cause. Fix: use `filter(Exists(...))`, a semi-join that never multiplies rows.

**Complex — right**

```python
from django.db import models
from django.db.models import Exists, OuterRef


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    pubdate = models.DateField()


class AuthorFilterMixin:
    def authors_published_in(self, year):
        recent = Book.objects.filter(author=OuterRef("pk"), pubdate__year=year)
        return Author.objects.filter(Exists(recent)).order_by("name")
```

**Complex — wrong**

```python
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    pubdate = models.DateField()


class AuthorFilterMixin:
    def authors_published_in(self, year):
        return Author.objects.filter(books__pubdate__year=year).distinct().order_by("name")
```

Why it fails: the `books` JOIN duplicates each author per matching book and `.distinct()` is a bolt-on that hides the root cause while paying to dedupe; any aggregate added later would still be inflated. Fix: swap the join filter for `filter(Exists(recent))`.

### §8 — Row-multiplication bug invisible on toy data; appears in prod as inflated Sum()/Count()

**Simple — right**

```python
from django.test import TestCase
from django.db.models import Count


class BookCountTest(TestCase):
    def test_count_not_inflated_by_multiple_relations(self):
        book = Book.objects.create(title="X")
        book.authors.add(Author.objects.create(), Author.objects.create())
        book.stores.add(Store.objects.create(), Store.objects.create(), Store.objects.create())
        row = Book.objects.annotate(n=Count("authors", distinct=True)).get(pk=book.pk)
        self.assertEqual(row.n, 2)
```

**Simple — wrong** — violates: "The row-multiplication bug is invisible on toy data where each object has ≤1 related row — it appears in prod as inflated `Sum()`/`Count()` metrics."

```python
from django.test import TestCase
from django.db.models import Count


class BookCountTest(TestCase):
    def test_count(self):
        book = Book.objects.create(title="X")
        book.authors.add(Author.objects.create())
        book.stores.add(Store.objects.create())
        row = Book.objects.annotate(n=Count("authors")).get(pk=book.pk)
        self.assertEqual(row.n, 1)
```

Why it fails: with exactly 1 author and 1 store the Cartesian JOIN is 1×1=1, so the naive `Count` passes; the fan-out only multiplies when a parent has ≥2 rows on each relation — the test proves nothing. Fix: build fixtures with ≥2 rows per multivalued relation so the multiplication would surface.

**Complex — right**

```python
from django.test import TestCase
from django.db.models import Count, OuterRef, Subquery


class RevenueReportTest(TestCase):
    def _make_book_with_reach(self, n_authors, n_stores):
        book = Book.objects.create(title="Reach")
        for _ in range(n_authors):
            book.authors.add(Author.objects.create())
        for _ in range(n_stores):
            book.stores.add(Store.objects.create())
        return book

    def test_counts_independent_across_relations(self):
        book = self._make_book_with_reach(n_authors=2, n_stores=3)
        author_count = Subquery(
            Author.objects.filter(books=OuterRef("pk"))
            .values("books")
            .annotate(c=Count("pk"))
            .values("c")
        )
        row = Book.objects.annotate(n_authors=author_count).get(pk=book.pk)
        self.assertEqual(row.n_authors, 2)
```

**Complex — wrong**

```python
from django.test import TestCase
from django.db.models import Count


class RevenueReportTest(TestCase):
    def _make_book_with_reach(self, n_authors, n_stores):
        book = Book.objects.create(title="Reach")
        for _ in range(n_authors):
            book.authors.add(Author.objects.create())
        for _ in range(n_stores):
            book.stores.add(Store.objects.create())
        return book

    def test_counts_independent_across_relations(self):
        book = self._make_book_with_reach(n_authors=1, n_stores=1)
        row = Book.objects.annotate(
            n_authors=Count("authors"), n_stores=Count("stores")
        ).get(pk=book.pk)
        self.assertEqual(row.n_authors, 1)
        self.assertEqual(row.n_stores, 1)
```

Why it fails: the 1-author/1-store fixture makes the cross-relation Cartesian product 1×1, so the dual `Count` looks correct in the test and the inflation only detonates in production where books have many authors and stores. Fix: use ≥2 authors and ≥3 stores in fixtures and assert the counts do not scale together.
