# djg-30yr examples — architecture.md § Multitenancy
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Three options with hard criteria: shared schema

**Simple — right**
```python
from django.db import models


class Tenant(models.Model):
    name = models.CharField(max_length=200)
    subdomain = models.CharField(max_length=63, unique=True)


class Invoice(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="invoices")
    amount_cents = models.PositiveIntegerField()

    class Meta:
        indexes = [models.Index(fields=["tenant"])]
```

**Simple — wrong** — violates: "Different schema shapes per tenant force (2) or (3)"
```python
from django.db import models


class Invoice(models.Model):
    tenant = models.ForeignKey("Tenant", on_delete=models.CASCADE)
    amount_cents = models.PositiveIntegerField()
    extra = models.JSONField(default=dict)
```
Why it fails: bolting a per-tenant `extra` JSON blob onto a shared-schema table to fake divergent shapes hides real schema variance the shared model cannot express; the criterion says divergent shapes force schema-per-tenant or database-per-tenant. Fix: if tenants genuinely need different columns, choose option (2)/(3), not a catch-all JSON field on one shared table.

**Complex — right**
```python
from django.conf import settings
from django.db import models


class Tenant(models.Model):
    name = models.CharField(max_length=200)
    subdomain = models.CharField(max_length=63, unique=True)
    plan = models.CharField(max_length=32)


class Workspace(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="workspaces")
    slug = models.SlugField()

    class Meta:
        indexes = [models.Index(fields=["tenant"])]
        constraints = [
            models.UniqueConstraint(fields=["tenant", "slug"], name="uniq_workspace_slug_per_tenant"),
        ]


def choose_multitenancy_strategy(tenant_count: int, uniform_schema: bool, regulated: bool) -> str:
    if regulated:
        return "database-per-tenant"
    if not uniform_schema or tenant_count < 200:
        return "schema-per-tenant"
    return "shared-schema"
```

**Complex — wrong**
```python
from django.db import models


class Tenant(models.Model):
    name = models.CharField(max_length=200)


class Workspace(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="workspaces")
    slug = models.SlugField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["slug"], name="uniq_workspace_slug"),
        ]


def choose_multitenancy_strategy(tenant_count: int) -> str:
    return "database-per-tenant"
```
Why it fails: the strategy picker ignores the hard criteria (uniform schema, tenant count, regulatory isolation) and defaults every deployment to database-per-tenant, the most expensive option; separately the global unique slug is a cross-tenant collision bug. Fix: gate the strategy on the documented criteria and scope the unique constraint to `["tenant", "slug"]`.

### §2 — Shared-schema discipline: every tenant-owned table

**Simple — right**
```python
from django.db import models


class TenantQuerySet(models.QuerySet):
    def for_tenant(self, tenant):
        return self.filter(tenant=tenant)


class Document(models.Model):
    tenant = models.ForeignKey("tenants.Tenant", on_delete=models.CASCADE, related_name="documents")
    title = models.CharField(max_length=200)

    objects = TenantQuerySet.as_manager()

    class Meta:
        indexes = [models.Index(fields=["tenant"])]
        constraints = [
            models.UniqueConstraint(fields=["tenant", "title"], name="uniq_document_title_per_tenant"),
        ]
```

**Simple — wrong** — violates: "never ad-hoc `.filter(tenant=...)` per view — one forgotten filter equals a data breach"
```python
from django.http import JsonResponse


def list_documents(request):
    from myapp.models import Document

    docs = Document.objects.all()
    return JsonResponse({"ids": list(docs.values_list("id", flat=True))})
```
Why it fails: this view queries all documents with no tenant scope at all — every tenant sees every other tenant's rows, a data breach. Fix: route all reads through one chokepoint, e.g. `Document.objects.for_tenant(request.tenant)`.

**Complex — right**
```python
from django.db import models


class TenantScopedQuerySet(models.QuerySet):
    def for_tenant(self, tenant):
        return self.filter(tenant=tenant)


class Report(models.Model):
    tenant = models.ForeignKey("tenants.Tenant", on_delete=models.CASCADE, related_name="reports")
    external_key = models.CharField(max_length=64)
    body = models.TextField()

    objects = TenantScopedQuerySet.as_manager()

    class Meta:
        indexes = [models.Index(fields=["tenant"])]
        constraints = [
            models.UniqueConstraint(fields=["tenant", "external_key"], name="uniq_report_key_per_tenant"),
        ]


def report_list(*, tenant):
    return Report.objects.for_tenant(tenant).order_by("-id")
```

**Complex — wrong**
```python
from django.db import models


class Report(models.Model):
    tenant = models.ForeignKey("tenants.Tenant", on_delete=models.CASCADE, related_name="reports")
    external_key = models.CharField(max_length=64)
    body = models.TextField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["external_key"], name="uniq_report_external_key"),
        ]


def report_list(*, tenant):
    return Report.objects.filter(tenant=tenant).order_by("-id")
```
Why it fails: two defects — the unique constraint is global on a tenant-scoped value (tenant B cannot reuse tenant A's `external_key`, a cross-tenant collision), and the selector re-implements the tenant filter ad hoc instead of one chokepoint, inviting a future call site that forgets it. Fix: scope the constraint to `["tenant", "external_key"]` and filter through a single `for_tenant` manager method.

### §3 — Defense in depth: PostgreSQL Row-Level Security

**Simple — right**
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("catalog", "0001_initial")]

    operations = [
        migrations.RunSQL(
            sql=[
                "ALTER TABLE catalog_item ENABLE ROW LEVEL SECURITY;",
                "CREATE POLICY item_tenant_isolation ON catalog_item "
                "USING (tenant_id = current_setting('app.tenant_id')::int);",
            ],
            reverse_sql=[
                "DROP POLICY IF EXISTS item_tenant_isolation ON catalog_item;",
                "ALTER TABLE catalog_item DISABLE ROW LEVEL SECURITY;",
            ],
        ),
    ]
```

**Simple — wrong** — violates: "the app connecting as a non-`BYPASSRLS` role, so an ORM-layer miss cannot leak rows"
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("catalog", "0001_initial")]

    operations = [
        migrations.RunSQL(
            sql="ALTER ROLE app_user WITH BYPASSRLS;",
            reverse_sql="ALTER ROLE app_user WITH NOBYPASSRLS;",
        ),
    ]
```
Why it fails: granting the application role `BYPASSRLS` makes every RLS policy inert for that connection, so the defense-in-depth layer that should catch an ORM-layer miss does nothing. Fix: the app connects as a `NOBYPASSRLS` role and sets `app.tenant_id` per request.

**Complex — right**
```python
from django.db import connection, migrations


def _set_tenant(tenant_id):
    with connection.cursor() as cursor:
        cursor.execute("SELECT set_config('app.tenant_id', %s, false);", [str(tenant_id)])


class Migration(migrations.Migration):
    dependencies = [("orders", "0007_order")]

    operations = [
        migrations.RunSQL(
            sql=[
                "ALTER TABLE orders_order ENABLE ROW LEVEL SECURITY;",
                "ALTER TABLE orders_order FORCE ROW LEVEL SECURITY;",
                "CREATE POLICY order_tenant_isolation ON orders_order "
                "USING (tenant_id = current_setting('app.tenant_id')::int) "
                "WITH CHECK (tenant_id = current_setting('app.tenant_id')::int);",
            ],
            reverse_sql=[
                "DROP POLICY IF EXISTS order_tenant_isolation ON orders_order;",
                "ALTER TABLE orders_order NO FORCE ROW LEVEL SECURITY;",
                "ALTER TABLE orders_order DISABLE ROW LEVEL SECURITY;",
            ],
        ),
    ]
```

**Complex — wrong**
```python
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("orders", "0007_order")]

    operations = [
        migrations.RunSQL(
            sql=[
                "ALTER TABLE orders_order ENABLE ROW LEVEL SECURITY;",
                "CREATE POLICY order_tenant_isolation ON orders_order "
                "USING (tenant_id = current_setting('app.tenant_id')::int);",
                "ALTER ROLE app_service WITH BYPASSRLS;",
            ],
            reverse_sql="DROP POLICY IF EXISTS order_tenant_isolation ON orders_order;",
        ),
    ]
```
Why it fails: the policy is created correctly but the same migration grants the connecting role `BYPASSRLS`, so the table owner/app role skips the policy entirely and the ORM is once again the only barrier. Fix: drop the `BYPASSRLS` grant; connect the app as a `NOBYPASSRLS` role and use `FORCE ROW LEVEL SECURITY` so even the table owner is subject to the policy.

### §4 — Schema-per-tenant scaling limits: migrations run once

**Simple — right**
```bash
# schema-per-tenant deploys migrate every schema; measure the total, not one run
./manage.py migrate_schemas --executor=parallel
echo "tenant schemas to migrate: $(psql -tAc "SELECT count(*) FROM public.tenants_client")"
```

**Simple — wrong** — violates: "migrations run once PER schema (500 tenants = 500 migrate runs; 45+ minute deploys reported)"
```bash
# treats a schema-per-tenant migration as a single O(1) step in the deploy budget
./manage.py migrate --schema=one_tenant && echo "migration done in seconds, ship it"
```
Why it fails: migrating one schema tells nothing about deploy cost when the operation repeats once per schema; at hundreds of tenants the real deploy runs for tens of minutes. Fix: budget the deploy as (per-schema migration time × schema count) and run the shared migration across all schemas.

**Complex — right**
```python
from django.core.management.base import BaseCommand
from django.db import connection


class Command(BaseCommand):
    help = "Report schema-per-tenant migration fan-out before a deploy"

    def handle(self, *args, **options):
        with connection.cursor() as cursor:
            cursor.execute("SELECT count(*) FROM public.tenants_client")
            schema_count = cursor.fetchone()[0]
            cursor.execute(
                "SELECT count(*) FROM pg_catalog.pg_namespace "
                "WHERE nspname NOT LIKE 'pg_%' AND nspname <> 'information_schema'"
            )
            namespace_count = cursor.fetchone()[0]
        seconds_per_schema = 6
        self.stdout.write(
            f"schemas={schema_count} namespaces={namespace_count} "
            f"estimated_migrate_seconds={schema_count * seconds_per_schema}"
        )
```

**Complex — wrong**
```python
from django.core.management.base import BaseCommand
from django.db import connection


class Command(BaseCommand):
    help = "Estimate migration time"

    def handle(self, *args, **options):
        with connection.cursor() as cursor:
            cursor.execute("SELECT count(*) FROM public.tenants_client")
            schema_count = cursor.fetchone()[0]
        self.stdout.write(f"schemas={schema_count} estimated_migrate_seconds=6")
```
Why it fails: it reports a flat 6-second estimate regardless of schema count, ignoring that each migration runs once per schema; the deploy window is off by the schema-count multiplier and `pg_catalog` bloat that degrades planning at thousands of schemas is never surfaced. Fix: multiply per-schema time by schema count and monitor `pg_namespace` growth.

### §5 — Tenant resolution once per request; services

**Simple — right**
```python
def report_create(*, tenant, title: str):
    from myapp.models import Report

    return Report.objects.create(tenant=tenant, title=title)
```

**Simple — wrong** — violates: "services and selectors take the tenant explicitly as an argument"
```python
from threading import local

_state = local()


def report_create(*, title: str):
    from myapp.models import Report

    return Report.objects.create(tenant=_state.current_tenant, title=title)
```
Why it fails: the service reaches into thread-local global state for the tenant instead of taking it as an argument, so the tenant dependency is invisible at the call site and breaks in Celery workers that never set `_state.current_tenant`. Fix: pass `tenant` explicitly into the service.

**Complex — right**
```python
from django.core.cache import cache


class TenantMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        from myapp.models import Tenant

        subdomain = request.get_host().split(".")[0]
        request.tenant = Tenant.objects.get(subdomain=subdomain)
        return self.get_response(request)


def dashboard_summary(*, tenant):
    key = f"dashboard:v3:tenant:{tenant.id}"
    cached = cache.get(key)
    if cached is not None:
        return cached
    from myapp.models import Report

    value = {"reports": Report.objects.filter(tenant=tenant).count()}
    cache.set(key, value, timeout=300)
    return value


def enqueue_dashboard_refresh(tenant):
    from myapp.tasks import refresh_dashboard

    refresh_dashboard.delay(tenant_id=tenant.id)
```

**Complex — wrong**
```python
from django.core.cache import cache


class TenantMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        from myapp.models import Tenant

        subdomain = request.get_host().split(".")[0]
        request.tenant = Tenant.objects.get(subdomain=subdomain)
        return self.get_response(request)


def dashboard_summary(*, tenant):
    key = "dashboard:v3"
    cached = cache.get(key)
    if cached is not None:
        return cached
    from myapp.models import Report

    value = {"reports": Report.objects.filter(tenant=tenant).count()}
    cache.set(key, value, timeout=300)
    return value


def enqueue_dashboard_refresh(tenant):
    from myapp.tasks import refresh_dashboard

    refresh_dashboard.delay()
```
Why it fails: the cache key omits the tenant id, so the first tenant's summary is served to every other tenant (an off-ORM cross-tenant leak), and the task is enqueued without the tenant identifier, so the worker cannot scope its own reads. Fix: embed `tenant.id` in the cache key and pass `tenant_id` into the task.

### §6 — django-tenants + Celery: worker must re-activate

**Simple — right**
```python
from celery import shared_task


@shared_task
def rebuild_search_index(tenant_schema_name: str):
    from django_tenants.utils import schema_context
    from myapp.models import Document

    with schema_context(tenant_schema_name):
        return Document.objects.count()
```

**Simple — wrong** — violates: "every task must re-activate the tenant schema from an explicit argument"
```python
from celery import shared_task


@shared_task
def rebuild_search_index():
    from myapp.models import Document

    return Document.objects.count()
```
Why it fails: the worker does not inherit the request's `search_path`, so with no schema re-activation the query runs against whatever schema the worker connection last held (public or another tenant), reading the wrong tenant's rows. Fix: pass `tenant_schema_name` and wrap the body in `schema_context(tenant_schema_name)`.

**Complex — right**
```python
from celery import shared_task
from django.db import transaction


@shared_task(bind=True, max_retries=3)
def export_tenant_invoices(self, tenant_schema_name: str, since_id: int):
    from django_tenants.utils import schema_context
    from myapp.models import Invoice

    with schema_context(tenant_schema_name):
        batch = list(Invoice.objects.filter(id__gt=since_id).order_by("id")[:500])
        return [inv.id for inv in batch]


def schedule_export(tenant):
    def _enqueue():
        export_tenant_invoices.delay(
            tenant_schema_name=tenant.schema_name,
            since_id=0,
        )

    transaction.on_commit(_enqueue)
```

**Complex — wrong**
```python
from celery import shared_task
from django.db import transaction


@shared_task(bind=True, max_retries=3)
def export_tenant_invoices(self, since_id: int):
    from myapp.models import Invoice

    batch = list(Invoice.objects.filter(id__gt=since_id).order_by("id")[:500])
    return [inv.id for inv in batch]


def schedule_export(tenant):
    def _enqueue():
        export_tenant_invoices.delay(since_id=0)

    transaction.on_commit(_enqueue)
```
Why it fails: the enqueue correctly defers with `on_commit`, but neither the task signature nor its body carries or activates the tenant schema, so the worker exports whatever schema its pooled connection currently points at rather than the intended tenant. Fix: pass `tenant_schema_name` and run the query inside `schema_context(tenant_schema_name)`.
