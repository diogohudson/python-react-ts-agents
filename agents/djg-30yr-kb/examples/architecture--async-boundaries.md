# djg-30yr examples — architecture.md § Async boundaries
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Sync ORM API is async-unsafe: from event loop

**Simple — right**

```python  # Django 4.2+
from django.http import JsonResponse
from myshop.models import Product


async def product_detail(request, pk):
    product = await Product.objects.aget(pk=pk)
    return JsonResponse({"name": product.name})
```

**Simple — wrong** — violates: "In async views use the `a`-prefixed APIs ... or wrap sync code with `asgiref.sync.sync_to_async`"

```python
from django.http import JsonResponse
from myshop.models import Product


async def product_detail(request, pk):
    product = Product.objects.get(pk=pk)
    return JsonResponse({"name": product.name})
```

Why it fails: the running event loop makes the sync ORM call raise `SynchronousOnlyOperation` because the DB backend detects an active async context. Fix: `product = await Product.objects.aget(pk=pk)`.

**Complex — right**

```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.db import models
from django.http import JsonResponse


class Order(models.Model):
    status = models.CharField(max_length=20)
    customer = models.ForeignKey("shop.Customer", on_delete=models.CASCADE)


class OrderQuerySet(models.QuerySet):
    def open_for_customer(self, customer_id):
        return self.filter(customer_id=customer_id, status="open")


class OrderManager(models.Manager.from_queryset(OrderQuerySet)):
    pass


Order.add_to_class("objects", OrderManager())


async def open_orders(request, customer_id):
    orders = [
        {"id": o.id, "status": o.status}
        async for o in Order.objects.open_for_customer(customer_id)
    ]
    render = sync_to_async(_render_summary)
    return JsonResponse({"orders": orders, "summary": await render(orders)})


def _render_summary(orders):
    return f"{len(orders)} open"
```

**Complex — wrong**

```python
from django.db import models
from django.http import JsonResponse


class Order(models.Model):
    status = models.CharField(max_length=20)
    customer = models.ForeignKey("shop.Customer", on_delete=models.CASCADE)


class OrderQuerySet(models.QuerySet):
    def open_for_customer(self, customer_id):
        return self.filter(customer_id=customer_id, status="open")


class OrderManager(models.Manager.from_queryset(OrderQuerySet)):
    pass


Order.add_to_class("objects", OrderManager())


async def open_orders(request, customer_id):
    orders = [
        {"id": o.id, "status": o.status}
        for o in Order.objects.open_for_customer(customer_id)
    ]
    return JsonResponse({"orders": orders})
```

Why it fails: iterating the queryset with a plain `for` inside `async def` evaluates the sync cursor under a running loop and raises `SynchronousOnlyOperation`. Fix: iterate with `async for`.

### §2 — sync_to_async defaults thread_sensitive=True — all such calls serialize

**Simple — right**

```python  # Django 4.2+
from asgiref.sync import sync_to_async
from myshop.models import Product


async def stock_count():
    fetch = sync_to_async(_count_products)  # thread_sensitive=True default
    return await fetch()


def _count_products():
    return Product.objects.count()
```

**Simple — wrong** — violates: "the DB connection must be opened AND closed in that same call — never pass connection/cursor objects across `sync_to_async` boundaries"

```python
from asgiref.sync import sync_to_async
from django.db import connection


async def stock_count():
    cursor = connection.cursor()
    run = sync_to_async(_read, thread_sensitive=False)
    return await run(cursor)


def _read(cursor):
    cursor.execute("SELECT COUNT(*) FROM myshop_product")
    return cursor.fetchone()[0]
```

Why it fails: `thread_sensitive=False` runs `_read` on a fresh thread while `cursor` was opened on the caller's thread, and DB connections are thread-affine, so the cross-thread cursor corrupts protocol state. Fix: open and close the connection inside the wrapped call, passing no cursor across the boundary.

**Complex — right**

```python  # Django 4.2+
import asyncio

from asgiref.sync import sync_to_async
from django.db import models


class Warehouse(models.Model):
    region = models.CharField(max_length=10)


class InventorySnapshot(models.Model):
    warehouse = models.ForeignKey(Warehouse, on_delete=models.CASCADE)
    on_hand = models.IntegerField()


@sync_to_async  # thread_sensitive=True: serializes onto the shared DB thread
def _region_total(region):
    return (
        InventorySnapshot.objects.filter(warehouse__region=region)
        .aggregate(total=models.Sum("on_hand"))["total"]
        or 0
    )


async def totals_for_regions(regions):
    results = await asyncio.gather(*[_region_total(r) for r in regions])
    return dict(zip(regions, results))
```

**Complex — wrong**

```python
import asyncio

from asgiref.sync import sync_to_async
from django.db import connection, models


class Warehouse(models.Model):
    region = models.CharField(max_length=10)


class InventorySnapshot(models.Model):
    warehouse = models.ForeignKey(Warehouse, on_delete=models.CASCADE)
    on_hand = models.IntegerField()


async def totals_for_regions(regions):
    conn = connection
    run = sync_to_async(_region_total, thread_sensitive=False)
    return dict(zip(regions, await asyncio.gather(*[run(conn, r) for r in regions])))


def _region_total(conn, region):
    with conn.cursor() as cur:
        cur.execute(
            "SELECT SUM(on_hand) FROM inv WHERE region=%s", [region]
        )
        return cur.fetchone()[0] or 0
```

Why it fails: passing the shared `connection` into many `thread_sensitive=False` threads runs concurrent statements on one thread-affine connection, interleaving the wire protocol. Fix: drop the connection argument and let each `thread_sensitive=True` call use its own thread-local connection.

### §3 — Adopt async only where view is I/O-fan-out-bound

**Simple — right**

```python  # Django 4.2+
import asyncio

import httpx
from django.http import JsonResponse


async def price_compare(request, sku):
    async with httpx.AsyncClient() as client:
        a, b = await asyncio.gather(
            client.get(f"https://a.example/price/{sku}"),
            client.get(f"https://b.example/price/{sku}"),
        )
    return JsonResponse({"a": a.json(), "b": b.json()})
```

**Simple — wrong** — violates: "Async gives concurrency per worker, not per-request speed; a CRUD view gains nothing"

```python
from django.http import JsonResponse
from myshop.models import Product


async def rename_product(request, pk):
    product = await Product.objects.aget(pk=pk)
    product.name = request.POST["name"]
    await product.asave()
    return JsonResponse({"ok": True})
```

Why it fails: a single-row CRUD update has no I/O fan-out, so `async def` adds `SynchronousOnlyOperation`-avoidance overhead and event-loop scheduling for zero concurrency benefit on that request. Fix: write it as a plain sync view.

**Complex — right**

```python  # Django 4.2+
import asyncio

import httpx
from django.db import models
from django.http import JsonResponse


class Vendor(models.Model):
    quote_url = models.URLField()
    active = models.BooleanField(default=True)


class VendorQuerySet(models.QuerySet):
    def active(self):
        return self.filter(active=True)


Vendor.objects = VendorQuerySet.as_manager()


async def aggregate_quotes(request, sku):
    vendors = [v async for v in Vendor.objects.active()]
    async with httpx.AsyncClient(timeout=5) as client:
        responses = await asyncio.gather(
            *[client.get(f"{v.quote_url}?sku={sku}") for v in vendors],
            return_exceptions=True,
        )
    quotes = [r.json() for r in responses if not isinstance(r, Exception)]
    return JsonResponse({"quotes": quotes})
```

**Complex — wrong**

```python
from asgiref.sync import sync_to_async
from django.db import models
from django.http import JsonResponse


class Invoice(models.Model):
    total = models.DecimalField(max_digits=10, decimal_places=2)
    paid = models.BooleanField(default=False)


async def mark_paid(request, pk):
    invoice = await Invoice.objects.aget(pk=pk)
    invoice.paid = True
    await invoice.asave()
    await sync_to_async(_log_change)(invoice.pk)
    return JsonResponse({"paid": True})


def _log_change(pk):
    Invoice.objects.filter(pk=pk).update(total=models.F("total"))
```

Why it fails: the whole flow is single-row DB writes with no concurrent external I/O, so the async machinery and `sync_to_async` hop are pure overhead delivering no per-request speedup. Fix: implement as a sync view.

### §4 — Keep middleware chain uniformly async-capable; serve under ASGI

**Simple — right**

```python  # Django 4.2+
from django.utils.decorators import sync_and_async_middleware


@sync_and_async_middleware
def timing_middleware(get_response):
    if getattr(get_response, "_is_coroutine", None):
        async def amiddleware(request):
            return await get_response(request)
        return amiddleware

    def middleware(request):
        return get_response(request)
    return middleware
```

**Simple — wrong** — violates: "Keep the middleware chain uniformly async-capable before claiming async benefits"

```python
class BlockingTimingMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        return self.get_response(request)
```

Why it fails: a sync-only middleware in front of async views forces Django to run each async view through `async_to_sync`, collapsing the async view onto a single sync-adapted thread and erasing the concurrency. Fix: mark the middleware `async_capable = True` (or use `@sync_and_async_middleware`) so the chain stays async end to end.

**Complex — right**

```python  # Django 4.2+
from asgiref.sync import iscoroutinefunction, markcoroutinefunction


class TenantMiddleware:
    async_capable = True
    sync_capable = True

    def __init__(self, get_response):
        self.get_response = get_response
        self.is_async = iscoroutinefunction(get_response)
        if self.is_async:
            markcoroutinefunction(self)

    def __call__(self, request):
        if self.is_async:
            return self.__acall__(request)
        request.tenant_id = request.headers.get("X-Tenant", "public")
        return self.get_response(request)

    async def __acall__(self, request):
        request.tenant_id = request.headers.get("X-Tenant", "public")
        return await self.get_response(request)
```

```python
# asgi.py — served under ASGI, not WSGI
import os

from django.core.asgi import get_asgi_application

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "shop.settings")
application = get_asgi_application()
```

**Complex — wrong**

```python
import os

from django.core.wsgi import get_wsgi_application


class TenantMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        request.tenant_id = request.headers.get("X-Tenant", "public")
        return self.get_response(request)


os.environ.setdefault("DJANGO_SETTINGS_MODULE", "shop.settings")
application = get_wsgi_application()
```

Why it fails: a sync-only middleware plus a WSGI entrypoint runs every request on the WSGI worker's single sync thread, so async views are adapted to sync and no request-level concurrency occurs. Fix: declare `async_capable` on the middleware and boot via `get_asgi_application()` under an ASGI server.

### §5 — Never call asyncio.run() or loop.run_until_complete() inside request handling

**Simple — right**

```python  # Django 4.2+
from asgiref.sync import async_to_sync
from django.http import JsonResponse

from myshop.clients import fetch_rate_async


def convert(request, amount):
    rate = async_to_sync(fetch_rate_async)("USD", "EUR")
    return JsonResponse({"eur": amount * rate})
```

**Simple — wrong** — violates: "Never call `asyncio.run()` or `loop.run_until_complete()` inside request handling; to call async from sync use `async_to_sync`"

```python
import asyncio

from django.http import JsonResponse

from myshop.clients import fetch_rate_async


def convert(request, amount):
    rate = asyncio.run(fetch_rate_async("USD", "EUR"))
    return JsonResponse({"eur": amount * rate})
```

Why it fails: `asyncio.run()` demands a fresh event loop and raises `RuntimeError: asyncio.run() cannot be called from a running event loop` when the request is already served on an async worker, and it discards the loop-local state either way. Fix: use `async_to_sync(fetch_rate_async)(...)`.

**Complex — right**

```python  # Django 4.2+
import asyncio

import httpx
from asgiref.sync import async_to_sync
from django.db import models
from rest_framework import serializers
from rest_framework.views import APIView
from rest_framework.response import Response


class Supplier(models.Model):
    health_url = models.URLField()


class SupplierSerializer(serializers.ModelSerializer):
    class Meta:
        model = Supplier
        fields = ["id", "health_url"]


async def _probe_all(urls):
    async with httpx.AsyncClient(timeout=3) as client:
        results = await asyncio.gather(
            *[client.get(u) for u in urls], return_exceptions=True
        )
    return [not isinstance(r, Exception) and r.status_code == 200 for r in results]


class SupplierHealthView(APIView):
    def get(self, request):
        urls = list(Supplier.objects.values_list("health_url", flat=True))
        statuses = async_to_sync(_probe_all)(urls)
        return Response({"healthy": statuses})
```

**Complex — wrong**

```python
import asyncio

import httpx
from django.db import models
from rest_framework.views import APIView
from rest_framework.response import Response


class Supplier(models.Model):
    health_url = models.URLField()


async def _probe_all(urls):
    async with httpx.AsyncClient(timeout=3) as client:
        results = await asyncio.gather(*[client.get(u) for u in urls])
    return [r.status_code == 200 for r in results]


class SupplierHealthView(APIView):
    def get(self, request):
        urls = list(Supplier.objects.values_list("health_url", flat=True))
        loop = asyncio.new_event_loop()
        statuses = loop.run_until_complete(_probe_all(urls))
        loop.close()
        return Response({"healthy": statuses})
```

Why it fails: creating a loop with `new_event_loop()` and `run_until_complete()` inside the handler ignores any loop the ASGI worker already runs and detaches `httpx`'s connection state from the server's loop, raising a running-loop `RuntimeError` under ASGI. Fix: bridge with `async_to_sync(_probe_all)(urls)`.

### §6 — Signals, model save/delete, most third-party libs are sync

**Simple — right**

```python  # Django 4.2+
from asgiref.sync import sync_to_async
from myshop.models import Product


async def deactivate(pk):
    save = sync_to_async(_deactivate_sync)
    await save(pk)


def _deactivate_sync(pk):
    product = Product.objects.get(pk=pk)
    product.active = False
    product.save()  # fires post_save signals synchronously here
```

**Simple — wrong** — violates: "an async view triggering them pays `sync_to_async` costs invisibly; audit the full call chain"

```python
from django.db.models.signals import post_save
from django.dispatch import receiver
from myshop.models import Product


@receiver(post_save, sender=Product)
def sync_search_index(sender, instance, **kwargs):
    from myshop.search import index_document
    index_document(instance.id)  # blocking network call inside a sync signal


async def touch_product(pk):
    product = await Product.objects.aget(pk=pk)
    await product.asave()
```

Why it fails: `asave()` still dispatches `post_save` synchronously, so the blocking `index_document` HTTP call runs on the shared sync thread and stalls the event loop for every in-flight request — an invisible sync cost the async view never declared. Fix: offload the indexing to a Celery task from the signal (`index_document.delay(instance.id)`).

**Complex — right**

```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.db import models, transaction
from django.db.models.signals import post_save
from django.dispatch import receiver


class Shipment(models.Model):
    tracking = models.CharField(max_length=40)
    notified = models.BooleanField(default=False)


@receiver(post_save, sender=Shipment)
def enqueue_notification(sender, instance, created, **kwargs):
    if created:
        transaction.on_commit(lambda: notify_customer_task.delay(instance.pk))


class notify_customer_task:  # stand-in for a Celery task
    @staticmethod
    def delay(pk):
        ...


@sync_to_async
def _create_shipment(tracking):
    return Shipment.objects.create(tracking=tracking)


async def create_shipment(request):
    shipment = await _create_shipment(request.POST["tracking"])
    return shipment.pk
```

**Complex — wrong**

```python
import requests
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Shipment(models.Model):
    tracking = models.CharField(max_length=40)


@receiver(post_save, sender=Shipment)
def call_carrier(sender, instance, created, **kwargs):
    if created:
        requests.post(
            "https://carrier.example/register", json={"t": instance.tracking}
        )


async def create_shipment(request):
    shipment = await Shipment.objects.acreate(tracking=request.POST["tracking"])
    return shipment.pk
```

Why it fails: `acreate` fires the sync `post_save` receiver, whose blocking `requests.post` runs on the event loop's shared thread and freezes every concurrent request on that worker until the carrier responds. Fix: schedule the carrier call with `transaction.on_commit(lambda: register_task.delay(instance.pk))` in the receiver.

### §7 — Pitfall: sync_to_async thread-safety trips when passing ORM objects with lazy attributes

**Simple — right**

```python  # Django 4.2+
from asgiref.sync import sync_to_async
from myshop.models import Product


async def owner_name(pk):
    product = await Product.objects.select_related("owner").aget(pk=pk)
    name = await sync_to_async(lambda: product.owner.name)()
    return name
```

**Simple — wrong** — violates: "evaluate/`select_related` BEFORE crossing the boundary"

```python
from asgiref.sync import sync_to_async
from myshop.models import Product


async def owner_name(pk):
    product = await Product.objects.aget(pk=pk)
    return await sync_to_async(_read_owner, thread_sensitive=False)(product)


def _read_owner(product):
    return product.owner.name  # lazy FK fetch on a foreign thread
```

Why it fails: `product.owner` is unfetched, so the attribute access fires the lazy query from inside the `thread_sensitive=False` worker thread. Django's connections are thread-local, so that thread opens its own connection and the query runs there, deferring the DB round-trip across the boundary instead of raising an affinity error; the ORM object passed through `thread_sensitive=False` is then unbounded from the async context that populated it. Fix: `select_related("owner")` before crossing so no lazy query fires on the far thread.

**Complex — right**

```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.db import models


class Category(models.Model):
    name = models.CharField(max_length=50)


class Article(models.Model):
    title = models.CharField(max_length=120)
    category = models.ForeignKey(Category, on_delete=models.CASCADE)
    tags = models.ManyToManyField("blog.Tag", related_name="articles")


class ArticleQuerySet(models.QuerySet):
    def with_render_data(self):
        return self.select_related("category").prefetch_related("tags")


Article.objects = ArticleQuerySet.as_manager()


async def render_article(pk):
    article = await Article.objects.with_render_data().aget(pk=pk)
    payload = {
        "title": article.title,
        "category": article.category.name,
        "tags": [t.name for t in article.tags.all()],
    }
    return await sync_to_async(_serialize)(payload)


def _serialize(payload):
    return payload
```

**Complex — wrong**

```python
from asgiref.sync import sync_to_async
from django.db import models


class Category(models.Model):
    name = models.CharField(max_length=50)


class Article(models.Model):
    title = models.CharField(max_length=120)
    category = models.ForeignKey(Category, on_delete=models.CASCADE)
    tags = models.ManyToManyField("blog.Tag", related_name="articles")


async def render_article(pk):
    article = await Article.objects.aget(pk=pk)
    return await sync_to_async(_serialize, thread_sensitive=False)(article)


def _serialize(article):
    return {
        "title": article.title,
        "category": article.category.name,
        "tags": [t.name for t in article.tags.all()],
    }
```

Why it fails: neither `category` nor `tags` is populated, so `_serialize` triggers lazy FK and M2M queries on the fresh non-thread-sensitive worker thread, which opens a new thread-local connection and runs them there, moving the DB work out of the async executor. Fix: `select_related("category").prefetch_related("tags")` and read those relations before the boundary.
