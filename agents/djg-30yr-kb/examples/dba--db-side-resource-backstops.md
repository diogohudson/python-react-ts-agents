# djg-30yr examples — dba.md § DB-side resource backstops
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — App-role statement_timeout: every app connection role MUST have one

**Simple — right**
```sql
ALTER ROLE app_user SET statement_timeout = '30s';
```

**Simple — wrong** — violates: "Every app connection role MUST have a `statement_timeout`; PG default is 0 (disabled)."
```sql
CREATE ROLE app_user LOGIN PASSWORD 'x';
```
Why it fails: PG default `statement_timeout` is 0, so a single pathological query runs unbounded, pins a backend, and starves the connection pool. Fix: `ALTER ROLE app_user SET statement_timeout = '30s';`.

**Complex — right**
```python  # api/app/settings/base.py
DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.postgresql',
        'NAME': 'app',
        'USER': 'app_user',
        'HOST': 'db.internal',
        'CONN_MAX_AGE': 120,
        'CONN_HEALTH_CHECKS': True,
        'OPTIONS': {'options': '-c statement_timeout=30s'},
    },
    'worker': {
        'ENGINE': 'django.db.backends.postgresql',
        'NAME': 'app',
        'USER': 'worker_user',
        'HOST': 'db.internal',
        'CONN_MAX_AGE': 0,
        'OPTIONS': {'options': '-c statement_timeout=30min'},
    },
}
```

**Complex — wrong**
```python  # api/app/settings/base.py
DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.postgresql',
        'NAME': 'app',
        'USER': 'app_user',
        'HOST': 'db.internal',
        'CONN_MAX_AGE': 120,
        'CONN_HEALTH_CHECKS': True,
        'OPTIONS': {'options': '-c statement_timeout=30s'},
    },
}
# Celery workers import the same settings module — no separate alias/role
```
Why it fails: the OPTIONS-based timeout applies to every consumer of that settings module, so Celery workers reusing `default` inherit the 30s web limit and get long legitimate tasks killed. Fix: give workers their own DATABASES alias/role with a higher limit.

### §2 — DDL/migration sessions need the OPPOSITE timeout profile

**Simple — right**
```sql
-- migration/DDL session
SET statement_timeout = '0';
SET lock_timeout = '5s';
```

**Simple — wrong** — violates: "Migration/DDL sessions: HIGH or disabled `statement_timeout` … but a SHORT `lock_timeout` (e.g. '5s')"
```sql
-- migration/DDL session inheriting the web role's profile
SET statement_timeout = '30s';
-- no lock_timeout set
```
Why it fails: without a short `lock_timeout`, a DDL waiting on ACCESS EXCLUSIVE queues behind a long query and simultaneously blocks every new query on that table for the whole wait; the 30s `statement_timeout` also aborts legitimate multi-minute index builds. Fix: set `statement_timeout='0'` and `lock_timeout='5s'` on the migration role and retry with backoff.

**Complex — right**
```python  # api/orders/migrations/0042_add_orders_status_idx.py
from django.db import migrations
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [('orders', '0041_prev')]
    operations = [
        migrations.RunSQL(
            sql="SET lock_timeout = '5s';",
            reverse_sql=migrations.RunSQL.noop,
        ),
        AddIndexConcurrently(
            model_name='order',
            index=models.Index(fields=['status'], name='orders_status_idx'),
        ),
    ]
```

**Complex — wrong**
```python  # api/orders/migrations/0042_add_orders_status_idx.py
from django.db import migrations
from django.db import models


class Migration(migrations.Migration):
    dependencies = [('orders', '0041_prev')]
    operations = [
        migrations.AddIndex(
            model_name='order',
            index=models.Index(fields=['status'], name='orders_status_idx'),
        ),
    ]
```
Why it fails: a plain `AddIndex` takes SHARE and, with no `lock_timeout`, its lock request queues behind any long-running read and blocks all writes on `orders` for the entire wait. Fix: run the strong-lock migration with `SET lock_timeout` (short) plus `AddIndexConcurrently` under `atomic = False`.

### §3 — Server-side cursors vs connection poolers: iterator() under transaction pooling is suspect

**Simple — right**
```python
from django.db import transaction
from orders.models import Order

with transaction.atomic():
    for order in Order.objects.filter(status='open').iterator(chunk_size=2000):
        process(order)
```

**Simple — wrong** — violates: "every `QuerySet.iterator()` is suspect: the server-side cursor outlives its transaction and the next statement runs on a DIFFERENT pooled connection"
```python
from orders.models import Order

for order in Order.objects.filter(status='open').iterator(chunk_size=2000):
    process(order)
```
Why it fails: under transaction pooling the server-side cursor is bound to one backend, but each fetch is a new statement that PgBouncer may route to a different connection where the cursor does not exist, breaking mid-iteration. Fix: wrap the iterator in `transaction.atomic()` so the cursor and its fetches share one pinned backend.

**Complex — right**
```python  # api/reports/services.py
from django.db import transaction
from reports.models import Ledger


def export_ledger_rows(fiscal_year):
    builder = Ledger.objects.filter(fiscal_year=fiscal_year).order_by('id')
    with transaction.atomic():
        with transaction.atomic():
            from django.db import connection
            with connection.cursor() as cur:
                cur.execute("SET LOCAL statement_timeout = '10min'")
        for row in builder.iterator(chunk_size=5000):
            yield serialize(row)
```

**Complex — wrong**
```python  # api/app/settings/base.py + api/reports/services.py
DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.postgresql',
        'NAME': 'app',
        'DISABLE_SERVER_SIDE_CURSORS': True,
        'CONN_MAX_AGE': 300,
    },
}


def export_ledger_rows(fiscal_year):
    from reports.models import Ledger
    for row in Ledger.objects.filter(fiscal_year=fiscal_year).iterator(chunk_size=5000):
        yield serialize(row)
```
Why it fails: `DISABLE_SERVER_SIDE_CURSORS=True` silently converts `iterator()` into a client-side chunked fetch of the FULL result set into memory, removing the memory bound the cursor provided. Fix: keep server-side cursors and wrap iteration in `transaction.atomic()`, or route through a direct-connection alias.
