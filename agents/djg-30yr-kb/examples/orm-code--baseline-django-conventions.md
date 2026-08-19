# djg-30yr examples — orm-code.md § Baseline Django conventions
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Leverage built-in features over custom: CBVs, model validation
**Simple — right**
```python
from django.views.generic import ListView
from django.core.paginator import Paginator  # noqa: F401  built-in pagination is available

from catalog.models import Product


class ProductListView(ListView):
    model = Product
    paginate_by = 25
```
**Simple — wrong** — violates: "reach for Django's included tools ... before writing custom implementations"
```python
from django.http import JsonResponse

from catalog.models import Product


def product_list(request):
    page = int(request.GET.get("page", 1))
    size = 25
    start = (page - 1) * size
    rows = list(Product.objects.all())
    window = rows[start : start + size]
    return JsonResponse({"results": [p.name for p in window]})
```
Why it fails: it materializes the whole table in Python and hand-rolls slicing that `Paginator`/`ListView.paginate_by` already do with a bounded SQL `LIMIT/OFFSET`. Fix: use `ListView.paginate_by` (or `Paginator`) instead of manual slicing.

**Complex — right**
```python
from django.contrib.auth.decorators import login_required
from django.utils.decorators import method_decorator
from django.views.generic.edit import CreateView

from billing.models import Invoice


@method_decorator(login_required, name="dispatch")
class InvoiceCreateView(CreateView):
    model = Invoice
    fields = ["customer", "amount", "due_date"]
    success_url = "/billing/invoices/"

    def form_valid(self, form):
        form.instance.created_by = self.request.user
        return super().form_valid(form)
```
**Complex — wrong**
```python
from django.http import HttpResponseRedirect
from django.views import View

from billing.models import Invoice


class InvoiceCreateView(View):
    def post(self, request):
        obj = Invoice(
            customer_id=request.POST["customer"],
            amount=request.POST["amount"],
            due_date=request.POST["due_date"],
            created_by=request.user,
        )
        obj.save()
        return HttpResponseRedirect("/billing/invoices/")
```
Why it fails: it reimplements the create/validate/redirect lifecycle that `CreateView` + a `ModelForm` already provide, and skips field cleaning entirely (raw `request.POST` values saved unvalidated). Fix: subclass `CreateView` with `fields`/`form_class` and let the built-in form lifecycle validate and save.

### §2 — PEP 8 and readability: imports at file top
**Simple — right**
```python
from django.db import models


class Account(models.Model):
    balance = models.DecimalField(max_digits=12, decimal_places=2)

    def apply_fee(self, amount):
        self.balance -= amount
        return self.balance
```
**Simple — wrong** — violates: "Imports at file top."
```python
from django.db import models


class Account(models.Model):
    balance = models.DecimalField(max_digits=12, decimal_places=2)

    def to_money(self):
        from decimal import Decimal

        return Decimal(self.balance)
```
Why it fails: the `from decimal import Decimal` sits inside a method instead of at module top, hiding the dependency from a reader scanning the header block. (Python caches the module in `sys.modules`, so the module body executes once; the cost is a style/readability one, not a per-call performance one.) Fix: move `from decimal import Decimal` to the top of the file.

**Complex — right**
```python
from decimal import Decimal

from django.db import models
from django.db.models import F


class Wallet(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="wallets")
    balance = models.DecimalField(max_digits=14, decimal_places=2, default=Decimal("0"))

    def credit(self, amount):
        Wallet.objects.filter(pk=self.pk).update(balance=F("balance") + amount)
```
**Complex — wrong**
```python
from django.db import models


class Wallet(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="wallets")

    def credit(self, amount):
        from decimal import Decimal
        from django.db.models import F

        _ = Decimal(amount)
        Wallet.objects.filter(pk=self.pk).update(balance=F("balance") + amount)
```
Why it fails: `Decimal` and `F` are imported inside `credit`, so the module's real dependency surface is invisible at the top and a reader misses them in the header block. Fix: hoist both imports to the module header block.

### §3 — Descriptive lowercase_with_underscores naming: boolean fields named as predicates
**Simple — right**
```python
from django.db import models


class Subscriber(models.Model):
    email_address = models.EmailField()
    is_active = models.BooleanField(default=True)
    has_verified_email = models.BooleanField(default=False)
```
**Simple — wrong** — violates: "Boolean fields are named as predicates (`is_active`, `has_permission`)"
```python
from django.db import models


class Subscriber(models.Model):
    emailAddr = models.EmailField()
    active = models.BooleanField(default=True)
    verified = models.BooleanField(default=False)
```
Why it fails: `emailAddr` uses camelCase + a non-obvious abbreviation, and `active`/`verified` are bare adjectives rather than `is_`/`has_` predicates, so filters read ambiguously (`filter(active=True)` vs `filter(is_active=True)`). Fix: rename to `email_address`, `is_active`, `has_verified_email`.

**Complex — right**
```python
from django.db import models


class Shipment(models.Model):
    tracking_number = models.CharField(max_length=64)
    is_delivered = models.BooleanField(default=False)
    requires_signature = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.CheckConstraint(
                check=models.Q(is_delivered=False) | models.Q(tracking_number__gt=""),
                name="delivered_shipments_have_tracking_number",
            )
        ]
```
**Complex — wrong**
```python
from django.db import models


class Shipment(models.Model):
    trkNo = models.CharField(max_length=64)
    delivered = models.BooleanField(default=False)
    sig = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.CheckConstraint(
                check=models.Q(delivered=False) | models.Q(trkNo__gt=""),
                name="c1",
            )
        ]
```
Why it fails: `trkNo`/`sig` are opaque abbreviations, `delivered`/`sig` are not predicate-named booleans, and the constraint name `c1` is undescriptive — every downstream `filter()` and migration reads unclearly. Fix: use `tracking_number`, `is_delivered`, `requires_signature`, and a descriptive constraint name.

### §4 — Modular project structure via Django apps: cross-app through service layers
**Simple — right**
```python
# notifications/services.py
from notifications.models import Notification


def notify_user(user, message):
    return Notification.objects.create(user=user, message=message)
```
**Simple — wrong** — violates: "Cross-app dependencies go through explicit service layers, not direct model imports across apps"
```python
# billing/views.py
from notifications.models import Notification


def charge(request):
    Notification.objects.create(user=request.user, message="charged")
    return None
```
Why it fails: the `billing` view reaches directly into `notifications`' model, coupling the two apps' internals so a schema change in `Notification` breaks `billing`. Fix: call a `notifications.services.notify_user(...)` service function instead of importing the model across apps.

**Complex — right**
```python
# billing/services.py
from django.db import transaction

from billing.models import Invoice
from notifications import services as notification_services


def issue_invoice(customer, amount):
    with transaction.atomic():
        invoice = Invoice.objects.create(customer=customer, amount=amount)
        transaction.on_commit(
            lambda: notification_services.notify_user(customer.user, f"Invoice {invoice.pk} issued")
        )
    return invoice
```
**Complex — wrong**
```python
# billing/services.py
from django.db import transaction

from billing.models import Invoice
from notifications.models import Notification
from notifications.tasks import send_email_for_notification


def issue_invoice(customer, amount):
    with transaction.atomic():
        invoice = Invoice.objects.create(customer=customer, amount=amount)
        note = Notification.objects.create(user=customer.user, message=f"Invoice {invoice.pk}")
        send_email_for_notification(note.pk)
    return invoice
```
Why it fails: `billing` imports `notifications`' model AND its task module directly, so it owns the shape of a `Notification` row and the delivery mechanism of another app. Fix: depend only on `notifications.services` and let that app own its models and tasks.

### §5 — Class-based views for complex logic; function-based for simple tasks
**Simple — right**
```python
from rest_framework import viewsets

from catalog.models import Product
from catalog.serializers import ProductSerializer


class ProductViewSet(viewsets.ModelViewSet):
    queryset = Product.objects.all()
    serializer_class = ProductSerializer
```
**Simple — wrong** — violates: "CBVs for full CRUD with mixins, permission composition, and DRF ViewSets"
```python
from rest_framework.decorators import api_view
from rest_framework.response import Response

from catalog.models import Product
from catalog.serializers import ProductSerializer


@api_view(["GET", "POST", "PUT", "DELETE"])
def product_crud(request, pk=None):
    if request.method == "GET":
        return Response(ProductSerializer(Product.objects.all(), many=True).data)
    return Response(status=204)
```
Why it fails: full CRUD is hand-branched in one `@api_view` function, which also bypasses the global `pagination_class` and re-implements routing that `ModelViewSet` + a router give for free. Fix: use a `ModelViewSet` for the CRUD resource.

**Complex — right**
```python
from rest_framework import viewsets
from rest_framework.permissions import IsAuthenticated

from billing.models import Invoice
from billing.permissions import IsInvoiceOwner
from billing.serializers import InvoiceSerializer


class InvoiceViewSet(viewsets.ModelViewSet):
    serializer_class = InvoiceSerializer
    permission_classes = [IsAuthenticated, IsInvoiceOwner]

    def get_queryset(self):
        return Invoice.objects.filter(customer__user=self.request.user)
```
**Complex — wrong**
```python
from rest_framework.decorators import api_view, permission_classes
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response

from billing.models import Invoice
from billing.serializers import InvoiceSerializer


@api_view(["GET", "POST"])
@permission_classes([IsAuthenticated])
def invoice_view(request):
    if request.method == "POST":
        serializer = InvoiceSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        serializer.save(customer=request.user.customer)
        return Response(serializer.data, status=201)
    qs = Invoice.objects.filter(customer__user=request.user)
    return Response(InvoiceSerializer(qs, many=True).data)
```
Why it fails: the queryset filter, permission gate, and method dispatch are all inlined into a function view that DRF's `ModelViewSet` composes declaratively (`get_queryset` + `permission_classes` + router), and the GET branch serializes an unpaginated queryset with no view-level `permission_classes`. Fix: move the resource to a `ModelViewSet` with `permission_classes` and `get_queryset`.

### §6 — ORM over raw SQL unless necessary: raw SQL requires EXPLAIN
**Simple — right**
```python
from catalog.models import Product


def active_named(name):
    return Product.objects.filter(is_active=True, name=name)
```
**Simple — wrong** — violates: "never interpolate user input"
```python
from django.db import connection


def active_named(name):
    with connection.cursor() as cursor:
        cursor.execute(f"SELECT id FROM catalog_product WHERE name = '{name}'")
        return cursor.fetchall()
```
Why it fails: user input `name` is interpolated straight into the SQL string (injection), and raw SQL is used for a query the ORM expresses natively with no measured performance justification. Fix: use `Product.objects.filter(name=name)` (or parameterize with `%s` if raw SQL is truly justified).

**Complex — right**
```python
from django.db.models import Count

from analytics.models import Event


def events_per_category():
    return (
        Event.objects.values("category")
        .annotate(total=Count("id"))
        .order_by("category")
    )
```
**Complex — wrong**
```python
from django.db import connection


def events_per_category(category):
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT category, COUNT(*) FROM analytics_event "
            "WHERE category = '%s' GROUP BY category" % category
        )
        return cursor.fetchall()
```
Why it fails: a plain GROUP BY the ORM handles is written as raw SQL with `%`-formatted user input (injection) and no `EXPLAIN` evidence that the ORM query is worse. Fix: express it with `.values().annotate(Count(...))`; if raw SQL is required, pass `category` as a `%s` parameter.

### §7 — Built-in authentication and user management
**Simple — right**
```python
from rest_framework.permissions import IsAuthenticated
from rest_framework.views import APIView
from rest_framework.response import Response


class MeView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        return Response({"username": request.user.get_username()})
```
**Simple — wrong** — violates: "Do not write custom session/token logic when DRF's ... suffice"
```python
import hashlib

from rest_framework.views import APIView
from rest_framework.response import Response


class MeView(APIView):
    def get(self, request):
        token = request.headers.get("X-Token", "")
        if hashlib.sha256(token.encode()).hexdigest() != request.GET.get("h"):
            return Response(status=401)
        return Response({"ok": True})
```
Why it fails: it hand-rolls a token check (client-supplied hash compared to a client-supplied header) instead of using DRF authentication + `IsAuthenticated`, and the comparison is trivially forgeable. Fix: configure a DRF auth class and gate with `permission_classes = [IsAuthenticated]`.

**Complex — right**
```python
from rest_framework.authentication import TokenAuthentication
from rest_framework.permissions import IsAuthenticated
from rest_framework.viewsets import ModelViewSet

from billing.models import Invoice
from billing.serializers import InvoiceSerializer


class InvoiceViewSet(ModelViewSet):
    authentication_classes = [TokenAuthentication]
    permission_classes = [IsAuthenticated]
    serializer_class = InvoiceSerializer

    def get_queryset(self):
        return Invoice.objects.filter(customer__user=self.request.user)
```
**Complex — wrong**
```python
from django.core.cache import cache
from rest_framework.viewsets import ModelViewSet

from billing.models import Invoice
from billing.serializers import InvoiceSerializer


class InvoiceViewSet(ModelViewSet):
    serializer_class = InvoiceSerializer

    def get_queryset(self):
        token = self.request.headers.get("X-Session")
        user_id = cache.get(f"session:{token}")
        return Invoice.objects.filter(customer__user_id=user_id)
```
Why it fails: a bespoke cache-keyed session lookup replaces `django.contrib.auth`/DRF auth, with no expiry, rotation, or `request.user` integration, and permission enforcement drops out entirely. Fix: use a DRF `authentication_classes` + `IsAuthenticated` and read `request.user`.

### §8 — Form and ModelForm classes for validation
**Simple — right**
```python
from django import forms

from catalog.models import Product


class ProductForm(forms.ModelForm):
    class Meta:
        model = Product
        fields = ["name", "price"]
```
**Simple — wrong** — violates: "never by manually parsing `request.POST`/`request.data` in view bodies"
```python
from django.http import JsonResponse

from catalog.models import Product


def create_product(request):
    name = request.POST["name"]
    price = float(request.POST["price"])
    Product.objects.create(name=name, price=price)
    return JsonResponse({"ok": True})
```
Why it fails: `request.POST` is parsed by hand with no cleaning — a missing `name` raises `KeyError` (500), and `float()` on bad input raises `ValueError`, so no field is validated. Fix: bind a `ProductForm(request.POST)` and call `is_valid()`.

**Complex — right**
```python
from django import forms

from billing.models import Invoice


class InvoiceForm(forms.ModelForm):
    class Meta:
        model = Invoice
        fields = ["customer", "amount", "due_date"]

    def clean_amount(self):
        amount = self.cleaned_data["amount"]
        if amount <= 0:
            raise forms.ValidationError("amount must be positive")
        return amount
```
**Complex — wrong**
```python
from django.http import JsonResponse

from billing.models import Invoice


def create_invoice(request):
    amount = float(request.POST.get("amount", 0))
    if amount <= 0:
        return JsonResponse({"error": "bad amount"}, status=400)
    Invoice.objects.create(
        customer_id=request.POST["customer"],
        amount=amount,
        due_date=request.POST["due_date"],
    )
    return JsonResponse({"ok": True})
```
Why it fails: validation logic (`amount <= 0`) is scattered in the view while `customer` and `due_date` are inserted straight from `request.POST` with no cleaning or type coercion. Fix: put the rules in a `ModelForm.clean_*` and drive the view off `form.is_valid()`.

### §9 — MVT pattern strictly: views coordinate only
**Simple — right**
```python
from django.db import models


class Order(models.Model):
    subtotal = models.DecimalField(max_digits=12, decimal_places=2)
    tax_rate = models.DecimalField(max_digits=4, decimal_places=3)

    @property
    def total(self):
        return self.subtotal * (1 + self.tax_rate)
```
**Simple — wrong** — violates: "logic in models (data + domain rules) and services (business workflows); views coordinate only"
```python
from django.http import JsonResponse

from orders.models import Order


def order_total(request, pk):
    order = Order.objects.get(pk=pk)
    total = order.subtotal * (1 + order.tax_rate)
    return JsonResponse({"total": str(total)})
```
Why it fails: the domain rule "total = subtotal × (1 + tax_rate)" lives in the view, so every caller must re-derive it and it cannot be reused or unit-tested off the model. Fix: move the calculation to an `Order.total` property (or a service) and have the view read it.

**Complex — right**
```python
# orders/services.py
from django.db import transaction

from orders.models import Order


def finalize_order(order):
    with transaction.atomic():
        order.status = Order.Status.FINALIZED
        order.total_amount = order.subtotal * (1 + order.tax_rate)
        order.save(update_fields=["status", "total_amount"])
    return order


# orders/views.py
from django.http import JsonResponse

from orders.models import Order
from orders.services import finalize_order


def finalize_view(request, pk):
    order = finalize_order(Order.objects.get(pk=pk))
    return JsonResponse({"status": order.status, "total": str(order.total_amount)})
```
**Complex — wrong**
```python
from django.db import transaction
from django.http import JsonResponse

from orders.models import Order


def finalize_view(request, pk):
    order = Order.objects.get(pk=pk)
    with transaction.atomic():
        order.status = Order.Status.FINALIZED
        order.total_amount = order.subtotal * (1 + order.tax_rate)
        if order.customer.is_vip:
            order.total_amount *= Order.VIP_DISCOUNT
        order.save(update_fields=["status", "total_amount"])
    return JsonResponse({"status": order.status})
```
Why it fails: the finalize workflow (status transition, total math, VIP discount, transaction) is inlined in the view, so it cannot be called from Celery/admin and every entry point must copy it. Fix: extract a `finalize_order` service and let the view coordinate only.

### §10 — Middleware judiciously: reject middleware that issues DB queries
**Simple — right**
```python
class RequestIdMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        request.request_id = request.headers.get("X-Request-Id", "-")
        return self.get_response(request)
```
**Simple — wrong** — violates: "reject middleware that issues database queries unless there is no view-level alternative"
```python
from audit.models import AccessLog


class AccessLogMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        AccessLog.objects.create(path=request.path)
        return self.get_response(request)
```
Why it fails: an `INSERT` runs on EVERY request inside middleware, adding a database round-trip to every route including static and health checks. Fix: log access in the specific views that need it, or route it through `transaction.on_commit`/async — not global middleware.

**Complex — right**
```python
from django.utils.functional import SimpleLazyObject


def get_tenant(request):
    return request.headers.get("X-Tenant", "default")


class TenantMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        request.tenant = SimpleLazyObject(lambda: get_tenant(request))
        return self.get_response(request)
```
**Complex — wrong**
```python
from tenants.models import Tenant


class TenantMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        slug = request.headers.get("X-Tenant", "default")
        request.tenant = Tenant.objects.get(slug=slug)
        return self.get_response(request)
```
Why it fails: `Tenant.objects.get(...)` fires a SELECT on every request in middleware even for views that never read `request.tenant`. Fix: attach a `SimpleLazyObject` so the query runs only when a view actually accesses `request.tenant`.

### §11 — View-level error handling: catch expected exceptions
**Simple — right**
```python
from django.http import Http404, JsonResponse

from catalog.models import Product


def product_detail(request, pk):
    try:
        product = Product.objects.get(pk=pk)
    except Product.DoesNotExist as exc:
        raise Http404 from exc
    return JsonResponse({"name": product.name})
```
**Simple — wrong** — violates: "catch expected exceptions at the view boundary and return appropriate HTTP status codes"
```python
from django.http import JsonResponse

from catalog.models import Product


def product_detail(request, pk):
    product = Product.objects.get(pk=pk)
    return JsonResponse({"name": product.name})
```
Why it fails: a missing row raises `Product.DoesNotExist`, which is uncaught and reaches Django's 500 handler, so a not-found becomes a server error instead of a 404. Fix: catch `DoesNotExist` at the view and raise `Http404` (or use `get_object_or_404`).

**Complex — right**
```python
import logging

from django.http import JsonResponse
from rest_framework.views import APIView
from rest_framework.response import Response

from payments.services import charge_customer, PaymentDeclined

logger = logging.getLogger(__name__)


class ChargeView(APIView):
    def post(self, request):
        try:
            receipt = charge_customer(request.user, request.data["amount"])
        except PaymentDeclined as exc:
            logger.info("charge declined for user %s: %s", request.user.pk, exc)
            return Response({"error": "declined"}, status=402)
        return Response({"receipt": receipt.pk}, status=201)
```
**Complex — wrong**
```python
from rest_framework.views import APIView
from rest_framework.response import Response

from payments.services import charge_customer


class ChargeView(APIView):
    def post(self, request):
        receipt = charge_customer(request.user, request.data["amount"])
        return Response({"receipt": receipt.pk}, status=201)
```
Why it fails: the expected, recoverable `PaymentDeclined` is not caught at the view boundary, so a declined card surfaces as an unhandled 500 rather than a 402. Fix: catch the specific business exception in the view and map it to the correct HTTP status.

### §12 — Django validation framework: call full_clean()/validate() before saving
**Simple — right**
```python
from catalog.models import Product


def create_product(name, price):
    product = Product(name=name, price=price)
    product.full_clean()
    product.save()
    return product
```
**Simple — wrong** — violates: "call `full_clean()` / `validate()` before saving models programmatically"
```python
from catalog.models import Product


def create_product(name, price):
    product = Product(name=name, price=price)
    product.save()
    return product
```
Why it fails: `Model.save()` does not run field/`clean()` validation, so an over-length `name` or invalid `price` is only caught by the DB constraint (or not at all), surfacing as a 500 `IntegrityError` instead of a clean validation error. Fix: call `product.full_clean()` before `save()`.

**Complex — right**
```python
from django.core.exceptions import ValidationError
from django.http import JsonResponse

from billing.models import Invoice


def create_invoice(request):
    invoice = Invoice(
        customer_id=request.POST.get("customer"),
        amount=request.POST.get("amount"),
    )
    try:
        invoice.full_clean()
    except ValidationError as exc:
        return JsonResponse({"errors": exc.message_dict}, status=400)
    invoice.save()
    return JsonResponse({"id": invoice.pk}, status=201)
```
**Complex — wrong**
```python
from django.db import IntegrityError
from django.http import JsonResponse

from billing.models import Invoice


def create_invoice(request):
    invoice = Invoice(
        customer_id=request.POST.get("customer"),
        amount=request.POST.get("amount"),
    )
    try:
        invoice.save()
    except IntegrityError:
        return JsonResponse({"error": "bad data"}, status=500)
    return JsonResponse({"id": invoice.pk}, status=201)
```
Why it fails: it relies on the database constraint to reject bad data and reports the failure as a 500, instead of running `full_clean()` and returning a field-level 400. Fix: call `full_clean()` and convert `ValidationError` to a 400.

### §13 — try-except for business-logic exceptions: catch specific types
**Simple — right**
```python
def parse_amount(raw):
    try:
        return int(raw)
    except (TypeError, ValueError):
        return 0
```
**Simple — wrong** — violates: "catch specific exception types (never bare `except:`)"
```python
def parse_amount(raw):
    try:
        return int(raw)
    except:  # noqa: E722
        return 0
```
Why it fails: the bare `except:` also swallows `KeyboardInterrupt`, `SystemExit`, and unrelated bugs, masking failures that should propagate. Fix: catch the expected `(TypeError, ValueError)` explicitly.

**Complex — right**
```python
import logging

from django.http import JsonResponse

from integrations.client import fetch_quote, UpstreamError

logger = logging.getLogger(__name__)


def quote_view(request):
    try:
        quote = fetch_quote(request.GET["symbol"])
    except (KeyError, ValueError):
        return JsonResponse({"error": "invalid symbol"}, status=400)
    except UpstreamError:
        logger.exception("quote provider failed")
        return JsonResponse({"error": "unavailable"}, status=503)
    return JsonResponse({"quote": quote})
```
**Complex — wrong**
```python
import logging

from django.http import JsonResponse

from integrations.client import fetch_quote

logger = logging.getLogger(__name__)


def quote_view(request):
    try:
        quote = fetch_quote(request.GET["symbol"])
    except Exception:
        logger.error("something went wrong")
        return JsonResponse({"error": "unavailable"}, status=503)
    return JsonResponse({"quote": quote})
```
Why it fails: `except Exception` collapses a bad-input error (should be 400) and an upstream outage (should be 503) into one branch, and hides programming bugs behind a generic 503. Fix: catch each expected type separately and map it to the right status.

### §14 — Custom 404/500 pages: 500 handler must not itself raise
**Simple — right**
```python
# project/urls.py
from django.urls import path

urlpatterns = []

handler404 = "project.views.not_found"
handler500 = "project.views.server_error"
```
**Simple — wrong** — violates: "the 500 handler must not itself raise (no DB access in the 500 template if the failure was a DB error)"
```python
# project/views.py
from django.shortcuts import render

from analytics.models import ErrorHit


def server_error(request):
    ErrorHit.objects.create(path=request.path)
    return render(request, "500.html", status=500)
```
Why it fails: the 500 handler runs a DB write; if the original 500 was itself a database failure, this `create()` raises inside error handling and the user gets no response at all. Fix: keep the 500 handler DB-free — render a static template only.

**Complex — right**
```python
# project/views.py
from django.http import HttpResponse
from django.template import loader


def server_error(request):
    template = loader.get_template("500.html")
    return HttpResponse(template.render({}, request), status=500)


def not_found(request, exception):
    template = loader.get_template("404.html")
    return HttpResponse(template.render({"path": request.path}, request), status=404)
```
**Complex — wrong**
```python
# project/views.py
from django.http import HttpResponse
from django.template import loader

from accounts.models import UserProfile


def server_error(request):
    profile = UserProfile.objects.get(user=request.user)  # DB access in 500 handler
    template = loader.get_template("500.html")
    return HttpResponse(template.render({"theme": profile.theme}, request), status=500)
```
Why it fails: fetching `UserProfile` inside `handler500` issues a query during error handling; when the outage is the database, this second query raises and the error page never renders. Fix: render the 500 template with no ORM/DB access.

### §15 — Signals for decoupled error handling: not for same-app logic
**Simple — right**
```python
# orders/services.py
from orders.models import Order


def place_order(customer, items):
    order = Order.objects.create(customer=customer)
    order.recalculate_total(items)
    return order
```
**Simple — wrong** — violates: "For same-app logic, call functions directly"
```python
# orders/signals.py
from django.db.models.signals import post_save
from django.dispatch import receiver

from orders.models import Order


@receiver(post_save, sender=Order)
def recalc_total(sender, instance, created, **kwargs):
    if created:
        instance.recalculate_total(instance.item_set.all())
```
Why it fails: same-app order logic is wired through a `post_save` signal instead of a direct call, hiding control flow and running invisibly on every `Order` save (including tests and bulk-adjacent paths). Fix: call `order.recalculate_total(...)` directly from the service that created it.

**Complex — right**
```python
# search/signals.py  (cross-app: search reacts to catalog, which it does not own)
from django.db.models.signals import post_save
from django.dispatch import receiver

from catalog.models import Product
from search.services import reindex_product


@receiver(post_save, sender=Product, dispatch_uid="search.reindex_product")
def reindex_on_product_save(sender, instance, **kwargs):
    reindex_product(instance.pk)
```
**Complex — wrong**
```python
# catalog/signals.py  (same app owns both the model and the follow-up work)
from django.db.models.signals import post_save
from django.dispatch import receiver

from catalog.models import Product


@receiver(post_save, sender=Product)
def bump_version(sender, instance, **kwargs):
    instance.version = (instance.version or 0) + 1
    instance.save()
```
Why it fails: the receiver lives in the same app as its sender and calls `instance.save()` inside `post_save`, re-firing itself (recursion/duplicate-write) — signals are being used where a direct call belongs. Fix: increment the version in `Product.save()`/a service; reserve signals for the genuinely cross-app search case (with `dispatch_uid`).

### §16 — Celery for I/O-bound and long-running operations
**Simple — right**
```python
from celery import shared_task


@shared_task
def send_welcome_email(user_id):
    ...
```
**Simple — wrong** — violates: "any task exceeding ~200ms or calling external services must be deferred to Celery"
```python
import requests

from django.http import JsonResponse


def signup(request):
    user_id = 1
    requests.post("https://mail.example.com/send", json={"user": user_id}, timeout=30)
    return JsonResponse({"ok": True})
```
Why it fails: a synchronous external HTTP call runs inside the request/response cycle, so the worker (and the user) blocks on a third-party service that can be slow or down. Fix: move the call into a Celery task and enqueue it.

**Complex — right**
```python
from functools import partial

from celery import shared_task
from django.db import transaction

from orders.models import Order


@shared_task
def send_receipt(order_id):
    ...


def place_order(customer):
    with transaction.atomic():
        order = Order.objects.create(customer=customer)
        transaction.on_commit(partial(send_receipt.delay, order.pk))
    return order
```
**Complex — wrong**
```python
from django.db import transaction

from orders.models import Order
from orders.tasks import send_receipt


def place_order(customer):
    with transaction.atomic():
        order = Order.objects.create(customer=customer)
        send_receipt.delay(order.pk)
    return order
```
Why it fails: `send_receipt.delay(...)` is enqueued inside `atomic()` without `on_commit`, so the worker can start and query for `order.pk` before the transaction commits (or after it rolls back) — the row is not there yet. Fix: enqueue via `transaction.on_commit(partial(send_receipt.delay, order.pk))`.

### §17 — Static files via WhiteNoise or CDN
**Simple — right**
```python
# settings.py
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "whitenoise.middleware.WhiteNoiseMiddleware",
]
STATIC_ROOT = "/srv/app/staticfiles"
STATIC_URL = "/static/"
```
**Simple — wrong** — violates: "never reference `STATIC_ROOT` directly in templates"
```python
# settings.py
STATIC_ROOT = "/srv/app/staticfiles"
STATIC_URL = "/static/"

LOGO_TEMPLATE_PATH = STATIC_ROOT + "/img/logo.png"  # handed to templates as a URL
```
Why it fails: `STATIC_ROOT` is a filesystem collection path, not a served URL; wiring it into a template value produces a broken link and leaks the server's disk layout. Fix: reference assets via `{% static 'img/logo.png' %}` / `STATIC_URL`, never `STATIC_ROOT`.

**Complex — right**
```python
# settings.py
STORAGES = {  # Django 4.2+
    "default": {"BACKEND": "django.core.files.storage.FileSystemStorage"},
    "staticfiles": {"BACKEND": "storages.backends.s3.S3Storage"},
}
STATIC_URL = "https://cdn.example.com/static/"
```
**Complex — wrong**
```python
# urls.py
from django.urls import re_path
from django.views.static import serve

from django.conf import settings

urlpatterns = [
    re_path(r"^static/(?P<path>.*)$", serve, {"document_root": settings.STATIC_ROOT}),
]
```
Why it fails: `django.views.static.serve` (the `runserver` static mechanism) is wired into production URLs to serve files through the Python app, which the rule prohibits — it is single-threaded and unhardened for production traffic. Fix: serve static via WhiteNoise middleware or a CDN/`django-storages` backend, not the `serve` view.
