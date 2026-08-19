# djg-30yr examples — dba.md § Index type selection
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Default to B-tree; serves =, <, <=, >=, >, BETWEEN, IN
**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    status = models.CharField(max_length=20)
    due_date = models.DateField()

    class Meta:
        indexes = [models.Index(fields=['due_date'], name='invoice_due_date_idx')]
```

**Simple — wrong** — violates: "Default to B-tree ... Any other type requires operator-class justification."
```python
from django.contrib.postgres.indexes import GinIndex
from django.db import models


class Invoice(models.Model):
    status = models.CharField(max_length=20)
    due_date = models.DateField()

    class Meta:
        indexes = [GinIndex(fields=['due_date'], name='invoice_due_date_gin')]
```
Why it fails: GIN cannot serve `=`, range, or `ORDER BY` on a scalar date; the planner ignores it and seq-scans, while the GIN still pays full write overhead. Fix: use a plain `models.Index` (B-tree) unless a non-B-tree operator class is justified.

**Complex — right**
```python
from django.db import models
from rest_framework import generics, serializers


class Order(models.Model):
    tenant_id = models.BigIntegerField()
    placed_at = models.DateTimeField()
    total_cents = models.IntegerField()

    class Meta:
        indexes = [models.Index(fields=['tenant_id', 'placed_at'], name='order_tenant_placed_idx')]


class OrderSerializer(serializers.ModelSerializer):
    class Meta:
        model = Order
        fields = ['id', 'tenant_id', 'placed_at', 'total_cents']


class RecentOrdersView(generics.ListAPIView):
    serializer_class = OrderSerializer

    def get_queryset(self):
        return Order.objects.filter(
            tenant_id=self.kwargs['tenant_id'],
            placed_at__gte=self.request.query_params['since'],
        ).order_by('placed_at')
```

**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex
from django.db import models
from rest_framework import generics, serializers


class Order(models.Model):
    tenant_id = models.BigIntegerField()
    placed_at = models.DateTimeField()
    total_cents = models.IntegerField()

    class Meta:
        indexes = [GinIndex(fields=['tenant_id', 'placed_at'], name='order_tenant_placed_gin')]


class OrderSerializer(serializers.ModelSerializer):
    class Meta:
        model = Order
        fields = ['id', 'tenant_id', 'placed_at', 'total_cents']


class RecentOrdersView(generics.ListAPIView):
    serializer_class = OrderSerializer

    def get_queryset(self):
        return Order.objects.filter(
            tenant_id=self.kwargs['tenant_id'],
            placed_at__gte=self.request.query_params['since'],
        ).order_by('placed_at')
```
Why it fails: PostgreSQL ships no default GIN operator class for plain `int4`/`date` columns, so `CREATE INDEX ... USING gin` on `tenant_id`/`placed_at` errors unless the `btree_gin` extension is installed. GIN exists for partial-match/containment operators, not for the equality-plus-range-plus-sort shape this query needs, which is exactly B-tree's domain. Fix: replace with `models.Index(fields=['tenant_id', 'placed_at'])`.

### §2 — Reject B-tree for leading-wildcard patterns; require GIN trigram
**Simple — right**
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.contrib.postgres.operations import TrigramExtension
from django.db import migrations
from django.db.models.functions import Upper


class Migration(migrations.Migration):
    operations = [
        TrigramExtension(),
        migrations.AddIndex(
            'company',
            GinIndex(OpClass(Upper('name'), name='gin_trgm_ops'), name='company_name_trgm'),
        ),
    ]
```

**Simple — wrong** — violates: "Reject B-tree for leading-wildcard patterns ... Require GIN trigram."
```python
from django.db import models


class Company(models.Model):
    name = models.CharField(max_length=200, db_index=True)

    def search(self, term):
        return Company.objects.filter(name__icontains=term)
```
Why it fails: `__icontains` compiles to `UPPER(name) LIKE UPPER('%term%')`; a B-tree cannot seek on a leading `%`, so it seq-scans every row. Fix: add a GIN trigram index (`GinIndex(OpClass(Upper('name'), name='gin_trgm_ops'))`) plus `TrigramExtension`.

**Complex — right**
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.contrib.postgres.operations import TrigramExtension
from django.db import migrations, models
from django.db.models.functions import Upper


class Customer(models.Model):
    display_name = models.CharField(max_length=200)

    class Meta:
        indexes = [
            GinIndex(OpClass(Upper('display_name'), name='gin_trgm_ops'), name='customer_name_trgm'),
        ]


class Migration(migrations.Migration):
    operations = [
        TrigramExtension(),
        migrations.CreateModel(
            name='Customer',
            fields=[
                ('id', models.BigAutoField(primary_key=True)),
                ('display_name', models.CharField(max_length=200)),
            ],
            options={'indexes': [
                GinIndex(OpClass(Upper('display_name'), name='gin_trgm_ops'), name='customer_name_trgm'),
            ]},
        ),
    ]


def search_customers(term):
    return Customer.objects.filter(display_name__icontains=term)
```

**Complex — wrong**
```python
from django.db import migrations, models


class Customer(models.Model):
    display_name = models.CharField(max_length=200)

    class Meta:
        indexes = [models.Index(fields=['display_name'], name='customer_name_idx')]


class Migration(migrations.Migration):
    operations = [
        migrations.CreateModel(
            name='Customer',
            fields=[
                ('id', models.BigAutoField(primary_key=True)),
                ('display_name', models.CharField(max_length=200)),
            ],
            options={'indexes': [models.Index(fields=['display_name'], name='customer_name_idx')]},
        ),
    ]


def search_customers(term):
    return Customer.objects.filter(display_name__icontains=term)
```
Why it fails: the plain B-tree on `display_name` serves anchored prefixes only; `__icontains` produces `LIKE '%term%'` whose leading wildcard defeats the B-tree, forcing a full-table scan on every search. Fix: replace the B-tree with a GIN trigram index over `Upper('display_name')` and declare `TrigramExtension`.

### §3 — JSONField __contains (@>) and ArrayField overlap/containment require GIN
**Simple — right**
```python
from django.contrib.postgres.indexes import GinIndex
from django.db import models


class Event(models.Model):
    payload = models.JSONField()

    class Meta:
        indexes = [GinIndex(fields=['payload'], name='event_payload_gin', opclasses=['jsonb_path_ops'])]
```

**Simple — wrong** — violates: "JSONField `__contains` (@>) and ArrayField overlap/containment require GIN."
```python
from django.db import models


class Event(models.Model):
    payload = models.JSONField(db_index=True)

    def by_kind(self):
        return Event.objects.filter(payload__contains={'kind': 'signup'})
```
Why it fails: `db_index=True` on a `JSONField` builds a B-tree over the whole document, which cannot serve the `@>` containment operator that `payload__contains` compiles to; the filter seq-scans. Fix: declare a `GinIndex(fields=['payload'])`, `opclasses=['jsonb_path_ops']` when only `@>` is queried.

**Complex — right**
```python
from django.contrib.postgres.fields import ArrayField
from django.contrib.postgres.indexes import GinIndex
from django.db import models
from rest_framework import generics, serializers


class Article(models.Model):
    tags = ArrayField(models.CharField(max_length=40), default=list)

    class Meta:
        indexes = [GinIndex(fields=['tags'], name='article_tags_gin')]


class ArticleSerializer(serializers.ModelSerializer):
    class Meta:
        model = Article
        fields = ['id', 'tags']


class ArticlesByTagView(generics.ListAPIView):
    serializer_class = ArticleSerializer

    def get_queryset(self):
        return Article.objects.filter(tags__overlap=self.request.query_params.getlist('tag'))
```

**Complex — wrong**
```python
from django.contrib.postgres.fields import ArrayField
from django.db import models
from rest_framework import generics, serializers


class Article(models.Model):
    tags = ArrayField(models.CharField(max_length=40), default=list)

    class Meta:
        indexes = [models.Index(fields=['tags'], name='article_tags_btree')]


class ArticleSerializer(serializers.ModelSerializer):
    class Meta:
        model = Article
        fields = ['id', 'tags']


class ArticlesByTagView(generics.ListAPIView):
    serializer_class = ArticleSerializer

    def get_queryset(self):
        return Article.objects.filter(tags__overlap=self.request.query_params.getlist('tag'))
```
Why it fails: `tags__overlap` compiles to the array `&&` operator, which no B-tree opclass implements; the plain index is dead weight and the query seq-scans. Fix: use `GinIndex(fields=['tags'])` so `&&` overlap and `@>` containment are index-accelerated.

### §4 — Full-text search requires GIN on the tsvector
**Simple — right**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector
from django.db import models


class Post(models.Model):
    title = models.TextField()
    body = models.TextField()

    class Meta:
        indexes = [GinIndex(SearchVector('title', 'body', config='english'), name='post_fts_gin')]
```

**Simple — wrong** — violates: "Full-text search requires GIN on the tsvector."
```python
from django.contrib.postgres.search import SearchVector
from django.db import models


class Post(models.Model):
    title = models.TextField()
    body = models.TextField()

    def search(self, term):
        return Post.objects.annotate(v=SearchVector('title', 'body', config='english')).filter(v=term)
```
Why it fails: with no GIN index over the `to_tsvector` expression, every request recomputes the vector for every row and seq-scans; the `@@` match has nothing to probe. Fix: declare `GinIndex(SearchVector('title', 'body', config='english'), name=...)` matching the annotation exactly.

**Complex — right**
```python
from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchQuery, SearchVector
from django.db import models
from rest_framework import generics, serializers


class HelpDoc(models.Model):
    title = models.TextField()
    body = models.TextField()
    search_vector = models.TextField(null=True)

    class Meta:
        indexes = [GinIndex(SearchVector('title', 'body', config='english'), name='helpdoc_fts_gin')]


class HelpDocSerializer(serializers.ModelSerializer):
    class Meta:
        model = HelpDoc
        fields = ['id', 'title']


class HelpDocSearchView(generics.ListAPIView):
    serializer_class = HelpDocSerializer

    def get_queryset(self):
        query = SearchQuery(self.request.query_params['q'], config='english', search_type='websearch')
        return HelpDoc.objects.annotate(
            v=SearchVector('title', 'body', config='english'),
        ).filter(v=query)
```

**Complex — wrong**
```python
from django.contrib.postgres.indexes import GistIndex
from django.contrib.postgres.search import SearchQuery, SearchVector
from django.db import models
from rest_framework import generics, serializers


class HelpDoc(models.Model):
    title = models.TextField()
    body = models.TextField()

    class Meta:
        indexes = [GistIndex(SearchVector('title', 'body', config='english'), name='helpdoc_fts_gist')]


class HelpDocSerializer(serializers.ModelSerializer):
    class Meta:
        model = HelpDoc
        fields = ['id', 'title']


class HelpDocSearchView(generics.ListAPIView):
    serializer_class = HelpDocSerializer

    def get_queryset(self):
        query = SearchQuery(self.request.query_params['q'], config='english', search_type='websearch')
        return HelpDoc.objects.annotate(
            v=SearchVector('title', 'body', config='english'),
        ).filter(v=query)
```
Why it fails: GiST on a tsvector is lossy and slower for `@@` lookups; the rule mandates GIN and permits GiST only when GIN write overhead is measured as the bottleneck, which is not established here. Fix: use `GinIndex(SearchVector('title', 'body', config='english'))`, reserving GiST for a measured write-overhead case.

### §5 — BRIN only for large append-only tables where column correlates
**Simple — right**
```python
from django.contrib.postgres.indexes import BrinIndex
from django.db import models


class SensorReading(models.Model):
    recorded_at = models.DateTimeField()
    value = models.FloatField()

    class Meta:
        indexes = [BrinIndex(fields=['recorded_at'], name='reading_recorded_brin')]
```

**Simple — wrong** — violates: "BRIN only for large append-only tables where the column correlates with physical row order."
```python
from django.contrib.postgres.indexes import BrinIndex
from django.db import models


class Account(models.Model):
    email = models.EmailField(unique=True)

    class Meta:
        indexes = [BrinIndex(fields=['email'], name='account_email_brin')]
```
Why it fails: `email` has no correlation with physical row order, so each BRIN range spans the whole value domain and every block must be rechecked — worse than a seq scan for the equality lookups this column serves. Fix: use a B-tree (or the existing unique index) for `email`; reserve BRIN for order-correlated append-only columns.

**Complex — right**
```python
from django.contrib.postgres.indexes import BrinIndex
from django.db import migrations, models
from rest_framework import generics, serializers


class AuditLog(models.Model):
    created_at = models.DateTimeField(auto_now_add=True)
    action = models.TextField()

    class Meta:
        indexes = [BrinIndex(fields=['created_at'], pages_per_range=128, name='auditlog_created_brin')]


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            "SELECT correlation FROM pg_stats WHERE tablename='auditlog' AND attname='created_at';",
            reverse_sql=migrations.RunSQL.noop,
        ),
    ]


class AuditLogSerializer(serializers.ModelSerializer):
    class Meta:
        model = AuditLog
        fields = ['id', 'created_at', 'action']


class AuditLogRangeView(generics.ListAPIView):
    serializer_class = AuditLogSerializer

    def get_queryset(self):
        return AuditLog.objects.filter(
            created_at__gte=self.request.query_params['start'],
            created_at__lt=self.request.query_params['end'],
        )
```

**Complex — wrong**
```python
from django.contrib.postgres.indexes import BrinIndex
from django.db import models
from rest_framework import generics, serializers


class AuditLog(models.Model):
    created_at = models.DateTimeField(auto_now_add=True)
    actor_id = models.BigIntegerField()
    action = models.TextField()

    class Meta:
        indexes = [BrinIndex(fields=['actor_id'], name='auditlog_actor_brin')]


class AuditLogSerializer(serializers.ModelSerializer):
    class Meta:
        model = AuditLog
        fields = ['id', 'actor_id', 'action']


class AuditLogByActorView(generics.ListAPIView):
    serializer_class = AuditLogSerializer

    def get_queryset(self):
        return AuditLog.objects.filter(actor_id=self.request.query_params['actor'])
```
Why it fails: `actor_id` interleaves across inserts, so `abs(correlation)` is far from 1; BRIN ranges overlap the whole id space and a single-actor lookup rechecks nearly every block. Fix: put a B-tree on `actor_id` and confirm `SELECT correlation FROM pg_stats` is near ±1 before ever choosing BRIN.

### §6 — Hash indexes: equality-only, almost never justified
**Simple — right**
```python
from django.db import models


class ShortLink(models.Model):
    slug = models.CharField(max_length=12)

    class Meta:
        indexes = [models.Index(fields=['slug'], name='shortlink_slug_idx')]
```

**Simple — wrong** — violates: "Hash indexes: equality-only, almost never justified — a B-tree does equality AND serves range/sort."
```python
from django.contrib.postgres.indexes import HashIndex
from django.db import models


class ShortLink(models.Model):
    slug = models.CharField(max_length=12)

    class Meta:
        indexes = [HashIndex(fields=['slug'], name='shortlink_slug_hash')]
```
Why it fails: the hash index only answers `=`, so any later `ORDER BY slug` or prefix lookup gets nothing and needs a second B-tree; a lone B-tree would have served equality plus range plus sort. Fix: use a B-tree unless the value is so long that B-tree tuple size is the measured problem.

**Complex — right**
```python
from django.db import models
from rest_framework import generics, serializers


class ApiKey(models.Model):
    key_hash = models.CharField(max_length=64)
    revoked = models.BooleanField(default=False)

    class Meta:
        indexes = [models.Index(fields=['key_hash'], name='apikey_hash_idx')]


class ApiKeySerializer(serializers.ModelSerializer):
    class Meta:
        model = ApiKey
        fields = ['id', 'revoked']


class ApiKeyLookupView(generics.RetrieveAPIView):
    serializer_class = ApiKeySerializer

    def get_object(self):
        return ApiKey.objects.get(key_hash=self.kwargs['key_hash'], revoked=False)
```

**Complex — wrong**
```python
from django.contrib.postgres.indexes import HashIndex
from django.db import models
from rest_framework import generics, serializers


class ApiKey(models.Model):
    key_hash = models.CharField(max_length=64)
    revoked = models.BooleanField(default=False)

    class Meta:
        indexes = [
            HashIndex(fields=['key_hash'], name='apikey_hash_hash'),
            models.Index(fields=['key_hash'], name='apikey_hash_sort'),
        ]


class ApiKeySerializer(serializers.ModelSerializer):
    class Meta:
        model = ApiKey
        fields = ['id', 'revoked']


class ApiKeyLookupView(generics.RetrieveAPIView):
    serializer_class = ApiKeySerializer

    def get_object(self):
        return ApiKey.objects.get(key_hash=self.kwargs['key_hash'], revoked=False)
```
Why it fails: a 64-char hash is not a "very long value" that strains B-tree tuple size, so the HashIndex earns nothing the B-tree beside it does not already provide — the model now pays two indexes' write cost for one equality lookup. Fix: keep the single B-tree on `key_hash` and drop the hash index.

### §7 — GiST: geometric/range types, exclusion constraints, KNN ordering
**Simple — right**
```python
from django.contrib.postgres.constraints import ExclusionConstraint
from django.contrib.postgres.fields import DateTimeRangeField, RangeOperators
from django.db import models


class Reservation(models.Model):
    room_id = models.IntegerField()
    period = DateTimeRangeField()

    class Meta:
        constraints = [
            ExclusionConstraint(
                name='reservation_no_overlap',
                expressions=[('room_id', RangeOperators.EQUAL), ('period', RangeOperators.OVERLAPS)],
            ),
        ]
```

**Simple — wrong** — violates: "GiST: geometric/range types, exclusion constraints, KNN ordering."
```python
from django.contrib.postgres.fields import DateTimeRangeField
from django.db import models


class Reservation(models.Model):
    room_id = models.IntegerField()
    period = DateTimeRangeField()

    class Meta:
        indexes = [models.Index(fields=['room_id', 'period'], name='reservation_period_btree')]
```
Why it fails: a B-tree cannot enforce "no overlapping ranges" and cannot serve the `&&` overlap operator on a range type; overlap prevention needs a GiST-backed exclusion constraint. Fix: replace the B-tree with an `ExclusionConstraint` using `RangeOperators.OVERLAPS` (GiST).

**Complex — right**
```python
from django.contrib.postgres.indexes import GistIndex, OpClass
from django.contrib.postgres.operations import TrigramExtension
from django.contrib.postgres.search import TrigramDistance
from django.db import migrations, models
from django.db.models.functions import Upper
from rest_framework import generics, serializers


class Place(models.Model):
    name = models.CharField(max_length=200)

    class Meta:
        indexes = [
            GistIndex(OpClass(Upper('name'), name='gist_trgm_ops'), name='place_name_knn'),
        ]


class Migration(migrations.Migration):
    operations = [
        TrigramExtension(),
        migrations.AddIndex(
            'place',
            GistIndex(OpClass(Upper('name'), name='gist_trgm_ops'), name='place_name_knn'),
        ),
    ]


class PlaceSerializer(serializers.ModelSerializer):
    class Meta:
        model = Place
        fields = ['id', 'name']


class NearestNameView(generics.ListAPIView):
    serializer_class = PlaceSerializer

    def get_queryset(self):
        term = self.request.query_params['q']
        return Place.objects.annotate(
            distance=TrigramDistance('name', term),
        ).order_by('distance')[:10]
```

**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex, OpClass
from django.contrib.postgres.operations import TrigramExtension
from django.contrib.postgres.search import TrigramDistance
from django.db import migrations, models
from django.db.models.functions import Upper
from rest_framework import generics, serializers


class Place(models.Model):
    name = models.CharField(max_length=200)

    class Meta:
        indexes = [
            GinIndex(OpClass(Upper('name'), name='gin_trgm_ops'), name='place_name_gin'),
        ]


class Migration(migrations.Migration):
    operations = [
        TrigramExtension(),
        migrations.AddIndex(
            'place',
            GinIndex(OpClass(Upper('name'), name='gin_trgm_ops'), name='place_name_gin'),
        ),
    ]


class PlaceSerializer(serializers.ModelSerializer):
    class Meta:
        model = Place
        fields = ['id', 'name']


class NearestNameView(generics.ListAPIView):
    serializer_class = PlaceSerializer

    def get_queryset(self):
        term = self.request.query_params['q']
        return Place.objects.annotate(
            distance=TrigramDistance('name', term),
        ).order_by('distance')[:10]
```
Why it fails: `ORDER BY distance LIMIT 10` is a KNN nearest-neighbor query on the `<->` operator, which only GiST supports; GIN cannot answer distance ordering, so the top-10 sort seq-scans and sorts every row. Fix: back KNN distance ordering with a `GistIndex` (`gist_trgm_ops`), keeping GIN for equality/containment filtering.

### §8 — Expression indexes require IMMUTABLE functions only; run ANALYZE
**Simple — right**
```python
from django.db import migrations, models
from django.db.models.functions import Lower


class Person(models.Model):
    email = models.CharField(max_length=254)

    class Meta:
        indexes = [models.Index(Lower('email'), name='person_email_lower')]


class Migration(migrations.Migration):
    operations = [
        migrations.AddIndex('person', models.Index(Lower('email'), name='person_email_lower')),
        migrations.RunSQL('ANALYZE person;', reverse_sql=migrations.RunSQL.noop),
    ]
```

**Simple — wrong** — violates: "Expression indexes require IMMUTABLE functions only."
```python
from django.db import migrations


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            "CREATE INDEX person_email_ci ON person (unaccent(email));",
            reverse_sql="DROP INDEX person_email_ci;",
        ),
    ]
```
Why it fails: `unaccent()` is declared STABLE, not IMMUTABLE, so PostgreSQL rejects it in an index expression and the `CREATE INDEX` errors out. Fix: wrap it in an IMMUTABLE SQL function (two-arg `unaccent('unaccent'::regdictionary, x)`) or index an IMMUTABLE function such as `Lower('email')`.

**Complex — right**
```python
from django.db import migrations, models
from django.db.models.functions import Lower
from rest_framework import generics, serializers


class Member(models.Model):
    username = models.CharField(max_length=150)

    class Meta:
        indexes = [models.Index(Lower('username'), name='member_username_lower')]


class Migration(migrations.Migration):
    atomic = False
    operations = [
        migrations.AddIndex('member', models.Index(Lower('username'), name='member_username_lower')),
        migrations.RunSQL('ANALYZE member;', reverse_sql=migrations.RunSQL.noop),
    ]


class MemberSerializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ['id', 'username']


class MemberLookupView(generics.RetrieveAPIView):
    serializer_class = MemberSerializer

    def get_object(self):
        return Member.objects.get(username__iexact=self.kwargs['username'])
```

**Complex — wrong**
```python
from django.db import migrations, models
from django.db.models.functions import Lower
from rest_framework import generics, serializers


class Member(models.Model):
    username = models.CharField(max_length=150)

    class Meta:
        indexes = [models.Index(Lower('username'), name='member_username_lower')]


class Migration(migrations.Migration):
    atomic = False
    operations = [
        migrations.AddIndex('member', models.Index(Lower('username'), name='member_username_lower')),
    ]


class MemberSerializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ['id', 'username']


class MemberLookupView(generics.RetrieveAPIView):
    serializer_class = MemberSerializer

    def get_object(self):
        return Member.objects.get(username__iexact=self.kwargs['username'])
```
Why it fails: the expression index is created but never ANALYZEd, so `LOWER(username)` has no statistics; the planner uses default selectivity guesses and can pick a seq scan over the fresh index. Fix: append `RunSQL('ANALYZE member;')` after `AddIndex` so the expression gains real statistics.

### §9 — Pitfall: db_index=True on CharField/TextField creates TWO indexes
**Simple — right**
```python
from django.db import models


class Product(models.Model):
    sku = models.CharField(max_length=32, db_index=True)

    def by_prefix(self, prefix):
        return Product.objects.filter(sku__startswith=prefix)
```

**Simple — wrong** — violates: "dropping `*_like` silently breaks `__startswith`."
```python
from django.db import migrations


class Migration(migrations.Migration):
    operations = [
        migrations.RunSQL(
            'DROP INDEX product_sku_like;',
            reverse_sql='CREATE INDEX product_sku_like ON product (sku varchar_pattern_ops);',
        ),
    ]
```
Why it fails: `db_index=True` on a text column creates both the plain index and a `*_like` (`varchar_pattern_ops`) index; dropping the `*_like` one removes the only structure that serves `LIKE 'prefix%'`, so `__startswith` silently reverts to a seq scan. Fix: keep the `*_like` companion index, or manage the pattern-ops index explicitly instead of dropping it.

**Complex — right**
```python
from django.contrib.postgres.indexes import GinIndex
from django.db import models


class Document(models.Model):
    title = models.CharField(max_length=200, db_index=True)
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(fields=['body'], name='document_body_gin', fastupdate=False),
        ]

    def hot_writes_ok(self):
        return Document.objects.bulk_create([Document(title='t', body='b')])
```

**Complex — wrong**
```python
from django.contrib.postgres.indexes import GinIndex
from django.db import models


class Document(models.Model):
    title = models.CharField(max_length=200, db_index=True)
    body = models.TextField()

    class Meta:
        indexes = [
            GinIndex(fields=['title', 'body'], name='document_ti_bo_gin', include=['title', 'body']),
        ]

    def hot_writes_ok(self):
        return Document.objects.bulk_create([Document(title='t', body='b')])
```
Why it fails: two defects compound — the GIN carries no `fastupdate` consideration, so on a hot-write table its pending list grows and stalls the unlucky writer; and `include=['title', 'body']` names the index-key columns again as INCLUDE columns, which PostgreSQL rejects at `CREATE INDEX` (a column cannot be both a key column and an INCLUDE column), so the migration fails outright. Fix: drop the redundant INCLUDE, scope the GIN to the searched column with `fastupdate=False` to bound pending-list latency on the write path.
