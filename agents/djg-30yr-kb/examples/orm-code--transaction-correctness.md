# djg-30yr examples — orm-code.md § Transaction correctness
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — NEVER catch DatabaseError/IntegrityError inside atomic block and continue

**Simple — right**
```python
from django.db import transaction, IntegrityError
from myapp.models import Membership


def add_member(group, user):
    try:
        with transaction.atomic():
            Membership.objects.create(group=group, user=user)
    except IntegrityError:
        pass
    return Membership.objects.filter(group=group).count()
```

**Simple — wrong** — violates: "NEVER catch ... INSIDE an `atomic` block and continue querying"
```python
from django.db import transaction, IntegrityError
from myapp.models import Membership


def add_member(group, user):
    with transaction.atomic():
        try:
            Membership.objects.create(group=group, user=user)
        except IntegrityError:
            pass
        return Membership.objects.filter(group=group).count()
```
Why it fails: after the IntegrityError the outer transaction is marked broken (`needs_rollback`), so the subsequent `.count()` raises `TransactionManagementError`. Fix: move the failure-prone write into its own inner `with transaction.atomic():` and catch around that block.

**Complex — right**
```python
from django.db import transaction, IntegrityError, models


class Invoice(models.Model):
    number = models.CharField(max_length=32, unique=True)
    total_cents = models.PositiveIntegerField()


class InvoiceQuerySet(models.QuerySet):
    def for_customer(self, customer_id):
        return self.filter(customer_id=customer_id)


def import_invoices(customer_id, rows):
    imported = 0
    with transaction.atomic():
        for row in rows:
            try:
                with transaction.atomic():
                    Invoice.objects.create(
                        number=row["number"], total_cents=row["total_cents"]
                    )
                imported += 1
            except IntegrityError:
                continue
        total = Invoice.objects.for_customer(customer_id).count()
    return imported, total
```

**Complex — wrong**
```python
from django.db import transaction, IntegrityError, models


class Invoice(models.Model):
    number = models.CharField(max_length=32, unique=True)
    total_cents = models.PositiveIntegerField()


class InvoiceQuerySet(models.QuerySet):
    def for_customer(self, customer_id):
        return self.filter(customer_id=customer_id)


def import_invoices(customer_id, rows):
    imported = 0
    with transaction.atomic():
        for row in rows:
            try:
                Invoice.objects.create(
                    number=row["number"], total_cents=row["total_cents"]
                )
                imported += 1
            except IntegrityError:
                continue
        total = Invoice.objects.for_customer(customer_id).count()
    return imported, total
```
Why it fails: the `create()` runs directly in the single outer atomic block; the first duplicate `number` breaks the transaction, and the next loop iteration's `create()` (and the final `.count()`) raise `TransactionManagementError`. Fix: wrap each per-row `create()` in its own nested `atomic()` savepoint so the caught IntegrityError rolls back only that savepoint.

### §2 — Every side effect that must not fire on rollback

**Simple — right**
```python
from functools import partial
from django.db import transaction
from myapp.models import Order
from myapp.tasks import send_receipt


def place_order(user, cents):
    with transaction.atomic():
        order = Order.objects.create(user=user, total_cents=cents)
        transaction.on_commit(partial(send_receipt.delay, order.pk))
    return order
```

**Simple — wrong** — violates: "MUST go through `transaction.on_commit(...)`"
```python
from django.db import transaction
from myapp.models import Order
from myapp.tasks import send_receipt


def place_order(user, cents):
    with transaction.atomic():
        order = Order.objects.create(user=user, total_cents=cents)
        send_receipt.delay(order.pk)
    return order
```
Why it fails: `.delay()` enqueues immediately, so the worker can dequeue and query for `order.pk` before the transaction commits — the row does not exist yet, and if the block rolls back the task fires for a nonexistent order. Fix: defer the enqueue with `transaction.on_commit(partial(send_receipt.delay, order.pk))`.

**Complex — right**
```python
from functools import partial
from django.db import transaction, models
from myapp.tasks import reindex_document, notify_subscribers


class Document(models.Model):
    title = models.CharField(max_length=200)
    body = models.TextField()
    is_published = models.BooleanField(default=False)


class DocumentQuerySet(models.QuerySet):
    def published(self):
        return self.filter(is_published=True)


def publish_document(document_id, new_body):
    with transaction.atomic():
        document = Document.objects.select_for_update().get(pk=document_id)
        document.body = new_body
        document.is_published = True
        document.save(update_fields=["body", "is_published"])
        transaction.on_commit(partial(reindex_document.delay, document.pk))
        transaction.on_commit(partial(notify_subscribers.delay, document.pk))
    return document
```

**Complex — wrong**
```python
from django.db import transaction, models
from myapp.tasks import reindex_document, notify_subscribers


class Document(models.Model):
    title = models.CharField(max_length=200)
    body = models.TextField()
    is_published = models.BooleanField(default=False)


class DocumentQuerySet(models.QuerySet):
    def published(self):
        return self.filter(is_published=True)


def publish_document(document_id, new_body):
    with transaction.atomic():
        document = Document.objects.select_for_update().get(pk=document_id)
        document.body = new_body
        document.is_published = True
        document.save(update_fields=["body", "is_published"])
        reindex_document.delay(document.pk)
        notify_subscribers.delay(document.pk)
    return document
```
Why it fails: both tasks are enqueued mid-transaction; `reindex_document` can run against the pre-commit row (stale or absent under rollback), and subscribers get notified for a publish that never commits. Fix: wrap both enqueues in `transaction.on_commit(partial(...))`.

### §3 — on_commit callbacks run after OUTERMOST transaction commits

**Simple — right**
```python  # Django 5.0+
from django.db import transaction
from myapp.tasks import warm_cache


def refresh_all():
    with transaction.atomic():
        transaction.on_commit(warm_cache.delay, robust=True)
```

**Simple — wrong** — violates: "A raising `robust=False` callback suppresses all later callbacks"
```python
from django.db import transaction
from myapp.tasks import warm_cache, send_digest


def refresh_all():
    with transaction.atomic():
        transaction.on_commit(warm_cache.delay)
        transaction.on_commit(send_digest.delay)
```
Why it fails: `robust` defaults to `False`, so if the `warm_cache` callback raises, `send_digest` is never invoked — later independent callbacks are silently suppressed. Fix: register independent callbacks with `robust=True` so one failure does not swallow the rest.

**Complex — right**
```python  # Django 5.0+
from functools import partial
from django.db import transaction, models
from myapp.tasks import push_to_search, bump_counter


class Comment(models.Model):
    post_id = models.IntegerField()
    body = models.TextField()


def add_comment(post_id, body):
    with transaction.atomic():
        comment = Comment.objects.create(post_id=post_id, body=body)
        with transaction.atomic():
            transaction.on_commit(partial(bump_counter.delay, post_id))
        transaction.on_commit(
            partial(push_to_search.delay, comment.pk), robust=True
        )
    return comment
```

**Complex — wrong**
```python
from functools import partial
from django.db import transaction, models
from myapp.tasks import bump_counter


class Comment(models.Model):
    post_id = models.IntegerField()
    body = models.TextField()


def add_comment(post_id, body):
    with transaction.atomic():
        comment = Comment.objects.create(post_id=post_id, body=body)
        with transaction.atomic():
            comment.tagged = True
            comment.save(update_fields=["tagged"])
            transaction.on_commit(partial(bump_counter.delay, post_id))
        raise RuntimeError("validation failed")
    return comment
```
Why it fails: the author relies on the inner `with transaction.atomic()` block to make `bump_counter` fire when that block exits, then raises in the outer block assuming the inner callback already committed. The inner block is only a savepoint — a raising inner block and a discarded callback both defer to the outermost transaction. Here the inner block succeeds, so its callback is queued against the outer transaction; the subsequent `raise` rolls the outer block back and the callback is never run. The counter does not bump even though the callback registration looked local and complete. Fix: register the callback at the outermost scope that owns the commit, and do not register `on_commit` effects you expect to survive an outer rollback.

### §4 — In tests, TestCase never commits so on_commit never runs

**Simple — right**
```python
from django.test import TestCase
from myapp.models import Order


class OrderCommitTests(TestCase):
    def test_receipt_enqueued_on_commit(self):
        with self.captureOnCommitCallbacks(execute=True) as callbacks:
            Order.objects.create(user_id=1, total_cents=500)
        self.assertEqual(len(callbacks), 1)
```

**Simple — wrong** — violates: "`TestCase` never commits, so `on_commit` callbacks never run"
```python
from django.test import TestCase
from myapp.models import Order


class OrderCommitTests(TestCase):
    def test_receipt_enqueued_on_commit(self):
        Order.objects.create(user_id=1, total_cents=500)
        self.assertTrue(self.receipt_was_sent())
```
Why it fails: `TestCase` wraps each test in a transaction that rolls back, so the enclosing transaction never commits and the `on_commit` callback never fires — the assertion checks an effect that cannot have happened. Fix: run the write inside `self.captureOnCommitCallbacks(execute=True)` so registered callbacks execute.

**Complex — right**
```python
from unittest.mock import patch
from django.test import TestCase
from myapp.services import publish_document
from myapp.models import Document


class PublishDocumentTests(TestCase):
    def setUp(self):
        self.document = Document.objects.create(title="t", body="old")

    @patch("myapp.services.reindex_document.delay")
    @patch("myapp.services.notify_subscribers.delay")
    def test_publish_enqueues_after_commit(self, notify, reindex):
        with self.captureOnCommitCallbacks(execute=True):
            publish_document(self.document.pk, "new body")
        reindex.assert_called_once_with(self.document.pk)
        notify.assert_called_once_with(self.document.pk)
```

**Complex — wrong**
```python
from unittest.mock import patch
from django.test import TestCase
from myapp.services import publish_document
from myapp.models import Document


class PublishDocumentTests(TestCase):
    def setUp(self):
        self.document = Document.objects.create(title="t", body="old")

    @patch("myapp.services.reindex_document.delay")
    @patch("myapp.services.notify_subscribers.delay")
    def test_publish_enqueues_after_commit(self, notify, reindex):
        publish_document(self.document.pk, "new body")
        reindex.assert_called_once_with(self.document.pk)
        notify.assert_called_once_with(self.document.pk)
```
Why it fails: `publish_document` registers the enqueues via `on_commit`, but under `TestCase` the surrounding transaction never commits, so neither mock is called and both assertions fail even though production code is correct. Fix: wrap the call in `self.captureOnCommitCallbacks(execute=True)` (or use `TransactionTestCase`).

### §5 — ATOMIC_REQUESTS=True wraps every view; long views hold connections

**Simple — right**
```python
from django.db import transaction
from django.http import JsonResponse


@transaction.non_atomic_requests
def health_check(request):
    return JsonResponse({"status": "ok"})
```

**Simple — wrong** — violates: "Exempt hot read-only or long-running views with `@transaction.non_atomic_requests`"
```python
import time
from django.http import JsonResponse


def slow_report(request):
    time.sleep(30)
    return JsonResponse({"status": "ok"})
```
Why it fails: with `ATOMIC_REQUESTS=True` this view runs inside an implicit transaction for its full 30s, holding an idle-in-transaction connection that retains locks and blocks PostgreSQL vacuum. Fix: decorate long-running or read-only views with `@transaction.non_atomic_requests`.

**Complex — right**
```python
from django.db import transaction, models
from django.http import StreamingHttpResponse


class Event(models.Model):
    payload = models.JSONField()
    created_at = models.DateTimeField(auto_now_add=True)


class EventQuerySet(models.QuerySet):
    def recent(self):
        return self.order_by("-created_at")


@transaction.non_atomic_requests
def stream_events(request):
    def rows():
        for event in Event.objects.recent().iterator(chunk_size=2000):
            yield f"{event.pk}\n"

    return StreamingHttpResponse(rows(), content_type="text/plain")
```

**Complex — wrong**
```python
from django.db import models
from django.http import StreamingHttpResponse


class Event(models.Model):
    payload = models.JSONField()
    created_at = models.DateTimeField(auto_now_add=True)


class EventQuerySet(models.QuerySet):
    def recent(self):
        return self.order_by("-created_at")


def stream_events(request):
    def rows():
        for event in Event.objects.recent().iterator(chunk_size=2000):
            yield f"{event.pk}\n"

    return StreamingHttpResponse(rows(), content_type="text/plain")
```
Why it fails: under `ATOMIC_REQUESTS=True` the view function is wrapped in a transaction, but the `StreamingHttpResponse` body is consumed after the view returns and the transaction closes — the generator then iterates a server-side cursor outside any transaction, and the long-lived stream still holds a connection open the whole download. Fix: mark streaming views with `@transaction.non_atomic_requests` so the body runs outside the request transaction as intended.

### §6 — Rollback does NOT revert in-memory model field values

**Simple — right**
```python
from django.db import transaction, DatabaseError
from myapp.models import Account


def try_bump(account):
    original = account.balance_cents
    try:
        with transaction.atomic():
            account.balance_cents += 100
            account.save(update_fields=["balance_cents"])
            raise DatabaseError("downstream failure")
    except DatabaseError:
        account.balance_cents = original
    return account.balance_cents
```

**Simple — wrong** — violates: "Rollback does NOT revert in-memory model field values — restore Python state manually"
```python
from django.db import transaction, DatabaseError
from myapp.models import Account


def try_bump(account):
    try:
        with transaction.atomic():
            account.balance_cents += 100
            account.save(update_fields=["balance_cents"])
            raise DatabaseError("downstream failure")
    except DatabaseError:
        pass
    return account.balance_cents
```
Why it fails: the rollback reverts the database row but the in-memory `account.balance_cents` still holds the incremented value, so the returned/subsequently-used Python object is out of sync with the database. Fix: capture the original value (or call `account.refresh_from_db()`) after the caught rollback.

**Complex — right**
```python
from django.db import transaction, IntegrityError, models


class Wallet(models.Model):
    owner_id = models.IntegerField()
    credits = models.IntegerField(default=0)
    version = models.IntegerField(default=0)


class WalletQuerySet(models.QuerySet):
    def for_owner(self, owner_id):
        return self.filter(owner_id=owner_id)


def spend_credits(wallet, amount):
    snapshot = (wallet.credits, wallet.version)
    try:
        with transaction.atomic():
            wallet.credits -= amount
            wallet.version += 1
            wallet.save(update_fields=["credits", "version"])
            Wallet.objects.create(owner_id=wallet.owner_id, version=0)
    except IntegrityError:
        wallet.credits, wallet.version = snapshot
        return False
    return True
```

**Complex — wrong**
```python
from django.db import transaction, IntegrityError, models


class Wallet(models.Model):
    owner_id = models.IntegerField()
    credits = models.IntegerField(default=0)
    version = models.IntegerField(default=0)


class WalletQuerySet(models.QuerySet):
    def for_owner(self, owner_id):
        return self.filter(owner_id=owner_id)


def spend_credits(wallet, amount):
    try:
        with transaction.atomic():
            wallet.credits -= amount
            wallet.version += 1
            wallet.save(update_fields=["credits", "version"])
            Wallet.objects.create(owner_id=wallet.owner_id, version=0)
    except IntegrityError:
        return False
    return True
```
Why it fails: when the trailing `create()` raises IntegrityError the transaction rolls back the row, but the passed `wallet` instance keeps its decremented `credits` and bumped `version`; a caller that reads or re-saves that instance persists phantom state. Fix: snapshot the mutated fields before the block and restore them (or `refresh_from_db`) in the except branch.

### §7 — Use atomic(durable=True) on top-level business operations

**Simple — right**
```python
from django.db import transaction
from myapp.models import Payout


@transaction.atomic(durable=True)
def settle_payout(payout_id, cents):
    Payout.objects.filter(pk=payout_id).update(settled_cents=cents)
```

**Simple — wrong** — violates: "must not be silently nested inside a larger transaction"
```python
from django.db import transaction
from myapp.models import Payout


@transaction.atomic
def settle_payout(payout_id, cents):
    Payout.objects.filter(pk=payout_id).update(settled_cents=cents)
```
Why it fails: a plain `@transaction.atomic` becomes a savepoint when called inside a caller's transaction, so the "settled" write can silently roll back with the outer transaction instead of durably committing on its own. Fix: declare it `@transaction.atomic(durable=True)` so it raises `RuntimeError` if nested and only runs as a real outermost commit.

**Complex — right**
```python
from django.db import transaction, models


class LedgerEntry(models.Model):
    account_id = models.IntegerField()
    delta_cents = models.IntegerField()


class LedgerEntryQuerySet(models.QuerySet):
    def for_account(self, account_id):
        return self.filter(account_id=account_id)


@transaction.atomic(durable=True)
def post_double_entry(debit_account, credit_account, cents):
    LedgerEntry.objects.create(account_id=debit_account, delta_cents=-cents)
    LedgerEntry.objects.create(account_id=credit_account, delta_cents=cents)
```

**Complex — wrong**
```python
from django.db import transaction, models


class LedgerEntry(models.Model):
    account_id = models.IntegerField()
    delta_cents = models.IntegerField()


class LedgerEntryQuerySet(models.QuerySet):
    def for_account(self, account_id):
        return self.filter(account_id=account_id)


@transaction.atomic
def post_double_entry(debit_account, credit_account, cents):
    LedgerEntry.objects.create(account_id=debit_account, delta_cents=-cents)
    LedgerEntry.objects.create(account_id=credit_account, delta_cents=cents)


@transaction.atomic
def run_batch(pairs):
    for debit, credit, cents in pairs:
        post_double_entry(debit, credit, cents)
```
Why it fails: `post_double_entry` uses plain `@transaction.atomic`, so when `run_batch` wraps it the inner block is only a savepoint — a later failure in `run_batch` silently rolls back already-"posted" double entries the operation was supposed to commit independently. Fix: mark `post_double_entry` with `durable=True` so nesting it inside `run_batch` raises immediately instead of degrading to a savepoint.

### §8 — Keep transactions short: no network calls, no LLM/API requests, no sleeps inside atomic

**Simple — right**
```python
from functools import partial
from django.db import transaction
from myapp.models import Ticket
from myapp.tasks import call_payment_gateway


def open_ticket(user, cents):
    with transaction.atomic():
        ticket = Ticket.objects.create(user=user, total_cents=cents)
        transaction.on_commit(partial(call_payment_gateway.delay, ticket.pk))
    return ticket
```

**Simple — wrong** — violates: "no network calls, no LLM/API requests ... inside `atomic`"
```python
import requests
from django.db import transaction
from myapp.models import Ticket


def open_ticket(user, cents):
    with transaction.atomic():
        ticket = Ticket.objects.create(user=user, total_cents=cents)
        requests.post("https://gateway.example/charge", json={"cents": cents})
    return ticket
```
Why it fails: the synchronous HTTP call runs while the transaction is open, holding the database connection idle-in-transaction (and any row locks) for the full network round-trip and any gateway latency. Fix: move the network call out of the block — enqueue it via `transaction.on_commit` or perform it after commit.

**Complex — right**
```python
from functools import partial
from django.db import transaction, models
from myapp.tasks import summarize_thread


class SupportThread(models.Model):
    subject = models.CharField(max_length=200)
    summary = models.TextField(blank=True)


class SupportThreadQuerySet(models.QuerySet):
    def unsummarized(self):
        return self.filter(summary="")


def close_thread(thread_id):
    with transaction.atomic():
        thread = (
            SupportThread.objects.select_for_update().get(pk=thread_id)
        )
        thread.save(update_fields=["subject"])
        transaction.on_commit(partial(summarize_thread.delay, thread.pk))
    return thread
```

**Complex — wrong**
```python
from django.db import transaction, models
from myapp.clients import llm_client


class SupportThread(models.Model):
    subject = models.CharField(max_length=200)
    summary = models.TextField(blank=True)


class SupportThreadQuerySet(models.QuerySet):
    def unsummarized(self):
        return self.filter(summary="")


def close_thread(thread_id):
    with transaction.atomic():
        thread = (
            SupportThread.objects.select_for_update().get(pk=thread_id)
        )
        thread.summary = llm_client.summarize(thread.subject)
        thread.save(update_fields=["subject", "summary"])
    return thread
```
Why it fails: the `select_for_update()` takes a row lock and the transaction stays open across the multi-second LLM request, so every concurrent writer of that row blocks for the full model latency and the connection sits idle-in-transaction. Fix: compute the summary outside `atomic` (or defer it to a Celery task via `transaction.on_commit`) and keep only the lock+write inside the block.
