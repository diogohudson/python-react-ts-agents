# djg-30yr examples — runbooks.md § Deadlock diagnosis
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Parse 40P01 line-by-line; build wait cycle
**Simple — right**
```bash
grep -A8 'deadlock detected' postgresql.log
# read DETAIL edges first: "Process X waits ... blocked by process Y"
# then translate the waited-on <object>: ShareLock on transaction NNN = ROW-lock wait
```
**Simple — wrong** — violates: "Build the wait cycle from DETAIL edges first"
```bash
grep 'Process 11367:' postgresql.log   # jump straight to the printed statement
```
Why it fails: the `Process N:` line is only the LAST statement; the contested lock was taken by an earlier statement, and reading it first skips the DETAIL wait-cycle edges. Fix: capture DETAIL + all `Process N:` + CONTEXT lines together, build the cycle from DETAIL.

**Complex — right**
```bash
# incident triage: a two-transaction 40P01 on an orders workflow
grep -A8 'deadlock detected' /var/log/postgresql/postgresql.log
# DETAIL: Process 8801 waits for ShareLock on transaction 44120; blocked by process 8802.
# DETAIL: Process 8802 waits for ShareLock on transaction 44119; blocked by process 8801.
# CONTEXT: while updating tuple (0,7) in relation "orders"
# ShareLock on transaction => ROW-lock wait (waiter takes ShareLock on holder's XID)
# "while updating tuple" => an UPDATE took the row lock; cycle is 8801<->8802
grep deadlocks /dev/null; psql -c "SELECT deadlocks FROM pg_stat_database WHERE datname = current_database();"
```
**Complex — wrong**
```bash
# same incident, but the report is skimmed for the ShareLock keyword only
grep 'ShareLock' /var/log/postgresql/postgresql.log
# concludes "someone used LOCK ... IN SHARE MODE" and hunts SHARE MODE in code
```
Why it fails: `ShareLock on transaction NNN` is the waiter taking a ShareLock on the holder's XID — a normal row-lock wait — it does NOT mean an explicit `LOCK ... IN SHARE MODE`; the CONTEXT verb `while updating` already identified the real operation. Fix: translate the waited-on object and read CONTEXT before assuming a lock mode.

### §2 — Map reported queries to Django call sites
**Simple — right**
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
        "OPTIONS": {"application_name": "web"},
    }
}
```
**Simple — wrong** — violates: "instrument with application_name per service"
```python
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": "app",
    }
}
```
Why it fails: without `application_name`, every `Process N:` line and `pg_stat_activity` row from web and worker share an indistinguishable identity, so the reported query cannot be attributed to a view or task. Fix: set `OPTIONS["application_name"]` per service and add `%a` to `log_line_prefix`.

**Complex — right**
```python
from django.db import connection

def with_sql_comment(route):
    def hint(execute, sql, params, many, context):
        return execute(f"{sql} /* route={route} */", params, many, context)
    return hint

def run_settlement_report(route="reports.settlement"):
    with connection.execute_wrapper(with_sql_comment(route)):
        return list(connection.cursor().execute("SELECT 1").fetchall())
```
**Complex — wrong**
```python
from django.db import connection

def run_settlement_report():
    cur = connection.cursor()
    cur.execute("SELECT 1")   # no route/task tag on the SQL, no application_name
    return list(cur.fetchall())
```
Why it fails: the emitted SQL carries no route or task name, so when it appears as a `Process N:` line in a deadlock report there is no way to trace it to this call site without re-deriving it by hand. Fix: append a sqlcommenter-style comment (route/task) to every query via an `execute_wrapper`.

### §3 — Live blocking-tree: walk pg_blocking_pids; kill only ROOT
**Simple — right**
```sql
SELECT pid, pg_blocking_pids(pid) AS blocked_by
FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0;
-- then terminate only the recursive ROOT of the tree
SELECT pg_terminate_backend(8802);
```
**Simple — wrong** — violates: "kill only the ROOT ... killing a mid-tree waiter frees nothing"
```sql
SELECT pg_terminate_backend(pid)
FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0;
```
Why it fails: this kills every blocked PID, including mid-tree waiters that hold no lock the others need — the root holder survives and the tree re-forms. Fix: walk `pg_blocking_pids` recursively and terminate only the root PID.

**Complex — right**
```sql
SET statement_timeout = '100ms';
WITH RECURSIVE tree AS (
  SELECT pid, pg_blocking_pids(pid) AS blockers, 1 AS depth
  FROM pg_stat_activity
  WHERE cardinality(pg_blocking_pids(pid)) > 0
)
SELECT a.pid AS root_pid, a.state, now()-a.xact_start AS age, left(a.query,80)
FROM pg_stat_activity a
WHERE cardinality(pg_blocking_pids(a.pid)) = 0
  AND a.pid IN (SELECT unnest(blockers) FROM tree);
-- root PID surfaced as 0 => orphaned two-phase transaction, not a live backend:
SELECT gid, prepared, database FROM pg_prepared_xacts;
```
**Complex — wrong**
```sql
SELECT pg_terminate_backend(pid)
FROM pg_stat_activity
WHERE wait_event_type = 'Lock'
ORDER BY xact_start
LIMIT 1;   -- kills the OLDEST waiter, assuming "oldest = culprit"
```
Why it fails: the oldest waiter is still a waiter, not the root holder; and if the true root is PID 0 it is an orphaned prepared transaction that `pg_terminate_backend` cannot touch at all — it needs `ROLLBACK PREPARED`. Fix: resolve the recursive root; if it is 0, fix via `pg_prepared_xacts` + COMMIT/ROLLBACK PREPARED.

### §4 — wait_event: transactionid vs tuple; idle in transaction NOT harmless
**Simple — right**
```sql
SELECT pid, state, wait_event_type, wait_event, now()-xact_start AS xact_age
FROM pg_stat_activity
WHERE xact_start IS NOT NULL
ORDER BY xact_start;
-- state='idle in transaction' with wait_event=NULL still holds every lock
```
**Simple — wrong** — violates: "Filtering by state='active' structurally hides the root cause"
```sql
SELECT pid, wait_event_type, wait_event
FROM pg_stat_activity
WHERE state = 'active';
```
Why it fails: an `idle in transaction` backend holds all its locks but has `wait_event=NULL` and `state<>'active'`, so filtering to active rows removes the exact backend that is the root holder. Fix: query by `xact_start IS NOT NULL`, never by `state='active'`.

**Complex — right**
```sql
-- classify a convoy on one hot row vs a single-contender wait
SELECT wait_event, count(*)
FROM pg_stat_activity
WHERE wait_event_type = 'Lock'
GROUP BY 1 ORDER BY 2 DESC;
-- Lock:transactionid => normal single-contender row wait
-- Lock:tuple        => convoy, multiple waiters on one hot row
-- Lock:extend       => mass concurrent INSERT/COPY  (different playbook)
```
**Complex — wrong**
```sql
SELECT wait_event, count(*)
FROM pg_stat_activity
WHERE wait_event_type = 'Lock' AND state = 'active'
GROUP BY 1 ORDER BY 2 DESC;
-- reports "only 2 waiters", declares low contention, closes the incident
```
Why it fails: the `state='active'` predicate drops the idle-in-transaction holder and every waiter parked idle, undercounting the convoy and masking the root; a `Lock:tuple` convoy of N backends can read as 2. Fix: drop the state filter; a heavyweight `Lock` wait is real regardless of `state`.

### §5 — Set log_lock_waits=on; lower deadlock_timeout during investigation
**Simple — right**
```bash
psql -c "ALTER SYSTEM SET log_lock_waits = on;"
psql -c "SELECT pg_reload_conf();"
psql -c "SHOW log_lock_waits; SHOW deadlock_timeout;"
```
**Simple — wrong** — violates: "Set log_lock_waits=on everywhere"
```bash
# leave log_lock_waits=off (default) and rely on 'deadlock detected' lines only
grep 'deadlock detected' postgresql.log
```
Why it fails: with `log_lock_waits=off` there is no record of the >1s waits that resolve WITHOUT deadlocking, so the holder PID, wait queue, and exact contended row for near-misses are never captured. Fix: set `log_lock_waits=on` everywhere — it fires only past `deadlock_timeout`, so cost is negligible.

**Complex — right**
```bash
# investigation window: capture more lock waits by lowering the dual-purpose knob
psql -c "SET deadlock_timeout = '200ms';"          # session-scoped for repro
psql -c "ALTER SYSTEM SET log_lock_waits = on;"
psql -c "SELECT pg_reload_conf();"
grep -E 'still waiting for|deadlock detected|acquired .*Lock' postgresql.log | sort | uniq -c
# 'still waiting' = a wait (not a deadlock); a later 'acquired ... after NNNN ms' = it resolved
```
**Complex — wrong**
```bash
# raise deadlock_timeout to "reduce log noise" during the investigation
psql -c "ALTER SYSTEM SET deadlock_timeout = '10s';"
psql -c "SELECT pg_reload_conf();"
grep 'still waiting for' postgresql.log   # now almost empty
```
Why it fails: `deadlock_timeout` is the `log_lock_waits` threshold AND the pre-detection delay — raising it to 10s suppresses the very waits you are trying to observe and forces every real deadlock to stall ≥10s before detection. Fix: lower `deadlock_timeout` (e.g. 200ms) during capture, restore the default afterward.

### §6 — Finding root long transaction: oldest xact NOT waiting = root
**Simple — right**
```sql
SET idle_in_transaction_session_timeout = '60s';
SELECT pid, now()-xact_start AS age, query
FROM pg_stat_activity
WHERE state = 'idle in transaction'
ORDER BY age DESC;
```
**Simple — wrong** — violates: "oldest xact NOT itself waiting = root"
```sql
SELECT pid, now()-xact_start AS age
FROM pg_stat_activity
WHERE wait_event_type = 'Lock'
ORDER BY age DESC
LIMIT 1;   -- picks the oldest WAITING backend as "the root"
```
Why it fails: the root is the oldest transaction that is NOT itself waiting (it holds locks and blocks others); filtering to `wait_event_type='Lock'` selects a victim, not the cause. Fix: order all `xact_start IS NOT NULL` rows and take the oldest one that is not waiting.

**Complex — right**
```python
import requests
from django.db import transaction
from myapp.models import Shipment

def sync_carrier_status(shipment_id):
    payload = requests.get(f"https://carrier.example/track/{shipment_id}", timeout=5).json()
    with transaction.atomic():
        Shipment.objects.filter(pk=shipment_id).update(status=payload["status"])
```
**Complex — wrong**
```python
import requests
from django.db import transaction
from myapp.models import Shipment

def sync_carrier_status(shipment_id):
    with transaction.atomic():
        shipment = Shipment.objects.select_for_update().get(pk=shipment_id)
        payload = requests.get(f"https://carrier.example/track/{shipment_id}", timeout=5).json()
        shipment.status = payload["status"]
        shipment.save()
```
Why it fails: the network `requests.get` runs INSIDE `transaction.atomic()` while holding a `FOR UPDATE` row lock, so this transaction becomes the oldest-not-waiting root and turns every reader of that row into a deadlock victim. Fix: do all network I/O outside the atomic block; open the transaction only to write.

### §7 — FK lock rules: child INSERT/UPDATE → FOR KEY SHARE
**Simple — right**
```python  # Django 3.2+  (select_for_update(no_key=True))
from django.db import models, transaction

class Invoice(models.Model):
    account = models.ForeignKey("Account", on_delete=models.PROTECT, related_name="invoices")

def touch_account(account):
    with transaction.atomic():
        Account.objects.select_for_update(no_key=True).get(pk=account.pk)
```
**Simple — wrong** — violates: "Use select_for_update(no_key=True) ... whenever the transaction will not delete the row or change its PK/unique key"
```python
from django.db import models, transaction

class Invoice(models.Model):
    account = models.ForeignKey("Account", on_delete=models.PROTECT, related_name="invoices")

def touch_account(account):
    with transaction.atomic():
        Account.objects.select_for_update().get(pk=account.pk)  # plain FOR UPDATE
```
Why it fails: plain `select_for_update()` takes `FOR UPDATE`, which conflicts with the `FOR KEY SHARE` that every child INSERT takes on the parent — needlessly blocking all concurrent child inserts even though the key is not changing. Fix: use `select_for_update(no_key=True)` when the row's PK/unique key is untouched.

**Complex — right**
```python  # Django 3.2+  (select_for_update(no_key=True))
from django.db import models, transaction

class Order(models.Model):
    total = models.DecimalField(max_digits=12, decimal_places=2)

class LineItem(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name="line_items")
    amount = models.DecimalField(max_digits=12, decimal_places=2)

def add_line_item(order_id, amount):
    with transaction.atomic():
        item = LineItem.objects.create(order_id=order_id, amount=amount)  # FOR KEY SHARE on parent
        Order.objects.select_for_update(no_key=True).filter(pk=order_id).update(
            total=models.F("total") + amount
        )
        return item
```
**Complex — wrong**
```python
from django.db import models, transaction

class Order(models.Model):
    total = models.DecimalField(max_digits=12, decimal_places=2)

class LineItem(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name="line_items")
    amount = models.DecimalField(max_digits=12, decimal_places=2)

def add_line_item(order_id, amount):
    with transaction.atomic():
        item = LineItem.objects.create(order_id=order_id, amount=amount)   # FOR KEY SHARE
        order = Order.objects.select_for_update().get(pk=order_id)          # upgrades to FOR UPDATE
        order.total += amount
        order.save()
        return item
```
Why it fails: this is the canonical FK deadlock — two concurrent callers each INSERT a child of the SAME order (both hold coexisting `FOR KEY SHARE`), then each upgrades to `FOR UPDATE` on that parent and waits on the other's KEY SHARE → cycle. Fix: use `select_for_update(no_key=True)` on the parent so the upgrade does not conflict with sibling KEY-SHARE holders.

### §8 — Consistent lock-ordering: select_for_update() >1 row MUST carry .order_by('pk')
**Simple — right**
```python
from django.db import models, transaction

class Account(models.Model):
    balance = models.IntegerField()

def lock_accounts(ids):
    with transaction.atomic():
        return list(
            Account.objects.select_for_update().order_by("pk").filter(pk__in=ids)
        )
```
**Simple — wrong** — violates: "Any select_for_update() matching MORE THAN ONE row MUST carry .order_by('pk')"
```python
from django.db import models, transaction

class Account(models.Model):
    balance = models.IntegerField()

def lock_accounts(ids):
    with transaction.atomic():
        return list(Account.objects.select_for_update().filter(pk__in=ids))
```
Why it fails: without `.order_by('pk')` the executor locks rows in plan-dependent scan order, so two workers with different plans lock the same set in opposite orders → AB/BA deadlock. Fix: append `.order_by('pk')` to any multi-row `select_for_update()`.

**Complex — right**
```python
from django.db import models, transaction

class Wallet(models.Model):
    balance = models.IntegerField()

def settle(wallet_ids, amount):
    with transaction.atomic():
        ids = list(
            Wallet.objects.select_for_update(skip_locked=True)
            .order_by("pk")
            .values_list("pk", flat=True)
            .filter(pk__in=wallet_ids)
        )
        Wallet.objects.filter(pk__in=ids).update(balance=models.F("balance") - amount)
        return ids
```
**Complex — wrong**
```python
from django.db import models, transaction

class Wallet(models.Model):
    balance = models.IntegerField()

def settle(wallet_ids, amount):
    with transaction.atomic():
        (
            Wallet.objects.select_for_update()
            .filter(pk__in=wallet_ids)
            .update(balance=models.F("balance") - amount)
        )
```
Why it fails: calling `.update()` directly on a `select_for_update()` queryset (Django ticket #33516) emits a plain UPDATE with NO row locking, and there is no `.order_by('pk')`, so the intended ordered locking never happens and concurrent callers deadlock on scan-order UPDATEs. Fix: materialize ordered pks via `select_for_update(skip_locked=True).order_by('pk').values_list('pk')`, then `filter(pk__in=ids).update(...)`.

### §9 — Bulk-operation deadlocks: sort inputs by PK before bulk ops
**Simple — right**
```python
from django.db import models

class Widget(models.Model):
    weight = models.IntegerField()

def bump(widgets):
    widgets.sort(key=lambda w: w.pk)
    Widget.objects.bulk_update(widgets, ["weight"])
```
**Simple — wrong** — violates: "Sort inputs by PK BEFORE bulk_update()/bulk_create()"
```python
from django.db import models

class Widget(models.Model):
    weight = models.IntegerField()

def bump(widgets):
    Widget.objects.bulk_update(widgets, ["weight"])
```
Why it fails: `bulk_update` locks rows in the order the objects appear; two workers whose lists are ordered differently lock the same rows in opposite orders → deadlock. Fix: `widgets.sort(key=lambda w: w.pk)` before the call.

**Complex — right**
```python
from django.db import models

class InventoryLevel(models.Model):
    sku = models.CharField(max_length=32, unique=True)
    on_hand = models.IntegerField()

def upsert_levels(rows):
    rows.sort(key=lambda r: r.sku)   # sort by the CONFLICT KEY, not just pk
    InventoryLevel.objects.bulk_create(
        rows,
        update_conflicts=True,
        unique_fields=["sku"],
        update_fields=["on_hand"],
    )
```
**Complex — wrong**
```python
from django.db import models

class InventoryLevel(models.Model):
    sku = models.CharField(max_length=32, unique=True)
    on_hand = models.IntegerField()

def upsert_levels(rows):
    InventoryLevel.objects.bulk_create(
        rows,
        update_conflicts=True,
        unique_fields=["sku"],
        update_fields=["on_hand"],
    )
```
Why it fails: `bulk_create(update_conflicts=True)` compiles to `ON CONFLICT DO UPDATE`, which takes `FOR UPDATE` per conflicting row in INPUT order; two unsorted batches touching overlapping SKUs acquire those row locks in opposing order → deadlock. Fix: sort rows by the conflict key (`sku`) before the upsert.

### §10 — get_or_create / M2M: update_or_create runs FOR UPDATE; M2M needs sorted ids
**Simple — right**
```python
from django.db import models

class Article(models.Model):
    title = models.CharField(max_length=200)

class Tag(models.Model):
    articles = models.ManyToManyField(Article, related_name="tags")

def tag_article(article, tag_ids):
    article.tags.add(*sorted(tag_ids))
```
**Simple — wrong** — violates: "M2M .add()/.remove() takes FOR KEY SHARE ... pass ids sorted"
```python
from django.db import models

class Article(models.Model):
    title = models.CharField(max_length=200)

class Tag(models.Model):
    articles = models.ManyToManyField(Article, related_name="tags")

def tag_article(article, tag_ids):
    article.tags.add(*tag_ids)
```
Why it fails: `.add()` takes `FOR KEY SHARE` on both endpoint rows per through-row in the order given; two workers passing reversed `tag_ids` acquire those locks AB vs BA → deadlock. Fix: `article.tags.add(*sorted(tag_ids))`.

**Complex — right**
```python
from django.db import models, transaction

class Product(models.Model):
    name = models.CharField(max_length=120)
    price = models.IntegerField()

def ensure_product(name, price, tag_ids):
    with transaction.atomic():
        product, _ = Product.objects.update_or_create(  # FULL FOR UPDATE — keep it first
            name=name, defaults={"price": price}
        )
        product.tags.set(sorted(tag_ids))
        return product

class Tag(models.Model):
    products = models.ManyToManyField(Product, related_name="tags")
```
**Complex — wrong**
```python
from django.db import models, transaction

class Product(models.Model):
    name = models.CharField(max_length=120)
    price = models.IntegerField()

def ensure_product(name, price, tag_ids):
    with transaction.atomic():
        product = Product.objects.create(name=name, price=price)
        product.tags.set(tag_ids)                       # DELETE+INSERT, unsorted
        Product.objects.update_or_create(               # FOR UPDATE taken LAST
            name=name, defaults={"price": price}
        )
        return product

class Tag(models.Model):
    products = models.ManyToManyField(Product, related_name="tags")
```
Why it fails: `update_or_create` internally runs `atomic + select_for_update` (ticket #28704) — a full `FOR UPDATE` — and placing it LAST while `.set()` (DELETE+INSERT with unsorted ids) runs earlier interleaves lock acquisition across workers in conflicting orders. Fix: run the `update_or_create` upsert FIRST in the transaction and pass `sorted(tag_ids)` to `.set()`.

### §11 — Hot-row contention: F() update, touch last, shard, append-only
**Simple — right**
```python
from django.db import models

class Counter(models.Model):
    value = models.BigIntegerField(default=0)

def increment(counter_id):
    Counter.objects.filter(pk=counter_id).update(value=models.F("value") + 1)
```
**Simple — wrong** — violates: "(1) Model.objects.filter(pk=pk).update(counter=F('counter')+1) — removes multi-statement hold"
```python
from django.db import models, transaction

class Counter(models.Model):
    value = models.BigIntegerField(default=0)

def increment(counter_id):
    with transaction.atomic():
        counter = Counter.objects.select_for_update().get(pk=counter_id)
        counter.value += 1
        counter.save()
```
Why it fails: the read-modify-write holds the row lock across two statements (SELECT FOR UPDATE, then UPDATE), so throughput on the hot row is capped at 1/lock-hold-time and waiters convoy. Fix: collapse to a single `F()` UPDATE that removes the multi-statement hold.

**Complex — right**
```python
import random
from django.db import models

class ViewShard(models.Model):
    page_id = models.IntegerField()
    shard = models.SmallIntegerField()
    hits = models.BigIntegerField(default=0)

    class Meta:
        unique_together = ("page_id", "shard")

def record_view(page_id, n_shards=16):
    ViewShard.objects.filter(
        page_id=page_id, shard=random.randrange(n_shards)
    ).update(hits=models.F("hits") + 1)

def total_views(page_id):
    return ViewShard.objects.filter(page_id=page_id).aggregate(t=models.Sum("hits"))["t"]
```
**Complex — wrong**
```python
from django.db import models, transaction

class PageStats(models.Model):
    page_id = models.IntegerField(unique=True)
    hits = models.BigIntegerField(default=0)

def record_view(page_id):
    with transaction.atomic():   # runs from middleware on EVERY request
        stats = PageStats.objects.select_for_update().get(page_id=page_id)
        stats.hits += 1
        stats.save()
```
Why it fails: a singleton stats row updated by middleware on every request is the most common accidental hot row — all requests serialize on one `(relation, page, tuple)`, producing a convoy of `transactionid`/`tuple` waiters and a throughput ceiling. Fix: climb the mitigation ladder — shard into N rows and `SUM` on read (or append-only events + periodic aggregation).

### §12 — Retry policy: 40P01 retry whole txn; 57014 do NOT auto-retry
**Simple — right**
```python
import psycopg
from django.db import OperationalError, transaction

def run_with_deadlock_retry(fn, attempts=3):
    for attempt in range(attempts):
        try:
            with transaction.atomic():
                return fn()
        except OperationalError as exc:
            if isinstance(exc.__cause__, psycopg.errors.DeadlockDetected) and attempt < attempts - 1:
                continue
            raise
```
**Simple — wrong** — violates: "57014 query_canceled (statement_timeout) → do NOT auto-retry; recreates same load"
```python
import psycopg
from django.db import OperationalError, transaction

def run_with_retry(fn, attempts=3):
    for attempt in range(attempts):
        try:
            with transaction.atomic():
                return fn()
        except OperationalError:      # catches 57014 query_canceled too
            if attempt < attempts - 1:
                continue
            raise
```
Why it fails: bare `except OperationalError` retries `57014 query_canceled` (statement_timeout) as if it were a deadlock, re-running the same expensive query and recreating the exact load that timed out. Fix: match on `exc.__cause__` type and retry only `DeadlockDetected`/`SerializationFailure`, never `QueryCanceled`.

**Complex — right**
```python
import psycopg
from django.db import OperationalError, transaction
from myapp.tasks import send_receipt

def charge_order(order_id, amount, attempts=3):
    for attempt in range(attempts):
        try:
            with transaction.atomic():
                result = _apply_charge(order_id, amount)
                transaction.on_commit(lambda: send_receipt.delay(order_id))  # fires only after commit
                return result
        except OperationalError as exc:
            retryable = (psycopg.errors.DeadlockDetected, psycopg.errors.SerializationFailure)
            if isinstance(exc.__cause__, retryable) and attempt < attempts - 1:
                continue
            raise

def _apply_charge(order_id, amount):
    return {"order_id": order_id, "amount": amount}
```
**Complex — wrong**
```python
from django.db import OperationalError, transaction
from myapp.tasks import send_receipt

def charge_order(order_id, amount, attempts=3):
    for attempt in range(attempts):
        try:
            with transaction.atomic():
                result = _apply_charge(order_id, amount)
                send_receipt.delay(order_id)     # enqueued even on a rolled-back attempt
                return result
        except OperationalError:
            if attempt < attempts - 1:
                continue
            raise

def _apply_charge(order_id, amount):
    return {"order_id": order_id, "amount": amount}
```
Why it fails: `send_receipt.delay()` fires inside the atomic block, so a deadlocked attempt #1 rolls back the DB write but the Celery task is already enqueued — the retry double-sends the receipt; and bare `except OperationalError` also swallows non-deadlock errors including connection drops that may have committed. Fix: defer side effects with `transaction.on_commit()` and gate retries on `exc.__cause__` being `DeadlockDetected`/`SerializationFailure`.

### §13 — Long transactions under ATOMIC_REQUESTS amplify deadlocks
**Simple — right**
```python
from django.db import transaction
from django.http import JsonResponse
import requests

@transaction.non_atomic_requests
def sync_view(request, resource_id):
    payload = requests.get(f"https://api.example/{resource_id}", timeout=5).json()
    with transaction.atomic():
        _persist(payload)
    return JsonResponse({"ok": True})

def _persist(payload):
    return payload
```
**Simple — wrong** — violates: "External I/O (HTTP, S3, LLM calls, PDF rendering) inside a view directly multiplies lock-hold time" (under ATOMIC_REQUESTS)
```python
from django.http import JsonResponse
import requests
from myapp.models import Resource

# settings: DATABASES['default']['ATOMIC_REQUESTS'] = True
def sync_view(request, resource_id):
    resource = Resource.objects.select_for_update().get(pk=resource_id)
    payload = requests.get(f"https://api.example/{resource_id}", timeout=5).json()  # inside the request txn
    resource.data = payload
    resource.save()
    return JsonResponse({"ok": True})
```
Why it fails: with `ATOMIC_REQUESTS=True` the whole view runs in one transaction, so the row lock from `select_for_update()` is held across the blocking HTTP call for the full response time, multiplying lock-hold time and turning every concurrent reader into a deadlock victim. Fix: `@transaction.non_atomic_requests` and wrap only the write in a minimal explicit `atomic()`.

**Complex — right**
```python
from django.db import transaction
from django.http import JsonResponse
from django.dispatch import receiver
from django.db.models.signals import post_save
import boto3
from myapp.models import Document

@transaction.non_atomic_requests
def export_view(request, doc_id):
    doc = _load(doc_id)
    boto3.client("s3").put_object(Bucket="exports", Key=f"{doc_id}.pdf", Body=doc)  # outside txn
    with transaction.atomic():
        Document.objects.filter(pk=doc_id).update(exported=True)
    return JsonResponse({"ok": True})

@receiver(post_save, sender=Document)
def bump_counter(sender, instance, **kwargs):
    pass

def _load(doc_id):
    return b"pdf-bytes"
```
**Complex — wrong**
```python
from django.http import JsonResponse
from django.dispatch import receiver
from django.db.models.signals import post_save
import boto3
from myapp.models import Document, ExportStats

# settings: DATABASES['default']['ATOMIC_REQUESTS'] = True
def export_view(request, doc_id):
    doc = Document.objects.select_for_update().get(pk=doc_id)
    boto3.client("s3").put_object(Bucket="exports", Key=f"{doc_id}.pdf", Body=doc.body)  # inside request txn
    doc.exported = True
    doc.save()
    return JsonResponse({"ok": True})

@receiver(post_save, sender=Document)
def bump_counter(sender, instance, **kwargs):
    ExportStats.objects.filter(pk=1).update(exports=models.F("exports") + 1)  # hot singleton, same txn
```
Why it fails: under `ATOMIC_REQUESTS` the S3 upload runs inside the request transaction holding the `FOR UPDATE` lock, AND the `post_save` signal updates a singleton stats row in that SAME transaction — so a "fast" view holds two contended locks across a network round-trip and deadlocks against every other export. Fix: mark the view `@transaction.non_atomic_requests`, do S3 I/O outside the atomic block, and move the counter bump out of the request-path signal.
