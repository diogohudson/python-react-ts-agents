# djg-30yr examples — dba.md § Connections & pooling
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — CONN_MAX_AGE default 0; set bounded value

**Simple — right**
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 120,
        "CONN_HEALTH_CHECKS": True,
    }
}
```

**Simple — wrong** — violates: "Set a bounded value (60–300s), NOT None"
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": None,
    }
}
```
Why it fails: `None` means unlimited persistent connections that are never recycled, and without `CONN_HEALTH_CHECKS` a reused socket killed server-side surfaces as an `OperationalError` on the next request. Fix: set `CONN_MAX_AGE` to a bounded 60–300s and add `CONN_HEALTH_CHECKS=True`.

**Complex — right**
```python
import os

def _int_env(name, default):
    return int(os.environ.get(name, default))

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "USER": os.environ["DB_USER"],
        "PASSWORD": os.environ["DB_PASSWORD"],
        "CONN_MAX_AGE": _int_env("DB_CONN_MAX_AGE", 300),
        "CONN_HEALTH_CHECKS": True,
    }
}
```

**Complex — wrong**
```python
import os

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "USER": os.environ["DB_USER"],
        "PASSWORD": os.environ["DB_PASSWORD"],
        "CONN_MAX_AGE": None,
        "CONN_HEALTH_CHECKS": True,
    }
}
```
Why it fails: `None` keeps connections open forever, so every gunicorn worker permanently pins one backend; capacity math over a fleet blows past `max_connections` and new workers get `FATAL: too many connections`. Fix: read a bounded integer (300s) from env instead of `None`.

### §2 — Capacity math is mandatory: workers × threads

**Simple — right**
```python
# workers=4, threads=2, databases=1 → 8 persistent backends ≤ max_connections headroom
WEB_WORKERS = 4
WEB_THREADS = 2
DATABASE_ALIASES = 1
MAX_PERSISTENT_CONNECTIONS = WEB_WORKERS * WEB_THREADS * DATABASE_ALIASES
assert MAX_PERSISTENT_CONNECTIONS <= 90, "leave headroom under max_connections=100"
```

**Simple — wrong** — violates: "workers × threads × databases ≤ max_connections headroom"
```python
WEB_WORKERS = 32
WEB_THREADS = 8
DATABASE_ALIASES = 2
MAX_PERSISTENT_CONNECTIONS = WEB_WORKERS * WEB_THREADS * DATABASE_ALIASES  # 512
```
Why it fails: 512 persistent backends far exceeds a typical `max_connections=100`, so workers exhaust the pool and every excess connection is rejected with `FATAL: sorry, too many clients already`. Fix: size `workers × threads × databases` under the `max_connections` headroom or front the DB with a pooler.

**Complex — right**
```python
import os

def db_capacity_budget(max_connections, reserved_superuser, replicas):
    per_node_workers = int(os.environ.get("GUNICORN_WORKERS", 4))
    per_node_threads = int(os.environ.get("GUNICORN_THREADS", 2))
    node_count = int(os.environ.get("WEB_NODE_COUNT", 3))
    celery_workers = int(os.environ.get("CELERY_CONCURRENCY", 8))
    aliases = 1 + replicas
    web = per_node_workers * per_node_threads * node_count * aliases
    total = web + celery_workers
    headroom = max_connections - reserved_superuser
    if total > headroom:
        raise RuntimeError(f"need {total} backends, headroom is {headroom}")
    return total

db_capacity_budget(max_connections=100, reserved_superuser=3, replicas=1)
```

**Complex — wrong**
```python
import os

def db_capacity_budget(max_connections, reserved_superuser, replicas):
    per_node_workers = int(os.environ.get("GUNICORN_WORKERS", 4))
    per_node_threads = int(os.environ.get("GUNICORN_THREADS", 2))
    node_count = int(os.environ.get("WEB_NODE_COUNT", 3))
    return per_node_workers * per_node_threads * node_count

db_capacity_budget(max_connections=100, reserved_superuser=3, replicas=1)
```
Why it fails: the estimate ignores Celery workers and the read-replica alias, so the real backend count exceeds `max_connections` while the computed budget looks safe. Fix: include every consumer (web nodes, threads, replica aliases, Celery) and compare against `max_connections` minus reserved superuser slots.

### §3 — Django 5.1+ native pooling: OPTIONS={'pool':True}

**Simple — right**
```python  # Django 5.1+, psycopg 3 with psycopg[pool]
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "OPTIONS": {"pool": True},
    }
}
```

**Simple — wrong** — violates: "Do not stack CONN_MAX_AGE on top of an external pooler"
```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 300,
        "OPTIONS": {"pool": True},
    }
}
```
Why it fails: `CONN_MAX_AGE` keeps Django's own connection persistent while `pool` also manages lifecycle, so the two poolers fight — Django never returns the connection to the internal pool and the pool cannot recycle it. Fix: drop `CONN_MAX_AGE` (leave it 0) when using `OPTIONS={'pool': True}` or an external pooler.

**Complex — right**
```python  # Django 5.1+, psycopg[pool]
import os

_pool_opts = {
    "min_size": int(os.environ.get("DB_POOL_MIN", 2)),
    "max_size": int(os.environ.get("DB_POOL_MAX", 10)),
    "timeout": 10,
}

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "USER": os.environ["DB_USER"],
        "PASSWORD": os.environ["DB_PASSWORD"],
        "OPTIONS": {"pool": _pool_opts},
    }
}
```

**Complex — wrong**
```python  # psycopg2 backend — 'pool' silently ignored
import os

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql_psycopg2",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "USER": os.environ["DB_USER"],
        "PASSWORD": os.environ["DB_PASSWORD"],
        "OPTIONS": {"pool": {"min_size": 2, "max_size": 10}},
    }
}
```
Why it fails: native pooling requires psycopg 3; on the psycopg2 backend `OPTIONS={'pool': ...}` is silently ignored, so there is no pool and every request still opens a fresh connection. Fix: install `psycopg[pool]` and use the psycopg 3 `postgresql` engine, or configure an external pooler instead.

### §4 — Under ASGI, disable persistent connections

**Simple — right**
```python  # ASGI deployment
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 0,
    }
}
```

**Simple — wrong** — violates: "Under ASGI, disable persistent connections (CONN_MAX_AGE=0)"
```python  # ASGI deployment
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "CONN_MAX_AGE": 300,
    }
}
```
Why it fails: under ASGI, per-event-loop threads each cache their own persistent connection, so `CONN_MAX_AGE>0` leaks a connection per loop thread and the backend count climbs without bound. Fix: set `CONN_MAX_AGE=0` under ASGI and pool externally if persistence is needed.

**Complex — right**
```python  # settings/asgi_prod.py
import os

RUNNING_ASGI = os.environ.get("SERVER_INTERFACE", "wsgi") == "asgi"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "USER": os.environ["DB_USER"],
        "PASSWORD": os.environ["DB_PASSWORD"],
        "CONN_MAX_AGE": 0 if RUNNING_ASGI else 120,
        "CONN_HEALTH_CHECKS": not RUNNING_ASGI,
    }
}
```

**Complex — wrong**
```python  # settings/asgi_prod.py
import os

RUNNING_ASGI = os.environ.get("SERVER_INTERFACE", "wsgi") == "asgi"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "HOST": os.environ["DB_HOST"],
        "USER": os.environ["DB_USER"],
        "PASSWORD": os.environ["DB_PASSWORD"],
        "CONN_MAX_AGE": 120,
    }
}
```
Why it fails: the flag is read but never applied to `CONN_MAX_AGE`, so an ASGI process keeps 120s persistent connections that each event-loop thread pins independently and leaks. Fix: gate `CONN_MAX_AGE` to `0` whenever `RUNNING_ASGI` is true.

### §5 — PgBouncer transaction pooling requires DISABLE_SERVER_SIDE_CURSORS

**Simple — right**
```python  # behind PgBouncer transaction pooling
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "DISABLE_SERVER_SIDE_CURSORS": True,
    }
}
```

**Simple — wrong** — violates: "PgBouncer transaction pooling requires DISABLE_SERVER_SIDE_CURSORS=True"
```python  # behind PgBouncer transaction pooling
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "DISABLE_SERVER_SIDE_CURSORS": False,
    }
}
```
Why it fails: `.iterator()` opens a WITHOUT HOLD server-side cursor bound to one backend; transaction pooling routes the next fetch to a different backend where the cursor does not exist, raising `cursor "_django_curs_..." does not exist`. Fix: set `DISABLE_SERVER_SIDE_CURSORS=True` behind a transaction-pooling PgBouncer.

**Complex — right**
```python  # settings/prod.py + a streaming task
import os
from django.db import models


class Invoice(models.Model):
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    exported = models.BooleanField(default=False)


BEHIND_PGBOUNCER_TXN = os.environ.get("PGBOUNCER_MODE") == "transaction"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
        "DISABLE_SERVER_SIDE_CURSORS": BEHIND_PGBOUNCER_TXN,
    }
}


def export_invoices():
    for invoice in Invoice.objects.filter(exported=False).iterator():
        yield invoice.amount
```

**Complex — wrong**
```python  # settings/prod.py + a streaming task
import os
from django.db import models


class Invoice(models.Model):
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    exported = models.BooleanField(default=False)


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["DB_NAME"],
    }
}


def export_invoices():
    for invoice in Invoice.objects.filter(exported=False).iterator():
        yield invoice.amount
```
Why it fails: `DISABLE_SERVER_SIDE_CURSORS` defaults to `False`, so `.iterator()` here creates a server-side cursor that PgBouncer's transaction pooling strands on the wrong backend at the next fetch, breaking the export mid-stream. Fix: set `DISABLE_SERVER_SIDE_CURSORS=True` when running behind a transaction pooler.

### §6 — Under transaction pooling, ban SET (non-LOCAL), session advisory locks

**Simple — right**
```python  # transaction pooling: transaction-scoped advisory lock
from django.db import connection, transaction

with transaction.atomic():
    with connection.cursor() as cur:
        cur.execute("SELECT pg_advisory_xact_lock(%s)", [42])
```

**Simple — wrong** — violates: "ban ... session advisory locks (pg_advisory_lock — use pg_advisory_xact_lock)"
```python  # transaction pooling
from django.db import connection

with connection.cursor() as cur:
    cur.execute("SELECT pg_advisory_lock(%s)", [42])
```
Why it fails: `pg_advisory_lock` takes a session-scoped lock; under transaction pooling the very next statement runs on a different backend, so the lock is never released and the unlock never reaches the holding backend. Fix: use `pg_advisory_xact_lock` inside `transaction.atomic()`.

**Complex — right**
```python  # a Celery task that serializes a critical section
from django.db import connection, transaction

NIGHTLY_ROLLUP_LOCK = 918273


def run_nightly_rollup():
    with transaction.atomic():
        with connection.cursor() as cur:
            cur.execute("SELECT pg_try_advisory_xact_lock(%s)", [NIGHTLY_ROLLUP_LOCK])
            got_lock = cur.fetchone()[0]
        if not got_lock:
            return "already running"
        _do_rollup_work()
    return "done"


def _do_rollup_work():
    pass
```

**Complex — wrong**
```python  # a Celery task that serializes a critical section
from django.db import connection

NIGHTLY_ROLLUP_LOCK = 918273


def run_nightly_rollup():
    with connection.cursor() as cur:
        cur.execute("SELECT pg_try_advisory_lock(%s)", [NIGHTLY_ROLLUP_LOCK])
        got_lock = cur.fetchone()[0]
    if not got_lock:
        return "already running"
    _do_rollup_work()
    with connection.cursor() as cur:
        cur.execute("SELECT pg_advisory_unlock(%s)", [NIGHTLY_ROLLUP_LOCK])
    return "done"


def _do_rollup_work():
    pass
```
Why it fails: the session-scoped `pg_advisory_lock`/`pg_advisory_unlock` pair assumes both statements hit the same backend, but under transaction pooling each `connection.cursor()` block can land on a different pooled connection, so the unlock misses the holder and the lock leaks until that backend recycles. Fix: switch to `pg_try_advisory_xact_lock` inside a single `transaction.atomic()` block.

### §7 — Celery/long-running workers must call close_old_connections()

**Simple — right**
```python
from celery import shared_task
from django.db import close_old_connections


@shared_task
def send_digest(user_id):
    close_old_connections()
    try:
        _build_and_send(user_id)
    finally:
        close_old_connections()


def _build_and_send(user_id):
    pass
```

**Simple — wrong** — violates: "Celery/long-running workers must call django.db.close_old_connections() around task boundaries"
```python
from celery import shared_task


@shared_task
def send_digest(user_id):
    _build_and_send(user_id)


def _build_and_send(user_id):
    pass
```
Why it fails: a long-lived worker reuses a `CONN_MAX_AGE` connection across tasks; if the backend closed it while the worker idled, the next query raises `OperationalError: server closed the connection unexpectedly`. Fix: call `close_old_connections()` at the start and end of the task.

**Complex — right**
```python
from celery import Celery
from celery.signals import task_prerun, task_postrun
from django.db import close_old_connections

app = Celery("worker")


@task_prerun.connect
def _close_stale_before(**kwargs):
    close_old_connections()


@task_postrun.connect
def _close_stale_after(**kwargs):
    close_old_connections()
```

**Complex — wrong**
```python
from celery import Celery
from celery.signals import worker_process_init
from django.db import close_old_connections

app = Celery("worker")


@worker_process_init.connect
def _close_once_at_boot(**kwargs):
    close_old_connections()
```
Why it fails: `worker_process_init` fires once when the child process forks, not per task, so connections that go stale between tasks are never recycled and the first query of a later task fails. Fix: hook `close_old_connections()` on `task_prerun`/`task_postrun` so it runs at every task boundary.

### §8 — ATOMIC_REQUESTS=True pins a backend per request

**Simple — right**
```python  # high-throughput service under transaction pooling
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "ATOMIC_REQUESTS": False,
    }
}
```

**Simple — wrong** — violates: "ATOMIC_REQUESTS=True pins a backend per request under transaction pooling — keep transactions short"
```python  # high-throughput service under transaction pooling
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "ATOMIC_REQUESTS": True,
    }
}
```
Why it fails: `ATOMIC_REQUESTS=True` wraps the whole view — including slow template rendering and external HTTP calls — in one transaction, pinning a pooled backend for the entire request and starving the pool under load. Fix: set `ATOMIC_REQUESTS=False` and wrap only the write-critical sections in explicit `transaction.atomic()`.

**Complex — right**
```python
from django.db import models, transaction
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView


class Order(models.Model):
    total = models.DecimalField(max_digits=12, decimal_places=2)
    paid = models.BooleanField(default=False)


class OrderSerializer(serializers.ModelSerializer):
    class Meta:
        model = Order
        fields = ["id", "total", "paid"]


class CheckoutView(APIView):
    def post(self, request):
        payload = _call_payment_gateway(request.data)
        with transaction.atomic():
            order = Order.objects.create(total=payload["total"], paid=True)
        return Response(OrderSerializer(order).data)


def _call_payment_gateway(data):
    return {"total": data["total"]}
```

**Complex — wrong**
```python
from django.db import models, transaction
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView


class Order(models.Model):
    total = models.DecimalField(max_digits=12, decimal_places=2)
    paid = models.BooleanField(default=False)


class OrderSerializer(serializers.ModelSerializer):
    class Meta:
        model = Order
        fields = ["id", "total", "paid"]


class CheckoutView(APIView):
    def post(self, request):
        with transaction.atomic():
            payload = _call_payment_gateway(request.data)
            order = Order.objects.create(total=payload["total"], paid=True)
        return Response(OrderSerializer(order).data)


def _call_payment_gateway(data):
    return {"total": data["total"]}
```
Why it fails: the network call to the payment gateway runs inside `transaction.atomic()`, holding the pinned backend open for the full external round-trip; under transaction pooling that starves the pool exactly like `ATOMIC_REQUESTS=True`. Fix: do the external call outside the transaction and keep the `atomic()` block down to the DB write.

### §9 — If .iterator() used under a pooler in transaction mode, wrap in atomic()

**Simple — right**
```python  # transaction-pooled DB
from django.db import models, transaction


class Event(models.Model):
    name = models.CharField(max_length=200)


with transaction.atomic():
    for event in Event.objects.all().iterator(chunk_size=2000):
        _process(event)


def _process(event):
    pass
```

**Simple — wrong** — violates: "If .iterator() is used under a pooler in transaction mode, wrap in transaction.atomic() or route through a direct-connection alias"
```python  # transaction-pooled DB
from django.db import models


class Event(models.Model):
    name = models.CharField(max_length=200)


for event in Event.objects.all().iterator(chunk_size=2000):
    _process(event)


def _process(event):
    pass
```
Why it fails: the bare `.iterator()` opens a server-side cursor with no surrounding transaction, so PgBouncer routes each successive fetch to a different pooled backend and the cursor vanishes. Fix: wrap the loop in `transaction.atomic()` or route it through a direct-connection alias.

**Complex — right**
```python  # settings define a direct alias bypassing the pooler
from django.db import models, transaction


class Ledger(models.Model):
    amount = models.DecimalField(max_digits=14, decimal_places=2)
    reconciled = models.BooleanField(default=False)


def reconcile_ledger():
    with transaction.atomic(using="direct"):
        qs = Ledger.objects.using("direct").filter(reconciled=False)
        for row in qs.iterator(chunk_size=5000):
            _reconcile(row)


def _reconcile(row):
    pass
```

**Complex — wrong**
```python  # settings define a direct alias bypassing the pooler
from django.db import models


class Ledger(models.Model):
    amount = models.DecimalField(max_digits=14, decimal_places=2)
    reconciled = models.BooleanField(default=False)


def reconcile_ledger():
    qs = Ledger.objects.using("pooled").filter(reconciled=False)
    for row in qs.iterator(chunk_size=5000):
        _reconcile(row)


def _reconcile(row):
    pass
```
Why it fails: the stream runs on the `pooled` (transaction-mode) alias with no `atomic()`, so the server-side cursor's next fetch lands on a backend that never opened it and the reconcile job dies partway through. Fix: run the iterator on the `direct` alias or wrap it in `transaction.atomic()`.

### §10 — Per-query statement_timeout overrides must use SET LOCAL

**Simple — right**
```python
from django.db import connection, transaction

with transaction.atomic():
    with connection.cursor() as cur:
        cur.execute("SET LOCAL statement_timeout = '5s'")
        cur.execute("SELECT count(*) FROM big_report")
```

**Simple — wrong** — violates: "a bare SET on a pooled/persistent connection leaks to subsequent requests"
```python
from django.db import connection

with connection.cursor() as cur:
    cur.execute("SET statement_timeout = '5s'")
    cur.execute("SELECT count(*) FROM big_report")
```
Why it fails: a bare `SET` is connection-scoped; on a persistent or pooled connection the 5s timeout survives past this request and silently applies to every later query reusing that backend. Fix: use `SET LOCAL` inside `transaction.atomic()` so the override is rolled back at commit.

**Complex — right**
```python
from contextlib import contextmanager
from django.db import connection, transaction


@contextmanager
def statement_timeout(seconds):
    with transaction.atomic():
        with connection.cursor() as cur:
            cur.execute("SET LOCAL statement_timeout = %s", [f"{seconds}s"])
        yield


def generate_heavy_export():
    with statement_timeout(45):
        with connection.cursor() as cur:
            cur.execute("SELECT * FROM warehouse_fact WHERE close_date >= %s", ["2026-01-01"])
            return cur.fetchall()
```

**Complex — wrong**
```python
from contextlib import contextmanager
from django.db import connection


@contextmanager
def statement_timeout(seconds):
    with connection.cursor() as cur:
        cur.execute("SET statement_timeout = %s", [f"{seconds}s"])
    yield
    with connection.cursor() as cur:
        cur.execute("SET statement_timeout = 0")


def generate_heavy_export():
    with statement_timeout(45):
        with connection.cursor() as cur:
            cur.execute("SELECT * FROM warehouse_fact WHERE close_date >= %s", ["2026-01-01"])
            return cur.fetchall()
```
Why it fails: the "reset" arm uses a bare `SET ... = 0` on exit, but if the export raises, the reset never runs and the 45s timeout leaks onto the next request that reuses the pooled backend; the manual reset also cannot restore a non-default prior value. Fix: use `SET LOCAL` inside `transaction.atomic()` so the setting is scoped to the transaction and auto-reverts.
