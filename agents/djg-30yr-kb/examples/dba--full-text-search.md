# djg-30yr examples — dba.md § Full-text search
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Expression-index matching: annotate SearchVector can ONLY use GIN if expression identical
**Simple — right**
```python  # Django 5.1+
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Article(models.Model):
    title = models.TextField()
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(
                SearchVector("title", "body", config="english"),
                name="article_search_gin",
            )
        ]
```
**Simple — wrong** — violates: "same config, same fields, same order ... Any difference → Seq Scan"
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Article(models.Model):
    title = models.TextField()
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(SearchVector("body", config="english"), name="article_body_gin")
        ]


def find(term):
    return Article.objects.annotate(
        search=SearchVector("title", "body", config="english")
    ).filter(search=term)
```
Why it fails: the index expression (`body` only) differs from the annotation expression (`title`, `body`), so the planner cannot use it and runs a Seq Scan on every search. Fix: declare the GinIndex with the identical `SearchVector("title", "body", config="english")` argument list.

**Complex — right**
```python  # Django 5.1+
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector
from django.db import models
from rest_framework import serializers, viewsets


class Document(models.Model):
    subject = models.TextField()
    content = models.TextField()

    class Meta:
        indexes = [
            GinIndex(
                SearchVector("subject", "content", config="english"),
                name="document_fts_gin",
            )
        ]


class DocumentQuerySet(models.QuerySet):
    def matching(self, term):
        return self.annotate(
            search=SearchVector("subject", "content", config="english")
        ).filter(search=SearchQuery(term, config="english"))


class DocumentSerializer(serializers.ModelSerializer):
    class Meta:
        model = Document
        fields = ["id", "subject", "content"]


class DocumentViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = DocumentSerializer

    def get_queryset(self):
        return Document.objects.all().matching(self.request.query_params.get("q", ""))
```
**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector
from django.db import models
from rest_framework import serializers, viewsets


class Document(models.Model):
    subject = models.TextField()
    content = models.TextField()

    class Meta:
        indexes = [
            GinIndex(
                SearchVector("content", "subject", config="english"),
                name="document_fts_gin",
            )
        ]


class DocumentQuerySet(models.QuerySet):
    def matching(self, term):
        return self.annotate(
            search=SearchVector("subject", "content", config="english")
        ).filter(search=SearchQuery(term, config="english"))


class DocumentSerializer(serializers.ModelSerializer):
    class Meta:
        model = Document
        fields = ["id", "subject", "content"]


class DocumentViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = DocumentSerializer

    def get_queryset(self):
        return Document.objects.all().matching(self.request.query_params.get("q", ""))
```
Why it fails: the index concatenates `content || subject` while the queryset concatenates `subject || content`; `to_tsvector` field order changes the compiled expression, so the two tsvectors are not byte-identical and the planner falls back to Seq Scan. Fix: make the index field order match the annotation exactly (`subject`, `content`).

### §2 — config is mandatory: SearchVector without config STABLE — PostgreSQL forbids in expression index
**Simple — right**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Post(models.Model):
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(SearchVector("body", config="english"), name="post_body_gin")
        ]
```
**Simple — wrong** — violates: "Every SearchVector destined for a GinIndex ... MUST pass an explicit config="
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Post(models.Model):
    body = models.TextField()

    class Meta:
        indexes = [GinIndex(SearchVector("body"), name="post_body_gin")]
```
Why it fails: config-less `SearchVector('body')` compiles to one-argument `to_tsvector(text)`, which reads `default_text_search_config` and is only STABLE, not IMMUTABLE — PostgreSQL rejects it inside an expression index and the migration errors. Fix: pass `config="english"` (or the intended config) to the `SearchVector`.

**Complex — right**
```python  # Django 5.0+
from django.contrib.postgres.fields import ArrayField
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector, SearchVectorField
from django.db import models


class KnowledgeEntry(models.Model):
    heading = models.TextField()
    tags = ArrayField(models.TextField(), default=list)
    search_vector = models.GeneratedField(
        expression=SearchVector("heading", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [GinIndex(fields=["search_vector"], name="knowledge_sv_gin")]
```
**Complex — wrong**
```python
from django.contrib.postgres.fields import ArrayField
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector, SearchVectorField
from django.db import models


class KnowledgeEntry(models.Model):
    heading = models.TextField()
    tags = ArrayField(models.TextField(), default=list)
    search_vector = models.GeneratedField(
        expression=SearchVector("heading"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [GinIndex(fields=["search_vector"], name="knowledge_sv_gin")]
```
Why it fails: a generated STORED column also demands an IMMUTABLE expression; the one-argument `to_tsvector` from the config-less `SearchVector('heading')` is STABLE, so `ADD COLUMN ... GENERATED ... STORED` is rejected and the migration fails. Fix: add `config="english"` to the generated-column `SearchVector`.

### §3 — GeneratedField (preferred, Django ≥5.0, PG ≥12): db_persist=True mandatory
**Simple — right**
```python  # Django 5.0+ / PostgreSQL 12+
from django.contrib.postgres.search import SearchVector, SearchVectorField
from django.db import models


class Note(models.Model):
    title = models.TextField()
    body = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("title", "body", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )
```
**Simple — wrong** — violates: "db_persist=True is mandatory — PostgreSQL only supports STORED"
```python
from django.contrib.postgres.search import SearchVector, SearchVectorField
from django.db import models


class Note(models.Model):
    title = models.TextField()
    body = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("title", "body", config="english"),
        output_field=SearchVectorField(),
        db_persist=False,
    )
```
Why it fails: PostgreSQL implements only STORED generated columns, not VIRTUAL; `db_persist=False` asks for a virtual column the backend cannot create, so the migration raises at DDL time. Fix: set `db_persist=True`.

**Complex — right**
```python  # Django 5.0+ / PostgreSQL 12+
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import models


class HelpArticle(models.Model):
    title = models.TextField()
    body = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("title", "body", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [GinIndex(fields=["search"], name="help_article_search_gin")]


class HelpArticleQuerySet(models.QuerySet):
    def search(self, term):
        return self.filter(search=SearchQuery(term, config="english"))
```
**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import models


class HelpArticle(models.Model):
    title = models.TextField()
    body = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("title", "body", config="english"),
        output_field=SearchVectorField(),
    )

    class Meta:
        indexes = [GinIndex(fields=["search"], name="help_article_search_gin")]


class HelpArticleQuerySet(models.QuerySet):
    def search(self, term):
        return self.filter(search=SearchQuery(term, config="english"))
```
Why it fails: `GeneratedField` requires `db_persist` to be given explicitly and PostgreSQL only accepts STORED; omitting it (or passing `False`) produces a column the backend refuses, so `makemigrations`/`migrate` fails before the GIN index is ever built. Fix: pass `db_persist=True` on the `GeneratedField`.

### §4 — Triggers (only for weights/relations): PG17 docs mark triggers obsolete for simple case
**Simple — right**
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("search", "0001_initial")]

    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE TRIGGER message_tsv_update BEFORE INSERT OR UPDATE "
                "ON search_message FOR EACH ROW EXECUTE FUNCTION "
                "tsvector_update_trigger(tsv, 'pg_catalog.english', title, body);"
            ),
            reverse_sql="DROP TRIGGER IF EXISTS message_tsv_update ON search_message;",
        )
    ]
```
**Simple — wrong** — violates: "Trigger DDL lives outside Django's migration autodetector — require it in RunSQL with a matching reverse and a test"
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("search", "0001_initial")]

    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE TRIGGER message_tsv_update BEFORE INSERT OR UPDATE "
                "ON search_message FOR EACH ROW EXECUTE FUNCTION "
                "tsvector_update_trigger(tsv, 'pg_catalog.english', title, body);"
            )
        )
    ]
```
Why it fails: `RunSQL` with no `reverse_sql` defaults to `RunSQL.noop` on reverse, so rolling the migration back leaves the trigger installed and later reversals/recreates collide with the existing trigger. Fix: supply a matching `reverse_sql` that drops the trigger.

**Complex — right**
```python
from django.db import migrations

FORWARD = """
CREATE FUNCTION ticket_tsv() RETURNS trigger AS $$
BEGIN
  new.tsv :=
    setweight(to_tsvector('pg_catalog.english', coalesce(new.subject, '')), 'A') ||
    setweight(to_tsvector('pg_catalog.english', coalesce(new.body, '')), 'D');
  RETURN new;
END
$$ LANGUAGE plpgsql;

CREATE TRIGGER ticket_tsv_update BEFORE INSERT OR UPDATE
ON support_ticket FOR EACH ROW EXECUTE FUNCTION ticket_tsv();

UPDATE support_ticket SET tsv =
  setweight(to_tsvector('pg_catalog.english', coalesce(subject, '')), 'A') ||
  setweight(to_tsvector('pg_catalog.english', coalesce(body, '')), 'D');
"""

REVERSE = """
DROP TRIGGER IF EXISTS ticket_tsv_update ON support_ticket;
DROP FUNCTION IF EXISTS ticket_tsv();
"""


class Migration(migrations.Migration):
    dependencies = [("support", "0004_ticket_tsv")]
    operations = [migrations.RunSQL(sql=FORWARD, reverse_sql=REVERSE)]
```
**Complex — wrong**
```python
from django.db import migrations

FORWARD = """
CREATE FUNCTION ticket_tsv() RETURNS trigger AS $$
BEGIN
  new.tsv :=
    setweight(to_tsvector('english', coalesce(new.subject, '')), 'A') ||
    setweight(to_tsvector('english', coalesce(new.body, '')), 'D');
  RETURN new;
END
$$ LANGUAGE plpgsql;

CREATE TRIGGER ticket_tsv_update BEFORE INSERT OR UPDATE
ON support_ticket FOR EACH ROW EXECUTE FUNCTION ticket_tsv();
"""

REVERSE = """
DROP TRIGGER IF EXISTS ticket_tsv_update ON support_ticket;
DROP FUNCTION IF EXISTS ticket_tsv();
"""


class Migration(migrations.Migration):
    dependencies = [("support", "0004_ticket_tsv")]
    operations = [migrations.RunSQL(sql=FORWARD, reverse_sql=REVERSE)]
```
Why it fails: the trigger uses the unqualified `'english'` config, which resolves through the caller's `search_path`; a session with a different `search_path` writes vectors under the wrong config, and the missing post-add backfill leaves every pre-existing row's `tsv` NULL. Fix: schema-qualify the config as `'pg_catalog.english'` and add the `UPDATE ... SET tsv = ...` backfill.

### §5 — Update-on-save: enumerate every write path that bypasses it; prefer GeneratedField/trigger
**Simple — right**
```python  # Django 5.0+
from django.contrib.postgres.search import SearchVector, SearchVectorField
from django.db import models


class Comment(models.Model):
    body = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("body", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )
```
**Simple — wrong** — violates: "enumerate every write path that bypasses it: queryset.update(), bulk_create(), bulk_update() ... Each bypass leaves stale vectors"
```python
from django.contrib.postgres.search import SearchVector, SearchVectorField
from django.db import models


class Comment(models.Model):
    body = models.TextField()
    search = SearchVectorField(null=True)

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        Comment.objects.filter(pk=self.pk).update(
            search=SearchVector("body", config="english")
        )
```
Why it fails: the vector is refreshed only in `save()`; any `Comment.objects.bulk_create([...])`, `.bulk_update(...)`, or `.update(body=...)` writes rows without touching `search`, leaving stale or NULL vectors that never match. Fix: compute the vector DB-side with a `GeneratedField` (or a trigger) so every write path is covered.

**Complex — right**
```python  # Django 5.0+
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import models


class Product(models.Model):
    name = models.TextField()
    description = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("name", "description", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [GinIndex(fields=["search"], name="product_search_gin")]


def import_products(rows):
    Product.objects.bulk_create([Product(**row) for row in rows])


def search_products(term):
    return Product.objects.filter(search=SearchQuery(term, config="english"))
```
**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Product(models.Model):
    name = models.TextField()
    description = models.TextField()
    search = SearchVectorField(null=True)

    class Meta:
        indexes = [GinIndex(fields=["search"], name="product_search_gin")]


@receiver(post_save, sender=Product)
def refresh_vector(sender, instance, **kwargs):
    Product.objects.filter(pk=instance.pk).update(
        search=SearchVector("name", "description", config="english")
    )


def import_products(rows):
    Product.objects.bulk_create([Product(**row) for row in rows])


def search_products(term):
    return Product.objects.filter(search=SearchQuery(term, config="english"))
```
Why it fails: `bulk_create()` does not emit `post_save`, so the bulk-imported rows never get their `search` populated and are invisible to the query — the exact bypass the rule warns about. Fix: move the vector to a `GeneratedField`/trigger that the database maintains on every insert and update.

### §6 — SearchQuery types: user-facing search MUST use search_type='websearch'
**Simple — right**
```python
from django.contrib.postgres.search import SearchQuery


def user_query(term):
    return SearchQuery(term, search_type="websearch", config="english")
```
**Simple — wrong** — violates: "search_type='raw' on user input → ProgrammingError/DataError on unbalanced operators → 500s"
```python
from django.contrib.postgres.search import SearchQuery


def user_query(term):
    return SearchQuery(term, search_type="raw", config="english")
```
Why it fails: `search_type='raw'` compiles to `to_tsquery`, which parses tsquery operator syntax; raw user text like `foo &` or unbalanced parentheses raises `ProgrammingError`/`DataError` and returns a 500. Fix: use `search_type='websearch'`, which never raises on arbitrary input.

**Complex — right**
```python
from django.contrib.postgres.search import SearchQuery
from django.db import models
from rest_framework import viewsets
from rest_framework.response import Response


class Recipe(models.Model):
    title = models.TextField()
    steps = models.TextField()


class RecipeSearchViewSet(viewsets.ViewSet):
    def list(self, request):
        term = request.query_params.get("q", "")
        query = SearchQuery(term, search_type="websearch", config="english")
        qs = Recipe.objects.filter(search=query).values("id", "title")
        return Response(list(qs))
```
**Complex — wrong**
```python
from django.contrib.postgres.search import SearchQuery
from django.db import models
from rest_framework import viewsets
from rest_framework.response import Response


class Recipe(models.Model):
    title = models.TextField()
    steps = models.TextField()


class RecipeSearchViewSet(viewsets.ViewSet):
    def list(self, request):
        term = request.query_params.get("q", "")
        query = SearchQuery(term, search_type="raw", config="english")
        qs = Recipe.objects.filter(search=query).values("id", "title")
        return Response(list(qs))
```
Why it fails: `request.query_params['q']` is untrusted; feeding it into `search_type='raw'` (`to_tsquery`) means any query containing a stray operator throws at parse time and the endpoint 500s. Fix: build the `SearchQuery` with `search_type='websearch'`.

### §7 — SearchRank: filter with @@ first, rank only the matches; weights list order [D,C,B,A]
**Simple — right**
```python
from django.contrib.postgres.search import SearchQuery, SearchRank
from django.db.models import F


def ranked(model, term):
    query = SearchQuery(term, config="english")
    return (
        model.objects.filter(search_vector=query)
        .annotate(rank=SearchRank(F("search_vector"), query))
        .order_by("-rank")
    )
```
**Simple — wrong** — violates: "Reject .annotate(rank=SearchRank(...)).order_by('-rank') with NO @@ filter"
```python
from django.contrib.postgres.search import SearchQuery, SearchRank
from django.db.models import F


def ranked(model, term):
    query = SearchQuery(term, config="english")
    return model.objects.annotate(
        rank=SearchRank(F("search_vector"), query)
    ).order_by("-rank")
```
Why it fails: no `@@` filter means `SearchRank` is computed for every row and sorted — no GIN index accelerates the rank, so the query scans the whole table. Fix: filter on the vector with the `SearchQuery` first, then rank only the surviving matches.

**Complex — right**
```python
from django.contrib.postgres.search import SearchQuery, SearchRank
from django.db.models import F


def top_documents(model, term, limit=20):
    query = SearchQuery(term, search_type="websearch", config="english")
    return (
        model.objects.filter(search_vector=query)
        .annotate(rank=SearchRank(F("search_vector"), query, weights=[0.1, 0.2, 0.4, 1.0]))
        .order_by("-rank", "-id")[:limit]
    )
```
**Complex — wrong**
```python
from django.contrib.postgres.search import SearchQuery, SearchRank, SearchVector
from django.db.models import F


def top_documents(model, term, limit=20):
    query = SearchQuery(term, search_type="websearch", config="english")
    return (
        model.objects.filter(search_vector=query)
        .annotate(rank=SearchRank(SearchVector("title", "body", config="english"), query))
        .order_by("-rank", "-id")[:limit]
    )
```
Why it fails: `SearchRank` is fed a fresh `SearchVector(...)` instead of the stored column `F("search_vector")`, so PostgreSQL recomputes `to_tsvector` for every matching row at rank time instead of reading the persisted vector. Fix: pass `F("search_vector")` (the stored column) into `SearchRank`.

### §8 — SearchHeadline: two-step — query 1 gets page of ids, query 2 annotates headline only
**Simple — right**
```python
from django.contrib.postgres.search import SearchHeadline, SearchQuery


def with_headline(model, term, page_ids):
    query = SearchQuery(term, config="english")
    return model.objects.filter(pk__in=page_ids).annotate(
        headline=SearchHeadline("body", query, config="english")
    )
```
**Simple — wrong** — violates: "Never annotate on the unsliced ranked queryset"
```python
from django.contrib.postgres.search import SearchHeadline, SearchQuery, SearchRank
from django.db.models import F


def with_headline(model, term):
    query = SearchQuery(term, config="english")
    return (
        model.objects.filter(search_vector=query)
        .annotate(
            rank=SearchRank(F("search_vector"), query),
            headline=SearchHeadline("body", query, config="english"),
        )
        .order_by("-rank")
    )
```
Why it fails: `ts_headline` reads the original document (not the tsvector) and runs for every matching row of the unsliced queryset — thousands of full-document highlight passes before pagination trims to one page. Fix: page/rank first to get the ids, then annotate `SearchHeadline` on `.filter(pk__in=page_ids)`.

**Complex — right**
```python
from django.contrib.postgres.search import SearchHeadline, SearchQuery, SearchRank
from django.db.models import F
from rest_framework import viewsets
from rest_framework.response import Response


class ArticleSearchViewSet(viewsets.ViewSet):
    def list(self, request):
        term = request.query_params.get("q", "")
        query = SearchQuery(term, search_type="websearch", config="english")
        from myapp.models import Article

        page_ids = list(
            Article.objects.filter(search_vector=query)
            .annotate(rank=SearchRank(F("search_vector"), query))
            .order_by("-rank", "-id")
            .values_list("id", flat=True)[:20]
        )
        rows = Article.objects.filter(pk__in=page_ids).annotate(
            headline=SearchHeadline("body", query, config="english")
        )
        return Response([{"id": r.id, "headline": r.headline} for r in rows])
```
**Complex — wrong**
```python
from django.contrib.postgres.search import SearchHeadline, SearchQuery, SearchRank
from django.db.models import F
from rest_framework import viewsets
from rest_framework.response import Response


class ArticleSearchViewSet(viewsets.ViewSet):
    def list(self, request):
        term = request.query_params.get("q", "")
        query = SearchQuery(term, search_type="websearch", config="english")
        from myapp.models import Article

        rows = (
            Article.objects.filter(search_vector=query)
            .annotate(
                rank=SearchRank(F("search_vector"), query),
                headline=SearchHeadline("body", query, config="english"),
            )
            .order_by("-rank", "-id")[:20]
        )
        return Response([{"id": r.id, "headline": r.headline} for r in rows])
```
Why it fails: `SearchHeadline` is annotated on the full matched set before the `[:20]` slice; PostgreSQL computes `ts_headline` over every matching document's full text, then discards all but 20 — the slow full-document highlight runs on the whole result set. Fix: get the page of ids first, then annotate `SearchHeadline` only on `.filter(pk__in=page_ids)`.

### §9 — Trigram traps: TrigramSimilarity() as function NOT indexable — use trigram_similar lookup
**Simple — right**
```python
from django.contrib.postgres.search import TrigramSimilarity


def fuzzy(model, term):
    return (
        model.objects.filter(name__trigram_similar=term)
        .annotate(similarity=TrigramSimilarity("name", term))
        .order_by("-similarity")
    )
```
**Simple — wrong** — violates: "TrigramSimilarity() as a function is NOT indexable ... compiles to SIMILARITY(col, term) > 0.3 and seq-scans"
```python
from django.contrib.postgres.search import TrigramSimilarity


def fuzzy(model, term):
    return (
        model.objects.annotate(similarity=TrigramSimilarity("name", term))
        .filter(similarity__gt=0.3)
        .order_by("-similarity")
    )
```
Why it fails: `filter(similarity__gt=0.3)` compiles to `SIMILARITY(name, term) > 0.3`, a function call the `gin_trgm_ops` index cannot serve, so it seq-scans. Fix: filter with the indexable `name__trigram_similar=term` (the `%` operator) and only annotate `TrigramSimilarity` for ordering.

**Complex — right**
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.contrib.postgres.search import TrigramSimilarity
from django.db import models
from django.db.models.functions import Upper


class Contact(models.Model):
    name = models.TextField()

    class Meta:
        indexes = [
            GinIndex(
                OpClass(Upper("name"), name="gin_trgm_ops"),
                name="contact_name_trgm_gin",
            )
        ]


def suggest(term):
    if len(term) < 3:
        return Contact.objects.none()
    return (
        Contact.objects.filter(name__trigram_similar=term)
        .annotate(similarity=TrigramSimilarity("name", term))
        .order_by("-similarity")
    )
```
**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.contrib.postgres.search import TrigramSimilarity
from django.db import models
from django.db.models.functions import Upper


class Contact(models.Model):
    name = models.TextField()

    class Meta:
        indexes = [
            GinIndex(
                OpClass(Upper("name"), name="gin_trgm_ops"),
                name="contact_name_trgm_gin",
            )
        ]


def suggest(term):
    if len(term) < 3:
        return Contact.objects.none()
    return (
        Contact.objects.annotate(similarity=TrigramSimilarity("name", term))
        .filter(similarity__gt=0.3)
        .order_by("-similarity")
    )
```
Why it fails: even with the `gin_trgm_ops` index present, `filter(similarity__gt=0.3)` emits `SIMILARITY(name, term) > 0.3` — a function predicate the trigram operator index never matches — so the query seq-scans the whole table. Fix: filter with `name__trigram_similar=term` so the `%` operator uses the index, then annotate similarity for ordering.

### §10 — FTS vs pg_trgm decision: FTS for word/phrase with stemming; pg_trgm for substring/typo
**Simple — right**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Manual(models.Model):
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(SearchVector("body", config="english"), name="manual_fts_gin")
        ]
```
**Simple — wrong** — violates: "FTS (tsvector + GIN) for word/phrase matching with stemming"
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.db import models
from django.db.models.functions import Upper


class Manual(models.Model):
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(
                OpClass(Upper("body"), name="gin_trgm_ops"),
                name="manual_body_trgm_gin",
            )
        ]


def word_search(term):
    return Manual.objects.filter(body__icontains=term)
```
Why it fails: word/phrase search with stemming (`running` matching `run`) is an FTS job; using a trigram `__icontains` on a long `body` column does substring matching with no stemming and builds an oversized trigram index over large text. Fix: use a tsvector GIN index and `SearchQuery`/`SearchVector` for word-and-phrase search on long text.

**Complex — right**
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import models
from django.db.models.functions import Upper


class Person(models.Model):
    full_name = models.TextField()
    bio = models.TextField()
    bio_search = models.GeneratedField(
        expression=SearchVector("bio", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [
            GinIndex(fields=["bio_search"], name="person_bio_fts_gin"),
            GinIndex(
                OpClass(Upper("full_name"), name="gin_trgm_ops"),
                name="person_name_trgm_gin",
            ),
        ]


def search_bio(term):
    return Person.objects.filter(bio_search=SearchQuery(term, config="english"))


def suggest_name(term):
    return Person.objects.filter(full_name__trigram_similar=term)
```
**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import models
from django.db.models.functions import Upper


class Person(models.Model):
    full_name = models.TextField()
    bio = models.TextField()
    bio_search = models.GeneratedField(
        expression=SearchVector("bio", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [
            GinIndex(fields=["bio_search"], name="person_bio_fts_gin"),
        ]


def search_bio(term):
    return Person.objects.filter(bio_search=SearchQuery(term, config="english"))


def suggest_name(term):
    return Person.objects.filter(full_name__trigram_similar=term)
```
Why it fails: `full_name__trigram_similar` needs a `gin_trgm_ops` index, but only the tsvector GIN was declared; a tsvector GIN does not serve the trigram `%` operator, so name suggestion seq-scans. Fix: add a separate `gin_trgm_ops` GIN index for the trigram lookup — FTS and pg_trgm need distinct indexes.

### §11 — GIN write amplification: fastupdate buffers 4MB; for latency-sensitive evaluate fastupdate=False
**Simple — right**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Event(models.Model):
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(
                SearchVector("body", config="english"),
                name="event_fts_gin",
                fastupdate=False,
            )
        ]
```
**Simple — wrong** — violates: "For latency-sensitive read-mostly tables, evaluate fastupdate=False"
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Event(models.Model):
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(SearchVector("body", config="english"), name="event_fts_gin")
        ]
```
Why it fails: `fastupdate` defaults on, so entries buffer in a pending list that every search also scans; on a latency-sensitive read-mostly table searches degrade between flushes and the unlucky writer stalls on the flush. Fix: set `fastupdate=False` on the GinIndex for read-mostly latency-sensitive tables.

**Complex — right**
```python  # Django 4.2+
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.operations import AddIndexConcurrently
from django.contrib.postgres.search import SearchVector
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("feed", "0007_item_search")]
    operations = [
        AddIndexConcurrently(
            "item",
            GinIndex(
                SearchVector("body", config="english"),
                name="item_fts_gin",
                fastupdate=False,
            ),
        )
    ]
```
**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.operations import AddIndexConcurrently
from django.contrib.postgres.search import SearchVector
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("feed", "0007_item_search")]
    operations = [
        AddIndexConcurrently(
            "item",
            GinIndex(
                SearchVector("body", config="english"),
                name="item_fts_gin",
            ),
        )
    ]
```
Why it fails: the GIN index ships with the default `fastupdate=True` on a latency-sensitive read-mostly search table, so every search scans the pending list and periodic flushes stall a writer — the write-amplification cliff the rule targets. Fix: pass `fastupdate=False` to the GinIndex.

### §12 — Planner traps: correct match can still seq-scan with LIMIT — run ANALYZE after backfill
**Simple — right**
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("catalog", "0009_backfill_search")]
    operations = [
        migrations.RunSQL(
            sql="ANALYZE catalog_document;",
            reverse_sql=migrations.RunSQL.noop,
        )
    ]
```
**Simple — wrong** — violates: "run ANALYZE after backfilling the vector"
```python
from django.db import migrations
from django.db.models import Value
from django.contrib.postgres.search import SearchVector


def backfill(apps, schema_editor):
    Document = apps.get_model("catalog", "Document")
    Document.objects.update(search=SearchVector("body", config="english"))


class Migration(migrations.Migration):
    dependencies = [("catalog", "0008_document_search")]
    operations = [migrations.RunPython(backfill, migrations.RunPython.noop)]
```
Why it fails: the mass backfill leaves the new vector column with no statistics until autovacuum eventually analyzes; the planner sees default selectivity and can pick a Seq Scan under `LIMIT n` for common terms. Fix: run `ANALYZE` on the table right after backfilling the vector.

**Complex — right**
```python
from django.contrib.postgres.search import SearchVector
from django.db import migrations


def backfill(apps, schema_editor):
    Article = apps.get_model("news", "Article")
    for start in range(0, Article.objects.count(), 10000):
        pks = list(
            Article.objects.order_by("pk").values_list("pk", flat=True)[start : start + 10000]
        )
        Article.objects.filter(pk__in=pks).update(
            search=SearchVector("title", "body", config="english")
        )


class Migration(migrations.Migration):
    dependencies = [("news", "0011_article_search")]
    operations = [
        migrations.RunPython(backfill, migrations.RunPython.noop),
        migrations.RunSQL(
            sql="ALTER TABLE news_article ALTER COLUMN search SET STATISTICS 1000; ANALYZE news_article;",
            reverse_sql="ALTER TABLE news_article ALTER COLUMN search SET STATISTICS -1;",
        ),
    ]
```
**Complex — wrong**
```python
from django.contrib.postgres.search import SearchVector
from django.db import migrations


def backfill(apps, schema_editor):
    Article = apps.get_model("news", "Article")
    for start in range(0, Article.objects.count(), 10000):
        pks = list(
            Article.objects.order_by("pk").values_list("pk", flat=True)[start : start + 10000]
        )
        Article.objects.filter(pk__in=pks).update(
            search=SearchVector("title", "body", config="english")
        )


class Migration(migrations.Migration):
    dependencies = [("news", "0011_article_search")]
    operations = [migrations.RunPython(backfill, migrations.RunPython.noop)]
```
Why it fails: the batched backfill is correct, but no `ANALYZE` follows; the freshly filled `search` column has stale/absent statistics, so the planner mis-estimates selectivity and can seq-scan common terms under `LIMIT`. Fix: append an `ANALYZE` (and raise the stats target) after the backfill.

### §13 — unaccent: __unaccent lookups generally perform full table scans; use IMMUTABLE wrapper
**Simple — right**
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("dir", "0002_person")]
    operations = [
        migrations.RunSQL(
            sql=(
                "CREATE FUNCTION immutable_unaccent(text) RETURNS text AS $$ "
                "SELECT unaccent('unaccent'::regdictionary, $1) $$ "
                "LANGUAGE sql IMMUTABLE PARALLEL SAFE;"
            ),
            reverse_sql="DROP FUNCTION IF EXISTS immutable_unaccent(text);",
        )
    ]
```
**Simple — wrong** — violates: "unaccent() is not IMMUTABLE — CREATE INDEX (unaccent(name)) fails"
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("dir", "0002_person")]
    operations = [
        migrations.RunSQL(
            sql="CREATE INDEX person_name_unaccent ON dir_person (unaccent(name));",
            reverse_sql="DROP INDEX IF EXISTS person_name_unaccent;",
        )
    ]
```
Why it fails: `unaccent(text)` is only STABLE (it reads a dictionary object), so PostgreSQL rejects it inside a `CREATE INDEX` expression and the migration errors. Fix: wrap the two-argument `unaccent('unaccent'::regdictionary, x)` in an `IMMUTABLE` SQL function and index that.

**Complex — right**
```python
from django.db import migrations

FORWARD = """
CREATE FUNCTION immutable_unaccent(text) RETURNS text AS $$
  SELECT unaccent('unaccent'::regdictionary, $1)
$$ LANGUAGE sql IMMUTABLE PARALLEL SAFE;

CREATE INDEX city_name_unaccent_gin
  ON geo_city USING gin (immutable_unaccent(name) gin_trgm_ops);
"""

REVERSE = """
DROP INDEX IF EXISTS city_name_unaccent_gin;
DROP FUNCTION IF EXISTS immutable_unaccent(text);
"""


class Migration(migrations.Migration):
    dependencies = [("geo", "0005_city")]
    operations = [migrations.RunSQL(sql=FORWARD, reverse_sql=REVERSE)]
```
**Complex — wrong**
```python
from django.db import migrations

FORWARD = """
CREATE INDEX city_name_unaccent_gin
  ON geo_city USING gin (unaccent(name) gin_trgm_ops);
"""

REVERSE = """
DROP INDEX IF EXISTS city_name_unaccent_gin;
"""


class Migration(migrations.Migration):
    dependencies = [("geo", "0005_city")]
    operations = [migrations.RunSQL(sql=FORWARD, reverse_sql=REVERSE)]
```
Why it fails: the index expression calls the built-in `unaccent(name)`, which is STABLE not IMMUTABLE, so `CREATE INDEX` refuses it and the migration fails before the index exists — leaving `__unaccent` lookups to full-table-scan. Fix: define an `IMMUTABLE` wrapper over `unaccent('unaccent'::regdictionary, ...)` and build the index on the wrapper.

### §14 — Audit checklist: verify full chain 6 steps; five out of six is how production seq scan ships
**Simple — right**
```bash
psql -c "SELECT indexrelid::regclass, pg_get_indexdef(indexrelid)
         FROM pg_index
         WHERE pg_get_indexdef(indexrelid) ILIKE '%to_tsvector%';"
```
**Simple — wrong** — violates: "All six required; five out of six is how a production seq scan ships"
```bash
psql -c "SELECT indexrelid::regclass FROM pg_index
         WHERE pg_get_indexdef(indexrelid) ILIKE '%to_tsvector%';"
```
Why it fails: confirming the index merely exists checks one link; without diffing the index expression against the query site, config, rank/headline placement, maintenance path, and the real paginated EXPLAIN, a mismatched expression still seq-scans in production. Fix: run all six checks — vector definition, index expression, query site, rank/headline placement, maintenance coverage, and EXPLAIN of the real paginated SQL.

**Complex — right**
```python  # Django 5.1+
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import connection, models


class Report(models.Model):
    title = models.TextField()
    body = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("title", "body", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [GinIndex(fields=["search"], name="report_search_gin")]


def audit(term):
    qs = (
        Report.objects.filter(search=SearchQuery(term, search_type="websearch", config="english"))
        .order_by("-id")[:20]
    )
    plan = qs.explain(analyze=True, buffers=True)
    with connection.cursor() as cur:
        cur.execute(
            "SELECT pg_get_indexdef(indexrelid) FROM pg_index "
            "WHERE indexrelid = 'report_search_gin'::regclass;"
        )
        indexdef = cur.fetchone()[0]
    return plan, indexdef
```
**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector, SearchVectorField
from django.db import models


class Report(models.Model):
    title = models.TextField()
    body = models.TextField()
    search = models.GeneratedField(
        expression=SearchVector("title", "body", config="english"),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    class Meta:
        indexes = [GinIndex(fields=["search"], name="report_search_gin")]


def audit(term):
    qs = Report.objects.filter(
        search=SearchQuery(term, search_type="websearch", config="english")
    )
    assert qs.exists()
    return "index present, query returns rows"
```
Why it fails: the audit stops at "index exists and query returns rows" and never runs `EXPLAIN` on the real paginated SQL, so a planner that seq-scans under `LIMIT 20` ships undetected — five checks pass, the sixth (EXPLAIN of the real paginated query) is skipped. Fix: run `qs.explain(analyze=True, buffers=True)` on the actual paginated queryset and diff `pg_get_indexdef` against the query expression as part of the audit.
