# djg-30yr examples — orm-code.md § API resource limits
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Reject any DRF list endpoint without pagination
**Simple — right**
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_PAGINATION_CLASS": "rest_framework.pagination.PageNumberPagination",
    "PAGE_SIZE": 50,
}
```
**Simple — wrong** — violates: "reject any DRF list endpoint without pagination"
```python
from rest_framework import generics
from rest_framework.serializers import ModelSerializer
from django.db import models


class Invoice(models.Model):
    amount = models.DecimalField(max_digits=12, decimal_places=2)


class InvoiceSerializer(ModelSerializer):
    class Meta:
        model = Invoice
        fields = "__all__"


class InvoiceList(generics.ListAPIView):
    queryset = Invoice.objects.all()
    serializer_class = InvoiceSerializer
    pagination_class = None
```
Why it fails: DRF ships pagination OFF (`DEFAULT_PAGINATION_CLASS` and `PAGE_SIZE` both default to `None`); `pagination_class = None` returns the whole table in one response. Fix: set both settings keys and drop the `pagination_class = None` override unless the queryset is provably bounded.

**Complex — right**
```python
from rest_framework import generics
from rest_framework.pagination import PageNumberPagination
from rest_framework.serializers import ModelSerializer
from django.db import models


class Payment(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE, related_name="payments")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        indexes = [models.Index(fields=["account", "created_at"])]


class PaymentQuerySet(models.QuerySet):
    def for_account(self, account_id):
        return self.filter(account_id=account_id).order_by("-created_at")


class PaymentSerializer(ModelSerializer):
    class Meta:
        model = Payment
        fields = ["id", "account_id", "created_at"]


class PaymentPagination(PageNumberPagination):
    page_size = 50
    max_page_size = 100
    page_size_query_param = "page_size"


class AccountPaymentList(generics.ListAPIView):
    serializer_class = PaymentSerializer
    pagination_class = PaymentPagination

    def get_queryset(self):
        return Payment.objects.for_account(self.kwargs["account_id"])
```
**Complex — wrong**
```python
from rest_framework import generics
from rest_framework.serializers import ModelSerializer
from django.db import models


class Payment(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE, related_name="payments")
    created_at = models.DateTimeField(auto_now_add=True)


class PaymentSerializer(ModelSerializer):
    class Meta:
        model = Payment
        fields = ["id", "account_id", "created_at"]


class AccountPaymentList(generics.ListAPIView):
    serializer_class = PaymentSerializer
    pagination_class = None

    def get_queryset(self):
        return Payment.objects.filter(account_id=self.kwargs["account_id"]).order_by("-created_at")
```
Why it fails: a per-account filter is not a structural bound — a heavy account can accumulate millions of payments, and `pagination_class = None` streams every one into the response. Fix: attach a bounded `PageNumberPagination` subclass instead of disabling pagination.

### §2 — Reject PageNumberPagination subclasses defining page_size_query_param without max_page_size
**Simple — right**
```python
from rest_framework.pagination import PageNumberPagination


class BoundedPagination(PageNumberPagination):
    page_size = 50
    page_size_query_param = "page_size"
    max_page_size = 100
```
**Simple — wrong** — violates: "defining page_size_query_param without max_page_size"
```python
from rest_framework.pagination import PageNumberPagination


class ClientSizedPagination(PageNumberPagination):
    page_size = 50
    page_size_query_param = "page_size"
```
Why it fails: DRF's `get_page_size()` only clamps `if self.max_page_size:`; with `max_page_size=None` (the default) `?page_size=100000` is honored verbatim. Fix: add `max_page_size = 100`.

**Complex — right**
```python
from rest_framework import viewsets
from rest_framework.pagination import LimitOffsetPagination
from rest_framework.serializers import ModelSerializer
from django.db import models


class AuditEvent(models.Model):
    actor = models.ForeignKey("User", on_delete=models.CASCADE, related_name="audit_events")
    action = models.CharField(max_length=64)
    created_at = models.DateTimeField(auto_now_add=True)


class AuditEventSerializer(ModelSerializer):
    class Meta:
        model = AuditEvent
        fields = ["id", "actor_id", "action", "created_at"]


class AuditEventPagination(LimitOffsetPagination):
    default_limit = 50
    max_limit = 100


class AuditEventViewSet(viewsets.ReadOnlyModelViewSet):
    queryset = AuditEvent.objects.order_by("-created_at")
    serializer_class = AuditEventSerializer
    pagination_class = AuditEventPagination
```
**Complex — wrong**
```python
from rest_framework import viewsets
from rest_framework.pagination import LimitOffsetPagination
from rest_framework.serializers import ModelSerializer
from django.db import models


class AuditEvent(models.Model):
    actor = models.ForeignKey("User", on_delete=models.CASCADE, related_name="audit_events")
    action = models.CharField(max_length=64)
    created_at = models.DateTimeField(auto_now_add=True)


class AuditEventSerializer(ModelSerializer):
    class Meta:
        model = AuditEvent
        fields = ["id", "actor_id", "action", "created_at"]


class AuditEventPagination(LimitOffsetPagination):
    default_limit = 50


class AuditEventViewSet(viewsets.ReadOnlyModelViewSet):
    queryset = AuditEvent.objects.order_by("-created_at")
    serializer_class = AuditEventSerializer
    pagination_class = AuditEventPagination
```
Why it fails: `LimitOffsetPagination` without `max_limit` honors `?limit=1000000`, materializing a million-row page. Fix: set `max_limit = 100` on the paginator.

### §3 — DEFAULT_PAGINATION_CLASS only applies through generics/ViewSets not @api_view functions
**Simple — right**
```python
from rest_framework import generics
from rest_framework.serializers import ModelSerializer
from django.db import models


class Ticket(models.Model):
    subject = models.CharField(max_length=200)


class TicketSerializer(ModelSerializer):
    class Meta:
        model = Ticket
        fields = ["id", "subject"]


class TicketList(generics.ListAPIView):
    queryset = Ticket.objects.all()
    serializer_class = TicketSerializer
```
**Simple — wrong** — violates: "not @api_view function views ... that build Response(serializer.data) by hand"
```python
from rest_framework.decorators import api_view
from rest_framework.response import Response
from rest_framework.serializers import ModelSerializer
from django.db import models


class Ticket(models.Model):
    subject = models.CharField(max_length=200)


class TicketSerializer(ModelSerializer):
    class Meta:
        model = Ticket
        fields = ["id", "subject"]


@api_view(["GET"])
def ticket_list(request):
    tickets = Ticket.objects.all()
    return Response(TicketSerializer(tickets, many=True).data)
```
Why it fails: `DEFAULT_PAGINATION_CLASS` only fires when a generic/ViewSet calls `self.paginate_queryset()`; an `@api_view` that hand-builds `Response(serializer.data)` never calls it, so the global page size does nothing. Fix: use a `ListAPIView`/ViewSet, or paginate explicitly with a paginator instance.

**Complex — right**
```python
from rest_framework.decorators import api_view
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response
from rest_framework.serializers import ModelSerializer
from django.db import models


class Order(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE, related_name="orders")
    total = models.DecimalField(max_digits=12, decimal_places=2)


class OrderSerializer(ModelSerializer):
    class Meta:
        model = Order
        fields = ["id", "customer_id", "total"]


class OrderPagination(PageNumberPagination):
    page_size = 50
    max_page_size = 100
    page_size_query_param = "page_size"


@api_view(["GET"])
def customer_orders(request, customer_id):
    orders = Order.objects.filter(customer_id=customer_id).order_by("-id")
    paginator = OrderPagination()
    page = paginator.paginate_queryset(orders, request)
    data = OrderSerializer(page, many=True).data
    return paginator.get_paginated_response(data)
```
**Complex — wrong**
```python
from rest_framework.decorators import api_view
from rest_framework.response import Response
from rest_framework.serializers import ModelSerializer
from django.db import models


class Order(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE, related_name="orders")
    total = models.DecimalField(max_digits=12, decimal_places=2)


class OrderSerializer(ModelSerializer):
    class Meta:
        model = Order
        fields = ["id", "customer_id", "total"]


@api_view(["GET"])
def customer_orders(request, customer_id):
    orders = Order.objects.filter(customer_id=customer_id).order_by("-id")
    return Response(OrderSerializer(orders, many=True).data)
```
Why it fails: even with a project-wide `DEFAULT_PAGINATION_CLASS`, this function view never invokes `paginate_queryset()`, so the global setting is bypassed and the full filtered set is serialized. Fix: instantiate a paginator and call `paginate_queryset()` / `get_paginated_response()` inside the function view.

### §4 — Reject Response(Serializer(Model.objects.all(), many=True).data) — unbounded materializes table 3x
**Simple — right**
```python
from rest_framework import generics
from rest_framework.pagination import PageNumberPagination
from rest_framework.serializers import ModelSerializer
from django.db import models


class Contact(models.Model):
    email = models.EmailField()


class ContactSerializer(ModelSerializer):
    class Meta:
        model = Contact
        fields = ["id", "email"]


class ContactPagination(PageNumberPagination):
    page_size = 50
    max_page_size = 100


class ContactList(generics.ListAPIView):
    queryset = Contact.objects.all()
    serializer_class = ContactSerializer
    pagination_class = ContactPagination
```
**Simple — wrong** — violates: "reject Response(Serializer(Model.objects.all(), many=True).data)"
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.serializers import ModelSerializer
from django.db import models


class Contact(models.Model):
    email = models.EmailField()


class ContactSerializer(ModelSerializer):
    class Meta:
        model = Contact
        fields = ["id", "email"]


class ContactList(APIView):
    def get(self, request):
        return Response(ContactSerializer(Contact.objects.all(), many=True).data)
```
Why it fails: an unsliced `.all()` materializes the table three times in worker memory — result cache (full instances), `.data` ReturnList of dicts, and the rendered JSON byte string. Fix: paginate the queryset through a generic view instead of hand-serializing `.all()`.

**Complex — right**
```python
from rest_framework import generics
from rest_framework.pagination import PageNumberPagination
from rest_framework.serializers import ModelSerializer, SerializerMethodField
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=120)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    title = models.CharField(max_length=200)


class AuthorSerializer(ModelSerializer):
    recent_books = SerializerMethodField()

    class Meta:
        model = Author
        fields = ["id", "name", "recent_books"]

    def get_recent_books(self, obj):
        return list(obj.books.order_by("-id").values("id", "title")[:5])


class AuthorPagination(PageNumberPagination):
    page_size = 25
    max_page_size = 100


class AuthorList(generics.ListAPIView):
    queryset = Author.objects.all()
    serializer_class = AuthorSerializer
    pagination_class = AuthorPagination
```
**Complex — wrong**
```python
from rest_framework import generics
from rest_framework.pagination import PageNumberPagination
from rest_framework.serializers import ModelSerializer, SerializerMethodField
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=120)


class Book(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="books")
    title = models.CharField(max_length=200)


class BookSerializer(ModelSerializer):
    class Meta:
        model = Book
        fields = ["id", "title"]


class AuthorSerializer(ModelSerializer):
    books = SerializerMethodField()

    class Meta:
        model = Author
        fields = ["id", "name", "books"]

    def get_books(self, obj):
        return BookSerializer(obj.books.all(), many=True).data


class AuthorPagination(PageNumberPagination):
    page_size = 25
    max_page_size = 100


class AuthorList(generics.ListAPIView):
    queryset = Author.objects.all()
    serializer_class = AuthorSerializer
    pagination_class = AuthorPagination
```
Why it fails: the parent page is bounded, but `get_books` returns `obj.books.all()` — an unbounded child list per row — so a single prolific author balloons the response even inside a paginated parent. Fix: slice the nested relation (`.order_by(...).values(...)[:N]`) so each child list carries its own cap.

### §5 — CPU blowup: 100k rows ≈ 4+ minutes of serialization CPU; require values() for large read-only
**Simple — right**
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from django.db import models


class Reading(models.Model):
    sensor_id = models.IntegerField()
    value = models.FloatField()


class ReadingExport(APIView):
    def get(self, request):
        rows = Reading.objects.filter(sensor_id=request.query_params["sensor_id"]).values("id", "value")[:10000]
        return Response(list(rows))
```
**Simple — wrong** — violates: "require values()/values_list() or a plain Serializer, never ModelSerializer" for large read-only payloads
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.serializers import ModelSerializer
from django.db import models


class Reading(models.Model):
    sensor_id = models.IntegerField()
    value = models.FloatField()


class ReadingSerializer(ModelSerializer):
    class Meta:
        model = Reading
        fields = ["id", "value"]


class ReadingExport(APIView):
    def get(self, request):
        rows = Reading.objects.filter(sensor_id=request.query_params["sensor_id"])[:100000]
        return Response(ReadingSerializer(rows, many=True).data)
```
Why it fails: `ModelSerializer` runs its per-field machinery on every row; at 100k rows that is 4+ minutes of pure serialization CPU holding the worker. Fix: return `.values(...)` dicts (or a plain `Serializer`) for large read-only payloads.

**Complex — right**
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from django.db import models


class LedgerEntry(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE, related_name="entries")
    amount = models.DecimalField(max_digits=14, decimal_places=2)
    posted_at = models.DateTimeField()

    class Meta:
        indexes = [models.Index(fields=["account", "posted_at"])]


class LedgerEntryQuerySet(models.QuerySet):
    def export_rows(self, account_id, cap):
        return (
            self.filter(account_id=account_id)
            .order_by("-posted_at")
            .values("id", "amount", "posted_at")[:cap]
        )


class LedgerExport(APIView):
    MAX_ROWS = 20000

    def get(self, request):
        rows = LedgerEntry.objects.export_rows(request.query_params["account_id"], self.MAX_ROWS)
        return Response(list(rows))
```
**Complex — wrong**
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.serializers import ModelSerializer
from django.db import models


class LedgerEntry(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE, related_name="entries")
    amount = models.DecimalField(max_digits=14, decimal_places=2)
    posted_at = models.DateTimeField()


class LedgerEntrySerializer(ModelSerializer):
    class Meta:
        model = LedgerEntry
        fields = ["id", "amount", "posted_at"]


class LedgerExport(APIView):
    def get(self, request):
        rows = LedgerEntry.objects.filter(account_id=request.query_params["account_id"]).order_by("-posted_at")
        return Response(LedgerEntrySerializer(rows, many=True).data)
```
Why it fails: the read-only export runs `ModelSerializer` over an uncapped filtered set, spending minutes of CPU per large account while the worker is blocked. Fix: return capped `.values()` dicts through a queryset method instead of `ModelSerializer(...).data`.

### §6 — Deep OFFSET is O(offset); mandate CursorPagination or bounded count for large tables
**Simple — right**
```python
from rest_framework.pagination import CursorPagination


class EventCursorPagination(CursorPagination):
    page_size = 50
    max_page_size = 100
    ordering = "-created_at"
```
**Simple — wrong** — violates: "mandate CursorPagination or bounded count for large tables"
```python
from rest_framework.pagination import PageNumberPagination


class EventPagination(PageNumberPagination):
    page_size = 50
    max_page_size = 100
```
Why it fails: `PageNumberPagination` uses OFFSET (cost grows linearly — the database fetches and discards every skipped row) and runs `COUNT(*)` on every page; on a large table `?page=50000` and the repeated count dominate the request. Fix: use `CursorPagination` over an indexed immutable ordering field for large tables.

**Complex — right**
```python
from rest_framework import generics
from rest_framework.pagination import CursorPagination
from rest_framework.serializers import ModelSerializer
from django.db import models


class Notification(models.Model):
    recipient = models.ForeignKey("User", on_delete=models.CASCADE, related_name="notifications")
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        indexes = [models.Index(fields=["created_at", "id"])]


class NotificationSerializer(ModelSerializer):
    class Meta:
        model = Notification
        fields = ["id", "recipient_id", "created_at"]


class NotificationCursorPagination(CursorPagination):
    page_size = 50
    max_page_size = 100
    ordering = ("-created_at", "-id")


class NotificationFeed(generics.ListAPIView):
    queryset = Notification.objects.all()
    serializer_class = NotificationSerializer
    pagination_class = NotificationCursorPagination
```
**Complex — wrong**
```python
from rest_framework import generics
from rest_framework.pagination import LimitOffsetPagination
from rest_framework.serializers import ModelSerializer
from django.db import models


class Notification(models.Model):
    recipient = models.ForeignKey("User", on_delete=models.CASCADE, related_name="notifications")
    created_at = models.DateTimeField(auto_now_add=True)


class NotificationSerializer(ModelSerializer):
    class Meta:
        model = Notification
        fields = ["id", "recipient_id", "created_at"]


class NotificationPagination(LimitOffsetPagination):
    default_limit = 50
    max_limit = 100


class NotificationFeed(generics.ListAPIView):
    queryset = Notification.objects.all()
    serializer_class = NotificationSerializer
    pagination_class = NotificationPagination
```
Why it fails: a high-traffic feed grows without bound, so `?offset=1000000` forces the database to scan and discard a million rows plus a `COUNT(*)` on every page. Fix: switch to `CursorPagination` over an indexed, unique, immutable ordering tuple (`-created_at, -id`).

### §7 — Export endpoints: reject synchronous export; use StreamingHttpResponse + iterator or Celery
**Simple — right**
```python
import csv
from django.http import StreamingHttpResponse
from django.db import models


class Sale(models.Model):
    amount = models.DecimalField(max_digits=12, decimal_places=2)


class Echo:
    def write(self, value):
        return value


def export_sales(request):
    writer = csv.writer(Echo())

    def rows():
        yield writer.writerow(["id", "amount"])
        for sale in Sale.objects.values_list("id", "amount").iterator(chunk_size=2000):
            yield writer.writerow(sale)

    return StreamingHttpResponse(rows(), content_type="text/csv")
```
**Simple — wrong** — violates: "reject synchronous export views that materialize payloads"
```python
import csv
from django.http import HttpResponse
from django.db import models


class Sale(models.Model):
    amount = models.DecimalField(max_digits=12, decimal_places=2)


def export_sales(request):
    response = HttpResponse(content_type="text/csv")
    writer = csv.writer(response)
    writer.writerow(["id", "amount"])
    for sale in Sale.objects.values_list("id", "amount"):
        writer.writerow(sale)
    return response
```
Why it fails: buffering the full CSV into an `HttpResponse` body materializes the entire export in worker memory before the first byte ships. Fix: stream with `StreamingHttpResponse` + a generator over `.iterator(chunk_size=2000)`, or offload to Celery.

**Complex — right**
```python
from celery import shared_task
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.throttling import ScopedRateThrottle
from django.db import models


class ReportRun(models.Model):
    requested_by = models.ForeignKey("User", on_delete=models.CASCADE, related_name="report_runs")
    status = models.CharField(max_length=16, default="pending")
    download_url = models.URLField(blank=True)


@shared_task
def build_report(report_run_id):
    run = ReportRun.objects.get(pk=report_run_id)
    run.status = "ready"
    run.download_url = f"https://storage.example/reports/{report_run_id}.xlsx"
    run.save(update_fields=["status", "download_url"])


class ReportExport(APIView):
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "exports"

    def post(self, request):
        run = ReportRun.objects.create(requested_by=request.user)
        build_report.delay(run.pk)
        return Response({"report_run_id": run.pk, "status": run.status}, status=202)
```
**Complex — wrong**
```python
from io import BytesIO
from openpyxl import Workbook
from rest_framework.views import APIView
from django.http import HttpResponse
from django.db import models


class ReportRow(models.Model):
    label = models.CharField(max_length=120)
    value = models.DecimalField(max_digits=12, decimal_places=2)


class ReportExport(APIView):
    def get(self, request):
        workbook = Workbook()
        sheet = workbook.active
        for row in ReportRow.objects.values_list("label", "value"):
            sheet.append(row)
        buffer = BytesIO()
        workbook.save(buffer)
        return HttpResponse(
            buffer.getvalue(),
            content_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        )
```
Why it fails: xlsx cannot be streamed (the zip container is finalized at the end), so the whole workbook builds synchronously in memory over a user-data-proportional row count, blocking a worker past the LB idle timeout. Fix: move the xlsx build to a Celery task that writes to object storage and return 202 + a task id for the client to poll.

### §8 — SimpleRateThrottle caches to caches['default']; if LocMemCache rates multiply by process count
**Simple — right**
```python
# settings.py
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        "LOCATION": "redis://cache:6379/1",
    },
}
```
**Simple — wrong** — violates: "Require a shared network cache (Redis/Memcached) as caches['default']"
```python
# settings.py
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.locmem.LocMemCache",
    },
}
```
Why it fails: `SimpleRateThrottle` writes counters to `caches['default']`; `LocMemCache` is per-process, so every declared rate is multiplied by the worker/process count (and `DummyCache` disables throttling silently). Fix: point `caches['default']` at a shared network cache (Redis/Memcached).

**Complex — right**
```python
# settings.py
CACHES = {
    "default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"},
    "throttle": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        "LOCATION": "redis://cache:6379/2",
    },
}
```
```python
# throttling.py
from django.core.cache import caches
from rest_framework.throttling import SimpleRateThrottle


class SharedCacheThrottle(SimpleRateThrottle):
    cache = caches["throttle"]
    scope = "uploads"

    def get_cache_key(self, request, view):
        if not request.user.is_authenticated:
            return None
        return self.cache_format % {"scope": self.scope, "ident": request.user.pk}
```
**Complex — wrong**
```python
# settings.py
CACHES = {
    "default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"},
    "throttle": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        "LOCATION": "redis://cache:6379/2",
    },
}
```
```python
# throttling.py
from rest_framework.throttling import SimpleRateThrottle


class UploadThrottle(SimpleRateThrottle):
    scope = "uploads"

    def get_cache_key(self, request, view):
        if not request.user.is_authenticated:
            return None
        return self.cache_format % {"scope": self.scope, "ident": request.user.pk}
```
Why it fails: a Redis `throttle` alias exists but the throttle never binds to it, so it defaults to `caches['default']` (`LocMemCache`) — counters stay per-process and the effective rate multiplies by process count. Fix: set `cache = caches["throttle"]` on the throttle subclass so counters land in the shared cache.

### §9 — Missing rate = no throttle: every throttle class's scope key MUST exist in DEFAULT_THROTTLE_RATES
**Simple — right**
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_CLASSES": ["rest_framework.throttling.ScopedRateThrottle"],
    "DEFAULT_THROTTLE_RATES": {"uploads": "20/hour"},
}
```
**Simple — wrong** — violates: "Every throttle class's scope key MUST exist in DEFAULT_THROTTLE_RATES"
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_CLASSES": ["rest_framework.throttling.ScopedRateThrottle"],
    "DEFAULT_THROTTLE_RATES": {},
}
```
Why it fails: `SimpleRateThrottle.allow_request` returns `True` when `self.rate is None`; a scope absent from `DEFAULT_THROTTLE_RATES` resolves to `None`, so the throttle is a silent no-op. Fix: register the scope key with a rate string in `DEFAULT_THROTTLE_RATES`.

**Complex — right**
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.throttling import ScopedRateThrottle


REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"password_reset": "5/hour"},
}


class PasswordResetView(APIView):
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "password_reset"

    def post(self, request):
        return Response({"detail": "reset email sent"})
```
**Complex — wrong**
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.throttling import ScopedRateThrottle


REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"login": "5/hour"},
}


class PasswordResetView(APIView):
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "password_reset"

    def post(self, request):
        return Response({"detail": "reset email sent"})
```
Why it fails: the view declares `throttle_scope = "password_reset"` but only `login` is registered, so `password_reset` resolves to `None` and this expensive endpoint has no limit. Fix: add `"password_reset"` to `DEFAULT_THROTTLE_RATES` with a concrete rate.

### §10 — Rate-string parsing uses ONLY first character of period: '100/month' parses as 100/MINUTE
**Simple — right**
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"anon": "100/day"},
}
```
**Simple — wrong** — violates: "'100/month' parses as 100/MINUTE (m)"
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"anon": "100/month"},
}
```
Why it fails: DRF's `parse_rate` reads only the first character of the period, so `"100/month"` is interpreted as 100 per MINUTE — far tighter than intended. Fix: use an `s`/`m`/`h`/`d`-prefixed period (`"100/day"`).

**Complex — right**
```python
from rest_framework.throttling import SimpleRateThrottle


REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"report_generation": "50/day"},
}


class ReportGenerationThrottle(SimpleRateThrottle):
    scope = "report_generation"

    def get_cache_key(self, request, view):
        if not request.user.is_authenticated:
            return None
        return self.cache_format % {"scope": self.scope, "ident": request.user.pk}
```
**Complex — wrong**
```python
from rest_framework.throttling import SimpleRateThrottle


REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"report_generation": "50/week"},
}


class ReportGenerationThrottle(SimpleRateThrottle):
    scope = "report_generation"

    def get_cache_key(self, request, view):
        if not request.user.is_authenticated:
            return None
        return self.cache_format % {"scope": self.scope, "ident": request.user.pk}
```
Why it fails: `parse_rate` looks up `{'s':1,'m':60,'h':3600,'d':86400}[period[0]]` with no fallback, and `"50/week"` has `period[0]='w'`, so the lookup raises `KeyError` on the first request and surfaces as a 500 rather than applying any rate. Fix: express the window in the supported `s`/`m`/`h`/`d` units (`"50/day"`).

### §11 — NUM_PROXIES defaults None — full XFF string is ident; attacker gets fresh bucket per request
**Simple — right**
```python
# settings.py
REST_FRAMEWORK = {
    "NUM_PROXIES": 1,
    "DEFAULT_THROTTLE_RATES": {"anon": "60/minute"},
}
```
**Simple — wrong** — violates: "NUM_PROXIES defaults to None — the full client-supplied X-Forwarded-For string is the ident"
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"anon": "60/minute"},
}
```
Why it fails: with `NUM_PROXIES` unset (`None`), DRF uses the entire client-supplied `X-Forwarded-For` string as the throttle ident, so an attacker rotates a random XFF per request and gets a fresh bucket every time. Fix: set `NUM_PROXIES` to the exact count of trusted proxies.

**Complex — right**
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.throttling import AnonRateThrottle


REST_FRAMEWORK = {
    "NUM_PROXIES": 2,
    "DEFAULT_THROTTLE_RATES": {"anon": "30/minute"},
}


class PublicSearchView(APIView):
    throttle_classes = [AnonRateThrottle]

    def get(self, request):
        return Response({"results": []})
```
**Complex — wrong**
```python
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.throttling import AnonRateThrottle


REST_FRAMEWORK = {
    "DEFAULT_THROTTLE_RATES": {"anon": "30/minute"},
}


class PublicSearchView(APIView):
    throttle_classes = [AnonRateThrottle]

    def get(self, request):
        return Response({"results": []})
```
Why it fails: behind two proxies with `NUM_PROXIES` unset, the anon throttle keys on the full forwarded chain; an attacker forges `X-Forwarded-For` and mints unlimited buckets, bypassing the 30/minute cap entirely. Fix: set `NUM_PROXIES` to the exact number of trusted proxies (or rewrite XFF at the edge).

### §12 — Edge rate limiting MUST exist for every publicly reachable expensive endpoint
**Simple — right**
```nginx
limit_req_zone $binary_remote_addr zone=api:10m rate=10r/s;

location /api/reports/ {
    limit_req zone=api burst=20 nodelay;
    proxy_pass http://django_upstream;
}
```
**Simple — wrong** — violates: "Edge rate limiting MUST exist for every publicly reachable expensive endpoint"
```nginx
location /api/reports/ {
    proxy_pass http://django_upstream;
}
```
Why it fails: without an edge limiter, every request runs a full Django request cycle before the DRF throttle can emit its 429, so the app still pays the cost of the flood. Fix: add `limit_req_zone`/`limit_req` (or an ALB/WAF rule) in front of the expensive path.

**Complex — right**
```nginx
limit_req_zone $realip_remote_addr zone=exports:10m rate=2r/s;

server {
    set_real_ip_from 10.0.0.0/8;
    real_ip_header X-Forwarded-For;
    real_ip_recursive on;

    location /api/exports/ {
        limit_req zone=exports burst=5 nodelay;
        proxy_pass http://django_upstream;
    }
}
```
**Complex — wrong**
```nginx
limit_req_zone $binary_remote_addr zone=exports:10m rate=2r/s;

server {
    location /api/exports/ {
        limit_req zone=exports burst=5 nodelay;
        proxy_pass http://django_upstream;
    }
}
```
Why it fails: behind a CDN/ALB, `$binary_remote_addr` is the load balancer's IP, so the limiter keys on one address and throttles every client collectively instead of per client. Fix: configure the `real_ip` module from the LB CIDR and key the zone on `$realip_remote_addr`.

### §13 — DEBUG=True is memory leak by design — Django records every query in connection.queries
**Simple — right**
```python
# settings.py
import os

DEBUG = os.environ.get("DJANGO_DEBUG", "false").lower() == "true"
```
**Simple — wrong** — violates: "Must be False in production AND in Celery workers/management commands"
```python
# settings.py
DEBUG = True
```
Why it fails: while `DEBUG` is on, Django appends every executed query to `connection.queries`, which grows without bound in a long-lived process — a memory leak by design. Fix: drive `DEBUG` from the environment and keep it `False` in production and worker settings.

**Complex — right**
```python
from django.core.management.base import BaseCommand
from django.db import reset_queries
from django.db import models


class Shipment(models.Model):
    status = models.CharField(max_length=32)
    updated_at = models.DateTimeField(auto_now=True)


class Command(BaseCommand):
    def handle(self, *args, **options):
        pks = Shipment.objects.filter(status="queued").values_list("pk", flat=True)
        for pk in pks.iterator(chunk_size=1000):
            Shipment.objects.filter(pk=pk).update(status="dispatched")
            reset_queries()
```
**Complex — wrong**
```python
from django.core.management.base import BaseCommand
from django.db import models


class Shipment(models.Model):
    status = models.CharField(max_length=32)
    updated_at = models.DateTimeField(auto_now=True)


class Command(BaseCommand):
    def handle(self, *args, **options):
        qs = Shipment.objects.filter(status="queued")
        for shipment in qs:
            shipment.status = "dispatched"
            shipment.save(update_fields=["status"])
```
Why it fails: a long-running management command executed with `DEBUG=True` accumulates every query in `connection.queries` for the life of the process, and this loop never calls `reset_queries()`, so memory climbs with each iteration. Fix: run workers/commands with `DEBUG=False`, and if `DEBUG` is required call `django.db.reset_queries()` periodically inside the loop.
