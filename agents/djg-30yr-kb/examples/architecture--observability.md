# djg-30yr examples — architecture.md § Observability
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Structured JSON logs with stable keys: bind request_id, user_id, tenant_id

**Simple — right**
```python  # Django 4.2+
import structlog

logger = structlog.get_logger(__name__)


class RequestIDMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        request_id = request.headers.get("X-Request-ID") or str(__import__("uuid").uuid4())
        structlog.contextvars.clear_contextvars()
        structlog.contextvars.bind_contextvars(
            request_id=request_id,
            user_id=getattr(request.user, "id", None),
            tenant_id=getattr(request, "tenant_id", None),
        )
        response = self.get_response(request)
        response["X-Request-ID"] = request_id
        return response
```

**Simple — wrong** — violates: "binds `request_id`, `user_id`, and `tenant_id` to every log line"
```python  # Django 4.2+
import logging

logger = logging.getLogger(__name__)


def process_order(order_id):
    logger.info("processing order %s", order_id)
```

Why it fails: an unformatted string log with no bound `request_id`/`user_id`/`tenant_id` cannot be correlated across web → worker; a single user action scatters into unjoinable lines. Fix: bind `request_id`, `user_id`, `tenant_id` via `structlog.contextvars` in edge middleware and emit JSON.

**Complex — right**
```python  # Django 4.2+
import structlog
from celery import shared_task

logger = structlog.get_logger(__name__)


class RequestContextMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        structlog.contextvars.clear_contextvars()
        request_id = request.headers.get("X-Request-ID") or str(__import__("uuid").uuid4())
        structlog.contextvars.bind_contextvars(
            request_id=request_id,
            user_id=getattr(request.user, "id", None),
            tenant_id=getattr(request, "tenant_id", None),
        )
        return self.get_response(request)


def enqueue_invoice_render(invoice_id):
    ctx = structlog.contextvars.get_contextvars()
    render_invoice.apply_async(
        args=[invoice_id],
        headers={"request_id": ctx.get("request_id")},
    )


@shared_task(bind=True)
def render_invoice(self, invoice_id):
    structlog.contextvars.bind_contextvars(
        request_id=self.request.get("request_id"),
        task_id=self.request.id,
    )
    logger.info("invoice.render.start", invoice_id=invoice_id)
```

**Complex — wrong**
```python  # Django 4.2+
import logging
from celery import shared_task

logger = logging.getLogger(__name__)


class RequestContextMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        return self.get_response(request)


def enqueue_invoice_render(invoice_id):
    render_invoice.apply_async(args=[invoice_id])


@shared_task
def render_invoice(invoice_id):
    logger.info(f"rendering invoice {invoice_id}")
```

Why it fails: the middleware binds nothing and the enqueue drops the `request_id` from the task headers, so the worker log line has no shared key; the web request and its worker follow-up become two unrelated events. Fix: bind the three stable keys in middleware and propagate `request_id` into the task header, re-binding it inside the task.

### §2 — Slow-query visibility layered: log_min_duration_statement + pg_stat_statements + django.db.backends

**Simple — right**
```sql
-- server-side slow-statement log, plus plans for the slow ones
ALTER SYSTEM SET log_min_duration_statement = '250ms';
ALTER SYSTEM SET auto_explain.log_min_duration = '250ms';
SELECT pg_reload_conf();
```

**Simple — wrong** — violates: "`django.db.backends` logger at `DEBUG` for development only — never enabled globally in prod (volume)"
```python  # Django 4.2+
LOGGING = {
    "version": 1,
    "loggers": {
        "django.db.backends": {"level": "DEBUG", "handlers": ["console"]},
    },
}
```

Why it fails: enabling `django.db.backends` at `DEBUG` in production logs every SQL statement from every request, so the log volume itself becomes the incident and drowns real signal. Fix: gate `django.db.backends` DEBUG to development settings only; use `pg_stat_statements` and `log_min_duration_statement` in production.

**Complex — right**
```python  # Django 4.2+
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": {"console": {"class": "logging.StreamHandler"}},
    "loggers": {
        "django.db.backends": {
            "level": "DEBUG" if DEBUG else "WARNING",
            "handlers": ["console"],
            "propagate": False,
        },
    },
}
```
```sql
-- aggregate source of truth for the worst offenders (production)
SELECT query, calls, total_exec_time, mean_exec_time
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 20;
```

**Complex — wrong**
```python  # Django 4.2+
import logging

logging.getLogger("django.db.backends").setLevel(logging.DEBUG)

LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": {"console": {"class": "logging.StreamHandler"}},
    "loggers": {
        "django.db.backends": {
            "level": "DEBUG",
            "handlers": ["console"],
        },
    },
}
```

Why it fails: the level is hard-`DEBUG` with no `DEBUG`-flag gate and an unconditional `setLevel` at import, so every SQL statement is logged in production regardless of environment; the app-side layer swamps the box instead of the server-side layers carrying prod visibility. Fix: gate the `django.db.backends` level on `DEBUG`, and rely on `pg_stat_statements` + `log_min_duration_statement`/`auto_explain` in production.

### §3 — APM integration points are fixed not ad hoc: middleware, DB instrumentation, cache spans, Celery

**Simple — right**
```python  # Django 4.2+
from opentelemetry.instrumentation.django import DjangoInstrumentor
from opentelemetry.instrumentation.psycopg2 import Psycopg2Instrumentor
from opentelemetry.instrumentation.celery import CeleryInstrumentor


def configure_tracing():
    DjangoInstrumentor().instrument()
    Psycopg2Instrumentor().instrument(enable_commenter=True)
    CeleryInstrumentor().instrument()
```

**Simple — wrong** — violates: "APM integration points are fixed, not ad hoc"
```python  # Django 4.2+
import time
import structlog

logger = structlog.get_logger(__name__)


def get_dashboard(request):
    start = time.monotonic()
    data = build_dashboard(request.user)
    logger.info("dashboard timing", elapsed=time.monotonic() - start)
    return data
```

Why it fails: hand-rolled per-view stopwatch timing is an ad-hoc integration point that instruments one view and misses DB, cache, and Celery spans, so traces cannot join across layers or endpoints. Fix: instrument the fixed points (middleware, DB, cache, Celery, outbound HTTP) once via OpenTelemetry/vendor agent instead of per-view timers.

**Complex — right**
```python  # Django 4.2+
from opentelemetry.instrumentation.django import DjangoInstrumentor
from opentelemetry.instrumentation.psycopg2 import Psycopg2Instrumentor
from opentelemetry.instrumentation.celery import CeleryInstrumentor
from opentelemetry.instrumentation.requests import RequestsInstrumentor
import structlog


def configure_observability():
    DjangoInstrumentor().instrument()
    Psycopg2Instrumentor().instrument(enable_commenter=True)
    CeleryInstrumentor().instrument()
    RequestsInstrumentor().instrument()

    def add_trace_ids(logger, method_name, event_dict):
        from opentelemetry import trace

        span = trace.get_current_span()
        ctx = span.get_span_context()
        if ctx.is_valid:
            event_dict["trace_id"] = format(ctx.trace_id, "032x")
        return event_dict

    structlog.configure(
        processors=[
            structlog.contextvars.merge_contextvars,
            add_trace_ids,
            structlog.processors.JSONRenderer(),
        ]
    )
```

**Complex — wrong**
```python  # Django 4.2+
import time
import structlog

logger = structlog.get_logger(__name__)


class AdHocTimingMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        start = time.monotonic()
        response = self.get_response(request)
        logger.info("request timing", path=request.path, ms=(time.monotonic() - start) * 1000)
        return response


def fetch_report(report_id):
    start = time.monotonic()
    row = Report.objects.get(id=report_id)
    logger.info("db timing", ms=(time.monotonic() - start) * 1000)
    return row
```

Why it fails: timing is scattered as bespoke wall-clock logs at the middleware and each query site, with no shared trace ID, so DB/cache/Celery/HTTP spans never join into one trace and logs cannot be correlated to a trace. Fix: instrument the fixed APM points via OpenTelemetry and inject the trace ID into structured logs so logs and traces share a field.

### §4 — Every Celery task logs start/end/duration/task_id with originating request_id

**Simple — right**
```python  # Django 4.2+
import time
import structlog
from celery import shared_task

logger = structlog.get_logger(__name__)


@shared_task(bind=True)
def sync_contact(self, contact_id):
    request_id = self.request.get("request_id")
    structlog.contextvars.bind_contextvars(task_id=self.request.id, request_id=request_id)
    started = time.monotonic()
    logger.info("sync_contact.start", contact_id=contact_id)
    do_sync(contact_id)
    logger.info(
        "sync_contact.end",
        contact_id=contact_id,
        duration_ms=(time.monotonic() - started) * 1000,
    )
```

**Simple — wrong** — violates: "Every Celery task logs start/end/duration/`task_id`"
```python  # Django 4.2+
from celery import shared_task


@shared_task
def sync_contact(contact_id):
    do_sync(contact_id)
```

Why it fails: the task emits no start/end/duration/`task_id` line, so a hung or slow task is invisible in logs and cannot be traced back to the request that enqueued it. Fix: log start, end, duration, and `task_id` (with the originating `request_id`) via `bind=True`.

**Complex — right**
```python  # Django 4.2+
import time
import structlog
from celery import shared_task

logger = structlog.get_logger(__name__)


def enqueue_reindex(document_id):
    ctx = structlog.contextvars.get_contextvars()
    reindex_document.apply_async(
        args=[document_id],
        headers={"request_id": ctx.get("request_id")},
    )


@shared_task(bind=True, max_retries=3)
def reindex_document(self, document_id):
    request_id = self.request.get("request_id")
    structlog.contextvars.bind_contextvars(task_id=self.request.id, request_id=request_id)
    started = time.monotonic()
    logger.info("reindex.start", document_id=document_id)
    search_index_document(document_id)
    logger.info("reindex.end", document_id=document_id, duration_ms=(time.monotonic() - started) * 1000)
```

**Complex — wrong**
```python  # Django 4.2+
import structlog
from celery import shared_task

logger = structlog.get_logger(__name__)


def enqueue_reindex(document_id):
    reindex_document.apply_async(args=[document_id])


@shared_task
def reindex_document(document_id):
    search_index_document(document_id)
    logger.info("reindexed", document_id=document_id)
```

Why it fails: the enqueue never forwards a `request_id`, the task is not `bind=True` so it has no `task_id`, and it logs only a single terminal line with no start marker or duration, so latency and the originating request are both unrecoverable. Fix: enqueue with the `request_id` header, use `bind=True`, and log start/end/duration/`task_id` bound to that `request_id`.

### §5 — Error tracking captures unhandled exceptions; custom DRF exception handler must re-raise/report non-4xx

**Simple — right**
```python  # Django 4.2+
from rest_framework.views import exception_handler as drf_exception_handler
from rest_framework.exceptions import APIException


def custom_exception_handler(exc, context):
    response = drf_exception_handler(exc, context)
    if response is None:
        import sentry_sdk

        sentry_sdk.capture_exception(exc)
        raise exc
    return response
```

**Simple — wrong** — violates: "a custom DRF exception handler must re-raise/report non-4xx errors, not swallow them"
```python  # Django 4.2+
from rest_framework.response import Response
from rest_framework.views import exception_handler as drf_exception_handler


def custom_exception_handler(exc, context):
    response = drf_exception_handler(exc, context)
    if response is None:
        return Response({"message": "Something went wrong"}, status=500)
    return response
```

Why it fails: the handler converts every unhandled (non-4xx) exception into a bland 500 without reporting it, so real server errors never reach the error tracker and are silently swallowed. Fix: on `response is None`, report the exception to the tracker and re-raise it.

**Complex — right**
```python  # Django 4.2+
import sentry_sdk
from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import status
from rest_framework.response import Response
from rest_framework.exceptions import ValidationError as DRFValidationError
from rest_framework.views import exception_handler as drf_exception_handler


class ApplicationError(Exception):
    def __init__(self, message, extra=None):
        super().__init__(message)
        self.message = message
        self.extra = extra or {}


def custom_exception_handler(exc, context):
    if isinstance(exc, DjangoValidationError):
        exc = DRFValidationError(detail=exc.message_dict if hasattr(exc, "message_dict") else exc.messages)

    if isinstance(exc, ApplicationError):
        return Response({"message": exc.message, "extra": exc.extra}, status=status.HTTP_400_BAD_REQUEST)

    response = drf_exception_handler(exc, context)
    if response is None:
        sentry_sdk.capture_exception(exc)
        raise exc
    return response
```

**Complex — wrong**
```python  # Django 4.2+
from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import status
from rest_framework.response import Response
from rest_framework.exceptions import ValidationError as DRFValidationError
from rest_framework.views import exception_handler as drf_exception_handler


class ApplicationError(Exception):
    def __init__(self, message, extra=None):
        super().__init__(message)
        self.message = message
        self.extra = extra or {}


def custom_exception_handler(exc, context):
    if isinstance(exc, DjangoValidationError):
        exc = DRFValidationError(detail=exc.messages)

    if isinstance(exc, ApplicationError):
        return Response({"message": exc.message, "extra": exc.extra}, status=status.HTTP_400_BAD_REQUEST)

    response = drf_exception_handler(exc, context)
    if response is None:
        return Response({"message": "Internal error"}, status=status.HTTP_500_INTERNAL_SERVER_ERROR)
    return response
```

Why it fails: the handler correctly maps validation and application errors, but the `response is None` branch returns a flat 500 without calling the error tracker or re-raising, so every genuine unhandled exception is swallowed and never captured with request context. Fix: in the fallthrough, report to Sentry and re-raise so the exception surfaces with context and release tag.

### §6 — Define per-endpoint SLO metrics (p95 latency, error rate) tagged by view name

**Simple — right**
```python  # Django 4.2+
import time
from prometheus_client import Histogram

REQUEST_LATENCY = Histogram(
    "http_request_duration_seconds",
    "Request latency",
    ["view_name", "method", "status"],
)


class SLOMetricsMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        start = time.monotonic()
        response = self.get_response(request)
        view_name = getattr(getattr(request, "resolver_match", None), "view_name", "unknown")
        REQUEST_LATENCY.labels(view_name, request.method, response.status_code).observe(
            time.monotonic() - start
        )
        return response
```

**Simple — wrong** — violates: "tagged by view name — 'the API is slow' must decompose to a named view"
```python  # Django 4.2+
import time
from prometheus_client import Histogram

REQUEST_LATENCY = Histogram("http_request_duration_seconds", "Request latency")


class SLOMetricsMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        start = time.monotonic()
        response = self.get_response(request)
        REQUEST_LATENCY.observe(time.monotonic() - start)
        return response
```

Why it fails: latency is recorded as one global histogram with no `view_name` label, so a p95 regression cannot be decomposed to a named endpoint — every view is aggregated into one number. Fix: label the metric by resolved view name (and method/status) so SLOs are per-endpoint.

**Complex — right**
```python  # Django 4.2+
import time
from prometheus_client import Histogram, Counter

REQUEST_LATENCY = Histogram(
    "http_request_duration_seconds",
    "Request latency by endpoint",
    ["view_name", "method"],
    buckets=(0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0),
)
REQUEST_ERRORS = Counter(
    "http_request_errors_total",
    "5xx responses by endpoint",
    ["view_name", "method"],
)


class SLOMetricsMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        start = time.monotonic()
        response = self.get_response(request)
        match = getattr(request, "resolver_match", None)
        view_name = match.view_name if match else "unknown"
        REQUEST_LATENCY.labels(view_name, request.method).observe(time.monotonic() - start)
        if response.status_code >= 500:
            REQUEST_ERRORS.labels(view_name, request.method).inc()
        return response
```

**Complex — wrong**
```python  # Django 4.2+
import time
from prometheus_client import Histogram, Counter

REQUEST_LATENCY = Histogram(
    "http_request_duration_seconds",
    "Request latency",
    ["method"],
    buckets=(0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0),
)
REQUEST_ERRORS = Counter("http_request_errors_total", "5xx responses", ["method"])


class SLOMetricsMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        start = time.monotonic()
        response = self.get_response(request)
        REQUEST_LATENCY.labels(request.method).observe(time.monotonic() - start)
        if response.status_code >= 500:
            REQUEST_ERRORS.labels(request.method).inc()
        return response
```

Why it fails: both latency and error-rate metrics are labelled only by HTTP method, never by resolved view name, so a p95 or error-rate alert points at "POST is slow" and cannot decompose to the offending endpoint. Fix: add a `view_name` label to both the latency histogram and the error counter, taken from `request.resolver_match.view_name`.

### §7 — Pitfall: logging inside hot loops turns observability into the performance problem

**Simple — right**
```python  # Django 4.2+
import structlog

logger = structlog.get_logger(__name__)


def import_rows(rows):
    processed = 0
    for row in rows:
        persist_row(row)
        processed += 1
    logger.info("import.complete", count=processed)
```

**Simple — wrong** — violates: "logging inside hot loops or logging full serialized payloads turns observability into the performance problem — log IDs and counts, not bodies"
```python  # Django 4.2+
import structlog

logger = structlog.get_logger(__name__)


def import_rows(rows):
    for row in rows:
        logger.info("importing row", payload=row.to_dict())
        persist_row(row)
```

Why it fails: emitting a log line with the full serialized payload on every loop iteration makes logging the dominant cost of the loop and floods the log pipeline, so observability becomes the bottleneck. Fix: log a single count/ID summary after the loop, not a full body per iteration.

**Complex — right**
```python  # Django 4.2+
import structlog
from celery import shared_task

logger = structlog.get_logger(__name__)


@shared_task(bind=True)
def reconcile_payments(self, batch_id):
    logger.info("reconcile.start", task_id=self.request.id, batch_id=batch_id)
    payments = Payment.objects.filter(batch_id=batch_id).only("id", "status")
    succeeded = 0
    failed_ids = []
    for payment in payments.iterator(chunk_size=500):
        if settle_payment(payment.id):
            succeeded += 1
        else:
            failed_ids.append(payment.id)
    logger.info(
        "reconcile.end",
        task_id=self.request.id,
        batch_id=batch_id,
        succeeded=succeeded,
        failed_count=len(failed_ids),
        failed_ids=failed_ids[:50],
    )
```

**Complex — wrong**
```python  # Django 4.2+
import structlog
from celery import shared_task

logger = structlog.get_logger(__name__)


@shared_task(bind=True)
def reconcile_payments(self, batch_id):
    payments = Payment.objects.filter(batch_id=batch_id)
    for payment in payments.iterator(chunk_size=500):
        logger.info(
            "reconciling payment",
            task_id=self.request.id,
            payment=list(payment.__dict__.items()),
        )
        settle_payment(payment.id)
```

Why it fails: the loop logs the entire serialized model dict on every one of potentially millions of payments, so the task's runtime is dominated by log serialization and the log backend saturates — the instrumentation becomes the incident. Fix: log start/end with aggregate counts and a bounded sample of failed IDs, never the full body per iteration.
