# djg-30yr examples — orm-code.md § DRF N+1s and serializer cost
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every nested serializer, source='fk.field', StringRelatedField MUST be backed by eager load

**Simple — right**
```python
from rest_framework import serializers
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.StringRelatedField(source="author")

    class Meta:
        model = Article
        fields = ["id", "title", "author_name"]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.select_related("author")
```

**Simple — wrong** — violates: "MUST be backed by `select_related`/`prefetch_related` on `get_queryset()`"
```python
from rest_framework import serializers
from django.db import models


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.StringRelatedField(source="author")

    class Meta:
        model = Article
        fields = ["id", "title", "author_name"]
```
Why it fails: `StringRelatedField(source="author")` calls `str(article.author)`, which loads the FK row per article; with no `select_related("author")` the queryset lazy-loads one row at a time. Fix: add `setup_eager_loading` calling `select_related("author")` and apply it in `get_queryset()`.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Tag(models.Model):
    label = models.CharField(max_length=50)


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    tags = models.ManyToManyField(Tag, related_name="articles")


class TagSerializer(serializers.ModelSerializer):
    class Meta:
        model = Tag
        fields = ["id", "label"]


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    tags = TagSerializer(many=True, read_only=True)

    class Meta:
        model = Article
        fields = ["id", "title", "author_name", "tags"]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.select_related("author").prefetch_related("tags")


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer

    def get_queryset(self):
        return ArticleSerializer.setup_eager_loading(Article.objects.all())
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Tag(models.Model):
    label = models.CharField(max_length=50)


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")
    tags = models.ManyToManyField(Tag, related_name="articles")


class TagSerializer(serializers.ModelSerializer):
    class Meta:
        model = Tag
        fields = ["id", "label"]


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    tags = TagSerializer(many=True, read_only=True)

    class Meta:
        model = Article
        fields = ["id", "title", "author_name", "tags"]


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer

    def get_queryset(self):
        return Article.objects.all()
```
Why it fails: the nested `TagSerializer(many=True)` and `source="author.name"` each traverse a relation, and `get_queryset()` names no eager load — the reverse M2M fires one query per article and the FK one more, so N articles cost 2N+1 queries. Fix: route the queryset through `setup_eager_loading` so `select_related("author")` and `prefetch_related("tags")` are applied.

### §2 — source='author.name' on CharField traverses FK per object — requires select_related

**Simple — right**
```python
from django.db import models
from rest_framework import serializers


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")

    class Meta:
        model = Article
        fields = ["id", "title", "author_name"]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.select_related("author")
```

**Simple — wrong** — violates: "requires `select_related('author')` exactly like a nested serializer"
```python
from django.db import models
from rest_framework import serializers, generics


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")

    class Meta:
        model = Article
        fields = ["id", "title", "author_name"]


class ArticleList(generics.ListAPIView):
    serializer_class = ArticleSerializer
    queryset = Article.objects.all()
```
Why it fails: DRF resolves `source="author.name"` by walking `article.author` then `.name`, loading the author row per article; the plain `Article.objects.all()` has no JOIN. Fix: `queryset = Article.objects.select_related("author")`.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Company(models.Model):
    name = models.CharField(max_length=200)


class Author(models.Model):
    name = models.CharField(max_length=200)
    company = models.ForeignKey(Company, on_delete=models.CASCADE, related_name="authors")


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    company_name = serializers.CharField(source="author.company.name")

    class Meta:
        model = Article
        fields = ["id", "title", "author_name", "company_name"]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.select_related("author__company")


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer

    def get_queryset(self):
        return ArticleSerializer.setup_eager_loading(Article.objects.all())
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Company(models.Model):
    name = models.CharField(max_length=200)


class Author(models.Model):
    name = models.CharField(max_length=200)
    company = models.ForeignKey(Company, on_delete=models.CASCADE, related_name="authors")


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")
    company_name = serializers.CharField(source="author.company.name")

    class Meta:
        model = Article
        fields = ["id", "title", "author_name", "company_name"]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.select_related("author")


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer

    def get_queryset(self):
        return ArticleSerializer.setup_eager_loading(Article.objects.all())
```
Why it fails: `source="author.company.name"` traverses two FK hops; `select_related("author")` covers only the first, so `author.company` still lazy-loads one company row per article. Fix: `select_related("author__company")` — name every hop in the dotted source path.

### §3 — depth=N on ModelSerializer auto-builds nested serializers with zero eager loading — ban it

**Simple — right**
```python
from django.db import models
from rest_framework import serializers


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class AuthorSerializer(serializers.ModelSerializer):
    class Meta:
        model = Author
        fields = ["id", "name"]


class ArticleSerializer(serializers.ModelSerializer):
    author = AuthorSerializer(read_only=True)

    class Meta:
        model = Article
        fields = ["id", "title", "author"]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.select_related("author")
```

**Simple — wrong** — violates: "`depth=N` on `ModelSerializer` auto-builds nested serializers with zero eager loading — an N+1 factory; ban it"
```python
from django.db import models
from rest_framework import serializers


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    class Meta:
        model = Article
        fields = ["id", "title", "author"]
        depth = 1
```
Why it fails: `depth = 1` makes DRF auto-generate a nested serializer for `author` but attaches no `select_related`, so every article loads its author with a separate query. Fix: drop `depth`, declare `author = AuthorSerializer(read_only=True)`, and eager-load explicitly.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Category(models.Model):
    name = models.CharField(max_length=100)


class Author(models.Model):
    name = models.CharField(max_length=200)
    category = models.ForeignKey(Category, on_delete=models.CASCADE, related_name="authors")


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class CategorySerializer(serializers.ModelSerializer):
    class Meta:
        model = Category
        fields = ["id", "name"]


class AuthorSerializer(serializers.ModelSerializer):
    category = CategorySerializer(read_only=True)

    class Meta:
        model = Author
        fields = ["id", "name", "category"]


class ArticleSerializer(serializers.ModelSerializer):
    author = AuthorSerializer(read_only=True)

    class Meta:
        model = Article
        fields = ["id", "title", "author"]

    @staticmethod
    def setup_eager_loading(queryset):
        return queryset.select_related("author__category")


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer

    def get_queryset(self):
        return ArticleSerializer.setup_eager_loading(Article.objects.all())
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Category(models.Model):
    name = models.CharField(max_length=100)


class Author(models.Model):
    name = models.CharField(max_length=200)
    category = models.ForeignKey(Category, on_delete=models.CASCADE, related_name="authors")


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleSerializer(serializers.ModelSerializer):
    class Meta:
        model = Article
        fields = ["id", "title", "author"]
        depth = 2


class ArticleViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ArticleSerializer
    queryset = Article.objects.all()
```
Why it fails: `depth = 2` auto-expands `author` and `author.category` with no eager loading on the viewset queryset, so each article fires one query for its author and one for the author's category — 2N extra queries. Fix: remove `depth`, hand-write nested serializers, and `select_related("author__category")`.

### §4 — Paginated response hides N+1 size; assertNumQueries with realistic fixture counts

**Simple — right**
```python
from django.test import TestCase
from django.urls import reverse


class ArticleListQueryCountTest(TestCase):
    def setUp(self):
        from myapp.factories import ArticleFactory, AuthorFactory

        for _ in range(3):
            author = AuthorFactory()
            ArticleFactory.create_batch(2, author=author)

    def test_list_is_constant_query_count(self):
        url = reverse("article-list")
        with self.assertNumQueries(3):
            self.client.get(url)
```

**Simple — wrong** — violates: "`assertNumQueries` with realistic fixture counts (≥3 parents, ≥2 children each) is the only reliable guard"
```python
from django.test import TestCase
from django.urls import reverse


class ArticleListQueryCountTest(TestCase):
    def setUp(self):
        from myapp.factories import ArticleFactory

        ArticleFactory()

    def test_list_ok(self):
        url = reverse("article-list")
        response = self.client.get(url)
        self.assertEqual(response.status_code, 200)
```
Why it fails: one fixture row makes an N+1 endpoint fire the same query count as a correct one (N=1), and asserting only status 200 never inspects query count — the bug ships. Fix: create ≥3 parents with ≥2 children each and wrap the request in `assertNumQueries(<constant>)`.

**Complex — right**
```python
from django.test import TestCase
from django.urls import reverse
from myapp.models import Author, Article, Tag


class ArticleListQueryCountTest(TestCase):
    @classmethod
    def setUpTestData(cls):
        tags = [Tag.objects.create(label=f"t{i}") for i in range(3)]
        for a in range(3):
            author = Author.objects.create(name=f"author-{a}")
            for b in range(2):
                article = Article.objects.create(title=f"a-{a}-{b}", author=author)
                article.tags.set(tags)

    def test_query_count_does_not_scale_with_rows(self):
        url = reverse("article-list")
        with self.assertNumQueries(4):
            self.client.get(url)
```

**Complex — wrong**
```python
from django.test import TestCase
from django.urls import reverse
from myapp.models import Author, Article, Tag


class ArticleListQueryCountTest(TestCase):
    @classmethod
    def setUpTestData(cls):
        tag = Tag.objects.create(label="t0")
        author = Author.objects.create(name="author-0")
        article = Article.objects.create(title="a-0", author=author)
        article.tags.set([tag])

    def test_query_count(self):
        url = reverse("article-list")
        with self.assertNumQueries(4):
            self.client.get(url)
```
Why it fails: with a single parent and single child the N+1 branch and the eager-loaded branch both produce 4 queries, so the assertion passes even when `prefetch_related("tags")` is missing — the count only diverges when N>1. Fix: seed ≥3 authors × 2 articles × multiple tags so a missing prefetch pushes the count above the pinned constant.

### §5 — PrimaryKeyRelatedField choices rendered in browsable API iterate ENTIRE related table

**Simple — right**
```python
from django.db import models
from rest_framework import serializers


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleWriteSerializer(serializers.ModelSerializer):
    author = serializers.PrimaryKeyRelatedField(
        queryset=Author.objects.all(),
        html_cutoff=100,
    )

    class Meta:
        model = Article
        fields = ["id", "title", "author"]
```

**Simple — wrong** — violates: "`RelatedField` choices rendered in the browsable API iterate the ENTIRE related table; use HTML cutoffs or disable the browsable API in prod"
```python
from django.db import models
from rest_framework import serializers


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleWriteSerializer(serializers.ModelSerializer):
    author = serializers.PrimaryKeyRelatedField(queryset=Author.objects.all())

    class Meta:
        model = Article
        fields = ["id", "title", "author"]
```
Why it fails: the browsable API renders `author`'s choice `<select>` by iterating the whole `Author` queryset and stringifying each row; on a large table this loads every author per form render. Fix: set `html_cutoff` (or `style={"base_template": "input.html"}`), or disable `BrowsableAPIRenderer` in production.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, viewsets
from rest_framework.renderers import JSONRenderer


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleWriteSerializer(serializers.ModelSerializer):
    author = serializers.PrimaryKeyRelatedField(
        queryset=Author.objects.all(),
        html_cutoff=100,
        html_cutoff_text="More than 100 available — type a pk.",
    )

    class Meta:
        model = Article
        fields = ["id", "title", "author"]


class ArticleWriteViewSet(viewsets.ModelViewSet):
    queryset = Article.objects.all()
    serializer_class = ArticleWriteSerializer
    renderer_classes = [JSONRenderer]
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, viewsets
from rest_framework.renderers import BrowsableAPIRenderer, JSONRenderer


class Author(models.Model):
    name = models.CharField(max_length=200)


class Article(models.Model):
    title = models.CharField(max_length=200)
    author = models.ForeignKey(Author, on_delete=models.CASCADE, related_name="articles")


class ArticleWriteSerializer(serializers.ModelSerializer):
    author = serializers.PrimaryKeyRelatedField(queryset=Author.objects.all())

    class Meta:
        model = Article
        fields = ["id", "title", "author"]


class ArticleWriteViewSet(viewsets.ModelViewSet):
    queryset = Article.objects.all()
    serializer_class = ArticleWriteSerializer
    renderer_classes = [JSONRenderer, BrowsableAPIRenderer]
```
Why it fails: with `BrowsableAPIRenderer` enabled and no `html_cutoff`, opening the HTML form renders every `Author` row into the choice widget — a full-table read and stringify on each form GET. Fix: add an `html_cutoff` to the related field and drop `BrowsableAPIRenderer` on production write endpoints.

### §6 — When list queryset has annotations for page body, pagination COUNT wraps whole annotated query

**Simple — right**
```python
from django.db.models import Count
from rest_framework.pagination import PageNumberPagination


class CommentCountPagination(PageNumberPagination):
    page_size = 25

    def paginate_queryset(self, queryset, request, view=None):
        self._count_queryset = queryset.model.objects.all()
        return super().paginate_queryset(queryset, request, view)

    def get_count(self, queryset):
        return self._count_queryset.count()
```

**Simple — wrong** — violates: "the pagination COUNT wraps the whole annotated query — override the paginator's count to run against the un-annotated base queryset"
```python
from django.db.models import Count
from rest_framework.pagination import PageNumberPagination
from rest_framework import generics
from myapp.models import Article
from myapp.serializers import ArticleSerializer


class DefaultPagination(PageNumberPagination):
    page_size = 25


class ArticleList(generics.ListAPIView):
    serializer_class = ArticleSerializer
    pagination_class = DefaultPagination
    queryset = Article.objects.annotate(comment_count=Count("comments"))
```
Why it fails: `PageNumberPagination.get_count` counts the queryset it is handed, so `COUNT(*)` wraps the annotated `GROUP BY` subquery even though only the 25-row page body needs the annotation. Fix: override `get_count` to count the un-annotated base queryset.

**Complex — right**
```python
from django.db.models import Count
from rest_framework import generics
from rest_framework.pagination import PageNumberPagination
from myapp.models import Article
from myapp.serializers import ArticleSerializer


class UnannotatedCountPagination(PageNumberPagination):
    page_size = 25
    max_page_size = 100
    page_size_query_param = "page_size"

    def paginate_queryset(self, queryset, request, view=None):
        self._base_queryset = getattr(view, "base_queryset", queryset)
        return super().paginate_queryset(queryset, request, view)

    def get_count(self, queryset):
        return self._base_queryset.values("pk").count()


class ArticleList(generics.ListAPIView):
    serializer_class = ArticleSerializer
    pagination_class = UnannotatedCountPagination
    base_queryset = Article.objects.all()

    def get_queryset(self):
        return self.base_queryset.annotate(comment_count=Count("comments"))
```

**Complex — wrong**
```python
from django.db.models import Count
from rest_framework import generics
from rest_framework.pagination import PageNumberPagination
from myapp.models import Article
from myapp.serializers import ArticleSerializer


class DefaultPagination(PageNumberPagination):
    page_size = 25
    max_page_size = 100
    page_size_query_param = "page_size"


class ArticleList(generics.ListAPIView):
    serializer_class = ArticleSerializer
    pagination_class = DefaultPagination

    def get_queryset(self):
        return Article.objects.annotate(comment_count=Count("comments"))
```
Why it fails: the paginator's default `get_count` runs `COUNT(*)` over the annotated `GROUP BY` query on every page request, so the count paying for the join/aggregate cost the page body needs — but the count itself never needs. Fix: expose an un-annotated `base_queryset` and override `get_count` to count it.

### §7 — ModelSerializer measured ~2.56ms/object vs 0.0068ms for plain function — use .values() for large

**Simple — right**
```python
from django.http import JsonResponse
from myapp.models import Article


def article_titles(request):
    rows = Article.objects.values("id", "title")[:1000]
    return JsonResponse({"results": list(rows)})
```

**Simple — wrong** — violates: "prefer `.values()` + plain `Serializer` over `ModelSerializer` when profiling shows serializer CPU dominating"
```python
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView
from myapp.models import Article


class ArticleSerializer(serializers.ModelSerializer):
    class Meta:
        model = Article
        fields = ["id", "title"]


class ArticleTitles(APIView):
    def get(self, request):
        articles = Article.objects.all()[:100000]
        return Response(ArticleSerializer(articles, many=True).data)
```
Why it fails: `ModelSerializer` instantiates a model object and runs field descriptors per row (~2.56 ms/object measured); at 100k rows that is minutes of CPU holding the worker for a two-field payload. Fix: read `.values("id", "title")` and return the plain dicts.

**Complex — right**
```python
from django.db.models import F
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response
from rest_framework.views import APIView
from myapp.models import Article


class ArticleExportPagination(PageNumberPagination):
    page_size = 1000
    max_page_size = 1000
    page_size_query_param = "page_size"


class ArticleExport(APIView):
    def get(self, request):
        rows = (
            Article.objects.annotate(author_name=F("author__name"))
            .values("id", "title", "author_name")
            .order_by("id")
        )
        paginator = ArticleExportPagination()
        page = paginator.paginate_queryset(rows, request, view=self)
        return paginator.get_paginated_response(list(page))
```

**Complex — wrong**
```python
from rest_framework import serializers
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response
from rest_framework.views import APIView
from myapp.models import Article


class ArticleExportSerializer(serializers.ModelSerializer):
    author_name = serializers.CharField(source="author.name")

    class Meta:
        model = Article
        fields = ["id", "title", "author_name"]


class ArticleExportPagination(PageNumberPagination):
    page_size = 1000
    max_page_size = 1000
    page_size_query_param = "page_size"


class ArticleExport(APIView):
    def get(self, request):
        rows = Article.objects.select_related("author").order_by("id")
        paginator = ArticleExportPagination()
        page = paginator.paginate_queryset(rows, request, view=self)
        serializer = ArticleExportSerializer(page, many=True)
        return Response(paginator.get_paginated_response(serializer.data).data)
```
Why it fails: even with `select_related` eliminating N+1, `ModelSerializer` instantiates a model plus a serializer object per row (~377× the CPU of a plain function), so a 1000-row export page burns ~2.5 s of serialization CPU. Fix: replace the `ModelSerializer` with `.values(...)` (join expressed via `annotate(F("author__name"))`) and paginate the dicts directly.
