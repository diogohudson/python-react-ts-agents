# djg-30yr examples — orm-code.md § Race-free writes
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Counters/balances MUST be updated in the database

**Simple — right**
```python
from django.db.models import F
from myapp.models import Poll

Poll.objects.filter(pk=poll_id).update(votes=F('votes') + 1)
```

**Simple — wrong** — violates: "Counters/balances MUST be updated in the database: qs.update(votes=F('votes') + 1)"
```python
from myapp.models import Poll

poll = Poll.objects.get(pk=poll_id)
poll.votes += 1
poll.save(update_fields=['votes'])
```
Why it fails: two concurrent requests both read `votes=10`, both compute `11`, both write `11` — one increment is lost. The write value is derived from a stale Python read, not the current row. Fix: `update(votes=F('votes') + 1)` computes the new value in SQL under the row's own lock.

**Complex — right**
```python
from django.db import transaction
from django.db.models import F
from django.utils import timezone
from django.http import JsonResponse
from myapp.models import Account, LedgerEntry


class Account(models.Model):
    balance_cents = models.BigIntegerField(default=0)


class AccountQuerySet(models.QuerySet):
    def debit(self, amount_cents):
        return self.update(balance_cents=F('balance_cents') - amount_cents)


def withdraw(request, account_id, amount_cents):
    with transaction.atomic():
        Account.objects.filter(pk=account_id).debit(amount_cents)
        LedgerEntry.objects.create(
            account_id=account_id,
            delta_cents=-amount_cents,
            created_at=timezone.now(),
        )
    return JsonResponse({'ok': True})
```

**Complex — wrong**
```python
from django.db import transaction
from django.utils import timezone
from django.http import JsonResponse
from myapp.models import Account, LedgerEntry


class Account(models.Model):
    balance_cents = models.BigIntegerField(default=0)


def withdraw(request, account_id, amount_cents):
    with transaction.atomic():
        account = Account.objects.get(pk=account_id)
        account.balance_cents -= amount_cents
        account.save(update_fields=['balance_cents'])
        LedgerEntry.objects.create(
            account_id=account_id,
            delta_cents=-amount_cents,
            created_at=timezone.now(),
        )
    return JsonResponse({'ok': True})
```
Why it fails: `atomic()` does not serialize readers under `READ COMMITTED` — two concurrent withdrawals each read the same starting balance and each subtract from that stale value, double-spending. Fix: mutate with `F('balance_cents') - amount_cents` (or `select_for_update()` before the read).

### §2 — After assigning an F() to an instance field and saving, F persists

**Simple — right**
```python
from django.db.models import F
from myapp.models import Poll

poll = Poll.objects.get(pk=poll_id)
poll.votes = F('votes') + 1
poll.save(update_fields=['votes'])
poll.refresh_from_db(fields=['votes'])
```

**Simple — wrong** — violates: "Call refresh_from_db() immediately after saving an F-assigned field"
```python
from django.db.models import F
from myapp.models import Poll

poll = Poll.objects.get(pk=poll_id)
poll.votes = F('votes') + 1
poll.save(update_fields=['votes'])
poll.save(update_fields=['votes'])
```
Why it fails: `poll.votes` still holds the `F('votes') + 1` expression object after the first save; the second save re-applies `votes = votes + 1`, so a single logical increment writes `+2`. Fix: `poll.refresh_from_db(fields=['votes'])` right after the save, replacing the F expression with the integer value.

**Complex — right**
```python
from celery import shared_task
from django.db import transaction
from django.db.models import F
from myapp.models import Article


class Article(models.Model):
    view_count = models.PositiveIntegerField(default=0)
    slug = models.SlugField(unique=True)


@shared_task
def record_view_and_notify(article_id):
    with transaction.atomic():
        article = Article.objects.get(pk=article_id)
        article.view_count = F('view_count') + 1
        article.save(update_fields=['view_count'])
        article.refresh_from_db(fields=['view_count'])
    if article.view_count % 1000 == 0:
        notify_milestone(article.slug, article.view_count)
```

**Complex — wrong**
```python
from celery import shared_task
from django.db import transaction
from django.db.models import F
from myapp.models import Article


class Article(models.Model):
    view_count = models.PositiveIntegerField(default=0)
    slug = models.SlugField(unique=True)


@shared_task
def record_view_and_notify(article_id):
    with transaction.atomic():
        article = Article.objects.get(pk=article_id)
        article.view_count = F('view_count') + 1
        article.save(update_fields=['view_count'])
    if article.view_count % 1000 == 0:
        notify_milestone(article.slug, article.view_count)
```
Why it fails: `article.view_count` is a `CombinedExpression`, not an int — `% 1000` raises `TypeError`, and even wrapped it never equals the stored value, so the milestone check is meaningless. Fix: `article.refresh_from_db(fields=['view_count'])` after save to load the real integer before reading it.

### §3 — select_for_update() MUST run inside transaction.atomic()

**Simple — right**
```python
from django.db import transaction
from myapp.models import Job

with transaction.atomic():
    job = Job.objects.select_for_update().get(pk=job_id)
    job.status = 'running'
    job.save(update_fields=['status'])
```

**Simple — wrong** — violates: "select_for_update() MUST run inside transaction.atomic() — evaluating it outside raises TransactionManagementError"
```python
from myapp.models import Job

job = Job.objects.select_for_update().get(pk=job_id)
job.status = 'running'
job.save(update_fields=['status'])
```
Why it fails: `select_for_update()` requires an open transaction to hold the row lock; evaluated in autocommit mode Django raises `TransactionManagementError` ("select_for_update cannot be used outside of a transaction"). Fix: wrap the query and mutation in `with transaction.atomic():`.

**Complex — right**
```python
from celery import shared_task
from django.db import transaction
from myapp.models import PayoutBatch


class PayoutBatchQuerySet(models.QuerySet):
    def claim_next(self):
        return self.select_for_update(skip_locked=True).filter(status='pending').first()


class PayoutBatch(models.Model):
    objects = PayoutBatchQuerySet.as_manager()
    status = models.CharField(max_length=16, default='pending')


@shared_task
def process_next_payout():
    with transaction.atomic():
        batch = PayoutBatch.objects.claim_next()
        if batch is None:
            return
        batch.status = 'processing'
        batch.save(update_fields=['status'])
        run_payout(batch.pk)
```

**Complex — wrong**
```python
from celery import shared_task
from myapp.models import PayoutBatch


class PayoutBatchQuerySet(models.QuerySet):
    def claim_next(self):
        return self.select_for_update(skip_locked=True).filter(status='pending').first()


class PayoutBatch(models.Model):
    objects = PayoutBatchQuerySet.as_manager()
    status = models.CharField(max_length=16, default='pending')


@shared_task
def process_next_payout():
    batch = PayoutBatch.objects.claim_next()
    if batch is None:
        return
    batch.status = 'processing'
    batch.save(update_fields=['status'])
    run_payout(batch.pk)
```
Why it fails: `claim_next()` evaluates `select_for_update()` via `.first()` while the task runs in autocommit — `TransactionManagementError` is raised before any row is claimed. Fix: call the queue-claim helper inside `with transaction.atomic():` so the lock survives until commit.

### §4 — select_for_update with select_related on a NULLABLE relation

**Simple — right**
```python
from django.db import transaction
from myapp.models import Order

with transaction.atomic():
    order = (
        Order.objects
        .select_for_update(of=('self',))
        .select_related('coupon')
        .get(pk=order_id)
    )
    order.mark_paid()
```

**Simple — wrong** — violates: "select_for_update with select_related on a NULLABLE relation raises NotSupportedError"
```python
from django.db import transaction
from myapp.models import Order

with transaction.atomic():
    order = (
        Order.objects
        .select_for_update()
        .select_related('coupon')
        .get(pk=order_id)
    )
    order.mark_paid()
```
Why it fails: `coupon` is a nullable FK, so the JOIN is a LEFT OUTER JOIN; PostgreSQL cannot apply `FOR UPDATE` to the null-producing side of an outer join and Django raises `NotSupportedError`. Fix: lock only the base table with `of=('self',)` (or add `.exclude(coupon=None)` when appropriate).

**Complex — right**
```python
from django.db import transaction, models
from myapp.models import Shipment


class Shipment(models.Model):
    carrier = models.ForeignKey('Carrier', null=True, on_delete=models.SET_NULL, related_name='shipments')
    status = models.CharField(max_length=16, default='queued')


class ShipmentQuerySet(models.QuerySet):
    def lock_for_dispatch(self, shipment_id):
        return (
            self.select_for_update(of=('self',))
            .select_related('carrier')
            .get(pk=shipment_id)
        )


def dispatch_shipment(shipment_id):
    with transaction.atomic():
        shipment = Shipment.objects.lock_for_dispatch(shipment_id)
        carrier_name = shipment.carrier.name if shipment.carrier_id else 'unassigned'
        shipment.status = 'dispatched'
        shipment.save(update_fields=['status'])
        return carrier_name
```

**Complex — wrong**
```python
from django.db import transaction, models
from myapp.models import Shipment


class Shipment(models.Model):
    carrier = models.ForeignKey('Carrier', null=True, on_delete=models.SET_NULL, related_name='shipments')
    status = models.CharField(max_length=16, default='queued')


class ShipmentQuerySet(models.QuerySet):
    def lock_for_dispatch(self, shipment_id):
        return (
            self.select_for_update()
            .select_related('carrier')
            .get(pk=shipment_id)
        )


def dispatch_shipment(shipment_id):
    with transaction.atomic():
        shipment = Shipment.objects.lock_for_dispatch(shipment_id)
        carrier_name = shipment.carrier.name if shipment.carrier_id else 'unassigned'
        shipment.status = 'dispatched'
        shipment.save(update_fields=['status'])
        return carrier_name
```
Why it fails: `select_related('carrier')` on a `null=True` FK forces `FOR UPDATE` over the outer-joined `carrier` rows — `NotSupportedError` fires at query build, so the lock is never taken. Fix: scope the lock with `of=('self',)` so only `shipment` rows are locked while the join still fetches the carrier.

### §5 — On SQLite select_for_update is a silent no-op

**Simple — right**
```python
import unittest
from django.db import connection
from django.test import TransactionTestCase


class SeatLockConcurrencyTest(TransactionTestCase):
    @unittest.skipUnless(connection.vendor == 'postgresql', 'row locking is a no-op on SQLite')
    def test_double_booking_is_blocked(self):
        run_two_concurrent_bookings()
```

**Simple — wrong** — violates: "concurrency tests must run on PostgreSQL to mean anything"
```python
from django.test import TransactionTestCase


class SeatLockConcurrencyTest(TransactionTestCase):
    def test_double_booking_is_blocked(self):
        run_two_concurrent_bookings()
```
Why it fails: if the test database is SQLite, `select_for_update()` acquires no lock, the concurrent-booking assertion passes vacuously, and the suite gives false confidence in a race guard that does nothing there. Fix: gate the concurrency test behind `connection.vendor == 'postgresql'` (and run CI on PostgreSQL).

**Complex — right**
```python
import threading
import unittest
from django.db import connection, transaction
from django.test import TransactionTestCase
from myapp.models import Seat


class Seat(models.Model):
    reserved_by = models.IntegerField(null=True)


def reserve_seat(seat_id, user_id):
    with transaction.atomic():
        seat = Seat.objects.select_for_update().get(pk=seat_id)
        if seat.reserved_by is None:
            seat.reserved_by = user_id
            seat.save(update_fields=['reserved_by'])


class SeatReservationRaceTest(TransactionTestCase):
    @unittest.skipUnless(connection.vendor == 'postgresql', 'select_for_update is a no-op on SQLite')
    def test_only_one_reservation_wins(self):
        seat = Seat.objects.create()
        threads = [threading.Thread(target=reserve_seat, args=(seat.pk, uid)) for uid in (1, 2)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        seat.refresh_from_db()
        self.assertIn(seat.reserved_by, (1, 2))
```

**Complex — wrong**
```python
import threading
from django.db import transaction
from django.test import TransactionTestCase
from myapp.models import Seat


class Seat(models.Model):
    reserved_by = models.IntegerField(null=True)


def reserve_seat(seat_id, user_id):
    with transaction.atomic():
        seat = Seat.objects.select_for_update().get(pk=seat_id)
        if seat.reserved_by is None:
            seat.reserved_by = user_id
            seat.save(update_fields=['reserved_by'])


class SeatReservationRaceTest(TransactionTestCase):
    def test_only_one_reservation_wins(self):
        seat = Seat.objects.create()
        threads = [threading.Thread(target=reserve_seat, args=(seat.pk, uid)) for uid in (1, 2)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        seat.refresh_from_db()
        self.assertIn(seat.reserved_by, (1, 2))
```
Why it fails: the assertion is trivially satisfied whether or not the lock works, so on a SQLite test DB the no-op lock passes and the real double-booking bug ships. Fix: skip unless `connection.vendor == 'postgresql'` and assert the losing writer was actually blocked (e.g. exactly one reservation succeeded).

### §6 — Keep lock scope minimal: lock → mutate → commit

**Simple — right**
```python
from django.db import transaction
from myapp.models import Wallet
from myapp.services import charge_card


def top_up(wallet_id, amount, token):
    receipt = charge_card(token, amount)
    with transaction.atomic():
        wallet = Wallet.objects.select_for_update().get(pk=wallet_id)
        wallet.balance += amount
        wallet.save(update_fields=['balance'])
    return receipt
```

**Simple — wrong** — violates: "Do not call external services while holding row locks inside atomic"
```python
from django.db import transaction
from myapp.models import Wallet
from myapp.services import charge_card


def top_up(wallet_id, amount, token):
    with transaction.atomic():
        wallet = Wallet.objects.select_for_update().get(pk=wallet_id)
        receipt = charge_card(token, amount)
        wallet.balance += amount
        wallet.save(update_fields=['balance'])
    return receipt
```
Why it fails: the row lock is held across the network call to the payment gateway; every concurrent top-up for that wallet blocks for the full gateway round-trip, and a slow gateway holds the lock (and the DB connection) open indefinitely. Fix: perform the external call before opening `atomic`, then lock → mutate → commit quickly.

**Complex — right**
```python
from functools import partial
from django.db import transaction, models
from myapp.tasks import send_confirmation_email
from myapp.services import reserve_inventory


class Order(models.Model):
    stock_reserved = models.BooleanField(default=False)
    total_cents = models.BigIntegerField(default=0)


def place_order(order_id, sku, qty):
    reservation = reserve_inventory(sku, qty)
    with transaction.atomic():
        order = Order.objects.select_for_update(of=('self',)).get(pk=order_id)
        order.stock_reserved = True
        order.save(update_fields=['stock_reserved'])
        transaction.on_commit(partial(send_confirmation_email.delay, order_id))
    return reservation
```

**Complex — wrong**
```python
from django.db import transaction, models
from myapp.tasks import send_confirmation_email
from myapp.services import reserve_inventory


class Order(models.Model):
    stock_reserved = models.BooleanField(default=False)
    total_cents = models.BigIntegerField(default=0)


def place_order(order_id, sku, qty):
    with transaction.atomic():
        order = Order.objects.select_for_update(of=('self',)).get(pk=order_id)
        reservation = reserve_inventory(sku, qty)
        send_confirmation_email.delay(order_id)
        order.stock_reserved = True
        order.save(update_fields=['stock_reserved'])
    return reservation
```
Why it fails: the inventory reservation (an external service) and the email dispatch both run while the order row is locked — the lock is held for the whole external round-trip, and the email task can start before the transaction commits (worker reads a not-yet-committed order). Fix: move `reserve_inventory` before `atomic`, keep the locked span to lock → mutate → save, and defer the task with `transaction.on_commit`.
