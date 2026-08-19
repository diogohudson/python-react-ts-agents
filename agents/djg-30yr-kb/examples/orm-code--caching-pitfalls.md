# djg-30yr examples — orm-code.md § Caching pitfalls
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Layer choice: per-site cache middleware for anonymous
**Simple — right**
```python
from django.views.decorators.cache import cache_page
from django.views.decorators.vary import vary_on_cookie
from django.utils.decorators import method_decorator
from django.views.generic import TemplateView


@method_decorator(cache_page(300), name="dispatch")
class MarketingHomeView(TemplateView):
    template_name = "marketing/home.html"
```

**Simple — wrong** — violates: "Never `cache_page` a view rendering user-specific data without `vary_on_cookie`"
```python
from django.views.decorators.cache import cache_page
from django.utils.decorators import method_decorator
from django.views.generic import TemplateView


@method_decorator(cache_page(300), name="dispatch")
class AccountDashboardView(TemplateView):
    template_name = "account/dashboard.html"

    def get_context_data(self, **kwargs):
        context = super().get_context_data(**kwargs)
        context["account"] = self.request.user.account
        return context
```
Why it fails: `cache_page` keys only on the URL and headers named in `Vary`, so the first authenticated visitor's rendered page is stored and replayed to every other logged-in visitor at the same URL. Fix: add `vary_on_cookie` (or a per-user `cache.get/set` key) so the session cookie enters the cache key.

**Complex — right**
```python
from django.db import models
from django.views.decorators.cache import cache_page
from django.views.decorators.vary import vary_on_cookie
from django.utils.decorators import method_decorator
from django.core.cache import cache
from rest_framework.views import APIView
from rest_framework.response import Response


class PricingTier(models.Model):
    name = models.CharField(max_length=64)
    monthly_cents = models.PositiveIntegerField()
    is_public = models.BooleanField(default=True)


class PricingTierQuerySet(models.QuerySet):
    def public_ordered(self):
        return self.filter(is_public=True).order_by("monthly_cents")


PricingTier.objects = PricingTierQuerySet.as_manager()


@method_decorator(cache_page(600), name="dispatch")
@method_decorator(vary_on_cookie, name="dispatch")
class PublicPricingPage(APIView):
    def get(self, request):
        rows = list(PricingTier.objects.public_ordered().values("name", "monthly_cents"))
        return Response({"tiers": rows})


def personalized_quote(request):
    key = f"quote:{request.user.pk}"
    payload = cache.get(key)
    if payload is None:
        payload = _build_quote(request.user)
        cache.set(key, payload, 300)
    return payload
```

**Complex — wrong**
```python
from django.db import models
from django.views.decorators.cache import cache_page
from django.utils.decorators import method_decorator
from rest_framework.views import APIView
from rest_framework.response import Response


class PricingTier(models.Model):
    name = models.CharField(max_length=64)
    monthly_cents = models.PositiveIntegerField()


@method_decorator(cache_page(600), name="dispatch")
class PricingPage(APIView):
    def get(self, request):
        discount = request.user.negotiated_discount_cents
        rows = [
            {"name": t.name, "monthly_cents": t.monthly_cents - discount}
            for t in PricingTier.objects.all()
        ]
        return Response({"tiers": rows})
```
Why it fails: the response is personalized by `request.user.negotiated_discount_cents`, yet `cache_page` with no `vary_on_cookie` stores one variant per URL, so the first customer's negotiated pricing is served to unrelated accounts. Fix: move personalized computation to a per-user `cache.get/set` key and reserve `cache_page` for the anonymous, identical-for-all response.

### §2 — Stampede: cache.get_or_set NOT stampede-safe
**Simple — right**
```python
from django.core.cache import cache


def get_report():
    key = "expensive_report"
    value = cache.get(key)
    if value is not None:
        return value
    lock_key = "expensive_report:lock"
    if cache.add(lock_key, 1, 30):
        try:
            current = cache.get(key)
            cache.set(f"{key}:stale", current, 300)
            value = _compute_report()
            cache.set(key, value, 300)
        finally:
            cache.delete(lock_key)
        return value
    stale = cache.get(f"{key}:stale")
    return stale if stale is not None else _compute_report()
```

**Simple — wrong** — violates: "`cache.get_or_set(key, callable, timeout)` is NOT stampede-safe"
```python
from django.core.cache import cache


def get_report():
    return cache.get_or_set("expensive_report", _compute_report, 300)
```
Why it fails: `get_or_set` has no lock — the instant the hot key expires, every concurrent request sees a miss and runs `_compute_report()` at once (dogpile), so a heavy recompute is multiplied by concurrency and can knock the origin over. Fix: guard the recompute with a SETNX lock (`cache.add(lock_key, 1, ttl)`) so only the winner recomputes.

**Complex — right**
```python
import random
from django.core.cache import cache
from celery import shared_task


SOFT_TTL = 300
HARD_TTL = 1800


def leaderboard_snapshot():
    key = "leaderboard:v1"
    envelope = cache.get(key)
    now = _epoch_now()
    if envelope and envelope["soft_expires_at"] > now:
        return envelope["data"]
    lock_key = "leaderboard:v1:lock"
    if cache.add(lock_key, 1, 60):
        refresh_leaderboard.delay()
    if envelope:
        return envelope["data"]
    return _rebuild_and_store(key)


@shared_task
def refresh_leaderboard():
    _rebuild_and_store("leaderboard:v1")


def _rebuild_and_store(key):
    data = _compute_leaderboard()
    now = _epoch_now()
    jitter = random.randint(0, 60)
    cache.set(
        key,
        {"data": data, "soft_expires_at": now + SOFT_TTL + jitter},
        HARD_TTL,
    )
    cache.delete(f"{key}:lock")
    return data
```

**Complex — wrong**
```python
from django.core.cache import cache
from rest_framework.views import APIView
from rest_framework.response import Response


class LeaderboardView(APIView):
    def get(self, request):
        data = cache.get_or_set("leaderboard:v1", self._compute, 300)
        return Response(data)

    def _compute(self):
        return _compute_leaderboard()
```
Why it fails: under load, the 300-second expiry lands while many requests are in flight; `get_or_set` lets all of them execute `_compute_leaderboard()` simultaneously, and with no jitter every key on the same schedule expires together (synchronized dogpile). Fix: serve stale-while-revalidate behind a `cache.add` lock and add TTL jitter so refreshes stagger.

### §3 — Invalidation by version: cache.incr_version orphans old entries
**Simple — right**
```python
from django.core.cache import cache


def catalog_version():
    return cache.get_or_set("catalog:version", 1, None)


def get_catalog_page(page):
    key = f"catalog:page:{page}"
    return cache.get(key, version=catalog_version())


def invalidate_catalog():
    cache.incr_version("catalog:version")
```

**Simple — wrong** — violates: "`cache.incr_version(key)` or bumping a namespace version key orphans all old entries at once"
```python
from django.core.cache import cache


def get_catalog_page(page):
    key = f"catalog:page:{page}"
    version = cache.incr_version("catalog:version")
    return cache.get(key, version=version)
```
Why it fails: `incr_version` bumps the shared namespace version on every read, so an entry written under version N is orphaned before the next read at version N+1 can hit it — the backend never serves a stored value and old-version entries pile up until eviction. Fix: read a stable namespace version on the get path and call `incr_version` only from the write/invalidation path.

**Complex — right**
```python
from django.db import models, transaction
from django.core.cache import cache


class Category(models.Model):
    slug = models.SlugField(unique=True)


class Product(models.Model):
    category = models.ForeignKey(Category, on_delete=models.CASCADE, related_name="products")
    name = models.CharField(max_length=200)


def _ns_key(category_id):
    return f"catalog:cat:{category_id}:version"


def category_products(category_id):
    version = cache.get_or_set(_ns_key(category_id), 1, None)
    cache_key = f"catalog:cat:{category_id}:products"
    rows = cache.get(cache_key, version=version)
    if rows is None:
        rows = list(
            Product.objects.filter(category_id=category_id).values("id", "name")
        )
        cache.set(cache_key, rows, 3600, version=version)
    return rows


def touch_category(category_id):
    with transaction.atomic():
        transaction.on_commit(lambda: cache.incr_version(_ns_key(category_id)))
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache


class Category(models.Model):
    slug = models.SlugField(unique=True)


class Product(models.Model):
    category = models.ForeignKey(Category, on_delete=models.CASCADE, related_name="products")
    name = models.CharField(max_length=200)


def category_products(category_id):
    version = cache.incr_version(f"catalog:cat:{category_id}:version")
    cache_key = f"catalog:cat:{category_id}:products"
    rows = cache.get(cache_key, version=version)
    if rows is None:
        rows = list(Product.objects.filter(category_id=category_id).values("id", "name"))
        cache.set(cache_key, rows, 3600, version=version)
    return rows
```
Why it fails: calling `incr_version` on every read advances the namespace version each request, so the entry written under version N is orphaned before the next read at version N+1 can hit it — the cache never serves a stored value and old versions pile up until eviction. Fix: read a fixed namespace version on the get path and reserve `incr_version` for the write path.

### §4 — Atomic primitives: cache.add sets only if absent; incr/decr atomic ONLY on Redis
**Simple — right**
```python
from django.core.cache import cache


def acquire_once(resource_id):
    return cache.add(f"lock:{resource_id}", 1, 30)
```

**Simple — wrong** — violates: "`cache.incr`/`decr` are atomic ONLY on backends with native support ... never build counters on non-atomic `incr`"
```python
from django.core.cache import cache


def record_hit(page_id):
    key = f"hits:{page_id}"
    if cache.get(key) is None:
        cache.set(key, 0)
    cache.incr(key)
```
Why it fails: the `get`/`set`/`incr` sequence is three separate round trips, so two concurrent callers both see `None`, both `set(0)`, and one increment is lost; `incr` is only atomic on Redis/Memcached and is not a substitute for a durable counter. Fix: initialize with `cache.add(key, 0)` and rely on the backend's native atomic `incr`, or move the counter to a database `F()` update.

**Complex — right**
```python
from django.db import models
from django.core.cache import cache
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework import status


class ApiClient(models.Model):
    token = models.CharField(max_length=64, unique=True)
    daily_quota = models.PositiveIntegerField(default=1000)


class QuotaCountView(APIView):
    def post(self, request):
        client = request.auth_client
        key = f"quota:{client.id}:{_today_iso()}"
        cache.add(key, 0, 86400)
        used = cache.incr(key)
        if used > client.daily_quota:
            return Response(status=status.HTTP_429_TOO_MANY_REQUESTS)
        return Response({"used": used})
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework import status


class ApiClient(models.Model):
    token = models.CharField(max_length=64, unique=True)
    daily_quota = models.PositiveIntegerField(default=1000)


class QuotaCountView(APIView):
    def post(self, request):
        client = request.auth_client
        key = f"quota:{client.id}:{_today_iso()}"
        used = cache.get(key, 0)
        used += 1
        cache.set(key, used, 86400)
        if used > client.daily_quota:
            return Response(status=status.HTTP_429_TOO_MANY_REQUESTS)
        return Response({"used": used})
```
Why it fails: the read-modify-write (`get` → `+= 1` → `set`) is not atomic, so simultaneous requests read the same `used`, both write `used+1`, and the quota counter undercounts — the hard limit leaks. Fix: seed with `cache.add(key, 0, ttl)` then use the backend-atomic `cache.incr(key)`.

### §5 — LocMemCache is per-process — invalidation never reaches others
**Simple — right**
```python
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",  # Django 4.0+
        "LOCATION": "redis://cache:6379/1",
    }
}
```

**Simple — wrong** — violates: "`LocMemCache` is per-process ... not a production choice"
```python
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.locmem.LocMemCache",
        "LOCATION": "prod-shared",
    }
}
```
Why it fails: `LocMemCache` stores entries in the memory of one worker process; with several gunicorn/celery workers, a `cache.delete` from one process leaves every other process serving its own stale copy. Fix: point the production `default` alias at a shared network backend (Redis/Memcached).

**Complex — right**
```python
from django.db import models, transaction
from django.core.cache import cache


class FeatureFlag(models.Model):
    key = models.CharField(max_length=100, unique=True)
    is_enabled = models.BooleanField(default=False)


def flag_enabled(flag_key):
    cache_key = f"flag:{flag_key}"
    value = cache.get(cache_key)
    if value is None:
        value = FeatureFlag.objects.filter(key=flag_key, is_enabled=True).exists()
        cache.set(cache_key, value, 600)
    return value


def set_flag(flag_key, enabled):
    with transaction.atomic():
        FeatureFlag.objects.update_or_create(
            key=flag_key, defaults={"is_enabled": enabled}
        )
        transaction.on_commit(lambda: cache.delete(f"flag:{flag_key}"))
```
The production `default` cache alias is Redis, so the `cache.delete` in `set_flag` propagates to every web and worker process reading `flag_enabled`.

**Complex — wrong**
```python
from django.db import models, transaction
from django.core.cache import cache


class FeatureFlag(models.Model):
    key = models.CharField(max_length=100, unique=True)
    is_enabled = models.BooleanField(default=False)


def flag_enabled(flag_key):
    cache_key = f"flag:{flag_key}"
    value = cache.get(cache_key)
    if value is None:
        value = FeatureFlag.objects.filter(key=flag_key, is_enabled=True).exists()
        cache.set(cache_key, value, 600)
    return value


def set_flag(flag_key, enabled):
    with transaction.atomic():
        FeatureFlag.objects.update_or_create(
            key=flag_key, defaults={"is_enabled": enabled}
        )
        transaction.on_commit(lambda: cache.delete(f"flag:{flag_key}"))


CACHES = {
    "default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}
}
```
Why it fails: the invalidation logic is correct, but with `LocMemCache` the `cache.delete` only clears the process that handled the toggle request; the web worker that serves the next `flag_enabled` read holds its own untouched copy and returns the old flag for up to the full 600-second TTL. Fix: switch the production `default` alias to Redis/Memcached so `cache.delete` reaches all processes.

### §6 — Cache querysets as dicts not objects
**Simple — right**
```python
from django.db import models
from django.core.cache import cache


class Author(models.Model):
    name = models.CharField(max_length=120)


def top_authors():
    key = "top_authors"
    rows = cache.get(key)
    if rows is None:
        rows = list(Author.objects.order_by("name").values("id", "name"))
        cache.set(key, rows, 600)
    return rows
```

**Simple — wrong** — violates: "caching a lazy queryset pickles the ENTIRE result cache and unpickling re-creates stale model instances"
```python
from django.db import models
from django.core.cache import cache


class Author(models.Model):
    name = models.CharField(max_length=120)


def top_authors():
    key = "top_authors"
    qs = cache.get(key)
    if qs is None:
        qs = Author.objects.order_by("name")
        cache.set(key, qs, 600)
    return qs
```
Why it fails: pickling a `QuerySet` forces evaluation and stores the entire `_result_cache` of full model instances, and unpickling rebuilds detached `Author` objects frozen at write time — heavier payload and stale snapshots than needed. Fix: cache primitive dicts/lists produced with `.values()`.

**Complex — right**
```python
from django.db import models
from django.core.cache import cache
from rest_framework.views import APIView
from rest_framework.response import Response


class Region(models.Model):
    name = models.CharField(max_length=80)


class Store(models.Model):
    region = models.ForeignKey(Region, on_delete=models.CASCADE, related_name="stores")
    name = models.CharField(max_length=120)
    is_open = models.BooleanField(default=True)


class RegionStoreDirectoryView(APIView):
    def get(self, request, region_id):
        key = f"region_directory:{region_id}"
        rows = cache.get(key)
        if rows is None:
            rows = list(
                Store.objects.filter(region_id=region_id, is_open=True)
                .order_by("name")
                .values("id", "name", "region__name")
            )
            cache.set(key, rows, 900)
        return Response({"stores": rows})
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache
from rest_framework.views import APIView
from rest_framework.response import Response


class Region(models.Model):
    name = models.CharField(max_length=80)


class Store(models.Model):
    region = models.ForeignKey(Region, on_delete=models.CASCADE, related_name="stores")
    name = models.CharField(max_length=120)
    is_open = models.BooleanField(default=True)


class RegionStoreDirectoryView(APIView):
    def get(self, request, region_id):
        key = f"region_directory:{region_id}"
        stores = cache.get(key)
        if stores is None:
            stores = Store.objects.filter(region_id=region_id, is_open=True).order_by("name")
            cache.set(key, stores, 900)
        return Response({"stores": [{"id": s.id, "name": s.name} for s in stores]})
```
Why it fails: `cache.set(key, stores, ...)` pickles the evaluated queryset's full result cache of `Store` instances; on a hit, unpickled instances carry `is_open` values frozen at write time, so a store closed after caching still renders as listed. Fix: materialize with `.values(...)` and cache the resulting list of dicts.

### §7 — Every cache.set MUST have paired tested invalidation via transaction.on_commit
**Simple — right**
```python
from django.db import models, transaction
from django.core.cache import cache


class Setting(models.Model):
    key = models.CharField(max_length=100, unique=True)
    value = models.CharField(max_length=255)


def save_setting(setting_key, value):
    with transaction.atomic():
        Setting.objects.update_or_create(key=setting_key, defaults={"value": value})
        transaction.on_commit(lambda: cache.delete(f"setting:{setting_key}"))
```

**Simple — wrong** — violates: "Every `cache.set` MUST have a paired, tested invalidation trigger"
```python
from django.db import models
from django.core.cache import cache


class Setting(models.Model):
    key = models.CharField(max_length=100, unique=True)
    value = models.CharField(max_length=255)


def get_setting(setting_key):
    cache_key = f"setting:{setting_key}"
    value = cache.get(cache_key)
    if value is None:
        value = Setting.objects.get(key=setting_key).value
        cache.set(cache_key, value, None)
    return value
```
Why it fails: the value is cached with `timeout=None` (cache forever) and nothing deletes it on write, so once a setting changes the reader keeps returning the old value indefinitely. Fix: add a paired `transaction.on_commit(lambda: cache.delete(cache_key))` on every write path, or use a short TTL.

**Complex — right**
```python
from django.db import models, transaction
from django.core.cache import cache
from celery import shared_task


class Article(models.Model):
    slug = models.SlugField(unique=True)
    body = models.TextField()
    is_published = models.BooleanField(default=False)


def rendered_article(slug):
    key = f"article:render:{slug}"
    html = cache.get(key)
    if html is None:
        article = Article.objects.get(slug=slug, is_published=True)
        html = _render_markdown(article.body)
        cache.set(key, html, 3600)
    return html


@shared_task
def bulk_republish(slugs):
    with transaction.atomic():
        Article.objects.filter(slug__in=slugs).update(is_published=True)
        transaction.on_commit(
            lambda: cache.delete_many([f"article:render:{s}" for s in slugs])
        )
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache
from django.db.models.signals import post_save
from django.dispatch import receiver
from celery import shared_task


class Article(models.Model):
    slug = models.SlugField(unique=True)
    body = models.TextField()
    is_published = models.BooleanField(default=False)


def rendered_article(slug):
    key = f"article:render:{slug}"
    html = cache.get(key)
    if html is None:
        article = Article.objects.get(slug=slug, is_published=True)
        html = _render_markdown(article.body)
        cache.set(key, html, None)
    return html


@receiver(post_save, sender=Article)
def _bust_article_cache(sender, instance, **kwargs):
    cache.delete(f"article:render:{instance.slug}")


@shared_task
def bulk_republish(slugs):
    Article.objects.filter(slug__in=slugs).update(is_published=True)
```
Why it fails: the only invalidation hangs off `post_save`, but `bulk_republish` uses `QuerySet.update()`, which does not emit `post_save` — combined with `timeout=None`, republished articles keep serving the pre-edit render forever. Fix: attach invalidation to the write itself via `transaction.on_commit(cache.delete_many(...))` on every mutation path, including bulk updates, and cover it with a test.

### §8 — Fragment caching around per-user content without user vary-arg
**Simple — right**
```html
{% load cache %}
{% cache 500 sidebar request.user.pk %}
  <p>Signed in as {{ request.user.username }}</p>
{% endcache %}
```

**Simple — wrong** — violates: "Fragment caching around per-user content without a user vary-arg ... leaks one user's fragment to everyone"
```html
{% load cache %}
{% cache 500 sidebar %}
  <p>Signed in as {{ request.user.username }}</p>
{% endcache %}
```
Why it fails: the fragment key is just `sidebar` with no vary argument, so the first user to render it stores their username under that shared key and every subsequent user is served that first user's fragment. Fix: add `request.user.pk` as a vary argument so each user gets a distinct fragment key.

**Complex — right**
```html
{% load cache %}
{% comment %}notifications_panel.html — rendered inside the authenticated shell{% endcomment %}
{% cache 300 notif_panel request.user.pk request.LANGUAGE_CODE %}
  <ul class="notifications">
    {% for note in user_notifications %}
      <li>{{ note.message }}</li>
    {% endfor %}
  </ul>
{% endcache %}
```
The fragment key varies on both `request.user.pk` and the active language, so the panel never crosses users or locales.

**Complex — wrong**
```html
{% load cache %}
{% comment %}notifications_panel.html — rendered inside the authenticated shell{% endcomment %}
{% cache 300 notif_panel request.LANGUAGE_CODE %}
  <ul class="notifications">
    {% for note in user_notifications %}
      <li>{{ note.message }}</li>
    {% endfor %}
  </ul>
{% endcache %}
```
Why it fails: the vary arguments cover language but omit `request.user.pk`, so all users sharing a locale collapse onto one cache key and receive the first user's private notification list. Fix: include `request.user.pk` in the `{% cache %}` vary arguments alongside the language.
