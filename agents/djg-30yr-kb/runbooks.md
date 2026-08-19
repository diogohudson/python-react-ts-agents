# djg-30yr knowledge base — Incident runbooks — locks, replication, plan cache
Part of the djg-30yr agent. Read IN FULL at every dispatch, together with the other six KB files. Rules are mandatory unless the project's own conventions override them.

## Deadlock diagnosis

### Reading the deadlock report verbatim
Parse 40P01 line-by-line. Structure: `ERROR: deadlock detected` / `DETAIL: Process X waits for <lockmode> on <object>; blocked by process Y.` (one line per cycle edge) / `Process X: <query>` (server log only) / optional `CONTEXT: while locking|updating|deleting tuple (page,offset) in relation "tablename"`. Build the wait cycle from DETAIL edges first. Translate the waited-on `<object>` first: `ShareLock on transaction NNN` = ROW-lock wait (waiter takes ShareLock on holder's XID — does NOT mean `LOCK...IN SHARE MODE`; Greg Sabino Mullane: "the ShareLocks in the logs are on the transaction level"); `ExclusiveLock on tuple (p,o) of relation R` = queued in the in-memory tuple lock — 3+ transactions contending one hot row; `<mode>Lock on relation R` (AccessExclusiveLock/ShareRowExclusiveLock) = table-level DDL/migration.

CONTEXT verbs: `while locking tuple` = SELECT FOR UPDATE; `while updating tuple` = UPDATE; `while inserting index tuple`/`while checking uniqueness` = upsert/get_or_create storm; `while rechecking updated tuple` = EvalPlanQual. If any `Process N:` line is `SELECT 1 FROM ONLY "public"."<parent>" x WHERE "<pk>" OPERATOR(pg_catalog.=) $1 FOR KEY SHARE OF x` → FK-induced deadlock immediately. Postgres kills one victim arbitrarily; the ordering bug is in BOTH code paths. Two processes locking DIFFERENT single rows still deadlock if each earlier held the other's row — the report shows only final statements (Tom Lane: "each one is already holding a lock on the row the other one wants"). Detection: `grep -A8 'deadlock detected' postgresql.log` (capture DETAIL + all Process N: + CONTEXT); `SELECT deadlocks FROM pg_stat_database WHERE datname = current_database();`

Sources: https://www.postgresql.org/docs/current/explicit-locking.html · http://rhaas.blogspot.com/2011/10/deadlocks.html · https://www.bytebase.com/reference/postgres/error/40p01-deadlock-detected/

### Mapping reported queries to Django call sites
Each `Process N: <query>` is the LAST statement of that transaction. The contested lock was taken by an EARLIER statement. Reconstruct full transaction: set `log_statement='all'` with `log_line_prefix` containing `%p` (pid) + `%x` (xid), filter by both PIDs/XIDs (Tom Lane's workflow). Permanently instrument with `application_name` per service (`OPTIONS['application_name']='web'/'celery-heavy'`) and `%a` in log_line_prefix; and adopt sqlcommenter-style SQL comments (route/task name appended to every query) so the `Process N:` line itself names the Django view or Celery task. ORM map: `SELECT...FOR UPDATE`=`select_for_update()`/`update_or_create()`; `FOR NO KEY UPDATE`=`select_for_update(no_key=True)`; `UPDATE t SET every_column=...`=`Model.save()`; `UPDATE...WHERE id IN...CASE`=`bulk_update()`; `INSERT...ON CONFLICT DO UPDATE`=`bulk_create(update_conflicts=True)`; `SELECT 1 FROM ONLY...FOR KEY SHARE OF x`=FK trigger. Finish every diagnosis by reproducing the cycle in two psql sessions. `log_statement='all'` is expensive; scope via `ALTER ROLE app_user SET log_statement='all'` and revert after capture.

Detection: `grep -rn "transaction.atomic\|select_for_update\|update_or_create" api/ | grep -i <table_hint>`; `SHOW log_line_prefix;`

### Live blocking-tree (pg_blocking_pids + pg_locks)
```sql
-- First-responder: who is blocked and by whom
SELECT pid, pg_blocking_pids(pid) AS blocked_by, wait_event_type, wait_event,
       state, now()-xact_start AS xact_age, left(query,120) AS query
FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0;
-- Waiter detail with age (PG14+)
SELECT l.pid, l.locktype, l.mode, l.granted, l.relation::regclass,
       l.transactionid, l.page, l.tuple, now()-l.waitstart AS waiting
FROM pg_locks l WHERE NOT l.granted;
-- locktype: 'transactionid'=row wait, 'tuple'=hot-row queue, 'relation'=DDL
```
Walk `pg_blocking_pids` recursively; kill only the ROOT (`SELECT pg_terminate_backend(<root_pid>)`) — killing a mid-tree waiter frees nothing. A root PID=0 = orphaned two-phase transaction: `SELECT * FROM pg_prepared_xacts;`, fix with COMMIT/ROLLBACK PREPARED. Run diagnostics with `SET statement_timeout='100ms'`. `pg_locks` cannot show which rows a transaction holds — only waiters appear.

Sources: https://postgres.ai/blog/20211018-postgresql-lock-trees · https://www.postgresql.org/docs/current/view-pg-locks.html

### wait_event interpretation
`Lock:transactionid` = normal single-contender row wait. `Lock:tuple` = convoy — multiple waiters on one hot row; count backends per relation. `Lock:relation` = table-level/DDL. `Lock:extend` = mass concurrent INSERT/COPY. `Lock:spectoken` = upsert storm on one unique key. Distinguish `Lock` (heavyweight, deadlock-detectable) from `LWLock` (`buffer_mapping`/`WALWrite` — different playbook). **Critical:** `state='idle in transaction'` is NOT harmless — backend holds all locks but has `wait_event=NULL`. Filtering by `state='active'` structurally hides the root cause.

Detection: `SELECT wait_event, count(*) FROM pg_stat_activity WHERE wait_event_type='Lock' GROUP BY 1 ORDER BY 2 DESC;` · `SELECT pid, state, wait_event_type, wait_event, now()-xact_start AS xact_age, left(query,100) FROM pg_stat_activity WHERE xact_start IS NOT NULL ORDER BY xact_start;`

### Standing capture: log_lock_waits + deadlock_timeout
Set `log_lock_waits=on` everywhere (negligible cost — fires only when wait exceeds `deadlock_timeout`). Log shape: `LOG: process 11367 still waiting for ShareLock on transaction 717 after 1000.108 ms` / `DETAIL: Process holding the lock: 11366. Wait queue: 11367.` / `CONTEXT: while updating tuple (0,2) in relation "foo"` / `STATEMENT: UPDATE foo SET value=3;` — gives holder PID, queue, exact row, blocked statement for every >1s wait. `deadlock_timeout` (default 1s) is dual-purpose: delay before the expensive deadlock check AND the `log_lock_waits` threshold. Lower it (e.g. 200ms) to capture more during investigation. A deadlock always costs ≥`deadlock_timeout` before detection — sub-second p99 endpoints show ~1s+ spikes. `still waiting` lines are waits, not deadlocks; a following `process N acquired...after NNNN ms` means it resolved. Baseline alerting: page when one query blocks 3+ others for 5+ minutes, and alert on any nonzero delta of `pg_stat_database.deadlocks`.

Detection: `SHOW log_lock_waits; SHOW deadlock_timeout;` · `grep -E 'still waiting for|deadlock detected|acquired .*Lock' postgresql.log | sort | uniq -c`

Source: https://www.postgresql.org/docs/current/runtime-config-locks.html · https://pganalyze.com/docs/log-insights/locks/L71

### Finding the root long transaction
```sql
SELECT pid, state, wait_event_type, wait_event,
       now()-xact_start AS xact_age, now()-state_change AS since_state_change, left(query,120)
FROM pg_stat_activity WHERE xact_start IS NOT NULL ORDER BY xact_start LIMIT 15;
-- oldest xact NOT itself waiting = root; `query` shows its last completed statement
SELECT pid, now()-xact_start AS age, query FROM pg_stat_activity
WHERE state='idle in transaction' ORDER BY age DESC;
```
Set `idle_in_transaction_session_timeout` (e.g. 60s) as the structural guard. Under Django, long root transactions come from: ATOMIC_REQUESTS wrapping a slow view, Celery tasks doing network I/O inside `with transaction.atomic():`, or shell sessions that never committed. During deploys, snapshot the tree BEFORE migrations — DDL queued behind a long xact turns every reader into a victim. With pgBouncer transaction pooling, `client_addr` is the pooler; use `application_name` or `SHOW CLIENTS` to attribute the session.

### FK lock rules: FOR KEY SHARE and the child-INSERT vs parent-UPDATE deadlock
Acquisition rules: child INSERT/UPDATE of FK column → RI trigger takes `FOR KEY SHARE` on parent row; child DELETE → `FOR UPDATE`; parent UPDATE of key column → `FOR UPDATE`; `select_for_update()` → `FOR UPDATE`; `select_for_update(no_key=True)` → `FOR NO KEY UPDATE`; `bulk_create(update_conflicts=True)` → always `FOR UPDATE` on conflicting rows.

`FOR KEY SHARE` conflicts ONLY with `FOR UPDATE`. Child inserts are blocked only by: parent DELETE, parent key-column UPDATE, plain `SELECT FOR UPDATE`, and `INSERT...ON CONFLICT DO UPDATE`.

**Canonical FK deadlock:** TX1 and TX2 each INSERT a child of the SAME parent (both acquire `FOR KEY SHARE` — shared, coexists), then each tries a `FOR UPDATE`-class op on that parent. Each upgrade waits on the other's KEY SHARE → cycle. Report shows two `ShareLock on transactionid` waits with RI-trigger query or parent UPDATE as printed statements.

Use `select_for_update(no_key=True)` (Django 3.2+, ticket #30375, PostgreSQL-only) whenever the transaction will not delete the row or change its PK/unique key. `Model.save()` lock strength depends on values actually changing — intermittent FK deadlocks are a sign a unique-indexed value changes only sometimes.

Detection: `grep 'FOR KEY SHARE OF x' postgresql.log` (conclusive FK proof); `grep -rn "select_for_update(" api/ | grep -v no_key`; `grep -rn "update_conflicts=True" api/`

Sources: https://docs.djangoproject.com/en/5.2/ref/models/querysets/#select-for-update · https://code.djangoproject.com/ticket/30375 · https://vladmihalcea.com/postgresql-for-no-key-update/

### Consistent lock-ordering discipline
Any `select_for_update()` matching MORE THAN ONE row MUST carry `.order_by('pk')` — without ORDER BY the executor locks rows in plan-dependent scan order; two workers with different plans lock in opposite orders.

When a workflow locks rows from MULTIPLE tables, define one global acquisition order (alphabetical by table, then ascending pk) and enforce it everywhere.

`select_for_update()` with `select_related()` locks JOINED parent tables too — must pass `of=('self',)` or explicit tuple unless intended. Never call `.update()` on a `select_for_update()` queryset (Django ticket #33516 — QuerySet.update() emits a plain UPDATE with no locking). Correct pattern: `ids = list(qs.select_for_update(skip_locked=True).order_by('pk').values_list('pk', flat=True))` then `Model.objects.filter(pk__in=ids).update(...)`. Prefer `skip_locked=True` (disjoint rows) or `nowait=True` (fail fast) over blocking; they are mutually exclusive (ValueError). `select_for_update()` outside `transaction.atomic()` is a silent no-op on SQLite — concurrency tests must run on Postgres.

`of=()` cannot include nullable side of outer join (NotSupportedError); multi-table inheritance: lock child's `parent_ptr` explicitly, e.g. `of=("self","place_ptr")`.

Detection: `grep -rn "select_for_update" api/ | grep -v "order_by"`; `grep -rn "select_for_update" api/ | grep "select_related" | grep -v "of="`; `grep -rn "select_for_update.*)\.update(" api/`

### Bulk-operation deadlocks
Sort inputs by PK BEFORE `bulk_update()`/`bulk_create()`: `objs.sort(key=lambda o: o.pk)`. Use the lock-first pattern for multi-row UPDATE: `UPDATE t SET ... WHERE id IN (SELECT id FROM t WHERE <cond> ORDER BY id FOR UPDATE)`. For `bulk_create(update_conflicts=True)`: sort rows by the CONFLICT KEY — `ON CONFLICT DO UPDATE` takes `FOR UPDATE` per conflicting row in input order; two batches with different order deadlock. `ON CONFLICT DO NOTHING` is far less deadlock-prone. Batch 500–5,000 sorted rows. Batch-inserting children takes `FOR KEY SHARE` on parent rows in child-input order — sort children by `parent_id` when the parent is contended.

Detection: `grep -rn "bulk_update(\|bulk_create(" api/` — verify a `sorted(..., key=...pk)` precedes each call.

Source: https://chlp8.medium.com/analyzing-a-deadlock-in-postgresql-caused-by-batch-insert-f7a568e83c02

### get_or_create / update_or_create / M2M
`get_or_create` is race-safe only when kwargs are covered by a DB uniqueness constraint (Django docs: "atomic assuming that the database enforces uniqueness"). `update_or_create` internally runs `transaction.atomic + select_for_update` (ticket #28704) — a FULL `FOR UPDATE`, blocking all child INSERTs referencing that row. Keep upsert of a shared key as the FIRST operation in the transaction or isolate it in a short transaction.

M2M `.add()`/`.remove()` takes `FOR KEY SHARE` on both endpoint rows per through row — pass ids sorted: `obj.tags.add(*sorted(tag_ids))`. `.set()` is DELETE+INSERT — sort, or take `select_for_update(no_key=True)` on the owning row first. Two workers running `obj.tags.set()` with reversed tag lists is a reproducible AB/BA deadlock.

`get_or_create` inside `atomic(savepoint=False)` + a failing INSERT → `TransactionManagementError: current transaction is aborted` instead of a clean race recovery.

Detection: `grep -rn "get_or_create\|update_or_create" api/`; `grep -rn "\.add(\|\.remove(\|\.set(" api/ | grep -v sorted`

### Hot-row contention
Signature: `pg_stat_activity` shows convoy — one holder plus N waiters; first waiter `wait_event='transactionid'`, rest `wait_event='tuple'`. Same `(relation, page, tuple)` in `pg_locks locktype='tuple'`. Throughput ceiling ≈ 1/lock-hold-time.

**Mitigation ladder:** (1) `Model.objects.filter(pk=pk).update(counter=F('counter')+1)` — removes multi-statement hold; (2) touch hot row LAST in the transaction; (3) shard into N rows, SUM on read; (4) append-only events + periodic aggregation.

Singleton "settings"/"stats" rows updated by middleware/signals on every request are the most common accidental hot row.

Detection:
```sql
SELECT relation::regclass, page, tuple, count(*) FROM pg_locks
WHERE locktype='tuple' GROUP BY 1,2,3 ORDER BY 4 DESC;  -- same ctid repeatedly = hot row
```
Sources: https://outof.pizza/posts/locks/ · https://www.adyen.com/knowledge-hub/postgresql-hot-updates-part2

### Retry policy: SQLSTATEs and idempotency preconditions
- `40P01` deadlock_detected → RETRY whole transaction (capped exponential backoff + jitter, 2–3 attempts)
- `40001` serialization_failure → RETRY (same policy; mandatory with REPEATABLE READ/SERIALIZABLE)
- `55P03` lock_not_available (NOWAIT/lock_timeout) → retry OR surface "busy, try later"; never silently loop
- `57014` query_canceled (statement_timeout) → do NOT auto-retry; recreates same load
- `23505` unique_violation → control flow (get-or-create race), not retry

Match on psycopg cause: `except OperationalError as e: if isinstance(e.__cause__, (psycopg.errors.DeadlockDetected, psycopg.errors.SerializationFailure)): retry()` (psycopg2: `e.__cause__.pgcode=='40P01'`). Retry the OUTERMOST unit only — the whole transaction rolled back; never retry a single statement inside a broken transaction (Django docs: "The correct way to catch database errors is around an atomic block").

Idempotency preconditions: (a) all side effects deferred via `transaction.on_commit()` (emails/cache writes/Celery must not fire on attempt #1's rollback); (b) function re-fetches rows; (c) no monotonic external effects before commit, or they carry an idempotency key. Use `django-pgtransaction`'s `@pgtransaction.atomic(retry=3)` (decorator-only on outermost atomic; RuntimeError as context manager).

`Celery autoretry_for=(OperationalError,)` without `on_commit` discipline double-sends side effects. `OperationalError` is too broad — includes connection drops where the transaction MAY have committed.

Detection: `grep -rn "except OperationalError\|DeadlockDetected\|40P01\|pgcode" api/`; `grep -rn "send_mail\|delay(\|apply_async\|cache.set" api/` inside atomic without on_commit.

Sources: https://www.postgresql.org/docs/current/errcodes-appendix.html · https://docs.djangoproject.com/en/5.2/topics/db/transactions/ · https://pypi.org/project/django-pgtransaction/

### Long transactions under ATOMIC_REQUESTS as the deadlock amplifier
`ATOMIC_REQUESTS` wraps EVERY view in `transaction.atomic` (Django docs: "wraps every view function in the atomic() decorator") — every row stays locked until the response is computed. External I/O (HTTP, S3, LLM calls, PDF rendering) inside a view directly multiplies lock-hold time.

When diagnosing recurring deadlocks: first list views on the deadlock tables whose p95 latency exceeds ~500ms — transaction duration, not query order, is often the real fix. Exempt slow views with `@transaction.non_atomic_requests`; use minimal explicit `with transaction.atomic():` blocks. Acquire the most contended lock LAST; commit immediately after. Add server-side guards: `idle_in_transaction_session_timeout`, per-role `statement_timeout`, `SET LOCAL lock_timeout='2s'` at start of atomic (handle 55P03 as expected). Signals and middleware run inside the same request transaction — a "fast" view deadlocks because a signal handler updated a counter.

Detection: `grep -n "ATOMIC_REQUESTS" settings/*.py`; `grep -rn "requests\.\|boto3\|openai\|httpx" api/app/**/views*`; `SELECT now()-xact_start AS age, application_name, left(query,100) FROM pg_stat_activity WHERE state<>'idle' ORDER BY age DESC LIMIT 10;`

Sources: https://docs.djangoproject.com/en/5.2/topics/db/transactions/ · https://thebuild.com/blog/2010/10/25/django-and-postgresql-idle-in-transaction-connections/

---
Examples: examples/runbooks--deadlock-diagnosis.md (§N = Nth rule above)

## Replication lag triage

Design-level decisions (read-your-writes routing, Celery on_commit sufficiency, synchronous_commit spectrum, lag-throttled backfill design, reviewer monitoring gate) live in `architecture.md` (replication section). This section covers measurement and triage only.

### Measuring lag on the PRIMARY (pg_stat_replication)
```sql
SELECT application_name, client_addr, state, sync_state,
       pg_wal_lsn_diff(pg_current_wal_lsn(), sent_lsn)   AS send_lag_bytes,
       pg_wal_lsn_diff(pg_current_wal_lsn(), write_lsn)  AS write_lag_bytes,
       pg_wal_lsn_diff(pg_current_wal_lsn(), flush_lsn)  AS flush_lag_bytes,
       pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS replay_lag_bytes
FROM pg_stat_replication;
```
Time-lag intervals: `write_lag` ↔ `remote_write`; `flush_lag` ↔ `on`; `replay_lag` ↔ `remote_apply`. Send/write lag dominating = network/sender bottleneck; flush lag = standby disk fsync; replay lag growing while write/flush flat = replay-bound standby (single recovery process). `state` must be `'streaming'` — a missing row means replication is DOWN; alert on expected-standby-count. `wal_receiver_status_interval` (default 10s) bounds freshness. `write_lag`/`flush_lag`/`replay_lag` go NULL on a fully-caught-up idle system — handle NULL explicitly (coalescing to big = false alarms; coalescing to 0 = masks dead walreceiver). Byte lag ~0 on an idle primary even if the standby is broken — combine with `state='streaming'`.

Detection: `SELECT count(*) FROM pg_stat_replication;` (assert = expected); `SELECT application_name, state, sync_state, write_lag, flush_lag, replay_lag FROM pg_stat_replication;`

Sources: https://www.postgresql.org/docs/current/monitoring-stats.html · https://www.netdata.cloud/guides/postgres/postgres-replication-lag/

### Measuring lag on the STANDBY (idle-primary trap)
```sql
SELECT pg_is_in_recovery();  -- must be true; pg_last_wal_replay_lsn() NULL on non-recovery server
SELECT pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn());  -- receive vs replay bytes
-- Time lag with idle guard (MUST use this form):
SELECT CASE WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn()
            THEN 0
            ELSE EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp())
       END AS lag_seconds;
```
`pg_last_xact_replay_timestamp()` = commit time of LAST replayed transaction; on idle primary, naive `now()-pg_last_xact_replay_timestamp()` grows without bound while true lag is zero. `pg_last_wal_receive_lsn()` NULL = replication down (not "no lag"). `pg_last_xact_replay_timestamp()` advances only on commit/abort — a large non-transactional WAL stretch (index build replay) keeps it stale while replay progresses. Robust monitoring needs BOTH primary-side and standby-side probes.

Sources: https://www.postgresql.org/docs/current/functions-admin.html · https://www.netdata.cloud/guides/postgres/postgres-replication-lag/

### Standby query-conflict taxonomy
Error: SQLSTATE 40001 (`serialization_failure`), message `canceling statement due to conflict with recovery` — SAME code as serializable conflicts; triage the DETAIL line.

Five conflict causes: (1) **snapshot** — VACUUM removing rows a standby snapshot can still see (also fired by setting visibility-map all-visible bits); (2) **lock** — `AccessExclusiveLock` replay from primary DDL/LOCK; (3) **buffer-pin** — startup process needs a pinned buffer; (4) **tablespace** — dropped tablespace used by standby temp files; (5) **DROP DATABASE** — disconnects standby sessions immediately, ignoring `max_standby_streaming_delay`.

Attribute by cause:
```sql
SELECT datname, confl_snapshot, confl_lock, confl_bufferpin, confl_tablespace,
       confl_deadlock, confl_active_logicalslot
FROM pg_stat_database_conflicts ORDER BY confl_snapshot + confl_lock + confl_bufferpin DESC;
```
Fix the dominant column. Enable `log_recovery_conflict_waits=on` to see conflicts that stall replay without cancelling. A session with `state='idle in transaction'` on the standby is TERMINATED (not just the statement) by replayed DDL. Require 40001 retry-once on all standby-executed statements.

Sources: https://www.postgresql.org/docs/current/hot-standby.html · https://pganalyze.com/docs/log-insights/standby/B95

### max_standby_streaming_delay vs hot_standby_feedback vs retries
Three levers — pick per standby role: (a) raise `max_standby_streaming_delay` (default 30s; -1=wait forever) — queries survive, replay LAG GROWS; (b) `hot_standby_feedback=on` (default off) — ships oldest snapshot xmin to primary so VACUUM keeps those rows, eliminating snapshot conflicts at cost of PRIMARY BLOAT; (c) keep defaults and retry SQLSTATE 40001.

HA-failover standbys: low delay (even 0). Analytics/reporting standbys: high delay or -1 or feedback, never serve failover traffic.

`max_standby_streaming_delay` is NOT a per-query grace period — it caps total apply delay since WAL was RECEIVED. One slow query burning the budget leaves near-zero grace for subsequent conflicting queries. `max_standby_archive_delay` (also 30s default) is the archive-recovery knob (per WAL segment).

`hot_standby_feedback` does NOT prevent lock conflicts (replayed DDL), buffer-pin conflicts, or database/tablespace drops — if `confl_lock`/`confl_bufferpin` dominates, enabling it changes nothing. Feedback sent at most once per `wal_receiver_status_interval` (10s); dies with walreceiver connection — flaky networks re-introduce cancellations. `hot_standby_feedback` + `recovery_min_apply_delay` multiplies primary bloat. Setting delay=-1 on a failover standby lets a stuck query hold replay indefinitely.

Detection: `SELECT name, setting FROM pg_settings WHERE name IN ('hot_standby_feedback','max_standby_streaming_delay','max_standby_archive_delay','wal_receiver_status_interval');`

Sources: https://www.postgresql.org/docs/current/runtime-config-replication.html · https://www.enterprisedb.com/blog/why-hotstandbyfeedback-can-be-misleading

### hot_standby_feedback xmin-bloat mimicking broken autovacuum
Before blaming autovacuum for dead-tuple accumulation, run the full xmin-horizon triage:
```sql
-- Hot-standby feedback:
SELECT application_name, backend_xmin, age(backend_xmin) FROM pg_stat_replication WHERE backend_xmin IS NOT NULL;
-- Replication slots:
SELECT slot_name, xmin, catalog_xmin, age(xmin) FROM pg_replication_slots WHERE xmin IS NOT NULL;
-- Long transactions:
SELECT pid, backend_xmin, age(backend_xmin), state FROM pg_stat_activity WHERE backend_xmin IS NOT NULL ORDER BY age(backend_xmin) DESC LIMIT 10;
```
Any of the three pins VACUUM. In cascaded replication, feedback propagates upstream — a leaf analytics replica can bloat the primary two hops away. Symptom: `VACUUM (VERBOSE)` reports "dead but not yet removable" tuples while autovacuum appears healthy. Isolation options: dedicated standby with `hot_standby_feedback=on` (accept quantified bloat) OR delay-tolerant standby with `max_standby_streaming_delay=-1` and NO feedback.

Sources: https://www.postgresql.org/docs/current/view-pg-replication-slots.html · https://repost.aws/questions/QU1wrMgvTFTQqvDkJF9T0TXQ/rds-postgres-hot-standby-feedback-not-preventing-recovery-conflict

### WAL-burst producers: replay lag spikes
These operations spike replay lag on EVERY physical replica: CREATE INDEX (CONCURRENTLY included — reduces locking, NOT WAL volume), REINDEX, VACUUM FULL, pg_repack (rewrites whole table+indexes through WAL), CLUSTER, mass UPDATE/DELETE backfills, aggressive vacuum truncation.

Full-page writes amplify bursts: with `full_page_writes=on` (default), first touch of each 8kB page after a checkpoint logs the ENTIRE page. Tomas Vondra measured 2GB WAL with BIGSERIAL vs 40GB with random UUIDv4 (~20×) purely from FPI scatter. Set `wal_compression=on` to compress full-page images (shrinks disk AND streamed bytes). Standby replay is a SINGLE process; on PG15+ enable `recovery_prefetch` and raise `maintenance_io_concurrency` on the standby (Citus benchmark: lag zeroed at concurrency=32). Tune `max_wal_size`/`checkpoint_timeout` so checkpoints are time-triggered, not WAL-triggered.

**Any advice including REINDEX, pg_repack, VACUUM FULL, or large data migration MUST carry:** "schedule off-peak, verify replica replay lag before/during/after, and expect standby query cancellations if reporting runs on replicas during the burst." pg_repack's final swap takes an `AccessExclusiveLock` that replays as a lock conflict, cancelling standby queries regardless of `hot_standby_feedback`.

Detection: `SELECT wal_records, wal_fpi, wal_bytes FROM pg_stat_wal;` (high `wal_fpi` share = FPI amplification); during maintenance every 30s: `SELECT application_name, replay_lag, pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS bytes FROM pg_stat_replication;`; on PG15+ standby: `SELECT * FROM pg_stat_recovery_prefetch;`; `SHOW wal_compression; SHOW full_page_writes; SHOW max_wal_size;`

Sources: https://www.2ndquadrant.com/en/blog/on-the-impact-of-full-page-writes/ · https://thebuild.com/blog/change-this-wal_compression/ · https://www.citusdata.com/blog/2022/11/10/reducing-replication-lag-with-io-concurrency-in-pg15/

### Replication slots: WAL retention, disk-full, vacuum blocking
A slot retains WAL from `restart_lsn` forward even when `active=false` — a forgotten slot (decommissioned replica, dead Debezium/logical consumer) fills pg_wal until the primary's disk is full. Audit slots routinely; `pg_drop_replication_slot()` dead ones.

Set `max_slot_wal_keep_size` (default -1 = UNLIMITED) to a bounded value — a stuck slot invalidates itself instead of filling the disk. Monitor `wal_status`: `'reserved'`→`'extended'`→`'unreserved'`→`'lost'`. `wal_status='lost'` = consumer can never resume, standby must be rebuilt. `safe_wal_size` = bytes of headroom before `'lost'` (NULL when unlimited or already lost). Slots also pin `xmin`/`catalog_xmin` — a dead logical slot bloats the primary exactly like `hot_standby_feedback`. Without a slot, a lagging standby whose WAL is recycled breaks with `requested WAL segment has already been removed`. `max_slot_wal_keep_size` protects disk by SACRIFICING the replica — alert on `safe_wal_size` shrinking before invalidation. Inactive-slot disk growth is invisible in replication-lag dashboards (no `pg_stat_replication` row).

Detection:
```sql
SELECT slot_name, slot_type, active, wal_status, safe_wal_size,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained_wal
FROM pg_replication_slots ORDER BY pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) DESC;
-- Alert on: active=false >1h, retained WAL >1GB, wal_status IN ('unreserved','lost')
SELECT name, setting FROM pg_settings WHERE name IN ('max_slot_wal_keep_size','wal_keep_size');
```

Sources: https://www.postgresql.org/docs/current/view-pg-replication-slots.html · https://www.postgresql.org/docs/current/runtime-config-replication.html

### Aurora vs RDS: different lag physics, same cancellation error
**Identify platform first:** `SELECT version();` then `SELECT aurora_version();` before choosing the lag playbook.

**RDS for PostgreSQL:** real physical streaming replication — all of this section's playbook applies (pg_stat_replication, max_standby_streaming_delay, hot_standby_feedback, slots).

**Aurora PostgreSQL:** writer and readers share one cluster volume; "ReplicaLag" = reader's PAGE-CACHE lag vs writer in milliseconds. Storage is always current. Do NOT use `pg_stat_replication`/`pg_wal_lsn_diff` (documented wrong on Aurora). Use CloudWatch `AuroraReplicaLag` or:
```sql
SELECT * FROM aurora_replica_status();  -- replica_lag_in_milliseconds
```
Recovery-conflict cancellations STILL happen on Aurora readers — AWS documents `canceling statement due to conflict with recovery` plus Aurora-specific variants (`User query may not have access to page data due to replica disconnect`, `User query might have tried to access a file that no longer exists`). Django-side retry-on-40001 and read-your-writes pinning are required. Aurora reader restarts are a normal failure mode (near XID wraparound, blocked recovery, second online recovery needed). Aurora's page-cache lag is small but NOT zero — read-your-writes race exists. Copying vanilla knobs (max_standby_streaming_delay) onto Aurora produces dead configuration.

Deleting an Aurora replica gives running statements only a 3-minute grace period — long reports on a reader being scaled in are killed.

Sources: https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/AuroraPostgreSQL.Replication.html · https://repost.aws/knowledge-center/aurora-postgresql-read-replica-troubleshooting

---
Examples: examples/runbooks--replication-lag-triage.md (§N = Nth rule above)

## psycopg3 & plan cache

### Django's safe-by-default psycopg3 config
Django 4.2+ defaults to CLIENT-side binding: psycopg3 cursor subclasses `ClientCursor`, which merges parameters into SQL on the client and uses the SIMPLE query protocol (like psycopg2). Django's backend explicitly disables auto-prepare: `conn_params["prepare_threshold"] = conn_params.pop("prepare_threshold", None)` with comment "Disable prepared statements by default to keep connection poolers working." Under stock Django + psycopg3, NO protocol-level prepared statements exist — `ClientCursor` does not support them, and `prepare_threshold=None` disables them anyway. The generic-plan trap cannot fire from the ORM in this configuration.

The trap re-enters through exactly three doors: (1) `OPTIONS: {"server_side_binding": True, "prepare_threshold": <int>}` in settings; (2) raw `psycopg.connect()` in scripts/Celery/management commands (psycopg default = `prepare_threshold=5`, auto-prepare ON); (3) other stacks sharing the DB (JDBC `prepareThreshold`, PL/pgSQL).

`server_side_binding=True` alone does NOT enable prepared statements — it switches to the extended query protocol with unnamed statements (planned fresh at Bind with real values). Only `prepare_threshold=<int>` creates NAMED statements entering the 5-execution generic-plan heuristic.

Version matrix: Django 4.2 = first psycopg3 support; requires psycopg 3.1.12+. Django 5.1+ `OPTIONS: {"pool": True}` = psycopg3-only, raises `ImproperlyConfigured` under psycopg2.

Detection: `grep -rn "server_side_binding\|prepare_threshold\|\"pool\"" settings/`; `grep -rn "psycopg.connect\|psycopg2.connect" --include='*.py' .`; in Django shell: `from django.db import connection; connection.ensure_connection(); print(connection.connection.prepare_threshold, connection.connection.cursor_factory)` — expect `(None, ClientCursor subclass)`.

Sources: https://docs.djangoproject.com/en/5.2/ref/databases/ · https://raw.githubusercontent.com/django/django/main/django/db/backends/postgresql/base.py

### server_side_binding=True: incompatibilities
`OPTIONS: {"server_side_binding": True}` switches to psycopg's default `Cursor`; query text and parameters travel separately via Parse/Bind/Execute. Ignored under psycopg2. Raw-SQL patterns that break (must flag in review): parameters in non-parameterizable commands (`SET TimeZone TO %s` → use `SELECT set_config(...)`; `NOTIFY %s,%s` → `SELECT pg_notify(%s,%s)`); multiple statements in one `execute()` with parameters; `WHERE id IN %s` with a tuple (rewrite to `id=ANY(%s)` with a list); `field IS %s` (rewrite to `field IS NOT DISTINCT FROM %s`). ORM generates compatible SQL either way; risk surface is exclusively `cursor.execute()` raw SQL, `.raw()` querysets, `RunSQL` migrations, and third-party apps. Grep coverage matters more than test coverage — cron-only or migration-only raw SQL paths go untested.

Detection: `grep -rnE "IN %s|IS %s|SET [A-Za-z_]+ TO %s|NOTIFY %s" --include='*.py' .`; `grep -rnE "execute\(.*;.*%s" --include='*.py' .`

### psycopg3 auto-prepare mechanics
Raw psycopg3 defaults (from `psycopg/_preparing.py`): `prepare_threshold=5`, `prepared_max=100`. A query is server-PREPAREd after being executed more than threshold times on THAT connection; `prepare_threshold=None` disables. Per-execute override: `cursor.execute(sql, params, prepare=True/False/None)`. Prepared statements are strictly PER SERVER SESSION — each connection flips independently at its own execution count. Eviction: when more than `prepared_max` distinct statements exist, LRU is DEALLOCATEd (psycopg <3.2 sends SQL `DEALLOCATE` — this exact behavior breaks PgBouncer; psycopg 3.2+ allows `prepared_max=None` to disable deallocation).

In Django: re-enabling = `OPTIONS: {"prepare_threshold": 5}` but only has protocol effect WITH `server_side_binding=True` (ClientCursor path does not support prepared statements). With Django 5.1 `"pool": True`, long-lived pooled connections accumulate up to `prepared_max` named statements per connection — long-lived + prepared = exact precondition for generic-plan flip; review both settings together.

Detection:
```sql
-- Run on THE SAME connection (django dbshell won't do; use shell_plus/connection.cursor()):
SELECT name, statement, prepare_time, generic_plans, custom_plans FROM pg_prepared_statements;
-- Auto-prepared names are _pg3_0, _pg3_1, ... — their presence proves auto-prepare is live
```

Sources: https://raw.githubusercontent.com/psycopg/psycopg/master/docs/advanced/prepare.rst · https://www.psycopg.org/psycopg3/docs/advanced/prepare.html

### The generic-plan trap: PostgreSQL's 5-execution heuristic
**Exact heuristic** (PG PREPARE docs, `plan_cache_mode=auto`): "the first five executions are done with custom plans and the average estimated cost of those plans is calculated. Then a generic plan is created and its estimated cost is compared to the average custom-plan cost. Subsequent executions use the generic plan if its cost is not so much higher than the average custom-plan cost as to make repeated replanning seem preferable." Flip happens ON THE 6TH EXECUTION, per session.

With no parameter value, the planner uses generic selectivity (e.g. 1/ndistinct for equality). On skewed data the generic ESTIMATED cost can undercut custom-plan estimated cost while its ACTUAL cost is 10–1,000× worse. Once flipped, `plan_cache_mode=auto` never re-evaluates: generic plan stays until DEALLOCATE, session end, or plan invalidation (DDL/ANALYZE). This heuristic applies to ALL cached plans: protocol-level named statements, SQL PREPARE, and PL/pgSQL — a Django app with `prepare_threshold=None` can still hit it inside a PL/pgSQL function. Stale statistics or low `default_statistics_target` raises flip probability.

Signature symptom = BIMODALITY: fast on fresh connections (executions 1–5), slow afterwards; or catastrophic on skewed parameter values. Average-based dashboards hide it; connection recycling masks/unmasks it. `force_generic_plan` as a "fix" locks in the mis-estimated plan permanently — highest-risk value, needs per-statement EXPLAIN proof.

Detection:
```sql
PREPARE q(int) AS SELECT ... WHERE col=$1;
EXPLAIN (ANALYZE) EXECUTE q(skewed_value);  -- 6 times; plan changes on run 6
EXPLAIN (GENERIC_PLAN) SELECT ... WHERE col=$1;  -- PG16+: shows generic plan directly
SELECT name, generic_plans, custom_plans FROM pg_prepared_statements;  -- PG14+, session-local
SHOW plan_cache_mode;
SELECT n_distinct, most_common_vals, most_common_freqs FROM pg_stats WHERE tablename='...' AND attname='...';
```

Sources: https://www.postgresql.org/docs/current/sql-prepare.html · https://richyen.com/postgres/2026/03/30/plan_cache_mode.html · https://vladmihalcea.com/postgresql-plan-cache-mode/ · https://www.cybertec-postgresql.com/en/explain-generic-plan-postgresql-16/

### Diagnosing "same query, sometimes slow"
First: is ANY layer creating named prepared statements? (psycopg `prepare_threshold` set, raw psycopg scripts, JDBC, PL/pgSQL.) If no → not this class.

`pg_stat_statements` playbook — bimodal latency fingerprint:
```sql
SELECT queryid, calls, mean_exec_time, stddev_exec_time, min_exec_time, max_exec_time
FROM pg_stat_statements ORDER BY stddev_exec_time / GREATEST(mean_exec_time,0.001) DESC LIMIT 20;
```
`pg_stat_statements` cannot show which plan ran — enable `auto_explain` (`auto_explain.log_min_duration=<threshold>`, `auto_explain.log_analyze=on`). A logged plan with `$1` symbols in Filter/Index Cond = GENERIC plan; literal values = custom plan. Note: `pg_stat_statements` query text shows `$1` for all parameterized queries under extended protocol — that does NOT indicate generic plan; only EXPLAIN/auto_explain plan output with `$N` in node conditions does.

**Fix menu (in order):** (1) rewrite/re-model the skewed predicate (partial index, extended statistics) so BOTH plans work; (2) `ALTER ROLE app_user SET plan_cache_mode=force_custom_plan;` — user-settable GUC evaluated at EXECUTION time, takes effect on already-prepared statements, zero-downtime kill switch (existing pooled sessions need connection recycle); (3) `prepare_threshold=None` or per-query `prepare=False`; (4) `force_generic_plan` only with per-statement proof, never globally.

Detection: `SELECT rolname, rolconfig FROM pg_roles WHERE rolconfig::text LIKE '%plan_cache_mode%';`; `grep '\$[0-9]' postgresql.log` after enabling auto_explain.

Sources: https://www.postgresql.org/docs/current/runtime-config-query.html · https://richyen.com/postgres/2026/03/30/plan_cache_mode.html · https://postgres.fm/episodes/custom-vs-generic-plan

### PgBouncer transaction-mode × psycopg3 prepared statements
Root mechanism: prepared statements live in the SERVER session, but transaction pooling remaps client↔server per transaction. Two canonical failure signatures: `InvalidSqlStatementName: prepared statement "_pg3_0" does not exist` (client thinks it prepared; got different server session) and `DuplicatePreparedStatement: prepared statement "_pg3_0" already exists` (server recycled to a client that re-prepares).

Default stance: prepared statements OFF behind any transaction/statement-mode pooler unless the full support matrix is proven.

**PgBouncer timeline (changelog-verified):** 1.21.0 (2023-10-16) = protocol-level named-statement support via `max_prepared_statements` (default 0=disabled); 1.22.0 (2024-01-31) = `DEALLOCATE ALL`/`DISCARD ALL` support; 1.22.1 (2024-03-04) = COPY-related fix; 1.24.0 (2025-01-10) = default flipped to `max_prepared_statements=200` (ON by default). Upgrading to 1.24+ silently enables it without any app deploy.

PgBouncer only intercepts PROTOCOL-level prepare (renames to `PGBOUNCER_{unique_id}`); SQL-level `PREPARE`/`EXECUTE`/`DEALLOCATE` strings are forwarded verbatim — remains unsafe. psycopg <3.2's SQL `DEALLOCATE`-based eviction breaks even with `max_prepared_statements` set.

**Full support matrix:** psycopg >= 3.2 AND PgBouncer >= 1.22 AND `max_prepared_statements > 0` AND libpq from PostgreSQL 17+ (for protocol-level Close instead of SQL DEALLOCATE). If libpq <17 but PgBouncer >=1.22: set `prepared_max=None` (3.2+). Anything less → `prepare_threshold=None`.

Django + transaction pooling also requires `DISABLE_SERVER_SIDE_CURSORS=True` or wrapping `QuerySet.iterator()` in `atomic()`. After schema migrations, recycle PgBouncer server connections (column type changes can surface as prepared-statement type errors). Django `"pool": True` → PgBouncer transaction mode = two poolers stacked: REJECT.

Detection: `grep -c '_pg3_' app_error.log`; PgBouncer: `SHOW CONFIG;` + `SHOW VERSION;`; `python -c "import psycopg; print(psycopg.__version__, psycopg.pq.version())"` (pq.version() >= 170000 required); `grep -rn "pool_mode" pgbouncer.ini`.

Sources: https://raw.githubusercontent.com/psycopg/psycopg/master/docs/advanced/prepare.rst · https://www.pgbouncer.org/changelog.html · https://raw.githubusercontent.com/django/django/main/docs/ref/databases.txt

### Safe configuration matrix
Django 5.1+ `OPTIONS: {"pool": True}` requires `psycopg[pool]`; raises `ImproperlyConfigured` under psycopg2. `pool` and `CONN_MAX_AGE!=0` are mutually exclusive (`ImproperlyConfigured: Pooling doesn't support persistent connections`). Size the pool explicitly — each worker process gets its OWN `psycopg_pool`; total connections = processes × max_size; compute against `max_connections`.

**Approved combinations:**
- **(A) Django pool → Postgres direct:** prepared statements allowed if enabled and plan-flip-audited; add `max_lifetime` and `plan_cache_mode` decision (long-lived sessions = flips persist).
- **(B) No client pool → PgBouncer session mode:** prepared statements allowed; `DISCARD ALL` on `server_reset_query` cleans them.
- **(C) No client pool → PgBouncer transaction mode:** `prepare_threshold=None` UNLESS full psycopg 3.2/PgBouncer 1.22+/libpq 17/`max_prepared_statements>0` matrix proven; `DISABLE_SERVER_SIDE_CURSORS=True`.
- **(D) Django pool → PgBouncer transaction mode: REJECT.**

Under any transaction-pooling layer, verify no code relies on session state: `SET`/`SET LOCAL` outside atomic, advisory locks across transactions, temp tables, `LISTEN`/`NOTIFY`. Native pooling makes flips sticky-per-connection ("only some requests are slow, until restart"). `psycopg_pool` opens `min_size` connections per PROCESS at startup — multiplies silently with prefork servers.

Detection: `grep -rn "CONN_MAX_AGE\|'pool'\|\"pool\"" settings/`; `SELECT count(*), state FROM pg_stat_activity WHERE application_name LIKE '%django%' GROUP BY state;`

Sources: https://raw.githubusercontent.com/django/django/main/docs/releases/5.1.txt · https://code.djangoproject.com/ticket/35685 · https://www.psycopg.org/psycopg3/docs/api/pool.html

### psycopg2→psycopg3 migration gotchas
**Package rename:** `psycopg2`/`psycopg2-binary` → `psycopg[binary]` or `psycopg[c]`. Django picks psycopg3 if importable — pin explicitly so CI and prod agree.

**Exception handling breaks silently:** `except psycopg2.errors.UniqueViolation` / `psycopg2.OperationalError` never fire under psycopg3. Catch `django.db.utils.*` (`IntegrityError`, `OperationalError`) or `psycopg.errors.*`.

**Removed/changed APIs (grep for each):**
- `psycopg2.extras.execute_values` → `cursor.executemany()` (psycopg 3.1+: pipeline mode, supports RETURNING)
- `RealDictCursor`/`NamedTupleCursor` → `row_factory=dict_row/namedtuple_row`
- `callproc()` → `SELECT func(...)`/`CALL proc(...)`
- `cursor.mogrify()` → ClientCursor only
- `copy_from`/`copy_to`/`copy_expert` → `with cursor.copy(...) as copy:` block API
- `psycopg2.extensions.register_adapter`/`AsIs` → custom `Dumper`/`Loader` classes
- `OPTIONS: {"isolation_level": psycopg2.extensions.ISOLATION_LEVEL_*}` → use `django.db.backends.postgresql.psycopg_any.IsolationLevel`

**Semantics changes:** `with connection:` in psycopg3 CLOSES the connection at block exit (psycopg2 only ended the transaction); "infinity" dates/timestamps raise overflow (need custom Loader); `json`/`jsonb` needs `psycopg.types.json.Json`/`Jsonb` wrapper — raw dicts not auto-adapted. Pipeline mode caveats: COPY not supported inside pipeline; one failed statement aborts the batch with `PipelineAborted`. Third-party packages importing `psycopg2` directly keep using the old driver while Django uses the new one — two drivers in one process.

Performance: psycopg3's wins are pipeline mode and optional binary protocol. Client-side-binding Django is protocol-equivalent to psycopg2 — do not promise ORM speedups; require a benchmark.

Detection: `grep -rn "import psycopg2\|from psycopg2" --include='*.py' .`; `grep -rnE "execute_values|RealDictCursor|callproc|copy_expert|register_adapter|extras.Json|mogrify" --include='*.py' .`; `grep -rnE "except .*psycopg2" --include='*.py' .`; `pipdeptree -r -p psycopg2,psycopg2-binary`

Sources: https://raw.githubusercontent.com/psycopg/psycopg/master/docs/basic/from_pg2.rst · https://raw.githubusercontent.com/psycopg/psycopg/master/docs/advanced/pipeline.rst

### Reviewer checklist and canary plan (psycopg2→3 switch + prepared-statement enablement)
**Pre-approval checklist (evidence required, not assertions):**
1. Requirements pin `psycopg[binary|c]>=3.1.12`; `psycopg2*` removed including transitive
2. grep results for direct psycopg2 imports/APIs attached
3. `OPTIONS` diff reviewed for `server_side_binding`/`prepare_threshold`/`pool`/`isolation_level` as a SET, with configuration-matrix row identified
4. If any pooler in path: PgBouncer version + `pool_mode` + `max_prepared_statements` + libpq version recorded
5. `CONN_MAX_AGE=0` if `pool` is set
6. Raw-SQL audit for extended-protocol incompatibilities if `server_side_binding=True`
7. Statement on who enables prepared statements — default must remain `prepare_threshold=None` behind transaction pooling

**Canary plan for driver swap:** snapshot `pg_stat_statements` (queryid, calls, mean_exec_time, stddev_exec_time, max_exec_time) before rollout; deploy to canary; compare per-queryid mean AND stddev after ≥1h. Driver swap alone (client binding, no prepare) should be plan-neutral — any queryid whose stddev/mean ratio jumps is a red flag.

**Canary plan when ENABLING prepared statements:** additionally: (a) enable `auto_explain.log_min_duration` on canary DB user; (b) after warmup, sample `pg_prepared_statements` on live connections (generic_plans/custom_plans); (c) run `EXPLAIN (GENERIC_PLAN)` (PG16+) or `PREPARE`/`EXECUTE×6` on top-N ORM queries against production-scale data; any query whose generic plan changes join order/scan type gets `prepare=False`; (d) pre-stage kill switch: `ALTER ROLE app SET plan_cache_mode=force_custom_plan` tested in staging.

Watch after rollout: `_pg3_` errors in app logs (pooler incompatibility), `prepared statement ... already exists/does not exist`, latency bimodality per queryid, server memory growth ∝ connections × `prepared_max`. **Rollback:** revert `OPTIONS` (prepare_threshold→None / server_side_binding→remove) = app restart only; `ALTER ROLE plan_cache_mode` requires connection recycling on pooled sessions — include pool-drain step.

"Enable Django 5.1 pooling" is NOT a one-line settings change — it forces driver migration, changes connection lifetime, interacts with `CONN_MAX_AGE`, multiplies connections per worker: treat as four changes. Compare p99/stddev in the canary, not just mean — a 100× regression on 2% of parameter values disappears in the mean.

Detection: `SELECT queryid, calls, mean_exec_time, stddev_exec_time FROM pg_stat_statements;` stored with `pg_stat_statements_reset()` at cutover; `SELECT rolname, rolconfig FROM pg_roles WHERE rolconfig IS NOT NULL;`; log alert: `prepared statement "(_pg3_[0-9]+|PGBOUNCER_[0-9]+)" (does not exist|already exists)`

Sources: https://www.postgresql.org/docs/current/sql-prepare.html · https://raw.githubusercontent.com/psycopg/psycopg/master/docs/advanced/prepare.rst · https://www.pgbouncer.org/changelog.html · https://raw.githubusercontent.com/django/django/main/django/db/backends/postgresql/base.py
Examples: examples/runbooks--psycopg3-plan-cache.md (§N = Nth rule above)
