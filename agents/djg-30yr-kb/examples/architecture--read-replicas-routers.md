# djg-30yr examples — architecture.md § Read replicas & routers
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Django router pattern: DATABASES defines default + replica aliases; router in DATABASE_ROUTERS
**Simple — right**
```python  # settings/base.py
DATABASES = {
    "default": {"ENGINE": "django.db.backends.postgresql", "HOST": "primary.internal"},
    "replica": {"ENGINE": "django.db.backends.postgresql", "HOST": "replica.internal"},
}
DATABASE_ROUTERS = ["config.routers.PrimaryReplicaRouter"]
```

**Simple — wrong** — violates: "`allow_migrate` must return `False` for replica aliases so `migrate` never targets them"
```python  # config/routers.py
class PrimaryReplicaRouter:
    def db_for_read(self, model, **hints):
        return "replica"

    def db_for_write(self, model, **hints):
        return "default"

    def allow_relation(self, obj1, obj2, **hints):
        return True

    def allow_migrate(self, db, app_label, model_name=None, **hints):
        return True
```
Why it fails: `allow_migrate` returns `True` for every alias, so `migrate --database=replica` runs DDL against the read-only standby, which errors on hot standby or (on a writable clone) diverges the schema from the primary. Fix: return `db == "default"` (only the primary is migratable).

**Complex — right**
```python  # config/routers.py
import itertools

REPLICAS = ["replica_a", "replica_b"]
_replica_cycle = itertools.cycle(REPLICAS)


class PrimaryReplicaRouter:
    def db_for_read(self, model, **hints):
        return next(_replica_cycle)

    def db_for_write(self, model, **hints):
        return "default"

    def allow_relation(self, obj1, obj2, **hints):
        db_set = {"default", *REPLICAS}
        if obj1._state.db in db_set and obj2._state.db in db_set:
            return True
        return None

    def allow_migrate(self, db, app_label, model_name=None, **hints):
        return db == "default"
```
```python  # orders/views.py
from django.views.generic import ListView

from orders.models import Order


class OrderFeedView(ListView):
    model = Order
    template_name = "orders/feed.html"
```

**Complex — wrong**
```python  # config/routers.py
import itertools

REPLICAS = ["replica_a", "replica_b"]
_replica_cycle = itertools.cycle(REPLICAS)


class PrimaryReplicaRouter:
    def db_for_read(self, model, **hints):
        return next(_replica_cycle)

    def db_for_write(self, model, **hints):
        return "default"

    def allow_relation(self, obj1, obj2, **hints):
        return True

    def allow_migrate(self, db, app_label, model_name=None, **hints):
        return None
```
Why it fails: `allow_migrate` returning `None` means "no opinion", so Django lets `migrate` proceed against `replica_a`/`replica_b`; the migration state table and DDL get written to standbys that should be read-only mirrors. Fix: pin migrations to the primary with `return db == "default"`.

### §2 — Read-your-writes is a design requirement: physical replication gives NO lower bound on staleness
**Simple — right**
```python  # accounts/views.py
from django.shortcuts import redirect

from accounts.models import Profile


def update_display_name(request):
    profile = Profile.objects.get(user=request.user)
    profile.display_name = request.POST["display_name"]
    profile.save(update_fields=["display_name"])
    return redirect("profile_detail")
```

**Simple — wrong** — violates: "Reject routers that unconditionally return the replica for all reads"
```python  # config/routers.py
class ReplicaEverythingRouter:
    def db_for_read(self, model, **hints):
        return "replica"

    def db_for_write(self, model, **hints):
        return "default"

    def allow_relation(self, obj1, obj2, **hints):
        return True

    def allow_migrate(self, db, app_label, model_name=None, **hints):
        return db == "default"
```
Why it fails: `db_for_read` always returns the replica, so a `save()` on the primary followed by a `get()` in the same request reads the standby before replay completes and returns stale data even at single-digit-millisecond lag. Fix: make read routing pinning-aware so post-write reads hit the primary.

**Complex — right**
```python  # config/routers.py
from multidb.pinning import this_thread_is_pinned


class PinningReplicaRouter:
    def db_for_read(self, model, **hints):
        if this_thread_is_pinned():
            return "default"
        return "replica"

    def db_for_write(self, model, **hints):
        return "default"

    def allow_relation(self, obj1, obj2, **hints):
        return True

    def allow_migrate(self, db, app_label, model_name=None, **hints):
        return db == "default"
```
```python  # accounts/views.py
from django.http import JsonResponse

from accounts.models import Profile


def rename_and_confirm(request):
    profile = Profile.objects.get(user=request.user)
    profile.display_name = request.POST["display_name"]
    profile.save(update_fields=["display_name"])
    fresh = Profile.objects.get(pk=profile.pk)
    return JsonResponse({"display_name": fresh.display_name})
```

**Complex — wrong**
```python  # config/routers.py
class AlwaysReplicaReadRouter:
    def db_for_read(self, model, **hints):
        return "replica"

    def db_for_write(self, model, **hints):
        return "default"

    def allow_relation(self, obj1, obj2, **hints):
        return True

    def allow_migrate(self, db, app_label, model_name=None, **hints):
        return db == "default"
```
Why it fails: the confirmation read `Profile.objects.get(pk=...)` routes to the replica, and because commit-to-replay is asynchronous with no staleness floor, the response echoes the pre-rename value during a WAL burst — the user sees their own write vanish. Fix: pin the thread after any write so the read-back returns the just-committed row.

### §3 — Write-pinning: after any write, pin user/session to primary for bounded window
**Simple — right**
```python  # settings/base.py
MIDDLEWARE = [
    "multidb.middleware.PinningRouterMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
]
MULTIDB_PINNING_SECONDS = 15
DATABASE_ROUTERS = ["multidb.PinningReplicaRouter"]
```

**Simple — wrong** — violates: "after any write, pin that user/session to the primary for a bounded window"
```python  # settings/base.py
MIDDLEWARE = [
    "django.contrib.sessions.middleware.SessionMiddleware",
]
DATABASE_ROUTERS = ["multidb.PinningReplicaRouter"]
```
Why it fails: `PinningRouterMiddleware` is absent, so the `multidb_pin_writes` cookie is never set on write requests; the router's `this_thread_is_pinned()` is always false and every subsequent read hits the replica with no post-write window. Fix: add `PinningRouterMiddleware` and set `MULTIDB_PINNING_SECONDS` from measured p99 replay lag plus headroom.

**Complex — right**
```python  # workspace/views.py
from django.http import JsonResponse
from multidb.pinning import use_primary_db

from workspace.models import Ticket


def assign_ticket(request, ticket_id):
    with use_primary_db:
        ticket = Ticket.objects.get(pk=ticket_id)
        ticket.assignee_id = request.POST["assignee_id"]
        ticket.save(update_fields=["assignee_id"])
    reloaded = Ticket.objects.get(pk=ticket_id)
    return JsonResponse({"assignee_id": reloaded.assignee_id})
```
```python  # settings/base.py
MIDDLEWARE = [
    "multidb.middleware.PinningRouterMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
]
MULTIDB_PINNING_SECONDS = 20
```

**Complex — wrong**
```python  # workspace/views.py
from django.http import JsonResponse

from workspace.models import Ticket


def share_and_notify(request, ticket_id):
    ticket = Ticket.objects.get(pk=ticket_id)
    ticket.shared_with_id = request.POST["teammate_id"]
    ticket.save(update_fields=["shared_with_id"])
    teammate_view = Ticket.objects.get(pk=ticket_id)
    return JsonResponse({"visible_to_teammate": teammate_view.shared_with_id})
```
Why it fails: cookie-based pinning only covers the writer's own browser; the teammate who must immediately see the share is a different session, and shared-visibility data read off the replica is unprotected by the pin. Fix: shared-visibility reads need a staleness budget agreed with product, or route those specific reads to the primary.

### §4 — Any read inside transaction.atomic() that will be written MUST run on primary
**Simple — right**
```python  # billing/services.py
from django.db import transaction

from billing.models import Wallet


def debit(wallet_id, amount):
    with transaction.atomic():
        wallet = Wallet.objects.select_for_update().get(pk=wallet_id)
        wallet.balance -= amount
        wallet.save(update_fields=["balance"])
```

**Simple — wrong** — violates: "`select_for_update()` and any locking read is meaningless on a replica and errors on hot standby — always primary"
```python  # billing/services.py
from django.db import transaction

from billing.models import Wallet


def debit(wallet_id, amount):
    with transaction.atomic():
        wallet = (
            Wallet.objects.using("replica")
            .select_for_update()
            .get(pk=wallet_id)
        )
        wallet.balance -= amount
        wallet.save(update_fields=["balance"])
```
Why it fails: `.using("replica").select_for_update()` issues `SELECT ... FOR UPDATE` against a hot standby, which raises `cannot execute SELECT FOR UPDATE in a read-only transaction`; even without the lock clause, reading the balance from the replica then writing it to the primary is a lost-update consistency bug. Fix: drop `.using("replica")` so the locking read runs on the primary inside the transaction.

**Complex — right**
```python  # inventory/services.py
from django.db import transaction

from inventory.models import StockItem, Reservation


def reserve_stock(sku, quantity, order_id):
    with transaction.atomic():
        item = StockItem.objects.select_for_update().get(sku=sku)
        if item.available < quantity:
            raise ValueError("insufficient stock")
        item.available -= quantity
        item.save(update_fields=["available"])
        Reservation.objects.create(
            stock_item=item, order_id=order_id, quantity=quantity
        )
```

**Complex — wrong**
```python  # inventory/services.py
from django.db import transaction

from inventory.models import StockItem, Reservation


def reserve_stock(sku, quantity, order_id):
    with transaction.atomic():
        item = StockItem.objects.using("replica").get(sku=sku)
        if item.available < quantity:
            raise ValueError("insufficient stock")
        item.available -= quantity
        item.save(update_fields=["available"])
        Reservation.objects.create(
            stock_item=item, order_id=order_id, quantity=quantity
        )
```
Why it fails: the availability check reads from the replica while the decrement writes to the primary; two concurrent reservations both read a stale `available` off the standby, both pass the check, and stock oversells. Fix: read the row on the primary with `select_for_update()` inside the atomic block so the check and the write see the same locked state.

### §5 — Celery + replica: on_commit not sufficient; task code reads PRIMARY unless explicitly staleness-tolerant
**Simple — right**
```python  # orders/tasks.py
from celery import shared_task

from orders.models import Order


@shared_task
def send_receipt(order_id):
    order = Order.objects.using("default").get(pk=order_id)
    order.receipt_sent = True
    order.save(update_fields=["receipt_sent"])
```

**Simple — wrong** — violates: "Celery task code reads the PRIMARY (writer alias) unless explicitly declared staleness-tolerant"
```python  # orders/tasks.py
from celery import shared_task

from orders.models import Order


@shared_task
def send_receipt(order_id):
    order = Order.objects.using("replica").get(pk=order_id)
    order.receipt_sent = True
    order.save(update_fields=["receipt_sent"])
```
Why it fails: enqueue-to-execute latency can be shorter than replay lag, so the worker reads `replica` before the triggering commit is replayed and raises `Order.DoesNotExist` (or reads pre-commit state) during a WAL burst. Fix: read the writer alias `default` in task code unless the task is explicitly declared staleness-tolerant.

**Complex — right**
```python  # reports/tasks.py
import time

from celery import shared_task
from django.db import connections

from reports.models import Invoice


@shared_task(bind=True, max_retries=5)
def export_invoice(self, invoice_id, enqueue_lsn):
    with connections["replica"].cursor() as cur:
        cur.execute("SELECT pg_last_wal_replay_lsn()")
        replay_lsn = cur.fetchone()[0]
        cur.execute("SELECT pg_wal_lsn_diff(%s, %s)", [replay_lsn, enqueue_lsn])
        if cur.fetchone()[0] < 0:
            raise self.retry(countdown=2)
    invoice = Invoice.objects.using("replica").get(pk=invoice_id)
    return {"total": str(invoice.total)}
```
```python  # reports/services.py
from django.db import connections, transaction

from reports.tasks import export_invoice


def finalize_and_export(invoice):
    invoice.finalized = True
    invoice.save(update_fields=["finalized"])
    with connections["default"].cursor() as cur:
        cur.execute("SELECT pg_current_wal_lsn()")
        enqueue_lsn = cur.fetchone()[0]
    transaction.on_commit(
        lambda: export_invoice.delay(invoice.pk, enqueue_lsn)
    )
```

**Complex — wrong**
```python  # reports/services.py
from django.db import transaction

from reports.tasks import export_invoice


def finalize_and_export(invoice):
    invoice.finalized = True
    invoice.save(update_fields=["finalized"])
    transaction.on_commit(lambda: export_invoice.delay(invoice.pk))
```
Why it fails: `on_commit` guarantees only that the task is enqueued after the primary commits — it guarantees nothing about replica replay; the worker's `.using("replica")` read can run before the finalize is replayed and exports the pre-finalize `total`. Fix: capture `pg_current_wal_lsn()` at enqueue and gate the worker on `pg_last_wal_replay_lsn()`, or pass the full payload so the task never re-reads.

### §6 — synchronous_commit spectrum: surgical use of remote_apply inside only critical transactions
**Simple — right**
```python  # accounts/services.py
from django.db import transaction


def rotate_api_key(user, new_key):
    with transaction.atomic():
        with transaction.get_connection().cursor() as cur:
            cur.execute("SET LOCAL synchronous_commit = remote_apply")
        user.api_key = new_key
        user.save(update_fields=["api_key"])
```

**Simple — wrong** — violates: "surgical use ... inside only transactions whose writes must be immediately visible on replicas; every other commit stays fast"
```python  # settings/base.py
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "OPTIONS": {"options": "-c synchronous_commit=remote_apply"},
    },
}
```
Why it fails: setting `remote_apply` cluster-wide on the connection makes every commit wait for the slowest required standby's replay, so a single lagged standby transfers its lag directly into the latency of all writes, not just the read-your-writes-critical ones. Fix: leave the default asynchronous and issue `SET LOCAL synchronous_commit = remote_apply` only inside the transactions that need immediate replica visibility.

**Complex — right**
```python  # entitlements/services.py
from django.db import transaction

from entitlements.models import Grant


def grant_and_publish(user, feature):
    with transaction.atomic():
        with transaction.get_connection().cursor() as cur:
            cur.execute("SET LOCAL synchronous_commit = remote_apply")
        Grant.objects.create(user=user, feature=feature)


def log_page_view(user, path):
    from analytics.models import PageView

    PageView.objects.create(user=user, path=path)
```

**Complex — wrong**
```python  # entitlements/services.py
from django.db import transaction

from analytics.models import PageView
from entitlements.models import Grant


def grant_and_publish(user, feature):
    with transaction.atomic():
        with transaction.get_connection().cursor() as cur:
            cur.execute("SET synchronous_commit = remote_apply")
        Grant.objects.create(user=user, feature=feature)


def log_page_view(user, path):
    PageView.objects.create(user=user, path=path)
```
Why it fails: `SET` (session scope, not `SET LOCAL`) leaks `remote_apply` onto the pooled connection, so the later high-volume `log_page_view` insert inherits it and every analytics write waits for standby apply, coupling throughput to replica lag. Fix: use `SET LOCAL` so the level reverts at transaction end and only the critical transaction pays the replay wait.

### §7 — Only route to replicas queries that tolerate staleness; document per-endpoint staleness tolerance
**Simple — right**
```python  # search/views.py
from django.http import JsonResponse

from search.models import Listing


def search_listings(request):
    term = request.GET.get("q", "")
    rows = Listing.objects.using("replica").filter(title__icontains=term)[:50]
    return JsonResponse({"results": [r.title for r in rows]})
```

**Simple — wrong** — violates: "user-owned detail pages right after mutation flows stay pinned"
```python  # accounts/views.py
from django.http import JsonResponse

from accounts.models import Profile


def profile_after_save(request):
    profile = Profile.objects.using("replica").get(user=request.user)
    return JsonResponse({"bio": profile.bio})
```
Why it fails: a user-owned detail page rendered immediately after a mutation flow is forced onto the replica, so the just-saved `bio` has not replayed and the user sees stale content on their own record. Fix: keep post-mutation user-owned detail reads on the primary (via pinning) and reserve replica routing for staleness-tolerant queries.

**Complex — right**
```python  # dashboards/views.py
from django.http import JsonResponse
from django.db.models import Count

from dashboards.models import Event


def activity_analytics(request):
    """Replica-routed: staleness tolerance = up to 60s (analytics rollup)."""
    counts = (
        Event.objects.using("replica")
        .values("kind")
        .annotate(total=Count("id"))
        .order_by("-total")
    )
    return JsonResponse({"by_kind": list(counts)})
```
```python  # accounts/views.py
from django.http import JsonResponse

from accounts.models import Notification


def unread_badge(request):
    """Primary-routed: staleness tolerance = 0 (must reflect just-read state)."""
    count = Notification.objects.filter(user=request.user, read=False).count()
    return JsonResponse({"unread": count})
```

**Complex — wrong**
```python  # accounts/views.py
from django.http import JsonResponse

from accounts.models import Notification


def unread_badge(request):
    count = (
        Notification.objects.using("replica")
        .filter(user=request.user, read=False)
        .count()
    )
    return JsonResponse({"unread": count})
```
Why it fails: the unread badge is a zero-staleness user-owned view rendered right after the user marks items read, but it queries the replica before the read-flag update replays, so the badge keeps showing items the user just cleared; no per-endpoint staleness tolerance was documented to justify replica routing. Fix: route zero-staleness user-owned reads to the primary and document each endpoint's staleness budget as part of API design.

### §8 — Lag-throttled backfill design: check replica replay lag between batches; pause when exceeds threshold
**Simple — right**
```python  # core/management/commands/backfill_flag.py
import time

from django.core.management.base import BaseCommand
from django.db import connections

from core.models import Record


def replica_lag_bytes():
    with connections["default"].cursor() as cur:
        cur.execute(
            "SELECT COALESCE(max(pg_wal_lsn_diff("
            "pg_current_wal_lsn(), replay_lsn)), 0) FROM pg_stat_replication"
        )
        return cur.fetchone()[0]


class Command(BaseCommand):
    def handle(self, *args, **options):
        last_id = 0
        while True:
            batch = list(
                Record.objects.filter(pk__gt=last_id).order_by("pk")
                .values_list("pk", flat=True)[:1000]
            )
            if not batch:
                break
            Record.objects.filter(pk__in=batch).update(archived=True)
            last_id = batch[-1]
            while replica_lag_bytes() > 100 * 1024 * 1024:
                time.sleep(1)
```

**Simple — wrong** — violates: "every batched backfill/data migration MUST check replica replay lag between batches and pause when it exceeds a byte threshold"
```python  # core/management/commands/backfill_flag.py
from django.core.management.base import BaseCommand

from core.models import Record


class Command(BaseCommand):
    def handle(self, *args, **options):
        last_id = 0
        while True:
            batch = list(
                Record.objects.filter(pk__gt=last_id).order_by("pk")
                .values_list("pk", flat=True)[:1000]
            )
            if not batch:
                break
            Record.objects.filter(pk__in=batch).update(archived=True)
            last_id = batch[-1]
```
Why it fails: the loop fires batch after batch with no lag gate, so a stream of `UPDATE`s outruns standby replay; the replica lag grows unbounded and every replica-routed reader sees increasingly stale data (and recovery-conflict cancellations spike). Fix: query `pg_stat_replication` between batches and sleep-and-recheck while lag exceeds ~100MB.

**Complex — right**
```python  # billing/tasks.py
import time

from celery import shared_task
from django.db import connections

from billing.models import Charge


def _replica_lag_bytes():
    with connections["default"].cursor() as cur:
        cur.execute(
            "SELECT COALESCE(max(pg_wal_lsn_diff("
            "pg_current_wal_lsn(), replay_lsn)), 0) FROM pg_stat_replication"
        )
        return cur.fetchone()[0]


@shared_task
def recompute_fees(batch_size=2000, sleep_between_batches=0.5, lag_limit_mb=100):
    last_id = 0
    while True:
        ids = list(
            Charge.objects.filter(pk__gt=last_id, pk__lte=last_id + batch_size)
            .order_by("pk").values_list("pk", flat=True)
        )
        if not ids:
            break
        Charge.objects.filter(pk__in=ids).update(fee_recomputed=True)
        last_id = ids[-1]
        while _replica_lag_bytes() > lag_limit_mb * 1024 * 1024:
            time.sleep(1)
        time.sleep(sleep_between_batches)
```

**Complex — wrong**
```python  # billing/tasks.py
from celery import shared_task
from django.db import transaction

from billing.models import Charge


@shared_task
def recompute_fees():
    with transaction.atomic():
        Charge.objects.filter(fee_recomputed=False).update(fee_recomputed=True)
```
Why it fails: the whole backfill runs as one unbatched `UPDATE` inside a single transaction over millions of rows — it holds one giant transaction open, floods WAL in one burst that the standby cannot keep up with, and exposes no `batch_size`, `sleep_between_batches`, or lag-gate for reviewers to accept. Fix: batch by primary-key ranges in physical order, never wrap the whole backfill in one transaction, and gate on `pg_stat_replication` lag between batches.

### §9 — Monitoring gate: refuse to approve replica-read code unless all 5 monitoring requirements exist
**Simple — right**
```sql
-- (1) byte-lag per standby: warn >100MB avg/hour, critical >1024MB
SELECT application_name,
       pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS lag_bytes
FROM pg_stat_replication;
```

**Simple — wrong** — violates: "refuse to approve replica-read code unless ALL of these exist"
```python  # config/routers.py
class ReplicaReadRouter:
    def db_for_read(self, model, **hints):
        return "replica"

    def db_for_write(self, model, **hints):
        return "default"

    def allow_relation(self, obj1, obj2, **hints):
        return True

    def allow_migrate(self, db, app_label, model_name=None, **hints):
        return db == "default"
```
Why it fails: this router ships replica reads with no accompanying monitoring — no byte-lag, time-lag, `pg_stat_database_conflicts`, slot-audit, or replication-DOWN alert exists — so unbounded lag and a silently-detached standby go undetected until users report stale data. Fix: block the change until all five alerts (byte-lag, time-lag, conflicts, slot audit, replication-down) are configured.

**Complex — right**
```sql
-- (3) conflict growth: any non-zero rate is actionable
SELECT datname,
       confl_tablespace + confl_lock + confl_snapshot
       + confl_bufferpin + confl_deadlock AS conflicts
FROM pg_stat_database_conflicts;

-- (4) slot audit: inactive slot or retained WAL >1GB
SELECT slot_name, active, wal_status,
       pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) AS retained_bytes
FROM pg_replication_slots
WHERE active = false
   OR wal_status <> 'reserved'
   OR pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) > 1024 * 1024 * 1024;

-- (5) replication-DOWN: expected standby count vs live rows
SELECT count(*) AS live_standbys FROM pg_stat_replication;
```

**Complex — wrong**
```sql
-- lag checked only as a single averaged gauge, no max-over-window series
SELECT avg(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) AS avg_lag_bytes
FROM pg_stat_replication;
```
Why it fails: an averaged-only lag metric smooths away WAL bursts, so a standby that spikes to gigabytes of lag for seconds never trips a threshold that watches the hourly average; the slot-audit and replication-DOWN alerts are also missing, so a detached standby is invisible. Fix: keep a max-over-window lag series alongside the average and require all five alerts before approving replica reads.
