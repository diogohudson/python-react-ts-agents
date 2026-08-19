# djg-30yr examples — gotchas.md § Test flakiness
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — TestCase wraps in rolled-back transaction: on_commit never runs

**Simple — right**
```python
from django.test import TestCase
from django.core import mail


class WelcomeEmailTest(TestCase):
    def test_signup_sends_email(self):
        with self.captureOnCommitCallbacks(execute=True):
            create_account(email="a@example.com")
        self.assertEqual(len(mail.outbox), 1)
```

**Simple — wrong** — violates: "your on_commit() callbacks will never be run"
```python
from django.test import TestCase
from django.core import mail


class WelcomeEmailTest(TestCase):
    def test_signup_sends_email(self):
        create_account(email="a@example.com")
        self.assertEqual(len(mail.outbox), 1)
```
Why it fails: `TestCase` wraps the test in a transaction that is rolled back, never committed, so the `transaction.on_commit` callback that enqueues the email never fires; the assertion passes only because the count is checked before any real send would have run — a false green. Fix: wrap the action in `self.captureOnCommitCallbacks(execute=True)`.

**Complex — right**
```python
from django.db import models, transaction
from django.test import TestCase


class Invoice(models.Model):
    number = models.CharField(max_length=32, unique=True)
    finalized = models.BooleanField(default=False)


def finalize_invoice(invoice_id):
    with transaction.atomic():
        invoice = Invoice.objects.select_for_update().get(pk=invoice_id)
        invoice.finalized = True
        invoice.save(update_fields=["finalized"])
        transaction.on_commit(lambda: enqueue_pdf_render.delay(invoice.pk))


class FinalizeInvoiceTests(TestCase):
    def test_finalize_enqueues_render(self):
        invoice = Invoice.objects.create(number="INV-1")
        with self.captureOnCommitCallbacks(execute=True) as callbacks:
            finalize_invoice(invoice.pk)
        self.assertEqual(len(callbacks), 1)
        invoice.refresh_from_db()
        self.assertTrue(invoice.finalized)
```

**Complex — wrong**
```python
from django.db import models, transaction
from django.test import TestCase
from unittest import mock


class Invoice(models.Model):
    number = models.CharField(max_length=32, unique=True)
    finalized = models.BooleanField(default=False)


def finalize_invoice(invoice_id):
    with transaction.atomic():
        invoice = Invoice.objects.get(pk=invoice_id)
        invoice.finalized = True
        invoice.save(update_fields=["finalized"])
        transaction.on_commit(lambda: enqueue_pdf_render.delay(invoice.pk))


class FinalizeInvoiceTests(TestCase):
    @mock.patch("myapp.tasks.enqueue_pdf_render.delay")
    def test_finalize_enqueues_render(self, delay):
        invoice = Invoice.objects.create(number="INV-1")
        finalize_invoice(invoice.pk)
        delay.assert_called_once()
```
Why it fails: inside `TestCase` the outer transaction is rolled back at teardown, so the registered `on_commit` callback is discarded and `enqueue_pdf_render.delay` is never invoked; `assert_called_once()` raises, or worse the ticket's actual behavior (the render enqueue) ships untested. Fix: capture and execute the callbacks with `self.captureOnCommitCallbacks(execute=True)`.

### §2 — select_for_update(), commit/rollback observation CANNOT be tested in TestCase

**Simple — right**
```python
from django.db import transaction
from django.test import TransactionTestCase


class RowLockTests(TransactionTestCase):
    def test_select_for_update_locks_row(self):
        account = Account.objects.create(balance=100)
        with transaction.atomic():
            locked = Account.objects.select_for_update().get(pk=account.pk)
            self.assertEqual(locked.balance, 100)
```

**Simple — wrong** — violates: "docs mandate TransactionTestCase for those"
```python
from django.db import transaction
from django.test import TestCase


class RowLockTests(TestCase):
    def test_select_for_update_locks_row(self):
        account = Account.objects.create(balance=100)
        with transaction.atomic():
            locked = Account.objects.select_for_update().get(pk=account.pk)
            self.assertEqual(locked.balance, 100)
```
Why it fails: `TestCase` already holds an outer atomic block, so the inner `atomic()` is a savepoint, not a real transaction; the row lock behavior `select_for_update` is meant to exercise cannot be observed, and any commit/rollback assertion is meaningless. Fix: use `TransactionTestCase`, which issues real commits.

**Complex — right**
```python
import threading

from django.db import models, transaction
from django.test import TransactionTestCase


class Seat(models.Model):
    row = models.CharField(max_length=4)
    held_by = models.IntegerField(null=True)


def reserve_seat(seat_id, user_id):
    with transaction.atomic():
        seat = Seat.objects.select_for_update().get(pk=seat_id)
        if seat.held_by is None:
            seat.held_by = user_id
            seat.save(update_fields=["held_by"])
            return True
        return False


class SeatReservationTests(TransactionTestCase):
    reset_sequences = True

    def test_only_one_reservation_wins(self):
        seat = Seat.objects.create(row="A1")
        results = []

        def worker(user_id):
            results.append(reserve_seat(seat.pk, user_id))

        threads = [threading.Thread(target=worker, args=(i,)) for i in range(2)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()

        self.assertEqual(results.count(True), 1)
```

**Complex — wrong**
```python
import threading

from django.db import models, transaction
from django.test import TestCase


class Seat(models.Model):
    row = models.CharField(max_length=4)
    held_by = models.IntegerField(null=True)


def reserve_seat(seat_id, user_id):
    with transaction.atomic():
        seat = Seat.objects.select_for_update().get(pk=seat_id)
        if seat.held_by is None:
            seat.held_by = user_id
            seat.save(update_fields=["held_by"])
            return True
        return False


class SeatReservationTests(TestCase):
    def test_only_one_reservation_wins(self):
        seat = Seat.objects.create(row="A1")
        results = []

        def worker(user_id):
            results.append(reserve_seat(seat.pk, user_id))

        threads = [threading.Thread(target=worker, args=(i,)) for i in range(2)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()

        self.assertEqual(results.count(True), 1)
```
Why it fails: under `TestCase` all queries share one connection inside one outer transaction, and the spawned threads either collide on that single connection or see uncommitted state, so the `select_for_update` mutual-exclusion this test claims to prove is never exercised. Fix: use `TransactionTestCase` so each thread runs its own committed transaction.

### §3 — Never assert hardcoded PKs (pk=1): sequences NOT reset between transaction-rollback tests

**Simple — right**
```python
from django.test import TestCase


class ArticleTests(TestCase):
    def test_created_article_is_returned(self):
        article = Article.objects.create(title="Hello")
        fetched = Article.objects.get(title="Hello")
        self.assertEqual(fetched.pk, article.pk)
```

**Simple — wrong** — violates: "sequences are NOT reset between transaction-rollback tests"
```python
from django.test import TestCase


class ArticleTests(TestCase):
    def test_created_article_is_returned(self):
        Article.objects.create(title="Hello")
        fetched = Article.objects.get(title="Hello")
        self.assertEqual(fetched.pk, 1)
```
Why it fails: rollback undoes the row but not the sequence counter, so after earlier tests in the same run the next insert gets pk 7 or 42, not 1; the assertion passes in isolation and fails in the full suite — classic order-dependent flake. Fix: reference `obj.pk` from the created instance.

**Complex — right**
```python
from django.db import models
from django.test import TestCase


class Order(models.Model):
    reference = models.CharField(max_length=20, unique=True)


class OrderLine(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name="lines")
    sku = models.CharField(max_length=20)


class OrderSerializerTests(TestCase):
    def test_serialized_payload_links_lines_to_order(self):
        order = Order.objects.create(reference="R-100")
        line = OrderLine.objects.create(order=order, sku="ABC")
        payload = serialize_order(order)
        self.assertEqual(payload["id"], order.pk)
        self.assertEqual(payload["lines"][0]["order_id"], line.order_id)
```

**Complex — wrong**
```python
from django.db import models
from django.test import TestCase


class Order(models.Model):
    reference = models.CharField(max_length=20, unique=True)


class OrderLine(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name="lines")
    sku = models.CharField(max_length=20)


class OrderSerializerTests(TestCase):
    def test_serialized_payload_links_lines_to_order(self):
        order = Order.objects.create(reference="R-100")
        OrderLine.objects.create(order=order, sku="ABC")
        payload = serialize_order(order)
        self.assertEqual(payload["id"], 1)
        self.assertEqual(payload["lines"][0]["order_id"], 1)
```
Why it fails: both assertions bake in pk 1, but `TestCase` rolls back rows without resetting the auto-increment sequence, so once any prior test inserts an `Order` or `OrderLine` these ids are 2, 3, … and the test breaks only when run after its neighbors. Fix: assert against `order.pk` / `line.order_id` from the created objects.

### §4 — setUpTestData objects deep-copied per test; objects that can't deepcopy break isolation

**Simple — right**
```python
from django.test import TestCase


class ProfileTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.user = User.objects.create(username="alice")

    def test_username(self):
        self.assertEqual(self.user.username, "alice")
```

**Simple — wrong** — violates: "must support creating deep copies with copy.deepcopy()"
```python
from django.test import TestCase


class ProfileTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.user = User.objects.create(username="alice")
        cls.fixture_file = open("/var/tmp/golden.json", encoding="utf-8")

    def test_username(self):
        self.assertEqual(self.user.username, "alice")
        self.fixture_file.seek(0)
```
Why it fails: Django deep-copies every `setUpTestData` class attribute per test to isolate mutation, so each attribute must support `copy.deepcopy`; an open file object does not (`TypeError: cannot pickle 'TextIOWrapper' instances`), so setup raises instead of yielding a fresh per-test copy. Fix: build per-test objects like open handles in `setUp`, not `setUpTestData`.

**Complex — right**
```python
from unittest import mock

from django.db import models
from django.test import TestCase


class Campaign(models.Model):
    name = models.CharField(max_length=50)
    config = models.JSONField(default=dict)


class CampaignSendTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.campaign = Campaign.objects.create(name="Launch", config={"channel": "sms"})

    def setUp(self):
        self.gateway = mock.MagicMock()

    def test_send_uses_configured_channel(self):
        send_campaign(self.campaign, gateway=self.gateway)
        self.gateway.deliver.assert_called_once()
        self.assertEqual(self.campaign.config["channel"], "sms")
```

**Complex — wrong**
```python
from django.db import models
from django.test import TestCase


class Campaign(models.Model):
    name = models.CharField(max_length=50)
    config = models.JSONField(default=dict)


class CampaignSendTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.campaign = Campaign.objects.create(name="Launch", config={"channel": "sms"})
        cls.payload_seed = open("/var/tmp/campaign_seed.json", encoding="utf-8")

    def test_send_uses_configured_channel(self):
        send_campaign(self.campaign, payload_seed=self.payload_seed)
        self.assertEqual(self.campaign.config["channel"], "sms")
```
Why it fails: `cls.payload_seed` is an open file handle stored on the class via `setUpTestData`; Django deep-copies class attributes per test, and an open file object is not deepcopyable, so `copy.deepcopy` raises `TypeError: cannot pickle 'TextIOWrapper' instances` before the first assertion runs. Fix: keep genuinely non-copyable objects (open handles, live connections) in `setUp`, not `setUpTestData`.

### §5 — Runner reorders: all TestCase subclasses first; reproduce flakes with --shuffle and --reverse

**Simple — right**
```python
from django.test import TestCase


class CounterTests(TestCase):
    def test_increment_from_scratch(self):
        counter = Counter.objects.create(value=0)
        counter.increment()
        counter.refresh_from_db()
        self.assertEqual(counter.value, 1)
```

**Simple — wrong** — violates: "flakes appearing only in full runs are order-dependence"
```python
from django.test import TestCase

_shared_counter = []


class CounterTests(TestCase):
    def test_first_push(self):
        _shared_counter.append(1)
        self.assertEqual(len(_shared_counter), 1)

    def test_second_push(self):
        _shared_counter.append(2)
        self.assertEqual(len(_shared_counter), 2)
```
Why it fails: the tests communicate through module-global `_shared_counter`, so they only pass in one specific execution order; the runner groups and reorders tests, and `--shuffle` / `--reverse` change the order, exposing the hidden dependency. Fix: keep each test self-contained with no shared mutable module state.

**Complex — right**
```python
from django.db import models
from django.test import TestCase


class Feed(models.Model):
    slug = models.CharField(max_length=40, unique=True)


class FeedCache:
    _entries = {}


class FeedCacheTests(TestCase):
    def setUp(self):
        FeedCache._entries = {}

    def test_cache_populates_for_feed(self):
        feed = Feed.objects.create(slug="news")
        warm_feed_cache(feed)
        self.assertIn("news", FeedCache._entries)

    def test_cache_starts_empty(self):
        self.assertEqual(FeedCache._entries, {})
```

**Complex — wrong**
```python
from django.db import models
from django.test import TestCase


class Feed(models.Model):
    slug = models.CharField(max_length=40, unique=True)


class FeedCache:
    _entries = {}


class FeedCacheTests(TestCase):
    def test_cache_populates_for_feed(self):
        feed = Feed.objects.create(slug="news")
        warm_feed_cache(feed)
        self.assertIn("news", FeedCache._entries)

    def test_cache_starts_empty(self):
        self.assertEqual(FeedCache._entries, {})
```
Why it fails: `FeedCache._entries` is class-level module state that survives across tests and is never reset, so `test_cache_starts_empty` only passes when it runs before `test_cache_populates_for_feed`; the runner's reordering (and `--reverse`) flips them and the empty-cache assertion fails. Fix: reset the shared cache in `setUp` so order cannot matter.

### §6 — Override setUpClass MUST call super() first; raise SkipTest BEFORE super()

**Simple — right**
```python
from unittest import SkipTest

from django.test import TestCase


class ExternalServiceTests(TestCase):
    @classmethod
    def setUpClass(cls):
        if not external_service_available():
            raise SkipTest("service offline")
        super().setUpClass()
        cls.token = fetch_token()
```

**Simple — wrong** — violates: "raise SkipTest BEFORE super()"
```python
from unittest import SkipTest

from django.test import TestCase


class ExternalServiceTests(TestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        if not external_service_available():
            raise SkipTest("service offline")
        cls.token = fetch_token()
```
Why it fails: `super().setUpClass()` opens the class-level atomic transaction; raising after it leaks that transaction on teardown, which the docs tie to symptoms up to a segmentation fault. Fix: evaluate skip conditions and raise `SkipTest` before calling `super().setUpClass()`.

**Complex — right**
```python
from unittest import SkipTest

from django.db import models
from django.test import TestCase


class Region(models.Model):
    code = models.CharField(max_length=8, unique=True)


class RegionImportTests(TestCase):
    @classmethod
    def setUpClass(cls):
        if not import_fixtures_present():
            raise SkipTest("fixtures missing")
        super().setUpClass()
        cls.region = Region.objects.create(code="EU")

    def test_region_created(self):
        self.assertEqual(self.region.code, "EU")
```

**Complex — wrong**
```python
from unittest import SkipTest

from django.db import models
from django.test import TestCase


class Region(models.Model):
    code = models.CharField(max_length=8, unique=True)


class RegionImportTests(TestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.region = Region.objects.create(code="EU")
        if not import_fixtures_present():
            raise SkipTest("fixtures missing")

    def test_region_created(self):
        self.assertEqual(self.region.code, "EU")
```
Why it fails: `super().setUpClass()` starts the class transaction and the `Region` insert runs inside it; raising `SkipTest` afterward abandons that open transaction without unwinding it, leaking the atomic block into the next class and producing crashes documented as far as a segmentation fault on some platforms. Fix: perform the skip check first, then `super().setUpClass()`, then create fixtures.

### §7 — --parallel clones one DB per worker; module-import test data and in-memory sharing are failures

**Simple — right**
```python
from django.test import TestCase


class TagTests(TestCase):
    def setUp(self):
        self.tag = Tag.objects.create(name="urgent")

    def test_tag_exists(self):
        self.assertTrue(Tag.objects.filter(name="urgent").exists())
```

**Simple — wrong** — violates: "test data created at module import time" is a parallel-only failure source
```python
from django.test import TestCase

Tag.objects.create(name="urgent")


class TagTests(TestCase):
    def test_tag_exists(self):
        self.assertTrue(Tag.objects.filter(name="urgent").exists())
```
Why it fails: the `create` runs at module import, before the test databases (one clone per `--parallel` worker) are set up and against the wrong connection; the row lands nowhere the workers query, so the assertion fails only under `--parallel`. Fix: create test data in `setUp` / `setUpTestData`, never at module import.

**Complex — right**
```python
from django.db import models
from django.test import TestCase


class Product(models.Model):
    sku = models.CharField(max_length=20, unique=True)
    price = models.DecimalField(max_digits=8, decimal_places=2)


class PricingTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.product = Product.objects.create(sku="A-1", price="9.99")

    def test_discounted_price(self):
        self.assertEqual(discounted_price(self.product, 0.1), 8.99)
```

**Complex — wrong**
```python
from django.db import models
from django.test import TestCase


class Product(models.Model):
    sku = models.CharField(max_length=20, unique=True)
    price = models.DecimalField(max_digits=8, decimal_places=2)


SEED_PRODUCT = Product.objects.create(sku="A-1", price="9.99")


class PricingTests(TestCase):
    def test_discounted_price(self):
        self.assertEqual(discounted_price(SEED_PRODUCT, 0.1), 8.99)
```
Why it fails: `SEED_PRODUCT` is created at module import against the default connection before any per-worker test-DB clone exists, so under `--parallel` each worker's isolated database has no such row and `SEED_PRODUCT` is stale/orphaned; the test green in serial runs, red in parallel. Fix: move the seed into `setUpTestData`, which runs inside each worker's own database.

### §8 — Time-dependent tests: mock timezone.now / use time-machine; never sleep() or compare real now()

**Simple — right**
```python
from datetime import datetime, timezone
from unittest import mock

from django.test import TestCase


class TimestampTests(TestCase):
    def test_created_at_is_frozen_instant(self):
        frozen = datetime(2026, 1, 1, tzinfo=timezone.utc)
        with mock.patch("django.utils.timezone.now", return_value=frozen):
            event = Event.objects.create(name="launch")
        self.assertEqual(event.created_at, frozen)
```

**Simple — wrong** — violates: "never sleep() or compare to real now()"
```python
import time

from django.utils import timezone
from django.test import TestCase


class TimestampTests(TestCase):
    def test_created_at_is_recent(self):
        event = Event.objects.create(name="launch")
        time.sleep(0.01)
        self.assertEqual(event.created_at, timezone.now())
```
Why it fails: `event.created_at` (set by `auto_now_add`) and the test's `timezone.now()` are two distinct real-clock reads separated by scheduling and a sleep, so they differ by microseconds and the equality flakes. Fix: mock `django.utils.timezone.now` to a fixed instant.

**Complex — right**
```python
from datetime import datetime, timedelta, timezone
from unittest import mock

from django.db import models
from django.test import TestCase


class Subscription(models.Model):
    started_at = models.DateTimeField()
    trial_days = models.IntegerField(default=14)


def trial_expired(subscription):
    from django.utils import timezone as tz
    deadline = subscription.started_at + timedelta(days=subscription.trial_days)
    return tz.now() > deadline


class TrialExpiryTests(TestCase):
    def test_trial_expires_after_window(self):
        start = datetime(2026, 1, 1, tzinfo=timezone.utc)
        sub = Subscription.objects.create(started_at=start, trial_days=14)
        with mock.patch("django.utils.timezone.now",
                        return_value=start + timedelta(days=15)):
            self.assertTrue(trial_expired(sub))
```

**Complex — wrong**
```python
from datetime import timedelta
from django.utils import timezone
from django.db import models
from django.test import TestCase


class Subscription(models.Model):
    started_at = models.DateTimeField()
    trial_days = models.IntegerField(default=14)


def trial_expired(subscription):
    deadline = subscription.started_at + timedelta(days=subscription.trial_days)
    return timezone.now() > deadline


class TrialExpiryTests(TestCase):
    def test_trial_expires_after_window(self):
        start = timezone.now() - timedelta(days=14, seconds=1)
        sub = Subscription.objects.create(started_at=start, trial_days=14)
        self.assertTrue(trial_expired(sub))
```
Why it fails: `start` is pinned one second past the boundary using the real clock, but `trial_expired` reads `timezone.now()` again later; the tiny drift between the two reads sits right on the expiry edge, so the test flips true/false unpredictably near the threshold. Fix: mock `django.utils.timezone.now` to a deterministic instant on each side of the boundary.

### §9 — Since Django 5.1, SimpleTestCase blocks database connections inside threads

**Simple — right**
```python  # Django 5.1+
from django.test import TransactionTestCase


class WorkerThreadTests(TransactionTestCase):
    def test_thread_can_write(self):
        import threading

        def worker():
            Job.objects.create(name="x")

        t = threading.Thread(target=worker)
        t.start()
        t.join()
        self.assertTrue(Job.objects.filter(name="x").exists())
```

**Simple — wrong** — violates: "SimpleTestCase blocks database connections inside threads"
```python  # Django 5.1+
from django.test import SimpleTestCase


class WorkerThreadTests(SimpleTestCase):
    def test_thread_can_write(self):
        import threading
        errors = []

        def worker():
            try:
                Job.objects.create(name="x")
            except Exception as exc:
                errors.append(exc)

        t = threading.Thread(target=worker)
        t.start()
        t.join()
        self.assertEqual(errors, [])
```
Why it fails: since Django 5.1 `SimpleTestCase` disallows database access, and as of 5.1 that block also covers connections opened inside spawned threads, so the threaded `Job.objects.create` raises `DatabaseOperationForbidden` where it silently ran before. Fix: use a database-enabled case (`TransactionTestCase`) for thread-spawning code that touches the ORM.

**Complex — right**
```python  # Django 5.1+
import threading

from django.db import models
from django.test import TransactionTestCase


class Metric(models.Model):
    key = models.CharField(max_length=40)
    value = models.IntegerField()


def record_metrics_concurrently(pairs):
    def worker(key, value):
        Metric.objects.create(key=key, value=value)

    threads = [threading.Thread(target=worker, args=p) for p in pairs]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


class MetricRecorderTests(TransactionTestCase):
    def test_all_metrics_persist(self):
        record_metrics_concurrently([("a", 1), ("b", 2)])
        self.assertEqual(Metric.objects.count(), 2)
```

**Complex — wrong**
```python  # Django 5.1+
import threading

from django.db import models
from django.test import SimpleTestCase


class Metric(models.Model):
    key = models.CharField(max_length=40)
    value = models.IntegerField()


def record_metrics_concurrently(pairs):
    def worker(key, value):
        Metric.objects.create(key=key, value=value)

    threads = [threading.Thread(target=worker, args=p) for p in pairs]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


class MetricRecorderTests(SimpleTestCase):
    def test_all_metrics_persist(self):
        record_metrics_concurrently([("a", 1), ("b", 2)])
        self.assertEqual(Metric.objects.count(), 2)
```
Why it fails: `SimpleTestCase` forbids DB access, and under Django 5.1 that prohibition extends into the worker threads, so each thread's `Metric.objects.create` raises instead of writing; the `count() == 2` assertion never succeeds. Fix: base thread-spawning ORM tests on `TransactionTestCase`.
