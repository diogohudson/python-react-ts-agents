# djg-30yr examples — dba.md § Multicolumn index ordering
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Leftmost-prefix rule: reject composite index whose leading column

**Simple — right**
```python
from django.db import models


class Event(models.Model):
    tenant_id = models.BigIntegerField()
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['tenant_id', 'created_at'], name='event_tenant_created_idx'),
        ]
```

**Simple — wrong** — violates: "Reject any composite index whose leading column is not filtered by target queries."
```python
from django.db import models


class Event(models.Model):
    tenant_id = models.BigIntegerField()
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['created_at', 'tenant_id'], name='event_created_tenant_idx'),
        ]


def query(tenant_id):
    return Event.objects.filter(tenant_id=tenant_id)
```
Why it fails: the query filters `tenant_id` alone, but the index leads with `created_at`; B-tree navigation starts at the leading column, so `WHERE tenant_id=?` cannot use the index prefix and falls to a Seq Scan. Fix: lead the index with the equality-filtered column — `fields=['tenant_id', 'created_at']`.

**Complex — right**
```python
from django.db import models
from rest_framework import viewsets
from rest_framework.response import Response


class AuditEntryQuerySet(models.QuerySet):
    def for_org_since(self, org_id, since):
        return self.filter(organization_id=org_id, occurred_at__gte=since)


class AuditEntry(models.Model):
    organization = models.ForeignKey('accounts.Organization', on_delete=models.CASCADE, related_name='audit_entries')
    occurred_at = models.DateTimeField()
    action = models.CharField(max_length=64)

    objects = AuditEntryQuerySet.as_manager()

    class Meta:
        indexes = [
            models.Index(fields=['organization', 'occurred_at'], name='audit_org_occurred_idx'),
        ]


class AuditEntryViewSet(viewsets.ViewSet):
    def list(self, request):
        rows = AuditEntry.objects.for_org_since(
            request.query_params['org'],
            request.query_params['since'],
        )
        return Response(list(rows.values('id')))
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import viewsets
from rest_framework.response import Response


class AuditEntry(models.Model):
    organization = models.ForeignKey('accounts.Organization', on_delete=models.CASCADE, related_name='audit_entries')
    occurred_at = models.DateTimeField()
    action = models.CharField(max_length=64)

    class Meta:
        indexes = [
            models.Index(fields=['occurred_at', 'organization'], name='audit_occurred_org_idx'),
        ]


class AuditEntryViewSet(viewsets.ViewSet):
    def list(self, request):
        rows = AuditEntry.objects.filter(
            organization_id=request.query_params['org'],
            occurred_at__gte=request.query_params['since'],
        )
        return Response(list(rows.values('id')))
```
Why it fails: the endpoint always filters `organization_id` by equality, but the index leads with `occurred_at`; the leading column is never a bare-equality predicate, so the tenant-scoping filter cannot navigate the index and the per-org scan reads every organization's rows. Fix: reorder to `fields=['organization', 'occurred_at']` so the equality-scoped leading column drives navigation.

### §2 — Order: equality predicates first, range/inequality last

**Simple — right**
```python
from django.db import models


class Reading(models.Model):
    sensor_id = models.BigIntegerField()
    recorded_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['sensor_id', 'recorded_at'], name='reading_sensor_recorded_idx'),
        ]


def recent(sensor_id, since):
    return Reading.objects.filter(sensor_id=sensor_id, recorded_at__gt=since)
```

**Simple — wrong** — violates: "equality predicates first, range/inequality last ... never reversed."
```python
from django.db import models


class Reading(models.Model):
    sensor_id = models.BigIntegerField()
    recorded_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['recorded_at', 'sensor_id'], name='reading_recorded_sensor_idx'),
        ]


def recent(sensor_id, since):
    return Reading.objects.filter(sensor_id=sensor_id, recorded_at__gt=since)
```
Why it fails: the range predicate `recorded_at > ?` is the leading column, so once the scan enters the range it can no longer use `sensor_id` as an Index Cond — `sensor_id` degrades to a per-row Filter across the whole time window. Fix: put the equality column first — `fields=['sensor_id', 'recorded_at']`.

**Complex — right**
```python
from django.db import models


class Shipment(models.Model):
    warehouse = models.ForeignKey('inventory.Warehouse', on_delete=models.CASCADE, related_name='shipments')
    status = models.CharField(max_length=32)
    dispatched_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['warehouse', 'status', 'dispatched_at'], name='ship_wh_status_disp_idx'),
        ]


class ShipmentQuerySet(models.QuerySet):
    def pending_since(self, warehouse_id, cutoff):
        return self.filter(
            warehouse_id=warehouse_id,
            status='pending',
            dispatched_at__gte=cutoff,
        )
```

**Complex — wrong**
```python
from django.db import models


class Shipment(models.Model):
    warehouse = models.ForeignKey('inventory.Warehouse', on_delete=models.CASCADE, related_name='shipments')
    status = models.CharField(max_length=32)
    dispatched_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['warehouse', 'dispatched_at', 'status'], name='ship_wh_disp_status_idx'),
        ]


class ShipmentQuerySet(models.QuerySet):
    def pending_since(self, warehouse_id, cutoff):
        return self.filter(
            warehouse_id=warehouse_id,
            status='pending',
            dispatched_at__gte=cutoff,
        )
```
Why it fails: the range column `dispatched_at` sits ahead of the equality column `status`; once the scan opens the `dispatched_at >= cutoff` range, `status='pending'` can no longer be an Index Cond and every row in the time window is heap-filtered. Fix: place both equality columns first and the single range column last — `fields=['warehouse', 'status', 'dispatched_at']`.

### §3 — Leading column maximizes reuse: (A,B) makes separate (A) redundant

**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey('billing.Account', on_delete=models.CASCADE, related_name='invoices', db_index=False)
    issued_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['account', 'issued_at'], name='invoice_account_issued_idx'),
        ]
```

**Simple — wrong** — violates: "an index on (A, B) makes a separate single-column index on (A) redundant."
```python
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey('billing.Account', on_delete=models.CASCADE, related_name='invoices')
    issued_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['account'], name='invoice_account_idx'),
            models.Index(fields=['account', 'issued_at'], name='invoice_account_issued_idx'),
        ]
```
Why it fails: the composite `(account, issued_at)` already serves every `WHERE account=?` query via its leading prefix, so the separate `(account)` index is redundant — it costs write amplification and disk on every insert while serving nothing the composite does not. Fix: drop the single-column `(account)` index and let the composite's leading prefix serve it.

**Complex — right**
```python
from django.db import models
from django.db.migrations import Migration
from django.contrib.postgres.operations import AddIndexConcurrently


class Order(models.Model):
    customer = models.ForeignKey('shop.Customer', on_delete=models.CASCADE, related_name='orders', db_index=False)
    placed_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['customer', 'placed_at'], name='order_customer_placed_idx'),
        ]


class AddOrderIndex(Migration):
    atomic = False
    operations = [
        AddIndexConcurrently(
            'order',
            models.Index(fields=['customer', 'placed_at'], name='order_customer_placed_idx'),
        ),
    ]
```

**Complex — wrong**
```python
from django.db import models
from django.db.migrations import Migration
from django.contrib.postgres.operations import AddIndexConcurrently


class Order(models.Model):
    customer = models.ForeignKey('shop.Customer', on_delete=models.CASCADE, related_name='orders')
    placed_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['customer'], name='order_customer_idx'),
            models.Index(fields=['customer', 'placed_at'], name='order_customer_placed_idx'),
        ]


class AddOrderIndexes(Migration):
    atomic = False
    operations = [
        AddIndexConcurrently('order', models.Index(fields=['customer'], name='order_customer_idx')),
        AddIndexConcurrently('order', models.Index(fields=['customer', 'placed_at'], name='order_customer_placed_idx')),
    ]
```
Why it fails: leaving `db_index=True` on the FK PLUS a `(customer)` `Meta.indexes` entry PLUS the composite `(customer, placed_at)` builds three indexes whose left prefixes all cover `WHERE customer=?`; two of them are dead weight on every write. Fix: set `db_index=False` on the FK and keep only the composite, whose leading `customer` prefix already serves the bare-FK lookups.

### §4 — Mixed-direction ORDER BY needs matching index direction

**Simple — right**
```python
from django.db import models


class Comment(models.Model):
    thread_id = models.BigIntegerField()
    pinned = models.BooleanField(default=False)
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['pinned', '-created_at'], name='comment_pinned_created_idx'),
        ]


def ordered(thread_id):
    return Comment.objects.filter(thread_id=thread_id).order_by('pinned', '-created_at')
```

**Simple — wrong** — violates: "`ORDER BY x ASC, y DESC` needs `Index(fields=['x', '-y'])`."
```python
from django.db import models


class Comment(models.Model):
    thread_id = models.BigIntegerField()
    pinned = models.BooleanField(default=False)
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['pinned', 'created_at'], name='comment_pinned_created_idx'),
        ]


def ordered(thread_id):
    return Comment.objects.filter(thread_id=thread_id).order_by('pinned', '-created_at')
```
Why it fails: the query sorts `pinned ASC, created_at DESC` but the index stores `created_at` ascending; the mixed-direction sort cannot walk one all-ascending index in a single direction, so the planner adds an explicit Sort node instead of a streaming index read. Fix: match the directions — `models.Index(fields=['pinned', '-created_at'])`.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers, generics


class LeaderboardEntry(models.Model):
    season = models.ForeignKey('games.Season', on_delete=models.CASCADE, related_name='entries')
    score = models.IntegerField()
    submitted_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['season', '-score', 'submitted_at'], name='lb_season_score_sub_idx'),
        ]


class LeaderboardEntrySerializer(serializers.ModelSerializer):
    class Meta:
        model = LeaderboardEntry
        fields = ['id', 'score', 'submitted_at']


class LeaderboardView(generics.ListAPIView):
    serializer_class = LeaderboardEntrySerializer

    def get_queryset(self):
        return LeaderboardEntry.objects.filter(
            season_id=self.kwargs['season_id'],
        ).order_by('-score', 'submitted_at')
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers, generics


class LeaderboardEntry(models.Model):
    season = models.ForeignKey('games.Season', on_delete=models.CASCADE, related_name='entries')
    score = models.IntegerField()
    submitted_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['season', 'score', 'submitted_at'], name='lb_season_score_sub_idx'),
        ]


class LeaderboardEntrySerializer(serializers.ModelSerializer):
    class Meta:
        model = LeaderboardEntry
        fields = ['id', 'score', 'submitted_at']


class LeaderboardView(generics.ListAPIView):
    serializer_class = LeaderboardEntrySerializer

    def get_queryset(self):
        return LeaderboardEntry.objects.filter(
            season_id=self.kwargs['season_id'],
        ).order_by('-score', 'submitted_at')
```
Why it fails: the view sorts `score DESC, submitted_at ASC` (highest score first, earliest tie-breaker) but the index stores `score` ascending alongside `submitted_at` ascending; the two directions differ per column so no single index walk satisfies the sort and the planner materializes and sorts. Fix: encode the exact directions — `models.Index(fields=['season', '-score', 'submitted_at'])`.

### §5 — Paginated feeds: match Meta.ordering/.order_by() + LIMIT with index

**Simple — right**
```python
from django.db import models


class Post(models.Model):
    created_at = models.DateTimeField()

    class Meta:
        ordering = ['-created_at', '-id']
        indexes = [
            models.Index(fields=['-created_at', '-id'], name='post_created_id_idx'),
        ]
```

**Simple — wrong** — violates: "an index covering the full sort key including the tie-breaker."
```python
from django.db import models


class Post(models.Model):
    created_at = models.DateTimeField()

    class Meta:
        ordering = ['-created_at', '-id']
        indexes = [
            models.Index(fields=['-created_at'], name='post_created_idx'),
        ]
```
Why it fails: `Meta.ordering` sorts by `(created_at DESC, id DESC)` but the index stops at `created_at`, so rows sharing a `created_at` value are not ordered by the index and the paginator must sort the ties — under LIMIT this can reorder page boundaries and skip/duplicate rows. Fix: extend the index to the full sort key including the tie-breaker — `fields=['-created_at', '-id']`.

**Complex — right**
```python
from django.db import models


class NotificationQuerySet(models.QuerySet):
    def feed_page(self, recipient_id, after_created, after_id, limit=20):
        return self.filter(recipient_id=recipient_id).filter(
            models.Q(created_at__lt=after_created)
            | models.Q(created_at=after_created, id__lt=after_id),
        ).order_by('-created_at', '-id')[:limit]


class Notification(models.Model):
    recipient = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='notifications')
    created_at = models.DateTimeField()

    objects = NotificationQuerySet.as_manager()

    class Meta:
        ordering = ['-created_at', '-id']
        indexes = [
            models.Index(fields=['recipient', '-created_at', '-id'], name='notif_recip_created_id_idx'),
        ]
```

**Complex — wrong**
```python
from django.db import models


class NotificationQuerySet(models.QuerySet):
    def feed_page(self, recipient_id, offset, limit=20):
        return self.filter(recipient_id=recipient_id).order_by('-created_at', '-id')[offset:offset + limit]


class Notification(models.Model):
    recipient = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='notifications')
    created_at = models.DateTimeField()

    objects = NotificationQuerySet.as_manager()

    class Meta:
        ordering = ['-created_at', '-id']
        indexes = [
            models.Index(fields=['recipient', '-created_at'], name='notif_recip_created_idx'),
        ]
```
Why it fails: the feed sorts `(created_at DESC, id DESC)` but the index omits the `id` tie-breaker, so same-timestamp rows have no stable index order; with LIMIT slicing the page cut lands mid-tie and the same row can appear on two pages or vanish between them. Fix: cover the full sort key in the index — `fields=['recipient', '-created_at', '-id']` (and prefer keyset over OFFSET).

### §6 — Pitfall: Meta.ordering silently appends ORDER BY to every query

**Simple — right**
```python
from django.db import models


class LogLine(models.Model):
    stream_id = models.BigIntegerField()
    seq = models.BigIntegerField()

    class Meta:
        ordering = ['stream_id', 'seq']
        indexes = [
            models.Index(fields=['stream_id', 'seq'], name='logline_stream_seq_idx'),
        ]
```

**Simple — wrong** — violates: "`Meta.ordering` silently appends ORDER BY to every query."
```python
from django.db import models


class LogLine(models.Model):
    stream_id = models.BigIntegerField()
    seq = models.BigIntegerField()

    class Meta:
        ordering = ['seq']
        indexes = [
            models.Index(fields=['stream_id', 'seq'], name='logline_stream_seq_idx'),
        ]


def for_stream(stream_id):
    return LogLine.objects.filter(stream_id=stream_id)
```
Why it fails: `Meta.ordering=['seq']` appends `ORDER BY seq` to the `filter(stream_id=...)` query even though the call site requested no sort; the `(stream_id, seq)` index cannot stream that order because `seq` is not the leading column, forcing a Sort node. Fix: align `Meta.ordering` with the index prefix (`['stream_id', 'seq']`) or drop the default ordering and sort explicitly where needed.

**Complex — right**
```python
from django.db import models
from celery import shared_task


class Transaction(models.Model):
    ledger = models.ForeignKey('finance.Ledger', on_delete=models.CASCADE, related_name='transactions')
    posted_at = models.DateTimeField()
    amount = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        ordering = ['-posted_at']
        indexes = [
            models.Index(fields=['ledger', 'id'], name='txn_ledger_id_idx'),
        ]


@shared_task
def sum_ledger(ledger_id):
    total = 0
    for txn in Transaction.objects.filter(ledger_id=ledger_id).order_by().iterator():
        total += txn.amount
    return total
```

**Complex — wrong**
```python
from django.db import models
from celery import shared_task


class Transaction(models.Model):
    ledger = models.ForeignKey('finance.Ledger', on_delete=models.CASCADE, related_name='transactions')
    posted_at = models.DateTimeField()
    amount = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        ordering = ['-posted_at']
        indexes = [
            models.Index(fields=['ledger', 'id'], name='txn_ledger_id_idx'),
        ]


@shared_task
def sum_ledger(ledger_id):
    total = 0
    for txn in Transaction.objects.filter(ledger_id=ledger_id).iterator():
        total += txn.amount
    return total
```
Why it fails: the task only needs to iterate rows, but `Meta.ordering=['-posted_at']` silently appends `ORDER BY posted_at DESC`; no index covers `(ledger_id, posted_at)`, so every batch of the `.iterator()` walk pays a full Sort on `posted_at` that the code never asked for. Fix: strip the inherited order with `.order_by()` for the iteration (or add a `(ledger, -posted_at)` index if the sort is genuinely required).
