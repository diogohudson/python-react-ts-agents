# djg-30yr examples — dba.md § When an index is REQUIRED
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every column in `.filter()`/`.exclude()`/`.get()` on large table must
**Simple — right**
```python
from django.db import models


class Payment(models.Model):
    reference = models.CharField(max_length=64)
    status = models.CharField(max_length=16)

    class Meta:
        indexes = [
            models.Index(fields=['status'], name='payment_status_idx'),
        ]
```
**Simple — wrong** — violates: "Every column in `.filter()`/`.exclude()`/`.get()` on a large table ... must have an index whose leading columns match"
```python
from django.db import models


class Payment(models.Model):
    reference = models.CharField(max_length=64)
    status = models.CharField(max_length=16)


Payment.objects.filter(status='pending')
```
Why it fails: `status` is the sole selective filter on a large table and has no backing index, so the planner runs a Seq Scan on every read. Fix: add `Index(fields=['status'])`.

**Complex — right**
```python
from django.db import models
from django.db.models import QuerySet


class Shipment(models.Model):
    carrier = models.ForeignKey('logistics.Carrier', on_delete=models.PROTECT, related_name='shipments')
    tracking_code = models.CharField(max_length=48)
    delivered_at = models.DateTimeField(null=True)

    class Meta:
        indexes = [
            models.Index(fields=['tracking_code'], name='shipment_track_idx'),
        ]


def open_by_tracking(code: str) -> QuerySet[Shipment]:
    return Shipment.objects.filter(tracking_code=code)
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import QuerySet


class Shipment(models.Model):
    carrier = models.ForeignKey('logistics.Carrier', on_delete=models.PROTECT, related_name='shipments')
    tracking_code = models.CharField(max_length=48)
    delivered_at = models.DateTimeField(null=True)

    class Meta:
        indexes = [
            models.Index(fields=['delivered_at'], name='shipment_delivered_idx'),
        ]


def open_by_tracking(code: str) -> QuerySet[Shipment]:
    return Shipment.objects.filter(tracking_code=code)
```
Why it fails: the only index covers `delivered_at`, but the hot query filters `tracking_code`; the planner has no matching index and seq-scans. Fix: index the column the query actually filters (`tracking_code`).

### §2 — ForeignKey/OneToOneField get automatic B-tree; do NOT add duplicate
**Simple — right**
```python
from django.db import models


class Invoice(models.Model):
    customer = models.ForeignKey('billing.Customer', on_delete=models.PROTECT, related_name='invoices')
```
**Simple — wrong** — violates: "Do NOT add a duplicate `Meta.indexes` entry on the bare FK column"
```python
from django.db import models


class Invoice(models.Model):
    customer = models.ForeignKey('billing.Customer', on_delete=models.PROTECT, related_name='invoices')

    class Meta:
        indexes = [
            models.Index(fields=['customer'], name='invoice_customer_idx'),
        ]
```
Why it fails: Django already creates a B-tree on `customer_id` because FKs default to `db_index=True`; the explicit `Index` builds a second identical index that pays write overhead and storage for zero extra reads. Fix: delete the redundant `Meta.indexes` entry.

**Complex — right**
```python
from django.db import models
from django.db.migrations import Migration
from django.db.migrations.operations import CreateModel


class Ledger(models.Model):
    account = models.OneToOneField('billing.Account', on_delete=models.PROTECT, related_name='ledger')
    balance_cents = models.BigIntegerField(default=0)


class MigrationSlice(Migration):
    operations = [
        CreateModel(
            name='Ledger',
            fields=[
                ('id', models.BigAutoField(primary_key=True)),
                ('account', models.OneToOneField('billing.Account', on_delete=models.PROTECT, related_name='ledger')),
                ('balance_cents', models.BigIntegerField(default=0)),
            ],
        ),
    ]
```
**Complex — wrong**
```python
from django.db import models
from django.db.migrations import Migration
from django.db.migrations.operations import AddIndex


class Ledger(models.Model):
    account = models.OneToOneField('billing.Account', on_delete=models.PROTECT, related_name='ledger')
    balance_cents = models.BigIntegerField(default=0)

    class Meta:
        indexes = [
            models.Index(fields=['account'], name='ledger_account_idx'),
        ]


class MigrationSlice(Migration):
    operations = [
        AddIndex(model_name='ledger', index=models.Index(fields=['account'], name='ledger_account_idx')),
    ]
```
Why it fails: a `OneToOneField` already carries a unique B-tree on `account_id`; the migration ships a second, wholly redundant index that the migration linter flags and that slows every write. Fix: drop the explicit index and its `AddIndex` operation.

### §3 — When composite index leads with FK column, set db_index=False
**Simple — right**
```python
from django.db import models


class Event(models.Model):
    stream = models.ForeignKey('feed.Stream', on_delete=models.CASCADE, related_name='events', db_index=False)
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['stream', 'created_at'], name='event_stream_created_idx'),
        ]
```
**Simple — wrong** — violates: "set `db_index=False` on the ForeignKey to avoid a redundant single-column prefix index"
```python
from django.db import models


class Event(models.Model):
    stream = models.ForeignKey('feed.Stream', on_delete=models.CASCADE, related_name='events')
    created_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['stream', 'created_at'], name='event_stream_created_idx'),
        ]
```
Why it fails: the FK defaults to `db_index=True`, so `stream_id` gets its own single-column index that the composite `(stream, created_at)` already serves as a leftmost prefix — two indexes maintained where one suffices. Fix: `db_index=False` on the ForeignKey.

**Complex — right**
```python
from django.db import models
from django.db.models import QuerySet


class AuditRecord(models.Model):
    actor = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='audit_records', db_index=False)
    occurred_at = models.DateTimeField()
    action = models.CharField(max_length=32)

    class Meta:
        ordering = ['-occurred_at']
        indexes = [
            models.Index(fields=['actor', '-occurred_at'], name='audit_actor_time_idx'),
        ]


def recent_for_actor(user_id: int) -> QuerySet[AuditRecord]:
    return AuditRecord.objects.filter(actor_id=user_id)[:50]
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import QuerySet


class AuditRecord(models.Model):
    actor = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='audit_records')
    occurred_at = models.DateTimeField()
    action = models.CharField(max_length=32)

    class Meta:
        ordering = ['-occurred_at']
        indexes = [
            models.Index(fields=['actor', '-occurred_at'], name='audit_actor_time_idx'),
        ]


def recent_for_actor(user_id: int) -> QuerySet[AuditRecord]:
    return AuditRecord.objects.filter(actor_id=user_id)[:50]
```
Why it fails: `actor_id` filters are already served by the leftmost prefix of `(actor, -occurred_at)`, yet the default FK index adds a duplicate single-column B-tree that costs writes and disk on a high-insert audit table. Fix: `db_index=False` on `actor`.

### §4 — unique=True and UniqueConstraint create a unique index; never also db_index
**Simple — right**
```python
from django.db import models


class ApiKey(models.Model):
    token = models.CharField(max_length=80, unique=True)
```
**Simple — wrong** — violates: "never also set `db_index=True` on the same column"
```python
from django.db import models


class ApiKey(models.Model):
    token = models.CharField(max_length=80, unique=True, db_index=True)
```
Why it fails: `unique=True` already builds a unique B-tree that serves equality lookups; `db_index=True` requests a second non-unique index on the same column for no read benefit. Fix: drop `db_index=True`.

**Complex — right**
```python
from django.db import models


class Membership(models.Model):
    org = models.ForeignKey('accounts.Org', on_delete=models.CASCADE, related_name='memberships', db_index=False)
    user = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='memberships')

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=['org', 'user'], name='membership_org_user_uniq'),
        ]
```
**Complex — wrong**
```python
from django.db import models


class Membership(models.Model):
    org = models.ForeignKey('accounts.Org', on_delete=models.CASCADE, related_name='memberships', db_index=True)
    user = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='memberships')

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=['org', 'user'], name='membership_org_user_uniq'),
        ]
        indexes = [
            models.Index(fields=['org'], name='membership_org_idx'),
        ]
```
Why it fails: the `UniqueConstraint(fields=['org', 'user'])` already builds a unique index whose leftmost prefix serves `org`, but the code stacks both the default FK index (`db_index=True`) and an explicit `Index(fields=['org'])` on top — three indexes covering the same `org` prefix. Fix: `db_index=False` on `org` and delete the redundant `Meta.indexes` entry.

### §5 — FK columns on CHILD side must stay indexed when parent uses CASCADE
**Simple — right**
```python
from django.db import models


class OrderLine(models.Model):
    order = models.ForeignKey('sales.Order', on_delete=models.CASCADE, related_name='lines')
```
**Simple — wrong** — violates: "a missing child-side FK index turns parent deletes into seq scans per row"
```python
from django.db import models


class OrderLine(models.Model):
    order = models.ForeignKey('sales.Order', on_delete=models.CASCADE, related_name='lines', db_index=False)
```
Why it fails: with `db_index=False` there is no index on `order_id`, so deleting one parent `Order` forces PostgreSQL to Seq Scan the child table to find rows to cascade — one full scan per deleted parent. Fix: leave the FK indexed (drop `db_index=False`).

**Complex — right**
```python
from django.db import models


class InvoiceItem(models.Model):
    invoice = models.ForeignKey('billing.Invoice', on_delete=models.CASCADE, related_name='items')
    sku = models.CharField(max_length=32)

    class Meta:
        indexes = [
            models.Index(fields=['sku', 'invoice'], name='invoiceitem_sku_invoice_idx'),
        ]
```
**Complex — wrong**
```python
from django.db import models


class InvoiceItem(models.Model):
    invoice = models.ForeignKey('billing.Invoice', on_delete=models.CASCADE, related_name='items', db_index=False)
    sku = models.CharField(max_length=32)

    class Meta:
        indexes = [
            models.Index(fields=['sku', 'invoice'], name='invoiceitem_sku_invoice_idx'),
        ]
```
Why it fails: the author set `db_index=False` believing the composite covers `invoice`, but `(sku, invoice)` leads with `sku` — its leftmost prefix cannot serve the `invoice_id` lookup the CASCADE delete issues, so parent deletes Seq Scan the child. Fix: keep the FK index, or lead a composite with `invoice`.

### §6 — Partial indexes for skewed flags: Index with condition=Q(...)
**Simple — right**
```python
from django.db import models
from django.db.models import Q


class Job(models.Model):
    owner = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='jobs', db_index=False)
    status = models.CharField(max_length=16)

    class Meta:
        indexes = [
            models.Index(fields=['owner'], condition=Q(status='pending'), name='job_owner_pending_idx'),
        ]
```
**Simple — wrong** — violates: "Partial indexes for skewed flags: `Index(fields=['user'], condition=Q(status='pending'), name='...')`"
```python
from django.db import models


class Job(models.Model):
    owner = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='jobs')
    status = models.CharField(max_length=16)

    class Meta:
        indexes = [
            models.Index(fields=['status'], name='job_status_idx'),
        ]
```
Why it fails: `status` is a low-cardinality skewed flag; a full B-tree indexes every row including the millions of terminal `done` rows the worker never queries, bloating the index instead of covering only the rare `pending` value. Fix: replace with a partial index `condition=Q(status='pending')` on the queried column.

**Complex — right**
```python
from django.db import models
from django.db.models import Q, QuerySet


class Notification(models.Model):
    recipient = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='notifications', db_index=False)
    created_at = models.DateTimeField()
    read = models.BooleanField(default=False)

    class Meta:
        indexes = [
            models.Index(fields=['recipient', '-created_at'], condition=Q(read=False), name='notif_unread_idx'),
        ]


def unread_for(user_id: int) -> QuerySet[Notification]:
    return Notification.objects.filter(recipient_id=user_id, read=False).order_by('-created_at')
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import QuerySet


class Notification(models.Model):
    recipient = models.ForeignKey('accounts.User', on_delete=models.CASCADE, related_name='notifications', db_index=False)
    created_at = models.DateTimeField()
    read = models.BooleanField(default=False)

    class Meta:
        indexes = [
            models.Index(fields=['recipient', '-created_at', 'read'], name='notif_recipient_idx'),
        ]


def unread_for(user_id: int) -> QuerySet[Notification]:
    return Notification.objects.filter(recipient_id=user_id, read=False).order_by('-created_at')
```
Why it fails: the read/unread split is heavily skewed (almost every row eventually `read=True`), yet this indexes all rows and buries the `read` boolean as a trailing column that cannot narrow the scan; the unread-inbox query still walks mostly-read entries. Fix: a partial index with `condition=Q(read=False)` on `(recipient, -created_at)`.

### §7 — Covering indexes: Index(..., include=['col']) only after measured heap-fetch
**Simple — right**
```python
from django.db import models


class Session(models.Model):
    token = models.CharField(max_length=64)
    expires_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['token'], name='session_token_idx'),
        ]
```
**Simple — wrong** — violates: "Covering indexes ... only after a measured heap-fetch problem. Included columns ... bloat the index"
```python
from django.db import models


class Session(models.Model):
    token = models.CharField(max_length=64)
    expires_at = models.DateTimeField()

    class Meta:
        indexes = [
            models.Index(fields=['token'], include=['expires_at'], name='session_token_incl_idx'),
        ]
```
Why it fails: `include=['expires_at']` was added speculatively with no measured `Heap Fetches` problem; the payload bloats the index and weakens B-tree deduplication (tuples that share a key but differ in the included value can no longer be collapsed), and buys nothing the plain `token` index did not already serve. Fix: drop `include=` until an EXPLAIN ANALYZE shows heap-fetch cost.

**Complex — right**
```python
from django.db import models
from django.db.models import QuerySet


class LineItem(models.Model):
    order = models.ForeignKey('sales.Order', on_delete=models.CASCADE, related_name='line_items', db_index=False)
    amount_cents = models.BigIntegerField()

    class Meta:
        indexes = [
            models.Index(fields=['order'], name='lineitem_order_idx'),
        ]


def amounts_for(order_id: int) -> QuerySet[LineItem]:
    return LineItem.objects.filter(order_id=order_id).values_list('amount_cents', flat=True)
```
**Complex — wrong**
```python
from django.db import models
from django.db.models import QuerySet


class LineItem(models.Model):
    order = models.ForeignKey('sales.Order', on_delete=models.CASCADE, related_name='line_items', db_index=False)
    amount_cents = models.BigIntegerField()

    class Meta:
        indexes = [
            models.Index(fields=['order'], include=['amount_cents'], name='lineitem_order_incl_idx'),
        ]


def amounts_for(order_id: int) -> QuerySet[LineItem]:
    return LineItem.objects.filter(order_id=order_id).values_list('amount_cents', flat=True)
```
Why it fails: the covering column was added on the guess that it enables an index-only scan, but this is a write-heavy child table and no heap-fetch measurement justified the payload; the wider index slows every insert and stays a plain Index Scan whenever the visibility map is stale. Fix: keep the lean `(order)` index and add `include=` only after `Heap Fetches` proves the cost.

### §8 — Index.name is REQUIRED whenever using expressions, opclasses, condition
**Simple — right**
```python
from django.db import models
from django.db.models import Q


class Ticket(models.Model):
    queue = models.CharField(max_length=32)
    closed = models.BooleanField(default=False)

    class Meta:
        indexes = [
            models.Index(fields=['queue'], condition=Q(closed=False), name='ticket_open_idx'),
        ]
```
**Simple — wrong** — violates: "`Index.name` is REQUIRED whenever using expressions, opclasses, condition, or include"
```python
from django.db import models
from django.db.models import Q


class Ticket(models.Model):
    queue = models.CharField(max_length=32)
    closed = models.BooleanField(default=False)

    class Meta:
        indexes = [
            models.Index(fields=['queue'], condition=Q(closed=False)),
        ]
```
Why it fails: a partial index (with `condition=`) has no auto-generated name in Django, so `makemigrations` raises `ValueError: An index must be named to use condition`. Fix: pass an explicit `name=` ≤30 chars.

**Complex — right**
```python
from django.db import models
from django.db.models.functions import Upper


class AbstractContact(models.Model):
    email = models.CharField(max_length=120)

    class Meta:
        abstract = True
        indexes = [
            models.Index(Upper('email'), name='%(app_label)s_%(class)s_email_up'),
        ]


class Lead(AbstractContact):
    pass
```
**Complex — wrong**
```python
from django.db import models
from django.db.models.functions import Upper


class AbstractContact(models.Model):
    email = models.CharField(max_length=120)

    class Meta:
        abstract = True
        indexes = [
            models.Index(Upper('email'), name='contact_email_up'),
        ]


class Lead(AbstractContact):
    pass
```
Why it fails: an expression index carries a required name, but hardcoding a literal name on an abstract base means every concrete subclass inherits the same index name — a collision that fails checks the moment a second subclass exists. Fix: use the `'%(app_label)s_%(class)s_...'` placeholder so each subclass gets a unique name.

### §9 — New indexes on large/hot tables must use AddIndexConcurrently
**Simple — right**
```python  # Django 4.2+
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    operations = [
        AddIndexConcurrently(
            model_name='pageview',
            index=models.Index(fields=['viewed_at'], name='pageview_viewed_idx'),
        ),
    ]
```
**Simple — wrong** — violates: "New indexes on large/hot tables must use `AddIndexConcurrently`"
```python  # Django 4.2+
from django.db import migrations, models


class Migration(migrations.Migration):
    operations = [
        migrations.AddIndex(
            model_name='pageview',
            index=models.Index(fields=['viewed_at'], name='pageview_viewed_idx'),
        ),
    ]
```
Why it fails: plain `AddIndex` runs `CREATE INDEX`, which takes a SHARE lock that blocks all writes to the large `pageview` table for the whole build — an outage on a hot table. Fix: `AddIndexConcurrently` in a migration with `atomic = False`.

**Complex — right**
```python  # Django 4.2+
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [('analytics', '0042_pageview')]
    operations = [
        AddIndexConcurrently(
            model_name='pageview',
            index=models.Index(fields=['tenant', '-viewed_at'], name='pageview_tenant_time_idx'),
        ),
    ]
```
**Complex — wrong**
```python  # Django 4.2+
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [('analytics', '0042_pageview')]
    operations = [
        AddIndexConcurrently(
            model_name='pageview',
            index=models.Index(fields=['tenant', '-viewed_at'], name='pageview_tenant_time_idx'),
        ),
    ]
```
Why it fails: the operation is `AddIndexConcurrently` but the migration is missing `atomic = False`, so Django wraps it in a transaction and PostgreSQL rejects `CREATE INDEX CONCURRENTLY` inside a transaction block with `CREATE INDEX CONCURRENTLY cannot run inside a transaction block`. Fix: set `atomic = False` on the migration.

### §10 — Pitfall: unique_together/index_together are legacy — use UniqueConstraint/Meta.indexes
**Simple — right**
```python
from django.db import models


class Enrollment(models.Model):
    course = models.ForeignKey('school.Course', on_delete=models.CASCADE, related_name='enrollments')
    student = models.ForeignKey('school.Student', on_delete=models.CASCADE, related_name='enrollments')

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=['course', 'student'], name='enrollment_course_student_uniq'),
        ]
```
**Simple — wrong** — violates: "`unique_together`/`index_together` are legacy — use `UniqueConstraint`/`Meta.indexes`"
```python
from django.db import models


class Enrollment(models.Model):
    course = models.ForeignKey('school.Course', on_delete=models.CASCADE, related_name='enrollments')
    student = models.ForeignKey('school.Student', on_delete=models.CASCADE, related_name='enrollments')

    class Meta:
        unique_together = [('course', 'student')]
```
Why it fails: `unique_together` is the deprecated spelling with no support for conditions, expressions, or `nulls_distinct`; the sanctioned form is `UniqueConstraint`, which the same uniqueness expresses with a stable explicit name. Fix: move to `constraints = [UniqueConstraint(...)]`.

**Complex — right**
```python
from django.db import models
from django.db.models import Q


class PromoCode(models.Model):
    campaign = models.ForeignKey('mktg.Campaign', on_delete=models.CASCADE, related_name='promo_codes')
    code = models.CharField(max_length=24)
    active = models.BooleanField(default=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=['campaign', 'code'],
                condition=Q(active=True),
                name='promocode_active_uniq',
            ),
        ]
        indexes = [
            models.Index(fields=['campaign', 'code'], name='promocode_campaign_code_idx'),
        ]
```
**Complex — wrong**
```python
from django.db import models


class PromoCode(models.Model):
    campaign = models.ForeignKey('mktg.Campaign', on_delete=models.CASCADE, related_name='promo_codes')
    code = models.CharField(max_length=24)
    active = models.BooleanField(default=True)

    class Meta:
        unique_together = [('campaign', 'code')]
        index_together = [('campaign', 'code')]
```
Why it fails: the requirement is uniqueness only for active codes, but `unique_together` cannot carry a `condition`, so it forbids reusing a code even after deactivation; `index_together` is the paired legacy spelling for the composite index. Fix: `UniqueConstraint(..., condition=Q(active=True))` plus a `Meta.indexes` entry.
