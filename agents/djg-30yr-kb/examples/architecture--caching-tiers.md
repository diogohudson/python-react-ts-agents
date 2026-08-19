# djg-30yr examples — architecture.md § Caching tiers
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Cache in tiers: per-object low-level API; template fragments
**Simple — right**
```python
from django.core.cache import cache


def get_exchange_rate(currency_code):
    key = f"fx:rate:v1:{currency_code}"
    return cache.get_or_set(key, lambda: fetch_rate_from_provider(currency_code), 3600)


def fetch_rate_from_provider(currency_code):
    return 1.0
```

**Simple — wrong** — violates: "per-view via `@cache_page` ONLY for anonymous, non-personalized responses"
```python
from django.views.decorators.cache import cache_page
from django.http import JsonResponse


@cache_page(3600)
def account_dashboard(request):
    return JsonResponse({"balance": request.user.wallet.balance})
```
Why it fails: `@cache_page` keys on URL only, so the first authenticated caller's per-user response is served to every later caller of that URL. Fix: cache the expensive sub-computation with the low-level API keyed by `request.user.pk`, or restrict `@cache_page` to anonymous endpoints.

**Complex — right**
```python
from django.db import models
from django.core.cache import cache
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView


class Region(models.Model):
    slug = models.SlugField(unique=True)
    name = models.CharField(max_length=120)


class RegionQuerySet(models.QuerySet):
    def active(self):
        return self.filter(is_active=True)


class RegionSerializer(serializers.ModelSerializer):
    class Meta:
        model = Region
        fields = ("slug", "name")


def public_region_index():
    key = "region:index:v2"
    payload = cache.get(key)
    if payload is None:
        payload = RegionSerializer(Region.objects.all().order_by("name"), many=True).data
        cache.set(key, payload, 900)
    return payload


class RegionIndexView(APIView):
    def get(self, request):
        return Response(public_region_index())
```

**Complex — wrong**
```python
from django.db import models
from django.views.decorators.cache import cache_page
from django.utils.decorators import method_decorator
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView


class Region(models.Model):
    slug = models.SlugField(unique=True)
    name = models.CharField(max_length=120)


class RegionSerializer(serializers.ModelSerializer):
    class Meta:
        model = Region
        fields = ("slug", "name")


class RegionIndexView(APIView):
    @method_decorator(cache_page(900))
    def get(self, request):
        regions = Region.objects.filter(owner=request.user).order_by("name")
        return Response(RegionSerializer(regions, many=True).data)
```
Why it fails: the response varies by `request.user` yet `@cache_page` keys on the URL, so the response is a per-view personalized tier applied where the low-level per-object tier is required — one user's owned regions leak to the next caller. Fix: drop `@cache_page` and cache the serialized payload with the low-level API under a user-scoped key.

### §2 — Every cache key must embed: explicit version segment, tenant/user scope
**Simple — right**
```python
from django.core.cache import cache

CACHE_VERSION = "v3"


def profile_summary_key(user_id):
    return f"profile:summary:{CACHE_VERSION}:{user_id}"


def profile_summary(user_id):
    return cache.get(profile_summary_key(user_id))
```

**Simple — wrong** — violates: "Key construction lives in ONE function per cached concept, never inline f-strings at call sites"
```python
from django.core.cache import cache


def profile_summary(user_id):
    return cache.get(f"profile:summary:{user_id}")


def invalidate_profile_summary(user_id):
    cache.delete(f"profile:{user_id}:summary")
```
Why it fails: the read and the delete build the key inline with different string shapes, so the delete never targets the entry the read created and stale data lingers forever. Fix: build the key in one shared function that both sites call.

**Complex — right**
```python
from django.db import models
from django.core.cache import cache

REPORT_CACHE_VERSION = "v5"


class SalesReport(models.Model):
    tenant_id = models.IntegerField(db_index=True)
    period = models.CharField(max_length=7)


def sales_report_key(tenant_id, period, currency):
    return f"sales:report:{REPORT_CACHE_VERSION}:t{tenant_id}:{period}:{currency}"


def sales_report(tenant_id, period, currency):
    key = sales_report_key(tenant_id, period, currency)
    value = cache.get(key)
    if value is None:
        value = compute_sales_report(tenant_id, period, currency)
        cache.set(key, value, 1800)
    return value


def compute_sales_report(tenant_id, period, currency):
    return {"tenant": tenant_id, "period": period, "currency": currency, "total": 0}
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache


class SalesReport(models.Model):
    tenant_id = models.IntegerField(db_index=True)
    period = models.CharField(max_length=7)


def sales_report_key(tenant_id, period):
    return f"sales:report:{period}"


def sales_report(tenant_id, period, currency):
    key = sales_report_key(tenant_id, period)
    value = cache.get(key)
    if value is None:
        value = compute_sales_report(tenant_id, period, currency)
        cache.set(key, value, 1800)
    return value


def compute_sales_report(tenant_id, period, currency):
    return {"tenant": tenant_id, "period": period, "currency": currency, "total": 0}
```
Why it fails: the key omits the tenant scope, the version segment, and the `currency` parameter — tenant A's report is served to tenant B (cross-tenant leak), a report computed in USD is returned for a EUR request, and a serializer change cannot be mass-invalidated. Fix: embed a version segment, the tenant scope, and every value-changing parameter in the single key function.

### §3 — Every cache entry has a TTL; cache forever + invalidate on write
**Simple — right**
```python
from django.core.cache import cache


def cache_catalog(catalog):
    cache.set("catalog:v1", catalog, 600)
```

**Simple — wrong** — violates: "Every cache entry has a TTL"
```python
from django.core.cache import cache


def cache_catalog(catalog):
    cache.set("catalog:v1", catalog, None)
```
Why it fails: `timeout=None` stores the entry with no expiry, and because no single write path guarantees invalidation the entry outlives every schema and data change unbounded. Fix: pass a finite TTL to `cache.set`.

**Complex — right**
```python
from django.db import models, transaction
from django.core.cache import cache

PRICING_VERSION = "v4"


class PriceBook(models.Model):
    sku = models.CharField(max_length=64, unique=True)
    cents = models.IntegerField()


def price_book_key(sku):
    return f"pricebook:{PRICING_VERSION}:{sku}"


def price_book_set(sku, cents):
    with transaction.atomic():
        book, _ = PriceBook.objects.update_or_create(sku=sku, defaults={"cents": cents})
    transaction.on_commit(lambda: cache.delete(price_book_key(sku)))
    return book


def price_book_get(sku):
    key = price_book_key(sku)
    value = cache.get(key)
    if value is None:
        value = PriceBook.objects.filter(sku=sku).values_list("cents", flat=True).first()
        cache.set(key, value, 86400)
    return value
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache

PRICING_VERSION = "v4"


class PriceBook(models.Model):
    sku = models.CharField(max_length=64, unique=True)
    cents = models.IntegerField()


def price_book_key(sku):
    return f"pricebook:{PRICING_VERSION}:{sku}"


def price_book_get(sku):
    key = price_book_key(sku)
    value = cache.get(key)
    if value is None:
        value = PriceBook.objects.filter(sku=sku).values_list("cents", flat=True).first()
        cache.set(key, value, None)
    return value


class PriceBookAdmin:
    def save_model(self, request, obj, form, change):
        obj.save()
```
Why it fails: the entry is written with `timeout=None` (cache forever) but writes reach the row through the admin `save_model` path, which never invalidates the key — so the forever entry is only correct until the first out-of-band edit, then serves stale prices indefinitely. Fix: give the entry a finite TTL, or funnel every write through one service that deletes the key on commit.

### §4 — @cache_page on authenticated/personalized views is data-leak bug
**Simple — right**
```python
from django.views.decorators.cache import cache_page
from django.http import JsonResponse


@cache_page(300)
def public_status(request):
    return JsonResponse({"status": "ok"})
```

**Simple — wrong** — violates: "`@cache_page` on authenticated/personalized views is a data-leak bug ... unless keyed by `Vary: Cookie`"
```python
from django.views.decorators.cache import cache_page
from django.http import JsonResponse


@cache_page(300)
def my_notifications(request):
    return JsonResponse({"unread": request.user.notifications.unread().count()})
```
Why it fails: the response depends on `request.user` but `@cache_page` keys only on the URL and adds no `Vary: Cookie`, so caller A's unread count is served to caller B. Fix: cache the per-user count with the low-level API under a user-scoped key instead of caching the whole view.

**Complex — right**
```python
from django.db import models
from django.core.cache import cache
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework.permissions import IsAuthenticated

INBOX_VERSION = "v2"


class Message(models.Model):
    recipient = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="messages")
    is_read = models.BooleanField(default=False)


def inbox_badge_key(user_id):
    return f"inbox:badge:{INBOX_VERSION}:{user_id}"


def inbox_badge(user_id):
    key = inbox_badge_key(user_id)
    value = cache.get(key)
    if value is None:
        value = Message.objects.filter(recipient_id=user_id, is_read=False).count()
        cache.set(key, value, 60)
    return value


class InboxBadgeView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        return Response({"unread": inbox_badge(request.user.pk)})
```

**Complex — wrong**
```python
from django.db import models
from django.views.decorators.cache import cache_page
from django.utils.decorators import method_decorator
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework.permissions import IsAuthenticated


class Message(models.Model):
    recipient = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="messages")
    is_read = models.BooleanField(default=False)


class InboxBadgeView(APIView):
    permission_classes = [IsAuthenticated]

    @method_decorator(cache_page(60))
    def get(self, request):
        unread = Message.objects.filter(recipient=request.user, is_read=False).count()
        return Response({"unread": unread})
```
Why it fails: the view is behind `IsAuthenticated` and its body reads `request.user`, but `@cache_page(60)` keys on the URL with no `Vary: Cookie`, so the first authenticated user's badge count is cached and returned to every other authenticated user hitting the same URL for 60 seconds. Fix: remove `@cache_page` and cache the expensive count with the low-level API under a user-scoped key.

### §5 — Protect hot keys from stampede: use lock/sentinel key
**Simple — right**
```python
from django.core.cache import cache


def homepage_feed():
    return cache.get_or_set("feed:home:v1", build_homepage_feed, 120)


def build_homepage_feed():
    return []
```

**Simple — wrong** — violates: "Protect hot keys from stampede: use `cache.get_or_set`, a lock/sentinel key, or probabilistic early refresh"
```python
from django.core.cache import cache


def homepage_feed():
    value = cache.get("feed:home:v1")
    if value is None:
        value = build_homepage_feed()
        cache.set("feed:home:v1", value, 120)
    return value


def build_homepage_feed():
    return []
```
Why it fails: on expiry every concurrent request sees `None` and independently runs the expensive `build_homepage_feed`, so a hot key produces a thundering-herd of duplicate recomputation against the backend. Fix: use `cache.get_or_set` (or a sentinel lock key) so only one caller rebuilds.

**Complex — right**
```python
import time
from django.db import models
from django.core.cache import cache

LEADERBOARD_VERSION = "v6"


class Score(models.Model):
    game_id = models.IntegerField(db_index=True)
    points = models.IntegerField()


def leaderboard_key(game_id):
    return f"leaderboard:{LEADERBOARD_VERSION}:{game_id}"


def leaderboard(game_id):
    key = leaderboard_key(game_id)
    value = cache.get(key)
    if value is not None:
        return value

    lock_key = f"{key}:lock"
    if cache.add(lock_key, "1", 30):
        try:
            value = list(
                Score.objects.filter(game_id=game_id).order_by("-points").values("id", "points")[:100]
            )
            cache.set(key, value, 300)
        finally:
            cache.delete(lock_key)
        return value

    for _ in range(20):
        time.sleep(0.05)
        value = cache.get(key)
        if value is not None:
            return value
    return list(Score.objects.filter(game_id=game_id).order_by("-points").values("id", "points")[:100])
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache

LEADERBOARD_VERSION = "v6"


class Score(models.Model):
    game_id = models.IntegerField(db_index=True)
    points = models.IntegerField()


def leaderboard_key(game_id):
    return f"leaderboard:{LEADERBOARD_VERSION}:{game_id}"


def leaderboard(game_id):
    key = leaderboard_key(game_id)
    value = cache.get(key)
    if value is None:
        value = list(
            Score.objects.filter(game_id=game_id).order_by("-points").values("id", "points")[:100]
        )
        cache.set(key, value, 300)
    return value
```
Why it fails: this key is hot (one per active game), and at TTL expiry every in-flight request sees `None` simultaneously and each independently rebuilds the same sorted aggregation, so the thundering herd lands on the database exactly when traffic is highest. Fix: guard the rebuild with a sentinel lock key (`cache.add`) so a single request recomputes while the rest wait or serve the prior value.

### §6 — Do not cache QuerySet objects; cache rendered/serialized result or list of PKs
**Simple — right**
```python
from django.db import models
from django.core.cache import cache


class Tag(models.Model):
    name = models.CharField(max_length=50)


def popular_tag_ids():
    key = "tags:popular:v1"
    ids = cache.get(key)
    if ids is None:
        ids = list(Tag.objects.order_by("-usage_count").values_list("id", flat=True)[:20])
        cache.set(key, ids, 600)
    return ids
```

**Simple — wrong** — violates: "Do not cache `QuerySet` objects; cache the rendered/serialized result or a list of PKs"
```python
from django.db import models
from django.core.cache import cache


class Tag(models.Model):
    name = models.CharField(max_length=50)


def popular_tags():
    key = "tags:popular:v1"
    qs = cache.get(key)
    if qs is None:
        qs = Tag.objects.order_by("-usage_count")[:20]
        cache.set(key, qs, 600)
    return qs
```
Why it fails: pickling a `QuerySet` freezes its query graph and result rows, so the cached object embeds a stale snapshot and re-issues the frozen query semantics on later access rather than reflecting current data. Fix: cache the materialized list of PKs (or the serialized rows) instead of the `QuerySet`.

**Complex — right**
```python
from django.db import models
from django.core.cache import cache
from rest_framework import serializers

FEATURED_VERSION = "v3"


class Article(models.Model):
    title = models.CharField(max_length=200)
    is_featured = models.BooleanField(default=False)


class ArticleQuerySet(models.QuerySet):
    def featured(self):
        return self.filter(is_featured=True)


class ArticleSerializer(serializers.ModelSerializer):
    class Meta:
        model = Article
        fields = ("id", "title")


def featured_articles():
    key = f"articles:featured:{FEATURED_VERSION}"
    data = cache.get(key)
    if data is None:
        qs = Article.objects.filter(is_featured=True).order_by("-id")
        data = ArticleSerializer(qs, many=True).data
        cache.set(key, data, 300)
    return data
```

**Complex — wrong**
```python
from django.db import models
from django.core.cache import cache
from rest_framework import serializers

FEATURED_VERSION = "v3"


class Article(models.Model):
    title = models.CharField(max_length=200)
    is_featured = models.BooleanField(default=False)


class ArticleQuerySet(models.QuerySet):
    def featured(self):
        return self.filter(is_featured=True)


class ArticleSerializer(serializers.ModelSerializer):
    class Meta:
        model = Article
        fields = ("id", "title")


def featured_articles():
    key = f"articles:featured:{FEATURED_VERSION}"
    qs = cache.get(key)
    if qs is None:
        qs = Article.objects.filter(is_featured=True).order_by("-id")
        cache.set(key, qs, 300)
    return ArticleSerializer(qs, many=True).data
```
Why it fails: the lazy `QuerySet` is stored before evaluation, so pickling captures the query graph rather than rows; on a cache hit the unpickled queryset re-runs the frozen query and can miss a connection or reflect the query state at pickle time, defeating the intent of caching a stable serialized shape. Fix: serialize first and cache `ArticleSerializer(qs, many=True).data`, or cache the list of PKs.
