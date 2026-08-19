# djg-30yr examples — runbooks.md § psycopg3 & plan cache
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Django safe-by-default: ClientCursor + prepare_threshold=None

**Simple — right**

```python  # Django 4.2+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "USER": "app_user",
        "HOST": "db.internal",
        "OPTIONS": {},
    }
}
```

**Simple — wrong** — violates: "The trap re-enters through exactly three doors: (1) `OPTIONS: {\"server_side_binding\": True, \"prepare_threshold\": <int>}`"

```python  # Django 4.2+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "USER": "app_user",
        "HOST": "db.internal",
        "OPTIONS": {"server_side_binding": True, "prepare_threshold": 5},
    }
}
```

Why it fails: `prepare_threshold=5` re-enables named protocol statements, opening door (1) into the 5-execution generic-plan heuristic that stock `ClientCursor` had closed. Fix: leave `OPTIONS` free of `server_side_binding`/`prepare_threshold` so the client-binding default holds.

**Complex — right**

```python  # Django 4.2+
from django.db import connection


def audit_prepared_state():
    connection.ensure_connection()
    driver = connection.connection
    assert driver.prepare_threshold is None, "auto-prepare re-enabled"
    assert "ClientCursor" in type(driver.cursor()).__mro__[0].__name__
    return driver.prepare_threshold, type(driver.cursor())


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "reporting",
        "USER": "app_user",
        "HOST": "db.internal",
        "CONN_MAX_AGE": 60,
        "OPTIONS": {"connect_timeout": 3},
    }
}
```

**Complex — wrong**

```python  # Django 4.2+
import psycopg


def nightly_rollup_task(customer_id):
    conn = psycopg.connect("dbname=reporting user=app_user host=db.internal")
    with conn.cursor() as cur:
        for _ in range(50):
            cur.execute(
                "SELECT sum(amount) FROM ledger WHERE customer_id = %s",
                (customer_id,),
            )
    conn.close()


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "reporting",
        "USER": "app_user",
        "HOST": "db.internal",
        "OPTIONS": {},
    }
}
```

Why it fails: raw `psycopg.connect()` in the Celery task is door (2) — psycopg's default `prepare_threshold=5` auto-prepares the ledger query after 5 executions on that connection, bypassing the safe ORM config entirely. Fix: pass `prepare_threshold=None` to `psycopg.connect()` (or route the task through Django's connection).

### §2 — server_side_binding=True alone does NOT enable prepared statements

**Simple — right**

```python  # Django 4.2+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "OPTIONS": {"server_side_binding": True},
    }
}
```

**Simple — wrong** — violates: "Only `prepare_threshold=<int>` creates NAMED statements entering the 5-execution generic-plan heuristic."

```python  # Django 4.2+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "OPTIONS": {"server_side_binding": True, "prepare_threshold": 1},
    }
}
```

Why it fails: adding `prepare_threshold=1` creates named statements that flip to a generic plan almost immediately, whereas `server_side_binding` alone only switches to the extended protocol with unnamed statements planned fresh at Bind. Fix: drop `prepare_threshold` and keep `server_side_binding=True` if extended-protocol binding is the only goal.

**Complex — right**

```python  # Django 4.2+
from django.db import connection


def set_search_path(schema):
    with connection.cursor() as cursor:
        cursor.execute("SELECT set_config('search_path', %s, false)", [schema])


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "tenant_db",
        "OPTIONS": {"server_side_binding": True},
    }
}
```

**Complex — wrong**

```python  # Django 4.2+
from django.db import connection


def set_search_path(schema):
    with connection.cursor() as cursor:
        cursor.execute("SELECT set_config('search_path', %s, false)", [schema])


DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "tenant_db",
        "OPTIONS": {"server_side_binding": True, "prepare_threshold": 5},
    }
}
```

Why it fails: the multi-tenant `set_config` view runs the same statement per request; with `prepare_threshold=5` the tenant lookups become named statements subject to the generic-plan flip, an outcome `server_side_binding` alone never causes. Fix: remove `prepare_threshold` from `OPTIONS`.

### §3 — psycopg3 auto-prepare: prepared statements strictly PER SERVER SESSION

**Simple — right**

```python
import psycopg

with psycopg.connect("dbname=app", prepare_threshold=None) as conn:
    with conn.cursor() as cur:
        cur.execute("SELECT id FROM account WHERE email = %s", ("a@b.com",))
```

**Simple — wrong** — violates: "A query is server-PREPAREd after being executed more than threshold times on THAT connection"

```python
import psycopg

conn = psycopg.connect("dbname=app")
with conn.cursor() as cur:
    for i in range(20):
        cur.execute("SELECT id FROM account WHERE email = %s", (f"u{i}@b.com",))
```

Why it fails: psycopg's default `prepare_threshold=5` server-prepares the account lookup after 5 executions on this connection, so long-lived connections silently accumulate named statements and can flip to a generic plan. Fix: pass `prepare_threshold=None` (or `prepare=False` per execute) on raw psycopg connections.

**Complex — right**

```python
import psycopg
from psycopg.rows import dict_row


def stream_invoices(dsn, since):
    with psycopg.connect(dsn, prepare_threshold=None, row_factory=dict_row) as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT invoice_id, total FROM invoice WHERE created_at >= %s",
                (since,),
            )
            for row in cur:
                yield row
```

**Complex — wrong**

```python
import psycopg
from psycopg.rows import dict_row


def stream_invoices(dsn, since):
    conn = psycopg.connect(dsn, row_factory=dict_row)
    conn.prepared_max = 100
    with conn.cursor() as cur:
        for account in range(2000):
            cur.execute(
                "SELECT invoice_id, total FROM invoice WHERE account_id = %s AND created_at >= %s",
                (account, since),
            )
            list(cur)
    conn.close()
```

Why it fails: on this single long-lived worker connection the invoice query passes the default threshold of 5 and becomes a named statement; per-session accumulation up to `prepared_max=100` then subjects it to eviction and a possible generic-plan flip. Fix: open the connection with `prepare_threshold=None`.

### §4 — Generic-plan trap: 5-execution heuristic flips on 6th

**Simple — right**

```sql
PREPARE q(int) AS SELECT * FROM orders WHERE status = $1;
EXPLAIN (GENERIC_PLAN) SELECT * FROM orders WHERE status = $1;  -- PG16+
```

**Simple — wrong** — violates: "Flip happens ON THE 6TH EXECUTION, per session."

```sql
PREPARE q(int) AS SELECT * FROM orders WHERE status = $1;
EXPLAIN (ANALYZE) EXECUTE q(3);  -- run once, conclude the plan is stable
```

Why it fails: a single `EXECUTE` runs a custom plan; the generic plan only appears on the 6th execution, so a one-shot EXPLAIN never observes the flip and hides the regression on skewed values. Fix: EXECUTE the prepared statement 6 times and compare, or use `EXPLAIN (GENERIC_PLAN)` on PG16+.

**Complex — right**

```python  # Django 4.2+
from django.db import connection, transaction


def prove_plan_stability(status_value):
    with transaction.atomic():
        with connection.cursor() as cursor:
            cursor.execute("SET LOCAL plan_cache_mode = 'force_custom_plan'")
            cursor.execute(
                "SELECT count(*) FROM orders WHERE status = %s",
                [status_value],
            )
            return cursor.fetchone()[0]
```

**Complex — wrong**

```python  # Django 4.2+
from django.db import connection, transaction


def prove_plan_stability(status_value):
    with transaction.atomic():
        with connection.cursor() as cursor:
            cursor.execute("SET LOCAL plan_cache_mode = 'force_generic_plan'")
            cursor.execute(
                "SELECT count(*) FROM orders WHERE status = %s",
                [status_value],
            )
            return cursor.fetchone()[0]
```

Why it fails: `force_generic_plan` locks in the generic plan whose estimated cost can undercut the custom plan while its actual cost is 10–1,000× worse on skewed `status` distributions — the highest-risk value applied without per-statement EXPLAIN proof. Wrap the cursor in `transaction.atomic()` so the `SET LOCAL` runs inside a transaction block (PostgreSQL rejects it under autocommit). Fix: use `force_custom_plan` (or per-statement EXPLAIN proof) instead of forcing the generic plan.

### §5 — Diagnosing bimodal latency: use stddev/min/max; $N in plan = generic

**Simple — right**

```sql
SELECT queryid, calls, mean_exec_time, stddev_exec_time, min_exec_time, max_exec_time
FROM pg_stat_statements
ORDER BY stddev_exec_time / GREATEST(mean_exec_time, 0.001) DESC
LIMIT 20;
```

**Simple — wrong** — violates: "Average-based dashboards hide it" (bimodal latency)

```sql
SELECT queryid, calls, mean_exec_time
FROM pg_stat_statements
ORDER BY mean_exec_time DESC
LIMIT 20;
```

Why it fails: ordering by mean alone averages the fast custom-plan executions with the slow generic-plan ones, so a 100× regression on 2% of parameter values disappears — the bimodal fingerprint lives in `stddev_exec_time`/`max_exec_time`. Fix: rank by `stddev_exec_time / mean_exec_time` and inspect `max_exec_time`.

**Complex — right**

```sql
-- auto_explain enabled; a logged plan node with a literal value = custom plan
-- Postgres configuration (postgresql.conf):
--   shared_preload_libraries = 'auto_explain'
--   auto_explain.log_min_duration = '200ms'
--   auto_explain.log_analyze = on
SELECT queryid, calls, mean_exec_time, stddev_exec_time, min_exec_time, max_exec_time
FROM pg_stat_statements
WHERE calls > 500
ORDER BY stddev_exec_time / GREATEST(mean_exec_time, 0.001) DESC
LIMIT 20;
```

**Complex — wrong**

```sql
-- Reading pg_stat_statements query text and concluding "$1 means generic plan":
SELECT queryid, query, calls, mean_exec_time
FROM pg_stat_statements
WHERE query LIKE '%WHERE status = $1%'
ORDER BY calls DESC;
```

Why it fails: `pg_stat_statements` shows `$1` for every parameterized query under the extended protocol — that is normalization, not evidence of a generic plan; only `$N` appearing inside an EXPLAIN/auto_explain node's Filter/Index Cond indicates a generic plan. Fix: enable `auto_explain` and read `$N` in the logged plan nodes, not the `pg_stat_statements` query text.

### §6 — Fix menu in order: rewrite predicate; force_custom_plan role; prepare_threshold=None; force_generic last

**Simple — right**

```sql
ALTER ROLE app_user SET plan_cache_mode = force_custom_plan;
```

**Simple — wrong** — violates: "`force_generic_plan` only with per-statement proof, never globally."

```sql
ALTER ROLE app_user SET plan_cache_mode = force_generic_plan;
```

Why it fails: forcing the generic plan globally on the role locks the mis-estimated plan in for every statement, the exact failure the trap produces, and is listed last precisely because it needs per-statement EXPLAIN proof. Fix: set `plan_cache_mode = force_custom_plan` on the role as the zero-downtime kill switch.

**Complex — right**

```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("billing", "0042_ledger_status")]
    operations = [
        migrations.RunSQL(
            sql="CREATE INDEX CONCURRENTLY ledger_open_idx ON ledger (customer_id) WHERE status = 'open';",
            reverse_sql="DROP INDEX CONCURRENTLY IF EXISTS ledger_open_idx;",
        ),
    ]
    atomic = False
```

**Complex — wrong**

```python  # Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("billing", "0042_ledger_status")]
    operations = [
        migrations.RunSQL(
            sql="ALTER SYSTEM SET plan_cache_mode = 'force_generic_plan';",
            reverse_sql="ALTER SYSTEM RESET plan_cache_mode;",
        ),
    ]
```

Why it fails: the skewed `status='open'` predicate should be re-modeled with a partial index (menu step 1) so both plans work; instead the migration jumps to the last-resort `force_generic_plan` cluster-wide via `ALTER SYSTEM`, freezing the mis-estimate for every query on the server. Fix: add the partial index / extended statistics first, reserving `force_generic_plan` for per-statement proven cases.

### §7 — PgBouncer × psycopg3: default stance OFF unless full support matrix proven

**Simple — right**

```python
import psycopg

# Behind PgBouncer transaction pooling — prepared statements OFF:
conn = psycopg.connect("dbname=app host=pgbouncer port=6432", prepare_threshold=None)
```

**Simple — wrong** — violates: "Default stance: prepared statements OFF behind any transaction/statement-mode pooler unless the full support matrix is proven."

```python
import psycopg

conn = psycopg.connect("dbname=app host=pgbouncer port=6432", prepare_threshold=5)
```

Why it fails: with transaction pooling the client↔server mapping changes per transaction, so a `_pg3_0` prepared on one server session raises `InvalidSqlStatementName` when the client lands on a different server session. Fix: pass `prepare_threshold=None` behind any transaction/statement-mode pooler unless the full support matrix is proven.

**Complex — right**

```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "pgbouncer",
        "PORT": "6432",
        "CONN_MAX_AGE": 0,
        "DISABLE_SERVER_SIDE_CURSORS": True,
        "OPTIONS": {"prepare_threshold": None},
    }
}
```

**Complex — wrong**

```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "pgbouncer",
        "PORT": "6432",
        "OPTIONS": {"pool": True, "server_side_binding": True, "prepare_threshold": 5},
    }
}
```

Why it fails: this stacks Django's own `"pool": True` in front of PgBouncer transaction mode (two poolers) and enables prepared statements without proving psycopg 3.2 / PgBouncer 1.22+ / `max_prepared_statements>0` / libpq 17 — the combination the section marks REJECT. Fix: drop `"pool"`, set `prepare_threshold=None`, `CONN_MAX_AGE=0`, and `DISABLE_SERVER_SIDE_CURSORS=True`.

### §8 — Safe configuration matrix: four approved combinations; Django pool → PgBouncer transaction = REJECT

**Simple — right**

```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "postgres-primary",
        "CONN_MAX_AGE": 0,
        "OPTIONS": {"pool": {"min_size": 2, "max_size": 8}},
    }
}
```

**Simple — wrong** — violates: "**(D) Django pool → PgBouncer transaction mode: REJECT.**"

```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "pgbouncer",
        "PORT": "6432",
        "CONN_MAX_AGE": 0,
        "OPTIONS": {"pool": {"min_size": 2, "max_size": 8}},
    }
}
```

Why it fails: `HOST=pgbouncer` in transaction mode plus Django's `"pool"` stacks two pooling layers, combination (D), which the matrix rejects outright. Fix: point Django's own pool at Postgres directly (combination A), or drop `"pool"` and use PgBouncer alone.

**Complex — right**

```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "postgres-primary",
        "CONN_MAX_AGE": 0,
        "OPTIONS": {
            "pool": {"min_size": 2, "max_size": 8, "max_lifetime": 1800},
            "prepare_threshold": None,
        },
    }
}
```

**Complex — wrong**

```python  # Django 5.1+
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "HOST": "postgres-primary",
        "CONN_MAX_AGE": 300,
        "OPTIONS": {"pool": {"min_size": 2, "max_size": 8}},
    }
}
```

Why it fails: `"pool"` and `CONN_MAX_AGE != 0` are mutually exclusive — Django raises `ImproperlyConfigured: Pooling doesn't support persistent connections` at startup. Fix: set `CONN_MAX_AGE=0` whenever `"pool"` is configured.

### §9 — psycopg2→psycopg3 migration: exceptions break silently; APIs removed; semantics differ

**Simple — right**

```python
from django.db import IntegrityError


def create_account(email):
    from myapp.models import Account
    try:
        return Account.objects.create(email=email)
    except IntegrityError:
        return Account.objects.get(email=email)
```

**Simple — wrong** — violates: "`except psycopg2.errors.UniqueViolation` ... never fire under psycopg3."

```python
import psycopg2


def create_account(email):
    from myapp.models import Account
    try:
        return Account.objects.create(email=email)
    except psycopg2.errors.UniqueViolation:
        return Account.objects.get(email=email)
```

Why it fails: under the psycopg3 driver the raised exception is wrapped as `django.db.IntegrityError` / `psycopg.errors.*`, so the `psycopg2.errors.UniqueViolation` handler never matches and the duplicate propagates as a 500. Fix: catch `django.db.IntegrityError` (or `psycopg.errors.*`).

**Complex — right**

```python
from django.db import connection


def bulk_upsert_prices(rows):
    with connection.cursor() as cursor:
        cursor.executemany(
            "INSERT INTO price (sku, amount) VALUES (%s, %s) "
            "ON CONFLICT (sku) DO UPDATE SET amount = EXCLUDED.amount",
            rows,
        )
```

**Complex — wrong**

```python
import psycopg2.extras
from django.db import connection


def bulk_upsert_prices(rows):
    with connection.cursor().cursor as cursor:
        psycopg2.extras.execute_values(
            cursor,
            "INSERT INTO price (sku, amount) VALUES %s "
            "ON CONFLICT (sku) DO UPDATE SET amount = EXCLUDED.amount",
            rows,
        )
```

Why it fails: `psycopg2.extras.execute_values` does not exist in the psycopg3 driver, so this upsert path raises `AttributeError`/`ImportError` once the connection is psycopg3 — a removed API the migration must rewrite. Fix: replace `execute_values` with `cursor.executemany()` (psycopg 3.1+).

### §10 — Reviewer checklist and canary plan: evidence required not assertions; compare stddev not just mean

**Simple — right**

```sql
-- Cutover snapshot: capture per-queryid mean AND stddev BEFORE rollout
SELECT queryid, calls, mean_exec_time, stddev_exec_time, max_exec_time
FROM pg_stat_statements;
SELECT pg_stat_statements_reset();
```

**Simple — wrong** — violates: "Compare p99/stddev in the canary, not just mean"

```sql
-- Canary comparison using mean only
SELECT queryid, calls, mean_exec_time
FROM pg_stat_statements
ORDER BY mean_exec_time DESC;
```

Why it fails: a driver swap that regresses 2% of parameter values 100× leaves the mean nearly unchanged; the red flag is a jump in `stddev_exec_time / mean_exec_time`, which a mean-only comparison discards. Fix: compare per-queryid mean AND stddev (and max/p99) before vs after.

**Complex — right**

```python  # Django 4.2+
from django.db import connection


def canary_gate(baseline):
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT queryid, mean_exec_time, stddev_exec_time "
            "FROM pg_stat_statements"
        )
        regressions = []
        for queryid, mean, stddev in cursor.fetchall():
            before = baseline.get(queryid)
            if before is None or not mean:
                continue
            ratio_now = stddev / mean
            ratio_before = before["stddev"] / max(before["mean"], 0.001)
            if ratio_now > ratio_before * 2:
                regressions.append(queryid)
    return regressions
```

**Complex — wrong**

```python  # Django 4.2+
from django.db import connection


def canary_gate(baseline):
    with connection.cursor() as cursor:
        cursor.execute("SELECT queryid, mean_exec_time FROM pg_stat_statements")
        regressions = []
        for queryid, mean in cursor.fetchall():
            before = baseline.get(queryid)
            if before is None:
                continue
            if mean > before["mean"] * 2:
                regressions.append(queryid)
    return regressions
```

Why it fails: the gate reads only `mean_exec_time`, so a prepared-statement enablement whose generic plan is catastrophic on skewed values but rare passes the check — the stddev/mean ratio spike is exactly what proves the regression. Fix: include `stddev_exec_time` (and max) in the canary comparison, flagging any queryid whose stddev/mean ratio jumps.
