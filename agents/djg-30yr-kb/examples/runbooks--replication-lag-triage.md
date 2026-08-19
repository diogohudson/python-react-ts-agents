# djg-30yr examples — runbooks.md § Replication lag triage
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Measuring lag on PRIMARY: send/write/flush/replay lag bytes
**Simple — right**
```sql
SELECT application_name, state, sync_state,
       pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS replay_lag_bytes
FROM pg_stat_replication;
-- assert one row per expected standby AND state='streaming'
```
**Simple — wrong** — violates: "`state` must be `'streaming'` — a missing row means replication is DOWN"
```sql
SELECT coalesce(
    (SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)
     FROM pg_stat_replication LIMIT 1), 0) AS replay_lag_bytes;
```
Why it fails: a dead walreceiver produces NO `pg_stat_replication` row; `coalesce(..., 0)` reports zero lag on a down replica. Fix: assert `count(*)=expected` and `state='streaming'` before trusting any byte figure.

**Complex — right**
```python
from django.core.management.base import BaseCommand
from django.db import connections


class Command(BaseCommand):
    help = "Alert when any standby is missing or not streaming"

    def handle(self, *args, **options):
        expected = 2
        with connections["default"].cursor() as cur:
            cur.execute(
                """
                SELECT application_name, state,
                       pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS replay_lag_bytes
                FROM pg_stat_replication
                """
            )
            rows = cur.fetchall()
        streaming = [r for r in rows if r[1] == "streaming"]
        if len(streaming) < expected:
            self.stderr.write(f"REPLICATION DOWN: {len(streaming)}/{expected} streaming")
            return
        for name, state, lag in streaming:
            self.stdout.write(f"{name} {state} replay_lag_bytes={lag}")
```
**Complex — wrong**
```python
from django.core.management.base import BaseCommand
from django.db import connections


class Command(BaseCommand):
    help = "Report max replay lag across standbys"

    def handle(self, *args, **options):
        with connections["default"].cursor() as cur:
            cur.execute(
                """
                SELECT max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn))
                FROM pg_stat_replication
                """
            )
            (max_lag,) = cur.fetchone()
        if max_lag is None or max_lag < 50_000_000:
            self.stdout.write("replication healthy")
```
Why it fails: `max(...)` over zero rows returns NULL, and the guard treats NULL as healthy — a fully-down replication cluster passes the check. Fix: count expected `state='streaming'` rows first; only then evaluate byte lag.

### §2 — Measuring lag on STANDBY: use idle-primary guard form
**Simple — right**
```sql
SELECT CASE WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn()
            THEN 0
            ELSE EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp())
       END AS lag_seconds;
```
**Simple — wrong** — violates: "naive `now()-pg_last_xact_replay_timestamp()` grows without bound while true lag is zero"
```sql
SELECT EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp()) AS lag_seconds;
```
Why it fails: on an idle primary no new commits arrive, so `pg_last_xact_replay_timestamp()` freezes and the difference climbs unbounded even though the standby is caught up. Fix: return 0 when `pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn()`.

**Complex — right**
```python
from django.db import connections


def standby_lag_seconds(alias="replica"):
    with connections[alias].cursor() as cur:
        cur.execute("SELECT pg_is_in_recovery()")
        (in_recovery,) = cur.fetchone()
        if not in_recovery:
            raise RuntimeError(f"{alias} is not a standby")
        cur.execute(
            """
            SELECT CASE
                     WHEN pg_last_wal_receive_lsn() IS NULL THEN NULL
                     WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() THEN 0
                     ELSE EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp())
                   END
            """
        )
        (lag,) = cur.fetchone()
    if lag is None:
        raise RuntimeError(f"{alias} replication down: receive_lsn is NULL")
    return float(lag)
```
**Complex — wrong**
```python
from django.db import connections


def standby_lag_seconds(alias="replica"):
    with connections[alias].cursor() as cur:
        cur.execute(
            "SELECT EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp())"
        )
        (lag,) = cur.fetchone()
    return float(lag or 0)
```
Why it fails: no `receive_lsn = replay_lsn` guard, so an idle primary makes the timestamp stale and lag grows without bound; `or 0` also masks the NULL that signals replication is down. Fix: use the CASE form comparing receive and replay LSN, and treat NULL receive_lsn as down.

### §3 — Standby query-conflict taxonomy: five causes, attribute by column
**Simple — right**
```sql
SELECT datname, confl_snapshot, confl_lock, confl_bufferpin,
       confl_tablespace, confl_deadlock
FROM pg_stat_database_conflicts
ORDER BY confl_snapshot + confl_lock + confl_bufferpin DESC;
```
**Simple — wrong** — violates: "Fix the dominant column" (attribute by cause before acting)
```sql
SELECT sum(confl_snapshot + confl_lock + confl_bufferpin
           + confl_tablespace + confl_deadlock) AS total_conflicts
FROM pg_stat_database_conflicts;
```
Why it fails: collapsing all five causes into one total erases the signal — snapshot conflicts (fix with feedback) and lock conflicts (feedback does nothing) demand opposite responses. Fix: break out per-column counts and treat the dominant column.

**Complex — right**
```python
import psycopg
from django.db import OperationalError
from django.db import connections


def run_report_on_standby(sql, params=None):
    for attempt in range(2):
        try:
            with connections["replica"].cursor() as cur:
                cur.execute(sql, params or [])
                return cur.fetchall()
        except OperationalError as exc:
            cause = exc.__cause__
            is_recovery_conflict = isinstance(cause, psycopg.errors.SerializationFailure)
            if is_recovery_conflict and attempt == 0:
                connections["replica"].close()
                continue
            raise
    raise RuntimeError("standby report failed after retry")
```
**Complex — wrong**
```python
import psycopg
from django.db import OperationalError
from django.db import connections


def run_report_on_standby(sql, params=None):
    try:
        with connections["replica"].cursor() as cur:
            cur.execute(sql, params or [])
            return cur.fetchall()
    except psycopg.errors.DeadlockDetected:
        connections["replica"].close()
        return run_report_on_standby(sql, params)
```
Why it fails: `canceling statement due to conflict with recovery` is raised as SQLSTATE 40001 (`SerializationFailure`), not 40P01 `DeadlockDetected`, so this except clause never fires and the recovery conflict escapes unretried. Fix: catch `SerializationFailure` (40001) and retry once on standby-executed statements.

### §4 — Three levers: max_standby_streaming_delay, hot_standby_feedback, retry 40001
**Simple — right**
```sql
-- Analytics standby that never serves failover: tolerate replay lag, kill snapshot conflicts
ALTER SYSTEM SET max_standby_streaming_delay = '-1';
ALTER SYSTEM SET hot_standby_feedback = 'on';
```
**Simple — wrong** — violates: "`hot_standby_feedback` does NOT prevent lock conflicts ... buffer-pin conflicts, or database/tablespace drops"
```sql
-- confl_lock dominates, so this changes nothing about the cancellations
ALTER SYSTEM SET hot_standby_feedback = 'on';
```
Why it fails: feedback ships the standby xmin to hold back VACUUM (snapshot conflicts only); replayed DDL `AccessExclusiveLock` (lock conflicts) still cancels queries regardless. Fix: when `confl_lock` dominates, raise `max_standby_streaming_delay` or retry 40001 — feedback is the wrong lever.

**Complex — right**
```python
from django.db import connections


def apply_standby_role_tuning(role):
    knobs = {
        "failover": {"max_standby_streaming_delay": "5s", "hot_standby_feedback": "off"},
        "analytics": {"max_standby_streaming_delay": "-1", "hot_standby_feedback": "on"},
    }[role]
    with connections["default"].cursor() as cur:
        for name, value in knobs.items():
            cur.execute(f"ALTER SYSTEM SET {name} = %s", [value])
        cur.execute("SELECT pg_reload_conf()")
```
**Complex — wrong**
```python
from django.db import connections


def apply_standby_role_tuning(role):
    with connections["default"].cursor() as cur:
        cur.execute("ALTER SYSTEM SET max_standby_streaming_delay = %s", ["-1"])
        cur.execute("ALTER SYSTEM SET hot_standby_feedback = %s", ["on"])
        cur.execute("SELECT pg_reload_conf()")
```
Why it fails: applying delay=-1 to every standby including the failover replica lets a stuck query hold replay indefinitely, so the failover replica falls arbitrarily far behind and cannot promote cleanly. Fix: pick the lever per standby role — failover standbys get low delay and no feedback.

### §5 — hot_standby_feedback xmin-bloat: run full xmin-horizon triage
**Simple — right**
```sql
-- Before blaming autovacuum, check all three xmin pins
SELECT application_name, age(backend_xmin) FROM pg_stat_replication WHERE backend_xmin IS NOT NULL
UNION ALL
SELECT slot_name, age(xmin) FROM pg_replication_slots WHERE xmin IS NOT NULL
UNION ALL
SELECT pid::text, age(backend_xmin) FROM pg_stat_activity WHERE backend_xmin IS NOT NULL;
```
**Simple — wrong** — violates: "Before blaming autovacuum for dead-tuple accumulation, run the full xmin-horizon triage"
```sql
-- concludes "autovacuum is broken" from dead tuples alone
SELECT relname, n_dead_tup FROM pg_stat_user_tables ORDER BY n_dead_tup DESC LIMIT 5;
```
Why it fails: `n_dead_tup` climbing does not distinguish a broken autovacuum from a healthy one blocked by a feedback/slot/long-txn xmin pin, so the diagnosis mis-targets autovacuum. Fix: run the three-part xmin-horizon query first; any pin holds back removal.

**Complex — right**
```python
from django.db import connections


def find_xmin_pins():
    queries = {
        "feedback": "SELECT application_name, age(backend_xmin) "
                    "FROM pg_stat_replication WHERE backend_xmin IS NOT NULL",
        "slots": "SELECT slot_name, age(xmin) "
                 "FROM pg_replication_slots WHERE xmin IS NOT NULL",
        "long_txn": "SELECT pid, age(backend_xmin) FROM pg_stat_activity "
                    "WHERE backend_xmin IS NOT NULL ORDER BY age(backend_xmin) DESC LIMIT 10",
    }
    pins = {}
    with connections["default"].cursor() as cur:
        for source, sql in queries.items():
            cur.execute(sql)
            pins[source] = cur.fetchall()
    return pins
```
**Complex — wrong**
```python
from django.db import connections


def diagnose_dead_tuples():
    with connections["default"].cursor() as cur:
        cur.execute(
            "SELECT relname, n_dead_tup, autovacuum_count "
            "FROM pg_stat_user_tables ORDER BY n_dead_tup DESC LIMIT 10"
        )
        offenders = cur.fetchall()
    return {"action": "tune autovacuum", "tables": offenders}
```
Why it fails: it reads only per-table dead-tuple counts and prescribes autovacuum tuning without checking whether a `hot_standby_feedback` or dead-slot xmin is pinning VACUUM — which no autovacuum setting can override. Fix: query the three xmin sources and clear the pin before touching autovacuum.

### §6 — WAL-burst producers: every REINDEX/pg_repack/backfill advice carries a warning
**Simple — right**
```python
# Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("catalog", "0041_prev")]
    # Schedule off-peak; verify replica replay lag before/during/after;
    # expect standby query cancellations if reporting runs on replicas during the burst.
    operations = [
        migrations.RunSQL(
            "REINDEX INDEX CONCURRENTLY idx_orders_customer_id;",
            reverse_sql=migrations.RunSQL.noop,
        )
    ]
```
**Simple — wrong** — violates: "Any advice including REINDEX ... MUST carry: schedule off-peak, verify replica replay lag before/during/after, and expect standby query cancellations"
```python
# Django 4.2+
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("catalog", "0041_prev")]
    operations = [
        migrations.RunSQL("REINDEX INDEX idx_orders_customer_id;")
    ]
```
Why it fails: the migration ships a full-rewrite REINDEX with no replication-impact note, runs inside the default atomic transaction, and gives operators no lag-verification step; the WAL burst replays on every physical replica and cancels reporting queries. Fix: attach the off-peak/lag-verification/cancellation warning and drive the burst under a monitored window.

**Complex — right**
```python
import time

from celery import shared_task
from django.db import connections
from django.db.models import F

from catalog.models import Listing


def _replica_lag_seconds():
    with connections["replica"].cursor() as cur:
        cur.execute(
            "SELECT CASE WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() "
            "THEN 0 ELSE EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp()) END"
        )
        (lag,) = cur.fetchone()
    return float(lag or 0)


@shared_task
def backfill_search_rank(batch_size=2000, max_lag_seconds=30):
    # Large UPDATE backfill spikes replay lag on every replica: throttle on measured lag.
    last_pk = 0
    while True:
        ids = list(
            Listing.objects.filter(pk__gt=last_pk, search_rank__isnull=True)
            .order_by("pk").values_list("pk", flat=True)[:batch_size]
        )
        if not ids:
            break
        Listing.objects.filter(pk__in=ids).update(search_rank=F("view_count") * 2)
        last_pk = ids[-1]
        while _replica_lag_seconds() > max_lag_seconds:
            time.sleep(5)
```
**Complex — wrong**
```python
from celery import shared_task
from django.db.models import F

from catalog.models import Listing


@shared_task
def backfill_search_rank():
    Listing.objects.filter(search_rank__isnull=True).update(
        search_rank=F("view_count") * 2
    )
```
Why it fails: one unbounded mass UPDATE writes the whole table's changes as a single WAL flood with no batching and no lag check; the single-process standby replay falls arbitrarily behind and cancels any query running on the replicas. Fix: batch the backfill and gate each batch on measured replica replay lag.

### §7 — Replication slots: set max_slot_wal_keep_size, audit, drop dead ones
**Simple — right**
```sql
SELECT slot_name, active, wal_status, safe_wal_size,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained_wal
FROM pg_replication_slots
ORDER BY pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) DESC;
-- alert: active=false >1h, retained WAL >1GB, wal_status IN ('unreserved','lost')
```
**Simple — wrong** — violates: "Inactive-slot disk growth is invisible in replication-lag dashboards (no `pg_stat_replication` row)"
```sql
-- watches only active streams, so a forgotten inactive slot filling pg_wal is invisible
SELECT application_name, replay_lag FROM pg_stat_replication;
```
Why it fails: a dead slot (`active=false`) retains WAL from `restart_lsn` forward but produces no `pg_stat_replication` row, so a replication-lag dashboard shows nothing while pg_wal fills to disk-full. Fix: monitor `pg_replication_slots.wal_status`/`safe_wal_size` and set a bounded `max_slot_wal_keep_size`.

**Complex — right**
```python
from datetime import timedelta

from django.db import connections
from django.utils import timezone


def reap_dead_slots(inactive_grace=timedelta(hours=1)):
    dropped = []
    with connections["default"].cursor() as cur:
        cur.execute(
            """
            SELECT slot_name, wal_status
            FROM pg_replication_slots
            WHERE active = false
              AND wal_status IN ('unreserved', 'lost')
            """
        )
        candidates = cur.fetchall()
        for slot_name, wal_status in candidates:
            cur.execute("SELECT pg_drop_replication_slot(%s)", [slot_name])
            dropped.append((slot_name, wal_status))
    return dropped
```
**Complex — wrong**
```python
from django.db import connections


def reap_dead_slots():
    dropped = []
    with connections["default"].cursor() as cur:
        cur.execute("SELECT application_name FROM pg_stat_replication")
        streaming = {row[0] for row in cur.fetchall()}
        cur.execute("SELECT slot_name FROM pg_replication_slots")
        for (slot_name,) in cur.fetchall():
            if slot_name not in streaming:
                cur.execute("SELECT pg_drop_replication_slot(%s)", [slot_name])
                dropped.append(slot_name)
    return dropped
```
Why it fails: a slot absent from `pg_stat_replication` is not proof it is dead — a lagging-but-live standby that momentarily has no streaming row would be dropped, breaking it permanently; and it never inspects `wal_status`/`safe_wal_size` to distinguish reclaimable-but-still-usable from truly `'lost'`. Fix: gate drops on `active=false` plus `wal_status IN ('unreserved','lost')`, and bound retention with `max_slot_wal_keep_size`.

### §8 — Aurora vs RDS: identify platform first; Aurora uses page-cache lag
**Simple — right**
```sql
SELECT server_id, replica_lag_in_milliseconds FROM aurora_replica_status();
```
**Simple — wrong** — violates: "Do NOT use `pg_stat_replication`/`pg_wal_lsn_diff` (documented wrong on Aurora)"
```sql
SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS replay_lag_bytes
FROM pg_stat_replication;
```
Why it fails: Aurora writer and readers share one cluster volume — there is no WAL streaming to a replica, so `pg_stat_replication`/`pg_wal_lsn_diff` do not describe real reader lag. Fix: use `aurora_replica_status()` or CloudWatch `AuroraReplicaLag` (page-cache lag in milliseconds).

**Complex — right**
```python
from django.db import connections


def replica_lag_ms():
    with connections["default"].cursor() as cur:
        cur.execute("SELECT version()")
        (version,) = cur.fetchone()
        is_aurora = "aurora" in version.lower()
        if is_aurora:
            cur.execute("SELECT max(replica_lag_in_milliseconds) FROM aurora_replica_status()")
            (lag_ms,) = cur.fetchone()
            return lag_ms
        cur.execute(
            "SELECT max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) / 1e6 "
            "FROM pg_stat_replication"
        )
        (lag_mb,) = cur.fetchone()
        return lag_mb
```
**Complex — wrong**
```python
from django.db import connections


def replica_lag_ms():
    with connections["default"].cursor() as cur:
        cur.execute("ALTER SYSTEM SET max_standby_streaming_delay = %s", ["-1"])
        cur.execute("SELECT pg_reload_conf()")
        cur.execute(
            "SELECT max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) "
            "FROM pg_stat_replication"
        )
        (lag_bytes,) = cur.fetchone()
    return lag_bytes
```
Why it fails: it copies vanilla streaming-replication knobs and the `pg_stat_replication` probe onto Aurora, where `max_standby_streaming_delay` is dead configuration and `pg_wal_lsn_diff` does not measure reader page-cache lag. Fix: branch on `SELECT version()`/`aurora_version()` and use `aurora_replica_status()` on Aurora.
