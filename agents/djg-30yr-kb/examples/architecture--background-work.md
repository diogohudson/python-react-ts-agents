# djg-30yr examples — architecture.md § Background work
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every task enqueue depending on DB state MUST use transaction.on_commit
**Simple — right**
```python
from django.db import transaction
from myapp.tasks import send_welcome_email


def register_user(*, email):
    with transaction.atomic():
        user = User.objects.create(email=email)
        transaction.on_commit(lambda: send_welcome_email.delay(user.pk))
    return user
```
**Simple — wrong** — violates: "A bare `.delay()` inside `atomic()` races the worker against the commit → `DoesNotExist`"
```python
from django.db import transaction
from myapp.tasks import send_welcome_email


def register_user(*, email):
    with transaction.atomic():
        user = User.objects.create(email=email)
        send_welcome_email.delay(user.pk)
    return user
```
Why it fails: the message is broker-visible before the outer transaction commits; a fast worker fetches `user.pk` and gets `DoesNotExist` because the row is not yet durable. Fix: wrap the enqueue in `transaction.on_commit(lambda: ...)`.

**Complex — right**
```python
from django.db import models, transaction


class OrderQuerySet(models.QuerySet):
    def paid(self):
        return self.filter(status="paid")


class Order(models.Model):
    status = models.CharField(max_length=16, default="pending")
    total_cents = models.IntegerField()
    objects = OrderQuerySet.as_manager()


def order_mark_paid(*, order_id, amount_cents):
    from billing.tasks import issue_receipt

    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order_id)
        order.status = "paid"
        order.total_cents = amount_cents
        order.save(update_fields=["status", "total_cents"])
        transaction.on_commit(lambda: issue_receipt.delay(order.pk))
    return order
```
**Complex — wrong**
```python
from django.db import models, transaction


class OrderQuerySet(models.QuerySet):
    def paid(self):
        return self.filter(status="paid")


class Order(models.Model):
    status = models.CharField(max_length=16, default="pending")
    total_cents = models.IntegerField()
    objects = OrderQuerySet.as_manager()


def order_mark_paid(*, order_id, amount_cents):
    from billing.tasks import issue_receipt

    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order_id)
        order.status = "paid"
        order.total_cents = amount_cents
        order.save(update_fields=["status", "total_cents"])
        issue_receipt.delay(order.pk)
    return order
```
Why it fails: the `issue_receipt` worker races the enclosing `atomic()`; under contention it reads the pre-commit `pending` status or misses the row entirely. Fix: enqueue via `transaction.on_commit` so the task runs only after the outermost commit.

### §2 — Pass robust=True for independent on_commit callbacks; on_commit is best-effort
**Simple — right**
```python  # Django 4.2+
from django.db import transaction
from analytics.tasks import record_signup


def register_user(*, email):
    with transaction.atomic():
        user = User.objects.create(email=email)
        transaction.on_commit(
            lambda: record_signup.delay(user.pk), robust=True
        )
    return user
```
**Simple — wrong** — violates: "Pass `robust=True` for independent `on_commit` callbacks"
```python
from django.db import transaction
from analytics.tasks import record_signup
from audit.tasks import write_audit_log


def register_user(*, email):
    with transaction.atomic():
        user = User.objects.create(email=email)
        transaction.on_commit(lambda: record_signup.delay(user.pk))
        transaction.on_commit(lambda: write_audit_log.delay(user.pk))
    return user
```
Why it fails: `on_commit` runs callbacks in registration order and, without `robust=True`, an exception raised while enqueuing `record_signup` aborts the loop so `write_audit_log` never fires. Fix: pass `robust=True` on independent callbacks so one enqueue failure is logged and the rest still run.

**Complex — right**
```python  # Django 4.2+
from django.db import models, transaction


class LedgerEntry(models.Model):
    account_id = models.IntegerField()
    amount_cents = models.IntegerField()
    idempotency_key = models.CharField(max_length=64, unique=True)


class OutboxEvent(models.Model):
    topic = models.CharField(max_length=64)
    payload = models.JSONField()
    published = models.BooleanField(default=False)


def post_ledger_entry(*, account_id, amount_cents, idempotency_key, event_payload):
    with transaction.atomic():
        entry = LedgerEntry.objects.create(
            account_id=account_id,
            amount_cents=amount_cents,
            idempotency_key=idempotency_key,
        )
        OutboxEvent.objects.create(topic="ledger.posted", payload=event_payload)
    return entry
```
**Complex — wrong**
```python  # Django 4.2+
from django.db import models, transaction


class LedgerEntry(models.Model):
    account_id = models.IntegerField()
    amount_cents = models.IntegerField()
    idempotency_key = models.CharField(max_length=64, unique=True)


def post_ledger_entry(*, account_id, amount_cents, idempotency_key):
    from billing.tasks import publish_ledger_event

    with transaction.atomic():
        entry = LedgerEntry.objects.create(
            account_id=account_id,
            amount_cents=amount_cents,
            idempotency_key=idempotency_key,
        )
        transaction.on_commit(lambda: publish_ledger_event.delay(entry.pk))
    return entry
```
Why it fails: `on_commit` is best-effort, not transactional — a broker outage between commit and enqueue silently drops the billing event with no durable record that it was owed. Fix: use the transactional outbox — write the event row in the same transaction and let a relay publish it at-least-once.

### §3 — Pass primary keys and scalar identifiers as task arguments, never model instances
**Simple — right**
```python
from celery import shared_task


@shared_task
def resize_avatar(user_id):
    user = User.objects.get(pk=user_id)
    user.avatar.generate_thumbnail()
```
**Simple — wrong** — violates: "never model instances or querysets (stale-state and serialization hazards)"
```python
from celery import shared_task


@shared_task
def resize_avatar(user):
    user.avatar.generate_thumbnail()
```
Why it fails: the instance is pickled at enqueue time, freezing its attribute values, so the task operates on a stale snapshot that never re-reads the database and carries serialization hazards for unpicklable fields. Fix: pass `user_id` and re-fetch fresh state inside the task.

**Complex — right**
```python
from celery import shared_task
from django.db import models


class Invoice(models.Model):
    status = models.CharField(max_length=16, default="draft")
    recipient_email = models.EmailField()


@shared_task
def deliver_invoice(invoice_id):
    invoice = Invoice.objects.select_related("customer").get(pk=invoice_id)
    if invoice.status != "sent":
        return
    _send_pdf(invoice.recipient_email, invoice.pk)


def invoice_finalize(*, invoice_id):
    from billing.tasks import deliver_invoice
    from django.db import transaction

    with transaction.atomic():
        Invoice.objects.filter(pk=invoice_id).update(status="sent")
        transaction.on_commit(lambda: deliver_invoice.delay(invoice_id))
```
**Complex — wrong**
```python
from celery import shared_task
from django.db import models


class Invoice(models.Model):
    status = models.CharField(max_length=16, default="draft")
    recipient_email = models.EmailField()


@shared_task
def deliver_invoice(invoice):
    if invoice.status != "sent":
        return
    _send_pdf(invoice.recipient_email, invoice.pk)


def invoice_finalize(*, invoice_id):
    from billing.tasks import deliver_invoice
    from django.db import transaction

    with transaction.atomic():
        invoice = Invoice.objects.get(pk=invoice_id)
        invoice.status = "sent"
        invoice.save(update_fields=["status"])
        transaction.on_commit(lambda: deliver_invoice.delay(invoice))
```
Why it fails: the pickled `invoice` freezes `status="sent"` from enqueue time, so the guard passes even if a concurrent write later reverted the status — the task acts on stale serialized state. Fix: enqueue `invoice_id` and re-fetch inside the task.

### §4 — Every task touching persistent state or external systems must be idempotent
**Simple — right**
```python
from celery import shared_task


@shared_task(acks_late=True)
def grant_referral_bonus(user_id, referral_id):
    _, created = Bonus.objects.get_or_create(
        user_id=user_id, referral_id=referral_id, defaults={"amount_cents": 500}
    )
    if created:
        _credit_wallet(user_id, 500)
```
**Simple — wrong** — violates: "Every task touching persistent state ... must be idempotent ... Mandatory once `acks_late=True` is set"
```python
from celery import shared_task


@shared_task(acks_late=True)
def grant_referral_bonus(user_id, referral_id):
    Bonus.objects.create(user_id=user_id, referral_id=referral_id, amount_cents=500)
    _credit_wallet(user_id, 500)
```
Why it fails: with `acks_late=True` a worker crash after `_credit_wallet` but before ack redelivers the message, double-crediting the wallet. Fix: guard on a natural key with `get_or_create` and only apply the side effect when the row is newly created.

**Complex — right**
```python
from celery import shared_task
from django.db import models, transaction


class Payout(models.Model):
    STATES = {"pending", "sent"}
    invoice_id = models.IntegerField(unique=True)
    state = models.CharField(max_length=16, default="pending")
    external_ref = models.CharField(max_length=64, blank=True)


@shared_task(acks_late=True, bind=True)
def send_payout(self, invoice_id):
    with transaction.atomic():
        payout = Payout.objects.select_for_update().get(invoice_id=invoice_id)
        if payout.state == "sent":
            return
        ref = _gateway_transfer(invoice_id, idempotency_key=str(invoice_id))
        payout.state = "sent"
        payout.external_ref = ref
        payout.save(update_fields=["state", "external_ref"])
```
**Complex — wrong**
```python
from celery import shared_task
from django.db import models


class Payout(models.Model):
    invoice_id = models.IntegerField(unique=True)
    state = models.CharField(max_length=16, default="pending")
    external_ref = models.CharField(max_length=64, blank=True)


@shared_task(acks_late=True, bind=True)
def send_payout(self, invoice_id):
    payout = Payout.objects.get(invoice_id=invoice_id)
    ref = _gateway_transfer(invoice_id)
    payout.state = "sent"
    payout.external_ref = ref
    payout.save(update_fields=["state", "external_ref"])
```
Why it fails: no state-machine guard and no gateway idempotency key, so `acks_late` redelivery after a crash re-runs `_gateway_transfer` and issues a second real transfer. Fix: guard on `state` under `select_for_update` and pass a stable idempotency key to the external call.

### §5 — Retry discipline: autoretry_for with retry_backoff, retry_jitter, finite max_retries
**Simple — right**
```python
from celery import shared_task
from requests import RequestException


@shared_task(
    autoretry_for=(RequestException,),
    retry_backoff=True,
    retry_jitter=True,
    max_retries=5,
)
def sync_contact(contact_id):
    _push_to_crm(contact_id)
```
**Simple — wrong** — violates: "blanket `autoretry_for=(Exception,)` is a defect"
```python
from celery import shared_task


@shared_task(autoretry_for=(Exception,), retry_backoff=True)
def sync_contact(contact_id):
    _push_to_crm(contact_id)
```
Why it fails: catching bare `Exception` retries non-transient bugs (a `TypeError`, a `DoesNotExist`) for the default three attempts and then fails, hammering the CRM and never surfacing the real error for diagnosis; the retry policy is implicit rather than explicitly bounded. Fix: enumerate only transient exceptions and set an explicit finite `max_retries` with a dead-letter path.

**Complex — right**
```python
from celery import shared_task
from django.db import OperationalError
from requests import RequestException


@shared_task(
    bind=True,
    autoretry_for=(RequestException, OperationalError),
    retry_backoff=True,
    retry_jitter=True,
    max_retries=6,
)
def enrich_lead(self, lead_id):
    try:
        payload = _fetch_enrichment(lead_id)
        _store_enrichment(lead_id, payload)
    except (RequestException, OperationalError) as exc:
        if self.request.retries >= self.max_retries:
            _on_enrich_exhausted(lead_id)
        raise exc


def _on_enrich_exhausted(lead_id):
    from deadletter.services import deadletter_record

    deadletter_record(topic="enrich_lead", key=lead_id)
```
**Complex — wrong**
```python
from celery import shared_task
from requests import RequestException


@shared_task(autoretry_for=(RequestException,), retry_backoff=True, max_retries=None)
def enrich_lead(lead_id):
    payload = _fetch_enrichment(lead_id)
    _store_enrichment(lead_id, payload)
```
Why it fails: `max_retries=None` disables Celery's default finite retry limit and omits `retry_jitter=True`, so a persistently failing upstream retries forever with no backoff jitter and exhausted work is dropped with no dead-letter capture. Fix: set a finite `max_retries`, add `retry_jitter=True`, and route exhausted tasks to a failure service.

### §6 — Queue routing: separate queues for realtime/default/heavy
**Simple — right**
```python
task_routes = {
    "notify.tasks.push_realtime_alert": {"queue": "realtime"},
    "reports.tasks.rebuild_monthly_rollup": {"queue": "heavy"},
}
```
**Simple — wrong** — violates: "A single shared queue lets bulk jobs starve user-facing tasks"
```python
task_routes = {}
```
Why it fails: with no routing every task lands on the single default queue, so a long batch rollup occupies all workers and user-facing alerts wait behind it. Fix: route latency-sensitive and heavy tasks to separate queues served by dedicated workers via `worker -Q`.

**Complex — right**
```python
from celery import shared_task

task_routes = {
    "notify.tasks.push_realtime_alert": {"queue": "realtime"},
    "reports.tasks.rebuild_monthly_rollup": {"queue": "heavy"},
}


@shared_task(soft_time_limit=10, time_limit=15)
def push_realtime_alert(user_id):
    _emit_push(user_id)


@shared_task(soft_time_limit=1800, time_limit=2000)
def rebuild_monthly_rollup(period):
    _rebuild(period)
```
```bash
celery -A proj worker -Q realtime --concurrency=8 -n realtime@%h
celery -A proj worker -Q heavy --concurrency=2 -n heavy@%h
```
**Complex — wrong**
```python
from celery import shared_task


@shared_task
def push_realtime_alert(user_id):
    _emit_push(user_id)


@shared_task
def rebuild_monthly_rollup(period):
    _rebuild(period)
```
Why it fails: both tasks share the default queue and neither declares `soft_time_limit`/`time_limit`, so an unbounded rollup pins every worker and starves realtime alerts. Fix: define `task_routes` with dedicated `-Q` workers per class and set both time limits on every task.

### §7 — Tasks are thin interfaces: fetch data, call service, handle retry
**Simple — right**
```python
from celery import shared_task
from orders.services import order_fulfill


@shared_task
def fulfill_order(order_id):
    order_fulfill(order_id=order_id)
```
**Simple — wrong** — violates: "Business logic lives in the service, testable without a broker"
```python
from celery import shared_task


@shared_task
def fulfill_order(order_id):
    order = Order.objects.get(pk=order_id)
    order.status = "fulfilled"
    order.save(update_fields=["status"])
    _reserve_inventory(order)
    _charge_card(order)
    _email_receipt(order)
```
Why it fails: the whole fulfillment invariant lives in the task body, so it cannot be exercised without a broker and no view or management command can reuse the write path. Fix: move the logic into `order_fulfill` and let the task only fetch-args and delegate.

**Complex — right**
```python
from celery import shared_task
from django.db import models, transaction


class Subscription(models.Model):
    status = models.CharField(max_length=16, default="active")
    renews_on = models.DateField()


def subscription_renew(*, subscription_id):
    with transaction.atomic():
        sub = Subscription.objects.select_for_update().get(pk=subscription_id)
        _charge(sub)
        sub.renews_on = _next_period(sub.renews_on)
        sub.save(update_fields=["renews_on"])
    return sub


@shared_task(autoretry_for=(TimeoutError,), max_retries=3)
def renew_subscription(subscription_id):
    subscription_renew(subscription_id=subscription_id)
```
**Complex — wrong**
```python
from celery import shared_task
from django.db import models, transaction


class Subscription(models.Model):
    status = models.CharField(max_length=16, default="active")
    renews_on = models.DateField()


@shared_task(autoretry_for=(TimeoutError,), max_retries=3)
def renew_subscription(subscription_id):
    with transaction.atomic():
        sub = Subscription.objects.select_for_update().get(pk=subscription_id)
        _charge(sub)
        sub.renews_on = _next_period(sub.renews_on)
        sub.save(update_fields=["renews_on"])
```
Why it fails: the renewal state transition exists only inside the task, so the admin action and the nightly management command cannot call it and the logic needs a worker to test. Fix: extract `subscription_renew` as the single write path and keep the task a thin wrapper.

### §8 — Pitfall: CELERY_TASK_ALWAYS_EAGER hides on_commit race; acks_late default False
**Simple — right**
```python
from django.test import TestCase


class RegisterTests(TestCase):
    def test_welcome_email_enqueued_after_commit(self):
        with self.captureOnCommitCallbacks(execute=True) as callbacks:
            register_user(email="a@example.com")
        self.assertEqual(len(callbacks), 1)
```
**Simple — wrong** — violates: "`CELERY_TASK_ALWAYS_EAGER=True` in tests executes the task inline INSIDE the open transaction — hides the exact race `on_commit` prevents"
```python
from django.core import mail
from django.db import transaction
from django.test import TestCase, override_settings
from myapp.tasks import send_welcome_email


def register_user(*, email):
    with transaction.atomic():
        user = User.objects.create(email=email)
        send_welcome_email.delay(user.pk)


@override_settings(CELERY_TASK_ALWAYS_EAGER=True)
class RegisterTests(TestCase):
    def test_welcome_email_sent(self):
        register_user(email="a@example.com")
        self.assertEqual(len(mail.outbox), 1)
```
Why it fails: eager mode executes `send_welcome_email` inline inside `register_user`'s still-open transaction, so the bare `.delay()` looks correct and the test passes green while production races the commit boundary and a fast worker reads the row too early. Fix: drop eager mode, enqueue via `transaction.on_commit`, and assert the enqueue with `captureOnCommitCallbacks(execute=True)`.

**Complex — right**
```python
from celery import shared_task
from django.db import models, transaction
from django.test import TestCase
from unittest import mock


class Payment(models.Model):
    status = models.CharField(max_length=16, default="pending")


@shared_task(acks_late=True)
def capture_payment(payment_id):
    with transaction.atomic():
        p = Payment.objects.select_for_update().get(pk=payment_id)
        if p.status == "captured":
            return
        p.status = "captured"
        p.save(update_fields=["status"])


def payment_authorize(*, payment_id):
    with transaction.atomic():
        Payment.objects.filter(pk=payment_id).update(status="authorized")
        transaction.on_commit(lambda: capture_payment.delay(payment_id))


class PaymentTests(TestCase):
    def test_capture_enqueued_on_commit(self):
        payment = Payment.objects.create()
        with mock.patch("capture_payment.delay") as delay:
            with self.captureOnCommitCallbacks(execute=True):
                payment_authorize(payment_id=payment.pk)
        delay.assert_called_once_with(payment.pk)
```
**Complex — wrong**
```python
from celery import shared_task
from django.db import models, transaction
from django.test import TestCase, override_settings


class Payment(models.Model):
    status = models.CharField(max_length=16, default="pending")


@shared_task(acks_late=True)
def capture_payment(payment_id):
    p = Payment.objects.get(pk=payment_id)
    p.status = "captured"
    p.save(update_fields=["status"])


def payment_authorize(*, payment_id):
    with transaction.atomic():
        Payment.objects.filter(pk=payment_id).update(status="authorized")
        capture_payment.delay(payment_id)


@override_settings(CELERY_TASK_ALWAYS_EAGER=True)
class PaymentTests(TestCase):
    def test_capture(self):
        payment = Payment.objects.create()
        payment_authorize(payment_id=payment.pk)
        payment.refresh_from_db()
        self.assertEqual(payment.status, "captured")
```
Why it fails: eager mode runs `capture_payment` inline inside `payment_authorize`'s still-open transaction, so the bare `.delay()` executes inline and the test passes green while production races the commit; inline eager execution also never redelivers, so the missing `acks_late` idempotency guard is never exercised. Fix: enqueue via `transaction.on_commit`, run tests non-eager with `captureOnCommitCallbacks(execute=True)`, and add a status guard to the task so redelivery under `acks_late=True` is safe.
