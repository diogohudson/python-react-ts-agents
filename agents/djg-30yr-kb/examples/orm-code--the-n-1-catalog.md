# djg-30yr examples — orm-code.md § The N+1 catalog
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every ForeignKey/OneToOne traversal on multi-row queryset MUST be covered by select_related
**Simple — right**
```python
from django.db import models


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey("Blog", on_delete=models.CASCADE, related_name="entries")


def list_headlines():
    for entry in Entry.objects.select_related("blog"):
        print(entry.headline, entry.blog.name)
```
**Simple — wrong** — violates: "Every ForeignKey/OneToOne traversal on objects from a multi-row queryset MUST be covered by `select_related`"
```python
from django.db import models


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey("Blog", on_delete=models.CASCADE, related_name="entries")


def list_headlines():
    for entry in Entry.objects.all():
        print(entry.headline, entry.blog.name)
```
Why it fails: `entry.blog` is a lazy FK descriptor; with no `select_related` each iteration issues one SELECT on the blog row — 1 + N queries. Fix: `Entry.objects.select_related("blog")` joins the row in the single query.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=120)


class Blog(models.Model):
    name = models.CharField(max_length=120)
    owner = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="blogs")


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


class EntrySerializer(serializers.ModelSerializer):
    blog_name = serializers.CharField(source="blog.name")
    owner_name = serializers.CharField(source="blog.owner.name")

    class Meta:
        model = Entry
        fields = ("id", "headline", "blog_name", "owner_name")


class EntryViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = EntrySerializer

    def get_queryset(self):
        return Entry.objects.select_related("blog", "blog__owner")
```
**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=120)


class Blog(models.Model):
    name = models.CharField(max_length=120)
    owner = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="blogs")


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


class EntrySerializer(serializers.ModelSerializer):
    blog_name = serializers.CharField(source="blog.name")
    owner_name = serializers.CharField(source="blog.owner.name")

    class Meta:
        model = Entry
        fields = ("id", "headline", "blog_name", "owner_name")


class EntryViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = EntrySerializer

    def get_queryset(self):
        return Entry.objects.select_related("blog")
```
Why it fails: the nested `blog.owner.name` traversal is not covered — `select_related("blog")` joins the blog but each `blog.owner` still fires a query per row. Fix: `select_related("blog", "blog__owner")` to name the nested FK path.

### §2 — Never access obj.related_set.all() or obj.fk inside a for-loop or serializer without eager load
**Simple — right**
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


def count_entries():
    for blog in Blog.objects.prefetch_related("entries"):
        print(blog.name, len(blog.entries.all()))
```
**Simple — wrong** — violates: "Never access `obj.related_set.all()` ... inside a for-loop ... unless the enclosing queryset declared the matching eager load"
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


def count_entries():
    for blog in Blog.objects.all():
        print(blog.name, len(blog.entries.all()))
```
Why it fails: `blog.entries.all()` is a reverse-FK manager with no prefetch, so each loop iteration runs a fresh SELECT — 1 + N queries. Fix: `Blog.objects.prefetch_related("entries")` populates the cache once.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")
    tags = models.ManyToManyField("Tag", related_name="entries")


class Tag(models.Model):
    label = models.CharField(max_length=60)


class BlogSerializer(serializers.ModelSerializer):
    entry_count = serializers.SerializerMethodField()

    class Meta:
        model = Blog
        fields = ("id", "name", "entry_count")

    def get_entry_count(self, obj):
        return sum(len(entry.tags.all()) for entry in obj.entries.all())

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.prefetch_related("entries__tags")
```
**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")
    tags = models.ManyToManyField("Tag", related_name="entries")


class Tag(models.Model):
    label = models.CharField(max_length=60)


class BlogSerializer(serializers.ModelSerializer):
    entry_count = serializers.SerializerMethodField()

    class Meta:
        model = Blog
        fields = ("id", "name", "entry_count")

    def get_entry_count(self, obj):
        return sum(len(entry.tags.all()) for entry in obj.entries.all())
```
Why it fails: the `SerializerMethodField` walks `obj.entries.all()` and each `entry.tags.all()` inside the loop with no eager load declared, so each parent multiplies into per-entry and per-tag queries. Fix: `prefetch_related("entries__tags")` via `setup_eager_loading` on the view's queryset.

### §3 — When only FK id needed, read obj.blog_id (no query), never obj.blog.id
**Simple — right**
```python
from django.db import models


class Entry(models.Model):
    blog = models.ForeignKey("Blog", on_delete=models.CASCADE, related_name="entries")


def collect_blog_ids(entries):
    return [entry.blog_id for entry in entries]
```
**Simple — wrong** — violates: "When only the FK id is needed, read `obj.blog_id` (no query), never `obj.blog.id`"
```python
from django.db import models


class Entry(models.Model):
    blog = models.ForeignKey("Blog", on_delete=models.CASCADE, related_name="entries")


def collect_blog_ids(entries):
    return [entry.blog.id for entry in entries]
```
Why it fails: `entry.blog.id` dereferences the FK descriptor, fetching the whole blog row per entry, when the id already lives on the entry as `blog_id`. Fix: read `entry.blog_id`, which is a local column and never queries.

**Complex — right**
```python
from collections import defaultdict
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def group_headlines_by_blog():
    grouped = defaultdict(list)
    for entry in Entry.objects.only("headline", "blog_id"):
        grouped[entry.blog_id].append(entry.headline)
    return grouped
```
**Complex — wrong**
```python
from collections import defaultdict
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def group_headlines_by_blog():
    grouped = defaultdict(list)
    for entry in Entry.objects.only("headline", "blog_id"):
        grouped[entry.blog.id].append(entry.headline)
    return grouped
```
Why it fails: `only()` deferred the blog relation, so `entry.blog.id` loads the full blog row per entry — one extra query each — even though the grouping key `blog_id` is already loaded. Fix: read `entry.blog_id`, which is already selected and never dereferences the relation.

### §4 — Model properties/methods touching relations are hidden N+1 generators — annotate instead
**Simple — right**
```python
from django.db import models
from django.db.models import Count


class Blog(models.Model):
    name = models.CharField(max_length=120)


def blogs_with_counts():
    return Blog.objects.annotate(entry_count=Count("entries"))
```
**Simple — wrong** — violates: "Model properties/methods that touch relations ... are hidden N+1 generators — ... the value computed via `annotate()` instead of a Python property"
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)

    @property
    def entry_count(self):
        return self.entries.count()


def blogs_with_counts():
    return [(blog.name, blog.entry_count) for blog in Blog.objects.all()]
```
Why it fails: the `entry_count` property runs `self.entries.count()`, one COUNT query per blog in the list — a hidden N+1 the caller cannot see. Fix: compute it with `annotate(entry_count=Count("entries"))` so the value comes back in one grouped query.

**Complex — right**
```python
from django.db import models
from django.db.models import Sum
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=120)


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    view_count = models.PositiveIntegerField(default=0)


class AuthorSerializer(serializers.ModelSerializer):
    total_views = serializers.IntegerField(read_only=True)

    class Meta:
        model = Author
        fields = ("id", "name", "total_views")


class AuthorViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = AuthorSerializer

    def get_queryset(self):
        return Author.objects.annotate(total_views=Sum("articles__view_count"))
```
**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=120)

    @property
    def total_views(self):
        return sum(article.view_count for article in self.articles.all())


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    view_count = models.PositiveIntegerField(default=0)


class AuthorSerializer(serializers.ModelSerializer):
    total_views = serializers.IntegerField(read_only=True)

    class Meta:
        model = Author
        fields = ("id", "name", "total_views")


class AuthorViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = AuthorSerializer

    def get_queryset(self):
        return Author.objects.all()
```
Why it fails: the `total_views` property iterates `self.articles.all()` per author; the serializer reads it once per row, so a 25-author page fires 25 extra queries invisibly. Fix: replace the property with `annotate(total_views=Sum("articles__view_count"))` on the view queryset.

### §5 — For already-fetched instances, use prefetch_related_objects() instead of per-instance access
**Simple — right**
```python
from django.db.models import prefetch_related_objects


def render(blogs):
    prefetch_related_objects(blogs, "entries")
    return {blog.pk: list(blog.entries.all()) for blog in blogs}
```
**Simple — wrong** — violates: "For code receiving already-fetched instances, use `prefetch_related_objects(instances, 'relation')` instead of per-instance access"
```python
def render(blogs):
    return {blog.pk: list(blog.entries.all()) for blog in blogs}
```
Why it fails: `blogs` is already materialized so there is no queryset to add `prefetch_related` to; each `blog.entries.all()` fires its own SELECT — N queries. Fix: call `prefetch_related_objects(blogs, "entries")` once to populate the caches in one extra query.

**Complex — right**
```python
from django.db.models import prefetch_related_objects
from celery import shared_task


@shared_task
def email_digest(blog_ids):
    from myapp.models import Blog

    blogs = list(Blog.objects.filter(pk__in=blog_ids).select_related("owner"))
    prefetch_related_objects(blogs, "entries__tags")
    for blog in blogs:
        headlines = [entry.headline for entry in blog.entries.all()]
        send_digest(blog.owner.email, headlines)


def send_digest(email, headlines):
    ...
```
**Complex — wrong**
```python
from celery import shared_task


@shared_task
def email_digest(blog_ids):
    from myapp.models import Blog

    blogs = list(Blog.objects.filter(pk__in=blog_ids).select_related("owner"))
    for blog in blogs:
        headlines = [entry.headline for entry in blog.entries.all()]
        send_digest(blog.owner.email, headlines)


def send_digest(email, headlines):
    ...
```
Why it fails: the queryset was already evaluated into a list, so the `blog.entries.all()` loop cannot be covered by a queryset-level prefetch and issues one query per blog. Fix: `prefetch_related_objects(blogs, "entries__tags")` after materialization populates the reverse caches in a single query.

### §6 — __str__ touching relation fires query at every stringification; keep to local fields only
**Simple — right**
```python
from django.db import models


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey("Blog", on_delete=models.CASCADE, related_name="entries")

    def __str__(self):
        return self.headline
```
**Simple — wrong** — violates: "Keep `__str__` to local fields only"
```python
from django.db import models


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey("Blog", on_delete=models.CASCADE, related_name="entries")

    def __str__(self):
        return f"{self.blog.name}: {self.headline}"
```
Why it fails: `self.blog.name` dereferences the FK inside `__str__`, so every place the object is stringified — admin changelists, `<select>` widgets, logs — fires a query per instance. Fix: reference only local fields (`self.headline`) in `__str__`.

**Complex — right**
```python
from django.contrib import admin
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")

    def __str__(self):
        return self.headline


@admin.register(Entry)
class EntryAdmin(admin.ModelAdmin):
    list_display = ("headline", "blog")
    list_select_related = ("blog",)
```
**Complex — wrong**
```python
from django.contrib import admin
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")

    def __str__(self):
        return f"{self.blog.name}: {self.headline}"


@admin.register(Entry)
class EntryAdmin(admin.ModelAdmin):
    list_display = ("headline", "blog")
    list_select_related = ("blog",)
```
Why it fails: even with `list_select_related`, the admin renders `str(entry.blog)` in the FK column, and `Entry.__str__` itself walks `self.blog.name` at every stringification site outside the changelist (widgets, logs) where the select_related does not apply. Fix: strip the relation from `__str__` and keep it to `self.headline`.

### §7 — In templates, cache repeated queryset access with {% with %}
**Simple — right**
```html
{% with entries=blog.entries.all %}
  <p>{{ entries|length }} entries</p>
  <ul>{% for entry in entries %}<li>{{ entry.headline }}</li>{% endfor %}</ul>
{% endwith %}
```
**Simple — wrong** — violates: "cache repeated queryset access with `{% with members=group.members.all %}`"
```html
<p>{{ blog.entries.all|length }} entries</p>
<ul>{% for entry in blog.entries.all %}<li>{{ entry.headline }}</li>{% endfor %}</ul>
```
Why it fails: `blog.entries.all` is a callable manager attribute, never cached on the instance, so each of the two references runs a separate query. Fix: bind it once with `{% with entries=blog.entries.all %}` and reuse `entries`.

**Complex — right**
```html
{% for blog in blogs %}
  {% with entries=blog.entries.all %}
    <h2>{{ blog.name }} ({{ entries|length }})</h2>
    {% for entry in entries %}
      <article>{{ entry.headline }} — {{ entry.tags.count }} tags</article>
    {% endfor %}
  {% endwith %}
{% endfor %}
```
**Complex — wrong**
```html
{% for blog in blogs %}
  <h2>{{ blog.name }} ({{ blog.entries.all|length }})</h2>
  {% for entry in blog.entries.all %}
    <article>{{ entry.headline }} — {{ entry.tags.count }} tags</article>
  {% endfor %}
{% endfor %}
```
Why it fails: `blog.entries.all` is evaluated twice per blog (header length + loop) and, being a callable, is never cached — each blog costs at least two extra queries plus the per-entry `tags.count`. Fix: wrap the shared access in `{% with entries=blog.entries.all %}` (and prefetch `entries__tags` in the view for the inner counts).

### §8 — cached_property memoizes per instance; not a substitute for prefetch/annotate across list
**Simple — right**
```python
from django.db import models
from django.db.models import Count


def blogs_with_counts():
    return Blog.objects.annotate(entry_count=Count("entries"))


class Blog(models.Model):
    name = models.CharField(max_length=120)
```
**Simple — wrong** — violates: "`cached_property` ... does not eliminate the first query per instance across a list — not a substitute for prefetch/annotate"
```python
from django.db import models
from django.utils.functional import cached_property


class Blog(models.Model):
    name = models.CharField(max_length=120)

    @cached_property
    def entry_count(self):
        return self.entries.count()


def blogs_with_counts():
    return [(blog.name, blog.entry_count) for blog in Blog.objects.all()]
```
Why it fails: `cached_property` only memoizes within one instance, so across a list every blog still runs its first `self.entries.count()` — the N+1 is unchanged. Fix: compute the value across the whole set with `annotate(entry_count=Count("entries"))`.

**Complex — right**
```python
from django.db import models
from django.db.models import Prefetch
from rest_framework import serializers, viewsets


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


class BlogSerializer(serializers.ModelSerializer):
    published_headlines = serializers.SerializerMethodField()

    class Meta:
        model = Blog
        fields = ("id", "name", "published_headlines")

    def get_published_headlines(self, obj):
        return [entry.headline for entry in obj.published_entries]


class BlogViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = BlogSerializer

    def get_queryset(self):
        return Blog.objects.prefetch_related(
            Prefetch(
                "entries",
                queryset=Entry.objects.filter(is_published=True),
                to_attr="published_entries",
            )
        )
```
**Complex — wrong**
```python
from django.db import models
from django.utils.functional import cached_property
from rest_framework import serializers, viewsets


class Blog(models.Model):
    name = models.CharField(max_length=120)

    @cached_property
    def published_entries(self):
        return list(self.entries.filter(is_published=True))


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


class BlogSerializer(serializers.ModelSerializer):
    published_headlines = serializers.SerializerMethodField()

    class Meta:
        model = Blog
        fields = ("id", "name", "published_headlines")

    def get_published_headlines(self, obj):
        return [entry.headline for entry in obj.published_entries]


class BlogViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = BlogSerializer

    def get_queryset(self):
        return Blog.objects.all()
```
Why it fails: the `cached_property` caches per blog but the serializer touches each blog exactly once, so its first access runs `self.entries.filter(...)` — one query per row, the N+1 intact. Fix: replace it with a filtered `Prefetch(to_attr="published_entries")` on the view queryset.

### §9 — With string-based prefetch_related, only .all() uses cache; .filter()/.order_by() re-queries
**Simple — right**
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


def published_only():
    blogs = Blog.objects.prefetch_related("entries")
    return {
        blog.pk: [e for e in blog.entries.all() if e.is_published]
        for blog in blogs
    }
```
**Simple — wrong** — violates: "any `.filter()` ... on the related manager silently issues a brand-new query per object — the N+1 comes back with the prefetch still in place"
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


def published_only():
    blogs = Blog.objects.prefetch_related("entries")
    return {
        blog.pk: list(blog.entries.filter(is_published=True))
        for blog in blogs
    }
```
Why it fails: `blog.entries.filter(...)` bypasses the prefetched `_result_cache` and issues a fresh SELECT per blog, so the string prefetch buys nothing. Fix: prefetch once with `"entries"` and filter the cached list in Python (`.all()` then a comprehension), or use a filtered `Prefetch(to_attr=...)`.

**Complex — right**
```python
from django.db import models
from django.db.models import Prefetch
from rest_framework import serializers


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


class BlogSerializer(serializers.ModelSerializer):
    recent = serializers.SerializerMethodField()

    class Meta:
        model = Blog
        fields = ("id", "name", "recent")

    def get_recent(self, obj):
        return [e.headline for e in obj.published_entries]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.prefetch_related(
            Prefetch(
                "entries",
                queryset=Entry.objects.filter(is_published=True).order_by("-id"),
                to_attr="published_entries",
            )
        )
```
**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


class BlogSerializer(serializers.ModelSerializer):
    recent = serializers.SerializerMethodField()

    class Meta:
        model = Blog
        fields = ("id", "name", "recent")

    def get_recent(self, obj):
        return [
            e.headline
            for e in obj.entries.filter(is_published=True).order_by("-id")
        ]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.prefetch_related("entries")
```
Why it fails: even though `"entries"` is prefetched, `get_recent` calls `.filter().order_by()` on the manager, which discards the cache and re-queries per blog — the N+1 returns. Fix: move the filter/order into a `Prefetch(queryset=..., to_attr="published_entries")` and read the plain list attribute in the method.

### §10 — Prefetch(queryset=..., to_attr=...) correctness: use to_attr for filtered/re-ordered subsets
**Simple — right**
```python
from django.db import models
from django.db.models import Prefetch


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def blogs_with_published():
    return Blog.objects.prefetch_related(
        Prefetch(
            "entries",
            queryset=Entry.objects.filter(is_published=True),
            to_attr="published_entries",
        )
    )
```
**Simple — wrong** — violates: "never call `parent.relation.filter(...)` after a plain prefetch (bypasses the cache, N+1)"
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def blogs_with_published():
    blogs = Blog.objects.prefetch_related("entries")
    return {blog.pk: list(blog.entries.filter(is_published=True)) for blog in blogs}
```
Why it fails: after a plain `prefetch_related("entries")`, `blog.entries.filter(...)` bypasses the populated cache and runs one query per blog — the N+1 the prefetch was meant to kill. Fix: express the subset as `Prefetch(queryset=Entry.objects.filter(is_published=True), to_attr="published_entries")` and read `blog.published_entries`.

**Complex — right**
```python
from django.db import models
from django.db.models import Prefetch
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=120)


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    headline = models.CharField(max_length=200)
    is_draft = models.BooleanField(default=True)


class AuthorSerializer(serializers.ModelSerializer):
    live_headlines = serializers.SerializerMethodField()

    class Meta:
        model = Author
        fields = ("id", "name", "live_headlines")

    def get_live_headlines(self, obj):
        return [a.headline for a in obj.live_articles]


class AuthorViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = AuthorSerializer

    def get_queryset(self):
        return Author.objects.prefetch_related(
            Prefetch(
                "articles",
                queryset=Article.objects.filter(is_draft=False),
                to_attr="live_articles",
            )
        )
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import Prefetch
from rest_framework import serializers, viewsets


class Author(models.Model):
    name = models.CharField(max_length=120)


class Article(models.Model):
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    headline = models.CharField(max_length=200)
    is_draft = models.BooleanField(default=True)


class AuthorSerializer(serializers.ModelSerializer):
    live_headlines = serializers.SerializerMethodField()

    class Meta:
        model = Author
        fields = ("id", "name", "live_headlines")

    def get_live_headlines(self, obj):
        return [a.headline for a in obj.articles.all()]


class AuthorViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = AuthorSerializer

    def get_queryset(self):
        return Author.objects.prefetch_related(
            Prefetch("articles", queryset=Article.objects.filter(is_draft=False))
        )
```
Why it fails: the filtered `Prefetch` has no `to_attr`, so `obj.articles.all()` in the method is ambiguous — Django docs mark this "not recommended"; the serializer silently sees the filtered subset while any code expecting the complete relation is wrong, and `.all()` may re-hit the DB. Fix: add `to_attr="live_articles"` and read the plain list `obj.live_articles`.

### §11 — Inside a Prefetch queryset, chain select_related for children's own FKs
**Simple — right**
```python
from django.db import models
from django.db.models import Prefetch


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Comment(models.Model):
    body = models.TextField()
    author = models.ForeignKey("Author", on_delete=models.CASCADE, related_name="comments")
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="comments")


class Author(models.Model):
    name = models.CharField(max_length=120)


def blogs_with_comments():
    return Blog.objects.prefetch_related(
        Prefetch("comments", queryset=Comment.objects.select_related("author"))
    )
```
**Simple — wrong** — violates: "Inside a `Prefetch` queryset, chain `select_related` for the children's own FKs ... otherwise you fix one level and create N+1 one level down"
```python
from django.db import models


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Comment(models.Model):
    body = models.TextField()
    author = models.ForeignKey("Author", on_delete=models.CASCADE, related_name="comments")
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="comments")


class Author(models.Model):
    name = models.CharField(max_length=120)


def blogs_with_comments():
    blogs = Blog.objects.prefetch_related("comments")
    for blog in blogs:
        for comment in blog.comments.all():
            print(comment.author.name)
    return blogs
```
Why it fails: the comments are prefetched but each `comment.author` is still a lazy FK, so the inner loop fires one query per comment — N+1 pushed one level down. Fix: `Prefetch("comments", queryset=Comment.objects.select_related("author"))`.

**Complex — right**
```python
from django.db import models
from django.db.models import Prefetch
from rest_framework import serializers, viewsets


class Post(models.Model):
    title = models.CharField(max_length=200)


class Comment(models.Model):
    body = models.TextField()
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="comments")
    author = models.ForeignKey("Author", on_delete=models.CASCADE, related_name="comments")


class Author(models.Model):
    name = models.CharField(max_length=120)
    team = models.ForeignKey("Team", on_delete=models.CASCADE, related_name="authors")


class Team(models.Model):
    name = models.CharField(max_length=120)


class CommentSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    team_name = serializers.CharField(source="author.team.name")

    class Meta:
        model = Comment
        fields = ("id", "body", "author_name", "team_name")


class PostSerializer(serializers.ModelSerializer):
    comments = CommentSerializer(many=True, read_only=True)

    class Meta:
        model = Post
        fields = ("id", "title", "comments")


class PostViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = PostSerializer

    def get_queryset(self):
        return Post.objects.prefetch_related(
            Prefetch(
                "comments",
                queryset=Comment.objects.select_related("author", "author__team"),
            )
        )
```
**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Post(models.Model):
    title = models.CharField(max_length=200)


class Comment(models.Model):
    body = models.TextField()
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="comments")
    author = models.ForeignKey("Author", on_delete=models.CASCADE, related_name="comments")


class Author(models.Model):
    name = models.CharField(max_length=120)
    team = models.ForeignKey("Team", on_delete=models.CASCADE, related_name="authors")


class Team(models.Model):
    name = models.CharField(max_length=120)


class CommentSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    team_name = serializers.CharField(source="author.team.name")

    class Meta:
        model = Comment
        fields = ("id", "body", "author_name", "team_name")


class PostSerializer(serializers.ModelSerializer):
    comments = CommentSerializer(many=True, read_only=True)

    class Meta:
        model = Post
        fields = ("id", "title", "comments")


class PostViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = PostSerializer

    def get_queryset(self):
        return Post.objects.prefetch_related("comments")
```
Why it fails: the nested serializer traverses `author.name` and `author.team.name` per comment, but the plain `prefetch_related("comments")` covers only the reverse-FK level — each comment re-queries its author and each author its team. Fix: `Prefetch("comments", queryset=Comment.objects.select_related("author", "author__team"))`.

### §12 — Two Prefetch objects for same relation without distinct to_attr raise ValueError
**Simple — right**
```python
from django.db import models
from django.db.models import Prefetch


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def blogs_split():
    return Blog.objects.prefetch_related(
        Prefetch("entries", queryset=Entry.objects.filter(is_published=True), to_attr="published"),
        Prefetch("entries", queryset=Entry.objects.filter(is_published=False), to_attr="drafts"),
    )
```
**Simple — wrong** — violates: "Two `Prefetch` objects for the same relation without distinct `to_attr` raise `ValueError`"
```python
from django.db import models
from django.db.models import Prefetch


class Blog(models.Model):
    name = models.CharField(max_length=120)


class Entry(models.Model):
    headline = models.CharField(max_length=200)
    is_published = models.BooleanField(default=False)
    blog = models.ForeignKey(Blog, on_delete=models.CASCADE, related_name="entries")


def blogs_split():
    return Blog.objects.prefetch_related(
        Prefetch("entries", queryset=Entry.objects.filter(is_published=True)),
        Prefetch("entries", queryset=Entry.objects.filter(is_published=False)),
    )
```
Why it fails: both `Prefetch` objects target `"entries"` with different querysets and no `to_attr`, so Django raises `ValueError` ("lookup was already seen with a different queryset"). Fix: give each a distinct `to_attr` (`"published"` / `"drafts"`).

**Complex — right**
```python
from datetime import timedelta
from django.db import models
from django.db.models import Prefetch
from django.utils import timezone
from rest_framework import serializers, viewsets


class Channel(models.Model):
    name = models.CharField(max_length=120)


class Message(models.Model):
    channel = models.ForeignKey(Channel, on_delete=models.CASCADE, related_name="messages")
    body = models.TextField()
    is_pinned = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)


class ChannelSerializer(serializers.ModelSerializer):
    pinned = serializers.SerializerMethodField()
    recent = serializers.SerializerMethodField()

    class Meta:
        model = Channel
        fields = ("id", "name", "pinned", "recent")

    def get_pinned(self, obj):
        return [m.body for m in obj.pinned_messages]

    def get_recent(self, obj):
        return [m.body for m in obj.recent_messages]


class ChannelViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ChannelSerializer

    def get_queryset(self):
        cutoff = timezone.now() - timedelta(days=7)
        return Channel.objects.prefetch_related(
            Prefetch(
                "messages",
                queryset=Message.objects.filter(is_pinned=True),
                to_attr="pinned_messages",
            ),
            Prefetch(
                "messages",
                queryset=Message.objects.filter(created_at__gte=cutoff),
                to_attr="recent_messages",
            ),
        )
```
**Complex — wrong**
```python
from datetime import timedelta
from django.db import models
from django.db.models import Prefetch
from django.utils import timezone
from rest_framework import serializers, viewsets


class Channel(models.Model):
    name = models.CharField(max_length=120)


class Message(models.Model):
    channel = models.ForeignKey(Channel, on_delete=models.CASCADE, related_name="messages")
    body = models.TextField()
    is_pinned = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)


class ChannelSerializer(serializers.ModelSerializer):
    pinned = serializers.SerializerMethodField()
    recent = serializers.SerializerMethodField()

    class Meta:
        model = Channel
        fields = ("id", "name", "pinned", "recent")

    def get_pinned(self, obj):
        return [m.body for m in obj.pinned_messages]

    def get_recent(self, obj):
        return [m.body for m in obj.recent_messages]


class ChannelViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ChannelSerializer

    def get_queryset(self):
        cutoff = timezone.now() - timedelta(days=7)
        return Channel.objects.prefetch_related(
            Prefetch(
                "messages",
                queryset=Message.objects.filter(is_pinned=True),
                to_attr="pinned_messages",
            ),
            Prefetch(
                "messages",
                queryset=Message.objects.filter(created_at__gte=cutoff),
            ),
        )
```
Why it fails: two `Prefetch` objects target `"messages"` but the second omits `to_attr`, colliding with the first — Django raises `ValueError` ("lookup was already seen with a different queryset") at queryset construction. Fix: give the second a distinct `to_attr="recent_messages"` so both subsets land on separate list attributes.
