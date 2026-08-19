# djg-30yr examples — orm-code.md § Detection tooling
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — assertNumQueries pins exact query counts; CaptureQueriesContext captures SQL text

**Simple — right**
```python
from django.test import TestCase
from blog.models import Entry


class EntryListQueryTests(TestCase):
    def test_list_view_uses_two_queries(self):
        with self.assertNumQueries(2):
            self.client.get("/entries/")
```

**Simple — wrong** — violates: "`assertNumQueries(N, func)` ... pins exact query counts"
```python
from django.test import TestCase


class EntryListQueryTests(TestCase):
    def test_list_view_is_fast(self):
        response = self.client.get("/entries/")
        self.assertEqual(response.status_code, 200)
```
Why it fails: the test asserts only status, so a regression that adds an N+1 per row passes silently — nothing pins the query count. Fix: wrap the request in `with self.assertNumQueries(N):`.

**Complex — right**
```python
from django.db import connection
from django.test import TestCase
from django.test.utils import CaptureQueriesContext
from catalog.models import Product, Category


class ProductExportQueryTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        electronics = Category.objects.create(name="Electronics")
        for i in range(3):
            Product.objects.create(name=f"Item {i}", category=electronics)

    def test_export_joins_category_and_counts_queries(self):
        with CaptureQueriesContext(connection) as ctx:
            with self.assertNumQueries(1):
                list(Product.objects.select_related("category").all())
        self.assertIn("JOIN", ctx.captured_queries[0]["sql"].upper())
```

**Complex — wrong**
```python
from django.test import TestCase
from catalog.models import Product, Category


class ProductExportQueryTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        electronics = Category.objects.create(name="Electronics")
        for i in range(3):
            Product.objects.create(name=f"Item {i}", category=electronics)

    def test_export_joins_category(self):
        products = list(Product.objects.all())
        category_names = [p.category.name for p in products]
        self.assertEqual(len(category_names), 3)
```
Why it fails: no `assertNumQueries` and no `CaptureQueriesContext`, so the per-row `p.category.name` lazy load (1 + N queries) is never counted and the missing JOIN goes undetected. Fix: assert the exact count with `assertNumQueries(1)` and inspect the SQL via `CaptureQueriesContext`.

### §2 — connection.queries only populated when DEBUG=True — conclude nothing from absence in prod

**Simple — right**
```python
from django.db import connection, reset_queries
from django.test.utils import override_settings


@override_settings(DEBUG=True)
def count_queries_for(fn):
    reset_queries()
    fn()
    return len(connection.queries)
```

**Simple — wrong** — violates: "`connection.queries` ... ONLY populated when `DEBUG=True`"
```python
from django.db import connection, reset_queries


def count_queries_for(fn):
    reset_queries()
    fn()
    return len(connection.queries)
```
Why it fails: under production settings (`DEBUG=False`) `connection.queries` stays empty regardless of how many statements ran, so the count is a false zero. Fix: force `DEBUG=True` (or `connection.force_debug_cursor=True`) before reading `connection.queries`.

**Complex — right**
```python
from django.db import connection, reset_queries
from reporting.services import build_monthly_digest


def profile_digest(account_id):
    prior = connection.force_debug_cursor
    connection.force_debug_cursor = True
    try:
        reset_queries()
        build_monthly_digest(account_id)
        return len(connection.queries)
    finally:
        connection.force_debug_cursor = prior
```

**Complex — wrong**
```python
from django.db import connection, reset_queries
from reporting.services import build_monthly_digest


def profile_digest(account_id):
    reset_queries()
    build_monthly_digest(account_id)
    query_count = len(connection.queries)
    if query_count == 0:
        return "no database access detected"
    return query_count
```
Why it fails: run from a prod-settings shell the cursor is not a debug cursor, `connection.queries` is silently empty, and the function reports "no database access" for a routine that ran dozens of queries. Fix: set `connection.force_debug_cursor = True` before measuring, and never treat an empty `connection.queries` as evidence.

### §3 — django-debug-toolbar SQL panel: only renders on HTML responses; useless for JSON APIs

**Simple — right**
```python
INSTALLED_APPS = ["debug_toolbar", "blog"]
MIDDLEWARE = ["debug_toolbar.middleware.DebugToolbarMiddleware"]
INTERNAL_IPS = ["127.0.0.1"]
```

**Simple — wrong** — violates: "only renders on HTML responses; useless for JSON APIs"
```python
from rest_framework.decorators import api_view
from rest_framework.response import Response
from catalog.models import Product


@api_view(["GET"])
def product_list(request):
    products = Product.objects.all()
    return Response([{"id": p.id, "name": p.category.name} for p in products])
```
Why it fails: the toolbar SQL panel injects into HTML `<body>` only, so this JSON endpoint's per-row `p.category.name` N+1 is invisible to debug-toolbar — a wrong tool for the job. Fix: profile JSON endpoints with django-silk (per-request SQL with tracebacks) instead.

**Complex — right**
```python
INSTALLED_APPS = ["debug_toolbar", "storefront"]
MIDDLEWARE = ["debug_toolbar.middleware.DebugToolbarMiddleware"]
INTERNAL_IPS = ["127.0.0.1"]


def show_toolbar(request):
    return request.headers.get("Accept", "").startswith("text/html")


DEBUG_TOOLBAR_CONFIG = {"SHOW_TOOLBAR_CALLBACK": show_toolbar}
```

**Complex — wrong**
```python
from rest_framework.generics import ListAPIView
from storefront.models import Order
from storefront.serializers import OrderSerializer


class OrderListAPI(ListAPIView):
    serializer_class = OrderSerializer

    def get_queryset(self):
        return Order.objects.all()

    def profiled_locally(self):
        return "verified query count in debug-toolbar SQL panel"
```
Why it fails: `OrderListAPI` renders JSON, and the SQL panel never renders on a DRF JSON response, so "verified in debug-toolbar" proves nothing about this endpoint's query count. Fix: enable django-silk for the API and read its per-request SQL log.

### §4 — django-silk: records per-request SQL with Python tracebacks — right tool for DRF/JSON

**Simple — right**
```python
INSTALLED_APPS = ["silk", "catalog"]
MIDDLEWARE = ["silk.middleware.SilkyMiddleware"]
```

**Simple — wrong** — violates: "django-silk ... the right tool for DRF/JSON endpoints"
```python
INSTALLED_APPS = ["debug_toolbar", "catalog"]
MIDDLEWARE = ["debug_toolbar.middleware.DebugToolbarMiddleware"]
INTERNAL_IPS = ["127.0.0.1"]
```
Why it fails: debug-toolbar renders only on HTML, so a JSON API's queries never reach any panel; silk is the sanctioned profiler that captures per-request SQL with source tracebacks for JSON endpoints. Fix: install silk (`silk.middleware.SilkyMiddleware` + `/silk/`) for DRF/JSON profiling.

**Complex — right**
```python
from django.urls import include, path

INSTALLED_APPS = ["silk", "rest_framework", "billing"]
MIDDLEWARE = ["silk.middleware.SilkyMiddleware"]

urlpatterns = [
    path("silk/", include("silk.urls", namespace="silk")),
    path("api/invoices/", include("billing.urls")),
]
```

**Complex — wrong**
```python
from django.urls import include, path

INSTALLED_APPS = ["debug_toolbar", "rest_framework", "billing"]
MIDDLEWARE = ["debug_toolbar.middleware.DebugToolbarMiddleware"]
INTERNAL_IPS = ["127.0.0.1"]

urlpatterns = [
    path("api/invoices/", include("billing.urls")),
]
```
Why it fails: the invoice API returns JSON, and the toolbar's SQL panel is HTML-only, so the traceback pointing at the exact N+1 line is never produced for these endpoints. Fix: mount silk (`silk.middleware.SilkyMiddleware` + the `silk/` URL) to capture per-request SQL with tracebacks for the API.

### §5 — nplusone: set NPLUSONE_RAISE=True in test settings to fail CI on lazy-load N+1s

**Simple — right**
```python
INSTALLED_APPS = ["nplusone.ext.django", "blog"]
MIDDLEWARE = ["nplusone.ext.django.NPlusOneMiddleware"]
NPLUSONE_RAISE = True
```

**Simple — wrong** — violates: "set `NPLUSONE_RAISE = True` in test settings so lazy-load N+1s ... fail CI"
```python
INSTALLED_APPS = ["nplusone.ext.django", "blog"]
MIDDLEWARE = ["nplusone.ext.django.NPlusOneMiddleware"]
NPLUSONE_LOG_LEVEL = "WARNING"
```
Why it fails: with only logging configured, nplusone emits a warning that CI ignores, so a lazy-load N+1 merges green; without `NPLUSONE_RAISE = True` nothing fails the build. Fix: set `NPLUSONE_RAISE = True` in the test settings module.

**Complex — right**
```python
from .base import *  # noqa: F401,F403

INSTALLED_APPS = ["nplusone.ext.django", "rest_framework", "orders"]
MIDDLEWARE = ["nplusone.ext.django.NPlusOneMiddleware"]
NPLUSONE_RAISE = True

DATABASES = {"default": {"ENGINE": "django.db.backends.postgresql", "NAME": "test_orders"}}
```

**Complex — wrong**
```python
from .base import *  # noqa: F401,F403

INSTALLED_APPS = ["nplusone.ext.django", "rest_framework", "orders"]
MIDDLEWARE = ["nplusone.ext.django.NPlusOneMiddleware"]
NPLUSONE_RAISE = False

DATABASES = {"default": {"ENGINE": "django.db.backends.postgresql", "NAME": "test_orders"}}
```
Why it fails: nplusone is installed but `NPLUSONE_RAISE = False` downgrades every detected N+1 to a non-fatal warning, so the CI test run passes while unused eager loads and lazy loads accumulate unchecked. Fix: flip `NPLUSONE_RAISE = True` in the test settings so detected N+1s and unused eager loads fail the build.

### §6 — django-zen-queries: wrap render/serialization in queries_disabled() — any query inside raises

**Simple — right**
```python
from zen_queries import fetch, queries_disabled
from blog.models import Entry


def render_entries():
    entries = fetch(Entry.objects.select_related("blog"))
    with queries_disabled():
        return [f"{e.title} — {e.blog.name}" for e in entries]
```

**Simple — wrong** — violates: "wrap render/serialization phases in `queries_disabled()`"
```python
from blog.models import Entry


def render_entries():
    entries = list(Entry.objects.all())
    return [f"{e.title} — {e.blog.name}" for e in entries]
```
Why it fails: nothing guards the render phase, so `e.blog.name` lazily fires one query per entry and the N+1 ships undetected. Fix: `fetch()` the queryset first, then build the output inside `queries_disabled()`.

**Complex — right**
```python
from rest_framework.response import Response
from rest_framework.views import APIView
from zen_queries import fetch, queries_disabled
from catalog.models import Product
from catalog.serializers import ProductSerializer


class ProductListView(APIView):
    def get(self, request):
        products = fetch(Product.objects.select_related("category").prefetch_related("tags"))
        with queries_disabled():
            data = ProductSerializer(products, many=True).data
        return Response(data)
```

**Complex — wrong**
```python
from rest_framework.response import Response
from rest_framework.views import APIView
from catalog.models import Product
from catalog.serializers import ProductSerializer


class ProductListView(APIView):
    def get(self, request):
        products = Product.objects.select_related("category").prefetch_related("tags")
        data = ProductSerializer(products, many=True).data
        return Response(data)
```
Why it fails: the serialization phase is not wrapped in `queries_disabled()`, so a `SerializerMethodField` that touches an un-prefetched relation silently issues a query per object and no `QueriesDisabledError` is raised to catch it. Fix: `fetch()` the queryset, then serialize inside a `queries_disabled()` block so any stray query raises.

### §7 — django-seal: Model.objects.seal() makes unfetched relation access raise instead of querying

**Simple — right**
```python
import warnings

from seal.exceptions import UnsealedAttributeAccess
from seal.models import SealableModel
from django.db import models

warnings.filterwarnings("error", category=UnsealedAttributeAccess)


class Author(SealableModel):
    name = models.CharField(max_length=200)


def load_author_names():
    return list(Author.objects.seal().values_list("name", flat=True))
```

**Simple — wrong** — violates: "`Model.objects.seal()` makes any unfetched relation ... access raise instead of querying"
```python
from seal.models import SealableModel
from django.db import models


class Author(SealableModel):
    name = models.CharField(max_length=200)
    profile = models.OneToOneField("Profile", on_delete=models.CASCADE)


def load_author_bios():
    authors = Author.objects.seal()
    return [a.profile.bio for a in authors]
```
Why it fails: `.seal()` alone does not raise — for the unfetched `profile` access django-seal emits an `UnsealedAttributeAccess` Warning and continues, so without a `warnings.filterwarnings('error', category=UnsealedAttributeAccess)` elevation in the test settings the per-author query still ships. Fix: `.seal()` the queryset (plus `select_related('profile')` for what is legitimately needed) AND elevate the warning to an error so unfetched access fast-fails.

**Complex — right**
```python
import warnings

from seal.exceptions import UnsealedAttributeAccess
from seal.models import SealableModel
from django.db import models

warnings.filterwarnings("error", category=UnsealedAttributeAccess)


class Category(SealableModel):
    name = models.CharField(max_length=120)


class Product(SealableModel):
    name = models.CharField(max_length=200)
    category = models.ForeignKey(Category, on_delete=models.PROTECT, related_name="products")


def export_rows():
    products = Product.objects.select_related("category").seal()
    return [{"product": p.name, "category": p.category.name} for p in products]
```

**Complex — wrong**
```python
from seal.models import SealableModel
from django.db import models


class Category(SealableModel):
    name = models.CharField(max_length=120)


class Product(SealableModel):
    name = models.CharField(max_length=200)
    category = models.ForeignKey(Category, on_delete=models.PROTECT, related_name="products")
    supplier = models.ForeignKey("Supplier", on_delete=models.PROTECT, related_name="products")


def export_rows():
    products = Product.objects.select_related("category").seal()
    return [
        {"product": p.name, "category": p.category.name, "supplier": p.supplier.name}
        for p in products
    ]
```
Why it fails: `.seal()` does not make `p.supplier.name` raise — an unfetched relation access in django-seal emits an `UnsealedAttributeAccess` Warning and continues, so under the default configuration the missing eager load ships silently, identical to the empty warning path the callers hoped to eliminate. Fix: `select_related('category')` for what the export reads AND add `warnings.filterwarnings('error', category=UnsealedAttributeAccess)` in the test settings so any unfetched relation access raises instead of merely warning.

### §8 — Dev fixtures with 1 parent/1 child make N+1 counts equal correct — assert with N≥3

**Simple — right**
```python
from django.test import TestCase
from blog.models import Blog, Entry


class EntryFixtureTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        for i in range(3):
            blog = Blog.objects.create(name=f"Blog {i}")
            Entry.objects.create(blog=blog, title=f"Post {i}")

    def test_list_query_count_does_not_scale(self):
        with self.assertNumQueries(1):
            list(Entry.objects.select_related("blog").all())
```

**Simple — wrong** — violates: "always assert with N≥3 objects and confirm the count does NOT scale with N"
```python
from django.test import TestCase
from blog.models import Blog, Entry


class EntryFixtureTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        blog = Blog.objects.create(name="Only Blog")
        Entry.objects.create(blog=blog, title="Only Post")

    def test_list_query_count(self):
        with self.assertNumQueries(2):
            list(Entry.objects.all())
```
Why it fails: with a single parent/child the N+1 (`1 + N`) equals the pinned count of 2, so an unfixed lazy load passes the assertion; the bug only multiplies when N>1. Fix: seed ≥3 parents and assert a constant count that does not grow with N.

**Complex — right**
```python
from django.test import TestCase
from rest_framework.test import APIClient
from store.models import Order, LineItem


class OrderListApiTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        for o in range(3):
            order = Order.objects.create(reference=f"ORD-{o}")
            for line in range(2):
                LineItem.objects.create(order=order, sku=f"SKU-{o}-{line}")

    def test_order_list_query_count_is_constant(self):
        client = APIClient()
        with self.assertNumQueries(2):
            client.get("/api/orders/")
```

**Complex — wrong**
```python
from django.test import TestCase
from rest_framework.test import APIClient
from store.models import Order, LineItem


class OrderListApiTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        order = Order.objects.create(reference="ORD-0")
        LineItem.objects.create(order=order, sku="SKU-0-0")

    def test_order_list_query_count_is_constant(self):
        client = APIClient()
        with self.assertNumQueries(3):
            client.get("/api/orders/")
```
Why it fails: one order with one line item means a per-order line-item lazy load costs exactly 1 extra query, matching the hard-coded count of 3, so a serializer missing `prefetch_related('items')` passes; the multiplication only manifests at N≥3 parents with ≥2 children each. Fix: seed ≥3 orders with ≥2 line items each and assert a count that stays constant as N grows.
