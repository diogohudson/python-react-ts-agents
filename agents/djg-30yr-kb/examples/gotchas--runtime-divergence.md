# djg-30yr examples — gotchas.md § Runtime divergence
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — LocMemCache: each process has own private cache
**Simple — right**
```python  # Django 4.2+
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        "LOCATION": "redis://cache:6379/1",
    },
}
```
**Simple — wrong** — violates: "no cross-process caching is possible ... unsuitable for production"
```python
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.locmem.LocMemCache",
    },
}
```
Why it fails: under gunicorn with N workers each holds a private dict, so a `cache.delete()` in one worker leaves every other worker serving stale data — invalidation is impossible. Fix: point every correctness-bearing environment at a shared backend (Redis/memcached).

**Complex — right**
```python  # Django 4.2+
from django.core.cache import cache
from django.db import models


class FeatureFlag(models.Model):
    key = models.SlugField(unique=True)
    enabled = models.BooleanField(default=False)

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        cache.delete(f"flag:{self.key}")


def is_enabled(key):
    hit = cache.get(f"flag:{key}")
    if hit is None:
        hit = FeatureFlag.objects.filter(key=key, enabled=True).exists()
        cache.set(f"flag:{key}", hit, 300)
    return hit
```
With a shared Redis backend (settings above), the `cache.delete` in `save()` reaches every worker.

**Complex — wrong**
```python
from django.core.cache import cache
from django.db import models

CACHES = {"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}}


class FeatureFlag(models.Model):
    key = models.SlugField(unique=True)
    enabled = models.BooleanField(default=False)

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        cache.delete(f"flag:{self.key}")


def is_enabled(key):
    hit = cache.get(f"flag:{key}")
    if hit is None:
        hit = FeatureFlag.objects.filter(key=key, enabled=True).exists()
        cache.set(f"flag:{key}", hit, 300)
    return hit
```
Why it fails: the flag flip runs `save()` in worker 3, evicting only worker 3's private cache; workers 1, 2, 4 keep the stale `True`/`False` until their own 300s TTL expires — "stale for SOME requests only". Fix: run LocMemCache only where a single process owns the cache; use Redis wherever multiple workers must agree.

### §2 — Dev/test DummyCache silently untests cache-dependent features
**Simple — right**
```python  # Django 4.2+
from django.test import TestCase, override_settings


@override_settings(CACHES={"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}})
class RateLimitTests(TestCase):
    def test_second_call_is_blocked(self):
        from myapp.limits import allow
        self.assertTrue(allow("user-1"))
        self.assertFalse(allow("user-1"))
```
**Simple — wrong** — violates: "features that depend on cache hits ... are silently untested"
```python
from django.test import TestCase

CACHES = {"default": {"BACKEND": "django.core.cache.backends.dummy.DummyCache"}}


class RateLimitTests(TestCase):
    def test_second_call_is_blocked(self):
        from myapp.limits import allow
        self.assertTrue(allow("user-1"))
        self.assertFalse(allow("user-1"))
```
Why it fails: DummyCache `get()` always returns the default, so the rate limiter never records the first call and both asserts see an "empty" cache — the test passes only because caching is a no-op, not because the limiter works. Fix: override `CACHES` to LocMemCache or real Redis for tests that assert cache behavior.

**Complex — right**
```python  # Django 4.2+
from django.core.cache import cache
from django.test import TestCase, override_settings


def acquire_lock(name, ttl=30):
    return cache.add(f"lock:{name}", "1", ttl)


@override_settings(CACHES={"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}})
class LockTests(TestCase):
    def test_second_acquire_fails_while_held(self):
        self.assertTrue(acquire_lock("nightly-export"))
        self.assertFalse(acquire_lock("nightly-export"))
```
**Complex — wrong**
```python
from django.core.cache import cache
from django.test import TestCase

CACHES = {"default": {"BACKEND": "django.core.cache.backends.dummy.DummyCache"}}


def acquire_lock(name, ttl=30):
    return cache.add(f"lock:{name}", "1", ttl)


class LockTests(TestCase):
    def test_second_acquire_fails_while_held(self):
        self.assertTrue(acquire_lock("nightly-export"))
        self.assertFalse(acquire_lock("nightly-export"))
```
Why it fails: on DummyCache `cache.add` returns `True` every time (nothing is stored), so the second acquire "succeeds" and the test asserting mutual exclusion is green while the lock provides none. Fix: pin cache-dependent tests to LocMemCache/Redis via `override_settings`.

### §3 — cache.incr()/decr() not guaranteed atomic outside memcached
**Simple — right**
```python  # Django 4.2+
import redis

r = redis.Redis(host="cache", port=6379, db=2)


def hit(key):
    return r.incr(f"count:{key}")
```
**Simple — wrong** — violates: "not guaranteed to be atomic ... never build counters ... on incr() with backends implementing it as read-then-set"
```python
from django.core.cache import cache


def hit(key):
    try:
        return cache.incr(f"count:{key}")
    except ValueError:
        cache.set(f"count:{key}", 1)
        return 1
```
Why it fails: on a database or file backend `cache.incr` is read-then-write, so two concurrent requests both read the same value and both write value+1 — one increment is lost. Fix: use a backend whose incr is server-side atomic (Redis `INCR`, memcached).

**Complex — right**
```python  # Django 4.2+
import redis
from django.http import HttpResponse, HttpResponseForbidden

_r = redis.Redis(host="cache", port=6379, db=3)


def rate_limited_view(request):
    ident = request.META["REMOTE_ADDR"]
    key = f"rl:{ident}"
    count = _r.incr(key)
    if count == 1:
        _r.expire(key, 60)
    if count > 100:
        return HttpResponseForbidden("rate limit exceeded")
    return HttpResponse("ok")
```
**Complex — wrong**
```python
from django.core.cache import cache
from django.http import HttpResponse, HttpResponseForbidden


def rate_limited_view(request):
    ident = request.META["REMOTE_ADDR"]
    key = f"rl:{ident}"
    if cache.get(key) is None:
        cache.set(key, 0, 60)
    count = cache.incr(key)
    if count > 100:
        return HttpResponseForbidden("rate limit exceeded")
    return HttpResponse("ok")
```
Why it fails: on a non-atomic backend two requests can both pass the `get(key) is None` check and reset the window, and the read-then-set `incr` drops counts under load, so a client sails past the 100/min ceiling. Fix: back the limiter with a server-side-atomic INCR (Redis/memcached), not `cache.incr` on a read-then-set backend.

### §4 — Memcached rejects keys >250 chars or with whitespace
**Simple — right**
```python  # Django 4.2+
import hashlib
from django.core.cache import cache


def cache_key(raw):
    digest = hashlib.sha256(raw.encode()).hexdigest()
    return f"report:v2:{digest}"


cache.set(cache_key("very long user supplied filter string with spaces"), 1)
```
**Simple — wrong** — violates: "Memcached rejects keys >250 chars or containing whitespace/control chars ... treat CacheKeyWarning as an error in CI"
```python
from django.core.cache import cache


def cache_key(raw):
    return f"report:{raw}"


cache.set(cache_key("very long user supplied filter string with spaces"), 1)
```
Why it fails: the raw string carries spaces and can exceed 250 chars, which memcached rejects outright while other backends only emit `CacheKeyWarning` — so the write silently no-ops in production on memcached. Fix: hash + namespace the raw input into a fixed-length, whitespace-free key, and escalate `CacheKeyWarning` to an error in CI.

**Complex — right**
```python  # Django 4.2+
import hashlib
import warnings
from django.core.cache import CacheKeyWarning, cache

warnings.simplefilter("error", CacheKeyWarning)


def search_cache_key(query, page):
    digest = hashlib.sha256(f"{query}|{page}".encode()).hexdigest()
    return f"search:v1:{digest}"


def cached_search(query, page):
    key = search_cache_key(query, page)
    result = cache.get(key)
    if result is None:
        result = _run_search(query, page)
        cache.set(key, result, 120)
    return result


def _run_search(query, page):
    return []
```
**Complex — wrong**
```python
from django.core.cache import cache


def search_cache_key(query, page):
    return f"search:{query}:page{page}"


def cached_search(query, page):
    key = search_cache_key(query, page)
    result = cache.get(key)
    if result is None:
        result = _run_search(query, page)
        cache.set(key, result, 120)
    return result


def _run_search(query, page):
    return []
```
Why it fails: a user-supplied `query` with spaces or over 250 chars is embedded verbatim; memcached refuses the key, `cache.set` no-ops, and every request re-runs the expensive search while looking cached elsewhere. Fix: hash the variable parts into a bounded key and turn `CacheKeyWarning` into a CI error so portability breaks loudly.

### §5 — With DEBUG=True Django appends every SQL to connection.queries
**Simple — right**
```python  # Django 4.2+
import os

DEBUG = os.environ.get("DJANGO_DEBUG") == "1"
```
**Simple — wrong** — violates: "DEBUG=False in anything long-running"
```python
DEBUG = True


def run_worker_forever():
    while True:
        process_one_job()


def process_one_job():
    pass
```
Why it fails: with `DEBUG=True` every executed statement is appended to `connection.queries`, which never gets cleared in a non-request loop, so the process grows memory without bound until it is OOM-killed. Fix: set `DEBUG=False` in every long-running process, or call `django.db.reset_queries()` between batches when profiling deliberately.

**Complex — right**
```python  # Django 4.2+
from django.core.management.base import BaseCommand
from django.db import reset_queries
from myapp.models import Invoice


class Command(BaseCommand):
    def handle(self, *args, **options):
        qs = Invoice.objects.filter(exported=False).iterator(chunk_size=500)
        for invoice in qs:
            self._export(invoice)
            reset_queries()

    def _export(self, invoice):
        pass
```
Runs safely even if a misconfigured environment leaves `DEBUG=True`, because `reset_queries()` truncates the accumulating log each iteration.

**Complex — wrong**
```python
from django.core.management.base import BaseCommand
from myapp.models import Invoice

DEBUG = True


class Command(BaseCommand):
    def handle(self, *args, **options):
        qs = Invoice.objects.filter(exported=False).iterator(chunk_size=500)
        for invoice in qs:
            self._export(invoice)

    def _export(self, invoice):
        pass
```
Why it fails: under `DEBUG=True` the batch command streams millions of rows and every query it runs is retained in `connection.queries`, so a command meant to be memory-flat leaks linearly and gets OOM-killed mid-run. Fix: assert `DEBUG=False` in command/worker entrypoints and `reset_queries()` between batches when profiling.

### §6 — connection.queries only populated when DEBUG=True
**Simple — right**
```python  # Django 4.2+
from django.db import connection, models
from django.test import TestCase
from django.test.utils import CaptureQueriesContext


class DashboardRow(models.Model):
    active = models.BooleanField(default=False)


def _load_dashboard():
    rows = list(DashboardRow.objects.all())
    total = DashboardRow.objects.filter(active=True).count()
    return rows, total


class QueryCountTests(TestCase):
    def test_list_is_two_queries(self):
        with CaptureQueriesContext(connection) as ctx:
            _load_dashboard()
        self.assertEqual(len(ctx), 2)
```
**Simple — wrong** — violates: "query-count assertions or profilers that read it silently measure nothing under production settings"
```python
from django.db import connection


def assert_query_count(expected):
    if len(connection.queries) != expected:
        raise AssertionError("unexpected query count")
```
Why it fails: `connection.queries` is only populated when `DEBUG=True`, so under production settings it is always empty and the assertion reads zero regardless of the real query volume. Fix: use `CaptureQueriesContext` / `assertNumQueries`, which force query logging on for the measured block irrespective of `DEBUG`.

**Complex — right**
```python  # Django 4.2+
from django.test import TestCase
from myapp.models import Order


class OrderViewQueryTests(TestCase):
    def test_detail_view_query_budget(self):
        order = Order.objects.create()
        with self.assertNumQueries(3):
            self.client.get(f"/orders/{order.pk}/")
```
**Complex — wrong**
```python
from django.db import connection, reset_queries
from django.test import TestCase
from myapp.models import Order


class OrderViewQueryTests(TestCase):
    def test_detail_view_query_budget(self):
        order = Order.objects.create()
        reset_queries()
        self.client.get(f"/orders/{order.pk}/")
        self.assertLessEqual(len(connection.queries), 3)
```
Why it fails: the test runner runs with `DEBUG=False`, so `connection.queries` stays empty; `len(...) <= 3` is trivially true and the N+1 the test was written to catch ships unnoticed. Fix: assert query counts through `assertNumQueries` / `CaptureQueriesContext`, never by reading `connection.queries` directly.

### §7 — ManifestStaticFilesStorage raises ValueError for missing static reference
**Simple — right**
```python  # Django 4.2+
STORAGES = {
    "staticfiles": {
        "BACKEND": "django.contrib.staticfiles.storage.ManifestStaticFilesStorage",
    },
}
```
Every `{% static %}` target must exist in the source tree so `collectstatic` records it in `staticfiles.json`.

**Simple — wrong** — violates: "raises ValueError at runtime for any {% static %} reference missing from staticfiles.json"
```html
<img src="{% static 'img/deleted-logo.png' %}" alt="logo">
```
Why it fails: `img/deleted-logo.png` is not present at `collectstatic` time, so it is absent from the manifest, and `manifest_strict=True` makes the storage raise `ValueError` when the template resolves it — a 500 that only appears under production storage. Fix: keep the referenced asset in the source tree (or drop the reference) so `collectstatic` records it in `staticfiles.json`.

**Complex — right**
```python  # Django 4.2+
from django.test import SimpleTestCase, override_settings


@override_settings(STORAGES={"staticfiles": {"BACKEND": "django.contrib.staticfiles.storage.StaticFilesStorage"}})
class TemplateRenderTests(SimpleTestCase):
    def test_email_template_renders(self):
        from django.template.loader import render_to_string
        html = render_to_string("email/receipt.html", {"total": 10})
        self.assertIn("Receipt", html)
```
Production uses `ManifestStaticFilesStorage`; tests override to the plain storage because `collectstatic` is not part of test setup and the manifest does not exist there.

**Complex — wrong**
```python
from django.test import SimpleTestCase


class TemplateRenderTests(SimpleTestCase):
    def test_email_template_renders(self):
        from django.template.loader import render_to_string
        html = render_to_string("email/receipt.html", {"total": 10})
        self.assertIn("Receipt", html)
```
Why it fails: with `ManifestStaticFilesStorage` still active and no `staticfiles.json` generated in the test run, any `{% static %}` inside `receipt.html` raises `ValueError` — the failure is about missing manifest setup, not the template. Fix: override `STORAGES["staticfiles"]` to non-manifest storage in tests, since `collectstatic` is not run during testing.

### §8 — MIDDLEWARE is onion: request top-down, response bottom-up
**Simple — right**
```python  # Django 4.2+
from django.http import HttpResponse


class TimingMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        response["X-Handled"] = "1"
        return response
```
Always calls `get_response`, so inner layers and the view still run.

**Simple — wrong** — violates: "if one of the layers decides to short-circuit and return a response without ever calling its get_response, none of the layers ... inside that layer (including the view) will see the request"
```python
from django.http import HttpResponse


class BlanketBlockMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        return HttpResponse("maintenance", status=503)
```
Why it fails: it returns a response without ever calling `self.get_response`, so every middleware below it and the view never see the request — including auth, CSRF, and session layers. Fix: only short-circuit deliberately for the intended paths, and call `get_response` otherwise.

**Complex — right**
```python  # Django 4.2+
from django.http import JsonResponse


class MaintenanceGateMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.path.startswith("/health"):
            return self.get_response(request)
        if _in_maintenance():
            return JsonResponse({"detail": "maintenance"}, status=503)
        return self.get_response(request)


def _in_maintenance():
    return False
```
Health checks pass through; only real traffic is gated, and the pass-through branch still runs inner layers.

**Complex — wrong**
```python
from django.http import JsonResponse


class MaintenanceGateMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if _in_maintenance():
            return JsonResponse({"detail": "maintenance"}, status=503)
        return self.get_response(request)


def _in_maintenance():
    return True
```
Why it fails: when maintenance is on, the middleware returns before calling `get_response`, so `/health` and every other path short-circuit together — the load balancer sees the health endpoint as down and pulls the instance. Fix: whitelist the pass-through paths and call `get_response` for them so inner layers still run.

### §9 — Enforce documented middleware order: SessionMiddleware before Auth
**Simple — right**
```python  # Django 4.2+
MIDDLEWARE = [
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
]
```
**Simple — wrong** — violates: "it must run after SessionMiddleware"
```python
MIDDLEWARE = [
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
]
```
Why it fails: `AuthenticationMiddleware` reads the authenticated user out of the session, so running it before `SessionMiddleware` populates `request.session` means `request.user` cannot be resolved. Fix: order `SessionMiddleware` before `AuthenticationMiddleware`.

**Complex — right**
```python  # Django 4.2+
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.middleware.cache.UpdateCacheMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.middleware.cache.FetchFromCacheMiddleware",
]
```
`UpdateCacheMiddleware` sits before the Vary-modifying `SessionMiddleware`, and `FetchFromCacheMiddleware` sits after all Vary-modifiers.

**Complex — wrong**
```python
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.middleware.cache.FetchFromCacheMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.cache.UpdateCacheMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
]
```
Why it fails: `FetchFromCacheMiddleware` runs before `SessionMiddleware` sets the Vary/Cookie header, and `UpdateCacheMiddleware` runs after it, so cached variants are keyed without the session cookie — one user's cached page can be served to another. Fix: `UpdateCacheMiddleware` first, all Vary-modifiers (Session/GZip/Locale) between, `FetchFromCacheMiddleware` last.

### §10 — GZipMiddleware exposes responses to BREACH-class attacks
**Simple — right**
```python  # Django 4.2+
from django.middleware.gzip import GZipMiddleware


class BreachPaddedGzipMiddleware(GZipMiddleware):
    max_random_bytes = 256


MIDDLEWARE = [
    "path.to.BreachPaddedGzipMiddleware",
    "django.middleware.common.CommonMiddleware",
]
```
Django's Heal-The-Breach random padding is tuned by overriding the `max_random_bytes` class attribute on a `GZipMiddleware` subclass; it is not a settings variable.

**Simple — wrong** — violates: "never gzip responses that mix secrets with attacker-reflected input"
```python
from django.http import HttpResponse
from django.views.decorators.gzip import gzip_page


@gzip_page
def echo_view(request):
    token = request.session["csrf_secret"]
    reflected = request.GET.get("q", "")
    return HttpResponse(f"{token}{reflected}")
```
Why it fails: compressing a body that concatenates a secret with attacker-controlled `q` leaks the secret through compressed-length differences (BREACH). Fix: do not gzip responses that combine secrets with reflected input; drop `@gzip_page` on such views.

**Complex — right**
```python  # Django 4.2+
from django.http import JsonResponse
from django.utils.decorators import method_decorator
from django.views import View
from django.views.decorators.gzip import gzip_page


@method_decorator(gzip_page, name="dispatch")
class PublicCatalogView(View):
    def get(self, request):
        return JsonResponse({"items": _catalog()})


class AccountTokenView(View):
    def get(self, request):
        return JsonResponse({"api_token": request.user.auth_token.key})


def _catalog():
    return []
```
Public catalog data is safe to compress; the token endpoint (secret plus request-influenced routing) is deliberately left uncompressed.

**Complex — wrong**
```python
from django.http import JsonResponse
from django.utils.decorators import method_decorator
from django.views import View
from django.views.decorators.gzip import gzip_page


@method_decorator(gzip_page, name="dispatch")
class AccountTokenView(View):
    def get(self, request):
        query = request.GET.get("name", "")
        return JsonResponse({"greeting": query, "api_token": request.user.auth_token.key})
```
Why it fails: the compressed response mixes the secret `api_token` with attacker-reflected `name`, so an attacker who watches ciphertext length across guesses reconstructs the token byte by byte. Fix: never gzip a response that mixes secrets with reflected input; remove compression from that endpoint.

### §11 — Long-running processes must call close_old_connections()
**Simple — right**
```python  # Django 4.2+
from django.db import close_old_connections


def daemon_loop():
    while True:
        close_old_connections()
        _process_batch()
        close_old_connections()


def _process_batch():
    pass
```
**Simple — wrong** — violates: "hand-rolled daemons, threads, and long management commands MUST call django.db.close_old_connections() at loop boundaries themselves"
```python
def daemon_loop():
    while True:
        _process_batch()


def _process_batch():
    pass
```
Why it fails: Django only recycles connections at request boundaries; a hand-rolled daemon has no such boundary, so a connection opened in the loop stays open past `CONN_MAX_AGE` and past DB-side idle timeouts, eventually failing with a stale socket. Fix: call `close_old_connections()` at each loop boundary.

**Complex — right**
```python  # Django 4.2+
import threading
from django.db import close_old_connections
from myapp.models import Notification


def send_worker(user_ids):
    for uid in user_ids:
        Notification.objects.create(user_id=uid, kind="digest")
    close_old_connections()


def fan_out(batches):
    threads = [threading.Thread(target=send_worker, args=(b,)) for b in batches]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
```
Each spawned thread closes the connection it opened when its work finishes.

**Complex — wrong**
```python
import threading
from myapp.models import Notification


def send_worker(user_ids):
    for uid in user_ids:
        Notification.objects.create(user_id=uid, kind="digest")


def fan_out(batches):
    threads = [threading.Thread(target=send_worker, args=(b,)) for b in batches]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
```
Why it fails: each thread inherits no connection management, so the connection it opens is never recycled and leaks until process exit; under repeated fan-out the pool exhausts and new work fails to connect. Fix: call `close_old_connections()` at the end of every spawned thread's body.

### §12 — CONN_MAX_AGE is per-thread; set CONN_HEALTH_CHECKS=True
**Simple — right**
```python  # Django 4.2+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 60,
        "CONN_HEALTH_CHECKS": True,
    },
}
```
**Simple — wrong** — violates: "Set CONN_HEALTH_CHECKS=True ... so a server-side-terminated connection is verified"
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 600,
    },
}
```
Why it fails: with persistent connections and no health check, a connection the server terminated during a restart/failover is reused blindly and the first query raises `InterfaceError`. Fix: set `CONN_HEALTH_CHECKS=True` so a dead persistent connection is verified and replaced before use.

**Complex — right**
```python  # Django 4.2+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "USER": "app",
        "HOST": "db-proxy",
        "CONN_MAX_AGE": 30,
        "CONN_HEALTH_CHECKS": True,
    },
}
```
`CONN_MAX_AGE` (30s) is below a 5-minute proxy idle timeout, and health checks catch any connection the proxy dropped early.

**Complex — wrong**
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "USER": "app",
        "HOST": "db-proxy",
        "CONN_MAX_AGE": 900,
    },
}
```
Why it fails: a 900s max age outlives a 5-minute proxy idle timeout, so Django holds connections the proxy has already closed, and without health checks the next query serves "server closed the connection unexpectedly". Fix: keep `CONN_MAX_AGE` below the proxy/DB idle timeout and enable `CONN_HEALTH_CHECKS`.

### §13 — ASGI: disable persistent connections; use pool
**Simple — right**
```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 0,
        "OPTIONS": {"pool": True},
    },
}
```
**Simple — wrong** — violates: "When using ASGI, persistent connections should be disabled"
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 600,
    },
}
```
Why it fails: under ASGI, persistent connections (`CONN_MAX_AGE` > 0) are unsafe across the concurrency model; the recommended approach is to disable persistence and let the backend pool manage reuse. Fix: set `CONN_MAX_AGE=0` and use `OPTIONS={"pool": True}` on PostgreSQL.

**Complex — right**
```python  # Django 5.1+
import os

ASGI_APPLICATION = "config.asgi.application"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "CONN_MAX_AGE": 0,
        "CONN_HEALTH_CHECKS": True,
        "OPTIONS": {"pool": {"min_size": 2, "max_size": 10}},
    },
}
```
Persistence is off and psycopg 3's pool (via `psycopg-pool`) manages connection reuse.

**Complex — wrong**
```python
import os

ASGI_APPLICATION = "config.asgi.application"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "CONN_MAX_AGE": 300,
    },
}
```
Why it fails: an ASGI deployment with `CONN_MAX_AGE=300` and no pool pins persistent connections against a concurrency model Django tells you to disable persistence for. Fix: set `CONN_MAX_AGE=0` and configure the backend pool via `OPTIONS={"pool": ...}` (psycopg 3 + psycopg-pool).

### §14 — Calling ORM from event loop raises SynchronousOnlyOperation
**Simple — right**
```python  # Django 4.2+
from myapp.models import Article


async def article_titles():
    titles = []
    async for article in Article.objects.all():
        titles.append(article.title)
    return titles
```
**Simple — wrong** — violates: "You cannot call this from an async context - use a thread or sync_to_async"
```python
from myapp.models import Article


async def article_titles():
    return [a.title for a in Article.objects.all()]
```
Why it fails: iterating a synchronous queryset inside an `async def` executes the DB call on the running event loop, which raises `SynchronousOnlyOperation`. Fix: use the async iterator (`async for`) or the a-prefixed methods, or wrap the sync block in `sync_to_async`.

**Complex — right**
```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.http import JsonResponse
from myapp.models import Order


def _summarize(user_id):
    orders = list(Order.objects.filter(user_id=user_id).values("id", "total"))
    return {"count": len(orders), "orders": orders}


async def order_summary(request, user_id):
    data = await sync_to_async(_summarize)(user_id)
    return JsonResponse(data)
```
All ORM access is encapsulated in the sync `_summarize`, called via `sync_to_async`.

**Complex — wrong**
```python
from django.http import JsonResponse
from myapp.models import Order


async def order_summary(request, user_id):
    orders = list(Order.objects.filter(user_id=user_id).values("id", "total"))
    return JsonResponse({"count": len(orders), "orders": orders})
```
Why it fails: the `list(...)` forces synchronous ORM evaluation directly inside the async view, on the event loop, raising `SynchronousOnlyOperation` at request time. Fix: move the ORM block into a sync function and `await sync_to_async(...)` it, or use a-prefixed methods.

### §15 — sync_to_async thread_sensitive=True serializes onto one thread
**Simple — right**
```python  # Django 4.2+
from asgiref.sync import sync_to_async
from myapp.models import Account


def _debit(account_id, amount):
    acct = Account.objects.get(pk=account_id)
    acct.balance -= amount
    acct.save(update_fields=["balance"])


async def debit(account_id, amount):
    await sync_to_async(_debit)(account_id, amount)
```
Defaults to `thread_sensitive=True`, keeping all ORM work on the single sensitive thread.

**Simple — wrong** — violates: "thread_sensitive=False on ORM code passes connection objects across threads and will raise DatabaseError"
```python
from asgiref.sync import sync_to_async
from django.db import connections


async def debit(account_id, amount):
    conn = await sync_to_async(lambda: connections["default"], thread_sensitive=False)()
    with conn.cursor() as cur:
        cur.execute(
            "UPDATE app_account SET balance = balance - %s WHERE id = %s",
            [amount, account_id],
        )
```
Why it fails: `thread_sensitive=False` resolves the `connections["default"]` wrapper on the wrapping thread; the returned `conn` is then used from the async thread via `conn.cursor()`, but a DatabaseWrapper created in a thread can only be used in that same thread, so the cross-thread use raises `DatabaseError`. Fix: keep all DB access inside a single sync function wrapped with the default `thread_sensitive=True`.

**Complex — right**
```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.http import JsonResponse
from myapp.models import Invoice


def _mark_paid(invoice_ids):
    Invoice.objects.filter(pk__in=invoice_ids).update(status="paid")
    return Invoice.objects.filter(pk__in=invoice_ids).count()


async def settle(request):
    ids = request.GET.getlist("id")
    n = await sync_to_async(_mark_paid)(ids)
    return JsonResponse({"settled": n})
```
Both ORM statements live in one sync function under the default thread-sensitive wrapping, so they share one connection.

**Complex — wrong**
```python
from asgiref.sync import sync_to_async
from django.db import connections
from django.http import JsonResponse


def _get_connection():
    return connections["default"]


async def settle(request):
    ids = request.GET.getlist("id")
    conn = await sync_to_async(_get_connection, thread_sensitive=False)()
    with conn.cursor() as cur:
        cur.execute(
            "UPDATE app_invoice SET status = 'paid' WHERE id = ANY(%s)",
            [ids],
        )
    return JsonResponse({"paid": ids})
```
Why it fails: `thread_sensitive=False` runs `_get_connection` on a pool thread and returns the DatabaseWrapper created there; using `conn.cursor()` from the async thread is a use of a wrapper on a thread other than its creating thread, which the docs say raises `DatabaseError`. Fix: keep the default `thread_sensitive=True` and encapsulate all DB access inside the wrapped function.

### §16 — Transactions do not work in async mode
**Simple — right**
```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.db import transaction
from myapp.models import Ledger


def _post_entry(amount):
    with transaction.atomic():
        Ledger.objects.create(kind="debit", amount=amount)
        Ledger.objects.create(kind="credit", amount=amount)


async def post_entry(amount):
    await sync_to_async(_post_entry)(amount)
```
**Simple — wrong** — violates: "transaction.atomic around await points is wrong"
```python
from django.db import transaction
from myapp.models import Ledger


async def post_entry(amount):
    async with transaction.atomic():
        await Ledger.objects.acreate(kind="debit", amount=amount)
        await Ledger.objects.acreate(kind="credit", amount=amount)
```
Why it fails: `transaction.atomic()` is sync-only — `Atomic` exposes `__enter__`/`__exit__` but no `__aenter__`, so the `async with` entry raises instead of providing a transaction around the awaits; Django does not support transactions in async mode. Fix: write the transactional unit as one sync function (`with transaction.atomic():`) and call it via `sync_to_async`.

**Complex — right**
```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.db import transaction
from django.http import JsonResponse
from myapp.models import Account, Transfer


def _transfer(src_id, dst_id, amount):
    with transaction.atomic():
        src = Account.objects.select_for_update().get(pk=src_id)
        dst = Account.objects.select_for_update().get(pk=dst_id)
        src.balance -= amount
        dst.balance += amount
        src.save(update_fields=["balance"])
        dst.save(update_fields=["balance"])
        Transfer.objects.create(src=src, dst=dst, amount=amount)


async def transfer(request, src_id, dst_id, amount):
    await sync_to_async(_transfer)(src_id, dst_id, amount)
    return JsonResponse({"ok": True})
```
The whole atomic unit — locks, updates, and the audit row — is one sync function.

**Complex — wrong**
```python
from django.db import transaction
from django.http import JsonResponse
from myapp.models import Account, Transfer


async def transfer(request, src_id, dst_id, amount):
    async with transaction.atomic():
        src = await Account.objects.aget(pk=src_id)
        dst = await Account.objects.aget(pk=dst_id)
        src.balance -= amount
        dst.balance += amount
        await src.asave(update_fields=["balance"])
        await dst.asave(update_fields=["balance"])
        await Transfer.objects.acreate(src=src, dst=dst, amount=amount)
    return JsonResponse({"ok": True})
```
Why it fails: `transaction.atomic()` has no `__aenter__`, so `async with` cannot enter it from `async` context — entering raises rather than delivering a rollback guarantee across the `await` points, because Django does not support transactions in async mode. Fix: put the entire transactional sequence (select_for_update locks, balance writes, audit row) in a single sync function invoked through `sync_to_async`.

### §17 — NEVER ship DJANGO_ALLOW_ASYNC_UNSAFE in production
**Simple — right**
```python  # Django 4.2+
from asgiref.sync import sync_to_async
from myapp.models import Report


async def build_report(report_id):
    return await sync_to_async(_render)(report_id)


def _render(report_id):
    return Report.objects.get(pk=report_id).body
```
**Simple — wrong** — violates: "NEVER ship DJANGO_ALLOW_ASYNC_UNSAFE ... do not use this in production environments"
```python
import os

os.environ["DJANGO_ALLOW_ASYNC_UNSAFE"] = "1"


async def build_report(report_id):
    from myapp.models import Report
    return Report.objects.get(pk=report_id).body
```
Why it fails: `DJANGO_ALLOW_ASYNC_UNSAFE` disables the async-safety guard, allowing blocking ORM calls on the event loop and exposing the process to data loss/corruption under concurrent load; it exists for notebooks only. Fix: remove the env var and wrap sync ORM work in `sync_to_async`.

**Complex — right**
```python  # Django 4.2+
from asgiref.sync import sync_to_async
from django.http import JsonResponse
from myapp.models import Job


def _enqueue(payload):
    job = Job.objects.create(payload=payload, status="queued")
    return job.pk


async def enqueue(request):
    import json
    payload = json.loads(request.body)
    job_id = await sync_to_async(_enqueue)(payload)
    return JsonResponse({"job_id": job_id})
```
No unsafe flag; the ORM write is isolated in a sync function.

**Complex — wrong**
```python
import os
import json

os.environ.setdefault("DJANGO_ALLOW_ASYNC_UNSAFE", "1")

from django.http import JsonResponse
from myapp.models import Job


async def enqueue(request):
    payload = json.loads(request.body)
    job = Job.objects.create(payload=payload, status="queued")
    return JsonResponse({"job_id": job.pk})
```
Why it fails: setting `DJANGO_ALLOW_ASYNC_UNSAFE` at import time silences the guard for the whole service, so a blocking `create()` runs on the event loop under load with corruption risk and no symptom until concurrency spikes. Fix: never set the flag in service code; wrap ORM calls in `sync_to_async`.
