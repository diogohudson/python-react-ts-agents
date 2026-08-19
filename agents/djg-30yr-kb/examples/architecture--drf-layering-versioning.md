# djg-30yr examples — architecture.md § DRF layering & versioning
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Views/ViewSets orchestrate only: parse+validate, call selector/service

**Simple — right**

```python
from rest_framework import status
from rest_framework.response import Response
from rest_framework.views import APIView

from articles.selectors import article_list


class ArticleListView(APIView):
    def get(self, request):
        articles = article_list(author=request.user)
        data = ArticleOutputSerializer(articles, many=True).data
        return Response(data, status=status.HTTP_200_OK)
```

**Simple — wrong** — violates: "Any `.filter()`/`annotate()`/business branch in a view method is a layering violation."

```python
from rest_framework import status
from rest_framework.response import Response
from rest_framework.views import APIView

from articles.models import Article


class ArticleListView(APIView):
    def get(self, request):
        articles = Article.objects.filter(author=request.user, status="published")
        if request.user.is_staff:
            articles = articles.annotate_review_flags()
        data = ArticleOutputSerializer(articles, many=True).data
        return Response(data, status=status.HTTP_200_OK)
```

Why it fails: the queryset construction and the `is_staff` branch are business logic living in the view, so the same fetch shape drifts across every call site that re-implements it. Fix: move the filter/annotate/branch into a selector (`article_list(author=..., viewer=...)`) the view merely calls.

**Complex — right**

```python
from django.db import models
from rest_framework import serializers, status
from rest_framework.response import Response
from rest_framework.viewsets import ViewSet


class OrderQuerySet(models.QuerySet):
    def for_customer(self, customer):
        return self.filter(customer=customer)

    def with_totals(self):
        return self.annotate(total=models.Sum("lines__amount"))


class Order(models.Model):
    customer = models.ForeignKey("customers.Customer", on_delete=models.PROTECT, related_name="orders")
    status = models.CharField(max_length=20)

    objects = OrderQuerySet.as_manager()


def order_list(*, customer):
    return Order.objects.for_customer(customer).with_totals()


def order_cancel(*, order_id, actor):
    order = Order.objects.select_for_update().get(pk=order_id)
    order.status = "cancelled"
    order.save(update_fields=["status"])
    return order


class OrderOutputSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    status = serializers.CharField()
    total = serializers.DecimalField(max_digits=12, decimal_places=2)


class OrderViewSet(ViewSet):
    def list(self, request):
        orders = order_list(customer=request.user.customer)
        return Response(OrderOutputSerializer(orders, many=True).data)

    def destroy(self, request, pk=None):
        order = order_cancel(order_id=pk, actor=request.user)
        return Response(OrderOutputSerializer(order).data, status=status.HTTP_200_OK)
```

**Complex — wrong**

```python
from django.db import models
from rest_framework import serializers, status
from rest_framework.response import Response
from rest_framework.viewsets import ViewSet


class Order(models.Model):
    customer = models.ForeignKey("customers.Customer", on_delete=models.PROTECT, related_name="orders")
    status = models.CharField(max_length=20)


class OrderOutputSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    status = serializers.CharField()
    total = serializers.DecimalField(max_digits=12, decimal_places=2)


class OrderViewSet(ViewSet):
    def list(self, request):
        orders = Order.objects.filter(customer=request.user.customer).annotate(
            total=models.Sum("lines__amount")
        )
        return Response(OrderOutputSerializer(orders, many=True).data)

    def destroy(self, request, pk=None):
        order = Order.objects.get(pk=pk)
        order.status = "cancelled"
        order.save(update_fields=["status"])
        return Response(OrderOutputSerializer(order).data, status=status.HTTP_200_OK)
```

Why it fails: `list` builds the filter+annotate inline and `destroy` performs the state transition inline, so the cancel write path is not callable from admin/Celery/management commands and the query shape is unowned. Fix: delegate reads to a selector and writes to a service, leaving the view to orchestrate only.

### §2 — Serializers validate shape and types; do not perform writes with side effects

**Simple — right**

```python
from rest_framework import serializers, status
from rest_framework.response import Response
from rest_framework.views import APIView

from users.services import user_create


class UserCreateView(APIView):
    class InputSerializer(serializers.Serializer):
        email = serializers.EmailField()
        full_name = serializers.CharField()

    def post(self, request):
        serializer = self.InputSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = user_create(**serializer.validated_data)
        return Response({"id": user.id}, status=status.HTTP_201_CREATED)
```

**Simple — wrong** — violates: "validate shape and types; do not perform writes with side effects."

```python
from django.core.mail import send_mail
from rest_framework import serializers

from users.models import User


class UserCreateSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = ["email", "full_name"]

    def create(self, validated_data):
        user = User.objects.create(**validated_data)
        send_mail("Welcome", "Hi", "no-reply@example.com", [user.email])
        return user
```

Why it fails: the serializer's `create` performs the write and fires an email side effect, so the invariant and the notification live outside any service and cannot be reused or made transactional. Fix: keep the serializer to shape validation and move creation + email into `user_create`.

**Complex — right**

```python
from django.core.mail import send_mail
from django.db import models, transaction
from rest_framework import serializers, status
from rest_framework.response import Response
from rest_framework.views import APIView


class Invoice(models.Model):
    customer = models.ForeignKey("customers.Customer", on_delete=models.PROTECT, related_name="invoices")
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    status = models.CharField(max_length=20, default="draft")


def invoice_issue(*, customer_id, amount):
    with transaction.atomic():
        invoice = Invoice.objects.create(customer_id=customer_id, amount=amount, status="issued")
        transaction.on_commit(lambda: send_mail("Invoice", "See attached", "billing@example.com", ["ap@example.com"]))
    return invoice


class InvoiceIssueView(APIView):
    class InputSerializer(serializers.Serializer):
        customer_id = serializers.IntegerField()
        amount = serializers.DecimalField(max_digits=12, decimal_places=2)

    class OutputSerializer(serializers.Serializer):
        id = serializers.IntegerField()
        status = serializers.CharField()

    def post(self, request):
        serializer = self.InputSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        invoice = invoice_issue(**serializer.validated_data)
        return Response(self.OutputSerializer(invoice).data, status=status.HTTP_201_CREATED)
```

**Complex — wrong**

```python
from django.core.mail import send_mail
from django.db import models
from rest_framework import serializers, status
from rest_framework.response import Response
from rest_framework.views import APIView


class Invoice(models.Model):
    customer = models.ForeignKey("customers.Customer", on_delete=models.PROTECT, related_name="invoices")
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    status = models.CharField(max_length=20, default="draft")


class InvoiceIssueSerializer(serializers.ModelSerializer):
    class Meta:
        model = Invoice
        fields = ["customer", "amount"]

    def create(self, validated_data):
        invoice = Invoice.objects.create(status="issued", **validated_data)
        send_mail("Invoice", "See attached", "billing@example.com", ["ap@example.com"])
        return invoice


class InvoiceIssueView(APIView):
    def post(self, request):
        serializer = InvoiceIssueSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        invoice = serializer.save()
        return Response({"id": invoice.id, "status": invoice.status}, status=status.HTTP_201_CREATED)
```

Why it fails: the state transition and the notification email execute inside `serializer.create`, so the email fires even if a surrounding transaction later rolls back and the "issue an invoice" flow has no single callable entry point. Fix: keep the serializer thin and route the write plus `on_commit`-deferred email through `invoice_issue`.

### §3 — Query parameters validated through FilterSerializer or django-filter FilterSet

**Simple — right**

```python
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView

from articles.selectors import article_list


class ArticleListView(APIView):
    class FilterSerializer(serializers.Serializer):
        status = serializers.ChoiceField(choices=["draft", "published"], required=False)
        page = serializers.IntegerField(min_value=1, required=False, default=1)

    def get(self, request):
        filters = self.FilterSerializer(data=request.query_params)
        filters.is_valid(raise_exception=True)
        articles = article_list(**filters.validated_data)
        return Response(ArticleOutputSerializer(articles, many=True).data)
```

**Simple — wrong** — violates: "never `request.query_params.get()` with manual casting in the view."

```python
from rest_framework.response import Response
from rest_framework.views import APIView

from articles.models import Article


class ArticleListView(APIView):
    def get(self, request):
        page = int(request.query_params.get("page", "1"))
        status_value = request.query_params.get("status")
        articles = Article.objects.filter(status=status_value)[(page - 1) * 20 : page * 20]
        return Response(ArticleOutputSerializer(articles, many=True).data)
```

Why it fails: `int(...)` on an attacker-supplied `page` raises an unhandled `ValueError` (500), and an unvalidated `status` reaches the ORM unchecked. Fix: bind `request.query_params` to a `FilterSerializer` that types, bounds, and constrains every parameter.

**Complex — right**

```python
from django.db import models
from django_filters import rest_framework as filters
from rest_framework import serializers
from rest_framework.generics import ListAPIView


class Property(models.Model):
    city = models.CharField(max_length=80)
    price = models.PositiveIntegerField()
    listed_at = models.DateTimeField()


class PropertyFilterSet(filters.FilterSet):
    min_price = filters.NumberFilter(field_name="price", lookup_expr="gte")
    max_price = filters.NumberFilter(field_name="price", lookup_expr="lte")
    city = filters.CharFilter(field_name="city", lookup_expr="iexact")

    class Meta:
        model = Property
        fields = ["min_price", "max_price", "city"]


class PropertyOutputSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    city = serializers.CharField()
    price = serializers.IntegerField()


class PropertyListView(ListAPIView):
    queryset = Property.objects.all().order_by("-listed_at")
    serializer_class = PropertyOutputSerializer
    filter_backends = [filters.DjangoFilterBackend]
    filterset_class = PropertyFilterSet
```

**Complex — wrong**

```python
from django.db import models
from rest_framework import serializers
from rest_framework.generics import ListAPIView


class Property(models.Model):
    city = models.CharField(max_length=80)
    price = models.PositiveIntegerField()
    listed_at = models.DateTimeField()


class PropertyOutputSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    city = serializers.CharField()
    price = serializers.IntegerField()


class PropertyListView(ListAPIView):
    serializer_class = PropertyOutputSerializer

    def get_queryset(self):
        qs = Property.objects.all().order_by("-listed_at")
        params = self.request.query_params
        if params.get("min_price"):
            qs = qs.filter(price__gte=int(params.get("min_price")))
        if params.get("max_price"):
            qs = qs.filter(price__lte=int(params.get("max_price")))
        if params.get("city"):
            qs = qs.filter(city__iexact=params.get("city"))
        return qs
```

Why it fails: each `int(params.get(...))` casts raw query strings and raises `ValueError` (500) on `min_price=abc`, and the ad-hoc branch cascade re-implements filtering with no schema. Fix: declare a `FilterSet` (or `FilterSerializer`) so parsing, typing, and lookup mapping are validated in one declarative place.

### §4 — Pick ONE versioning scheme project-wide; URL-path or namespace for public APIs

**Simple — right**

```python
REST_FRAMEWORK = {
    "DEFAULT_VERSIONING_CLASS": "rest_framework.versioning.URLPathVersioning",
    "DEFAULT_VERSION": "v1",
    "ALLOWED_VERSIONS": ["v1", "v2"],
}
```

**Simple — wrong** — violates: "`AcceptHeaderVersioning` is cache-hostile (proxies key on URL). For public APIs behind CDNs, default to URL-path or namespace versioning."

```python
REST_FRAMEWORK = {
    "DEFAULT_VERSIONING_CLASS": "rest_framework.versioning.AcceptHeaderVersioning",
    "DEFAULT_VERSION": "v1",
    "ALLOWED_VERSIONS": ["v1", "v2"],
}
```

Why it fails: the version rides in the `Accept` header, which CDNs and proxies do not key on, so a cached `v1` body is served to `v2` clients (and vice versa) at the same URL. Fix: use `URLPathVersioning` (or `NamespaceVersioning`) so the version is in the cacheable URL.

**Complex — right**

```python
# api/urls.py
from django.urls import include, path

v1_patterns = [
    path("articles/", include("articles.api.v1.urls")),
]
v2_patterns = [
    path("articles/", include("articles.api.v2.urls")),
]

urlpatterns = [
    path("api/v1/", include((v1_patterns, "v1"), namespace="v1")),
    path("api/v2/", include((v2_patterns, "v2"), namespace="v2")),
]
```

```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_VERSIONING_CLASS": "rest_framework.versioning.NamespaceVersioning",
    "DEFAULT_VERSION": "v1",
    "ALLOWED_VERSIONS": ["v1", "v2"],
}
```

**Complex — wrong**

```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_VERSIONING_CLASS": "rest_framework.versioning.URLPathVersioning",
    "DEFAULT_VERSION": "v1",
    "ALLOWED_VERSIONS": ["v1", "v2"],
}
```

```python
# articles/api/views.py
from rest_framework.response import Response
from rest_framework.views import APIView


class ArticleDetailView(APIView):
    def get(self, request, pk):
        media_version = request.META.get("HTTP_X_API_VERSION", "v1")
        if media_version == "v2":
            return Response(ArticleV2Serializer(self.get_object(pk)).data)
        return Response(ArticleV1Serializer(self.get_object(pk)).data)
```

Why it fails: the project configures `URLPathVersioning` but this view invents a second, header-based scheme via `HTTP_X_API_VERSION`, so two conflicting version sources coexist and the header path is cache-hostile at a URL a CDN already cached. Fix: read `request.version` (populated by the single configured URL/namespace scheme) and drop the header branch.

### §5 — Version bumps only on breaking changes; additive fields do NOT get new version

**Simple — right**

```python
from rest_framework import serializers


class ArticleSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    title = serializers.CharField()
    subtitle = serializers.CharField(required=False, allow_blank=True)
```

**Simple — wrong** — violates: "additive fields do NOT get a new version."

```python
from rest_framework import serializers


class ArticleV1Serializer(serializers.Serializer):
    id = serializers.IntegerField()
    title = serializers.CharField()


class ArticleV2Serializer(serializers.Serializer):
    id = serializers.IntegerField()
    title = serializers.CharField()
    subtitle = serializers.CharField(required=False, allow_blank=True)
```

Why it fails: adding an optional `subtitle` field is backward-compatible, so minting `v2` for it doubles the serializer surface and version matrix for no contract break. Fix: add the optional field to the existing `v1` serializer and reserve a version bump for removals/renames/semantic changes.

**Complex — right**

```python
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView

from orders.selectors import order_get


class OrderV1Serializer(serializers.Serializer):
    id = serializers.IntegerField()
    total_cents = serializers.IntegerField()


class OrderV2Serializer(serializers.Serializer):
    id = serializers.IntegerField()
    total = serializers.DecimalField(max_digits=12, decimal_places=2)


class OrderDetailView(APIView):
    serializer_by_version = {"v1": OrderV1Serializer, "v2": OrderV2Serializer}

    def get(self, request, pk):
        order = order_get(order_id=pk)
        serializer_class = self.serializer_by_version[request.version]
        return Response(serializer_class(order).data)
```

**Complex — wrong**

```python
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView

from orders.selectors import order_get, order_get_legacy_pricing


class OrderV1Serializer(serializers.Serializer):
    id = serializers.IntegerField()
    total_cents = serializers.IntegerField()


class OrderV2Serializer(serializers.Serializer):
    id = serializers.IntegerField()
    total = serializers.DecimalField(max_digits=12, decimal_places=2)


class OrderDetailView(APIView):
    def get(self, request, pk):
        if request.version == "v2":
            order = order_get(order_id=pk)
            return Response(OrderV2Serializer(order).data)
        order = order_get_legacy_pricing(order_id=pk)
        return Response(OrderV1Serializer(order).data)
```

Why it fails: the version branch forks the business logic (`order_get` vs `order_get_legacy_pricing`), so each version runs a different selector and the two APIs diverge in behavior, not just representation. Fix: run one selector and branch only on serializer selection keyed by `request.version`.

### §6 — Custom EXCEPTION_HANDLER maps ValidationError to DRF ValidationError

**Simple — right**

```python
from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import exceptions
from rest_framework.views import exception_handler


def custom_exception_handler(exc, context):
    if isinstance(exc, DjangoValidationError):
        exc = exceptions.ValidationError(detail=exc.messages)
    return exception_handler(exc, context)
```

**Simple — wrong** — violates: "maps `django.core.exceptions.ValidationError` to DRF `ValidationError`."

```python
from rest_framework.views import exception_handler


def custom_exception_handler(exc, context):
    return exception_handler(exc, context)
```

Why it fails: DRF's default handler does not recognize `django.core.exceptions.ValidationError`, so a model `full_clean()` failure returns `None` from the handler and surfaces as an unhandled 500 instead of a 400. Fix: coerce the Django `ValidationError` into DRF's `ValidationError` before delegating.

**Complex — right**

```python
from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import exceptions
from rest_framework.response import Response
from rest_framework.views import exception_handler


class ApplicationError(Exception):
    def __init__(self, message, extra=None):
        super().__init__(message)
        self.message = message
        self.extra = extra or {}


def custom_exception_handler(exc, context):
    if isinstance(exc, DjangoValidationError):
        exc = exceptions.ValidationError(detail=exc.messages)

    if isinstance(exc, ApplicationError):
        return Response({"message": exc.message, "extra": exc.extra}, status=400)

    response = exception_handler(exc, context)
    if response is not None:
        response.data = {"message": str(exc), "extra": {"detail": response.data}}
    return response
```

**Complex — wrong**

```python
from rest_framework.response import Response
from rest_framework.views import exception_handler


class ApplicationError(Exception):
    def __init__(self, message, extra=None):
        super().__init__(message)
        self.message = message
        self.extra = extra or {}


def custom_exception_handler(exc, context):
    if isinstance(exc, ApplicationError):
        return Response({"error": exc.message}, status=400)

    response = exception_handler(exc, context)
    if response is not None:
        response.data = {"detail": response.data}
    return response
```

Why it fails: the handler never maps `django.core.exceptions.ValidationError` (so `full_clean()` failures 500), and it emits two shapes (`{"error": ...}` for app errors, `{"detail": ...}` otherwise) instead of the fixed `{"message", "extra"}` contract clients parse. Fix: map the Django `ValidationError` first and normalize every branch to the single `{"message": ..., "extra": {...}}` envelope.
