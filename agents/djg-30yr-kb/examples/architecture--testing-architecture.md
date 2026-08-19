# djg-30yr examples — architecture.md § Testing architecture
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Test pyramid: bulk = service/selector/manager tests hitting DB
**Simple — right**
```python
from django.test import TestCase
from catalog.models import Article
from catalog.services import article_publish


class ArticlePublishTests(TestCase):
    def test_publish_sets_status_and_timestamp(self):
        article = Article.objects.create(title="Hello", status="draft")
        article_publish(article=article)
        article.refresh_from_db()
        self.assertEqual(article.status, "published")
        self.assertIsNotNone(article.published_at)
```

**Simple — wrong** — violates: "service/selector/manager tests that DO hit the database (mocking the ORM tests nothing)"
```python
from unittest import TestCase, mock

from catalog.services import article_publish


class ArticlePublishTests(TestCase):
    def test_publish_calls_save(self):
        article = mock.MagicMock()
        article_publish(article=article)
        article.save.assert_called_once()
```
Why it fails: `article` is a mock, so the service's real ORM write, `full_clean()`, and status transition never execute; the assertion passes even if `status` is never set. Fix: create a real row and assert persisted state after `refresh_from_db()`.

**Complex — right**
```python
from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from billing.models import Invoice, Customer
from billing.services import invoice_finalize


class InvoiceServiceTests(TestCase):
    def test_finalize_transitions_and_totals(self):
        customer = Customer.objects.create(name="Acme")
        invoice = Invoice.objects.create(customer=customer, status="open")
        invoice.lineitem_set.create(amount=100)
        invoice_finalize(invoice=invoice)
        invoice.refresh_from_db()
        self.assertEqual(invoice.status, "finalized")
        self.assertEqual(invoice.total, 100)


class InvoiceAPITests(TestCase):
    def setUp(self):
        self.client = APIClient()

    def test_detail_contract(self):
        customer = Customer.objects.create(name="Acme")
        invoice = Invoice.objects.create(customer=customer, status="open")
        resp = self.client.get(reverse("invoice-detail", args=[invoice.pk]))
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(set(resp.json()), {"id", "status", "total", "customer"})
```

**Complex — wrong**
```python
from unittest import TestCase, mock


class InvoiceServiceTests(TestCase):
    @mock.patch("billing.services.Invoice.objects")
    def test_finalize(self, objects):
        from billing.services import invoice_finalize
        invoice = mock.MagicMock(status="open")
        invoice_finalize(invoice=invoice)
        objects.filter.assert_called()
```
Why it fails: patching `Invoice.objects` and passing a mock invoice tests the mock's recorded calls, not the total computation or the DB state transition; a broken aggregate ships green. Fix: hit the DB in service tests and mock only external boundaries (HTTP, enqueue, email, clock).

### §2 — Test data: factory_boy factories, not JSON fixtures
**Simple — right**
```python
import factory
from catalog.models import Author


class AuthorFactory(factory.django.DjangoModelFactory):
    class Meta:
        model = Author

    name = factory.Sequence(lambda n: f"author-{n}")
```

**Simple — wrong** — violates: "factory_boy factories, not JSON fixtures (fixtures rot with every schema change, load slowly)"
```python
from django.test import TestCase


class AuthorTests(TestCase):
    fixtures = ["authors.json"]

    def test_author_loaded(self):
        from catalog.models import Author
        self.assertTrue(Author.objects.exists())
```
Why it fails: the JSON fixture hardcodes every field, so any schema change (new non-null column, renamed field) breaks the fixture load for every test that references it, and it loads slowly. Fix: replace `fixtures` with a `factory_boy` factory that builds the minimal valid object.

**Complex — right**
```python
import factory
from billing.models import Customer, Invoice


class CustomerFactory(factory.django.DjangoModelFactory):
    class Meta:
        model = Customer

    name = factory.Sequence(lambda n: f"customer-{n}")


class InvoiceFactory(factory.django.DjangoModelFactory):
    class Meta:
        model = Invoice

    customer = factory.SubFactory(CustomerFactory)
    status = "open"

    class Params:
        finalized = factory.Trait(status="finalized")
```

**Complex — wrong**
```python
import factory
from billing.models import Customer, Invoice


class InvoiceFactory(factory.django.DjangoModelFactory):
    class Meta:
        model = Invoice

    customer = factory.SubFactory("billing.factories.CustomerFactory")
    status = "open"

    @factory.post_generation
    def lines(self, create, extracted, **kwargs):
        if not create:
            return
        for _ in range(25):
            self.lineitem_set.create(amount=10)
```
Why it fails: the `post_generation` hook builds a deep 25-row graph on every plain `InvoiceFactory()` call, so tests that need only a bare invoice pay the graph cost and couple to unrelated line-item shape. Fix: build the minimal object and move the 25-line graph into an explicit trait/param used only where needed.

### §3 — Query-count regressions are test failures: assertNumQueries
**Simple — right**
```python
from django.test import TestCase
from catalog.models import Article


class ArticleListQueryTests(TestCase):
    def test_list_is_constant_queries(self):
        for _ in range(5):
            Article.objects.create(title="t")
        with self.assertNumQueries(1):
            list(Article.objects.all())
```

**Simple — wrong** — violates: "every list endpoint and every serializer with relations gets an assertNumQueries(N) ... so an added N+1 fails CI"
```python
from django.test import TestCase
from catalog.models import Article


class ArticleListQueryTests(TestCase):
    def test_list_returns_rows(self):
        for _ in range(5):
            Article.objects.create(title="t")
        rows = list(Article.objects.all())
        self.assertEqual(len(rows), 5)
```
Why it fails: the test asserts only row count, so a serializer that lazily traverses a relation per row (5 → 6 → N+1 queries) still passes and ships the regression. Fix: wrap the endpoint/serialization call in `assertNumQueries(N)`.

**Complex — right**
```python
from django.test import TestCase
from rest_framework.test import APIClient

from catalog.factories import ArticleFactory


class ArticleListAPITests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.articles = [ArticleFactory() for _ in range(10)]

    def setUp(self):
        self.client = APIClient()

    def test_list_query_count_flat_with_relations(self):
        with self.assertNumQueries(2):
            resp = self.client.get("/api/v1/articles/")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(len(resp.json()), 10)
```

**Complex — wrong**
```python
from django.test import TestCase
from rest_framework.test import APIClient

from catalog.factories import ArticleFactory


class ArticleListAPITests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.articles = [ArticleFactory() for _ in range(10)]

    def setUp(self):
        self.client = APIClient()

    def test_list_returns_all(self):
        resp = self.client.get("/api/v1/articles/")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(len(resp.json()), 10)
```
Why it fails: with 10 rows a per-row `author` SerializerMethodField issues 11 queries, but the test only checks status and length, so the N+1 passes CI and degrades under production row counts. Fix: bound the endpoint with `assertNumQueries(N)` so an added per-row query fails the build.

### §4 — TestCase wraps each test in rolled-back transaction: on_commit
**Simple — right**
```python
from django.test import TestCase
from django.db import transaction

from catalog.services import article_publish
from catalog.models import Article


class ArticlePublishOnCommitTests(TestCase):
    def test_enqueue_fires_after_commit(self):
        article = Article.objects.create(title="t", status="draft")
        with self.captureOnCommitCallbacks(execute=True) as callbacks:
            article_publish(article=article)
        self.assertEqual(len(callbacks), 1)
```

**Simple — wrong** — violates: "on_commit callbacks never run — use TestCase.captureOnCommitCallbacks(execute=True)"
```python
from unittest import mock
from django.test import TestCase

from catalog.services import article_publish
from catalog.models import Article


class ArticlePublishOnCommitTests(TestCase):
    @mock.patch("catalog.services.index_article")
    def test_enqueue_fires(self, index_article):
        article = Article.objects.create(title="t", status="draft")
        article_publish(article=article)
        index_article.delay.assert_called_once()
```
Why it fails: the service registers the enqueue via `transaction.on_commit`, and `TestCase` rolls back its wrapping transaction so the callback never fires; `delay` is never called and the assertion fails (or, if inverted, hides a broken enqueue). Fix: wrap the call in `self.captureOnCommitCallbacks(execute=True)`.

**Complex — right**
```python
from unittest import mock
from django.test import TestCase

from billing.factories import InvoiceFactory
from billing.services import invoice_finalize


class InvoiceFinalizeOnCommitTests(TestCase):
    @mock.patch("billing.services.send_receipt")
    def test_receipt_enqueued_after_commit(self, send_receipt):
        invoice = InvoiceFactory(status="open")
        with self.captureOnCommitCallbacks(execute=True):
            invoice_finalize(invoice=invoice)
        send_receipt.delay.assert_called_once_with(invoice.pk)
```

**Complex — wrong**
```python
from django.test import TransactionTestCase

from billing.factories import InvoiceFactory
from billing.services import invoice_finalize


class InvoiceFinalizeOnCommitTests(TransactionTestCase):
    def test_receipt_enqueued(self):
        invoice = InvoiceFactory(status="open")
        invoice_finalize(invoice=invoice)
        invoice.refresh_from_db()
        self.assertEqual(invoice.status, "finalized")
```
Why it fails: `TransactionTestCase` flushes the DB and is much slower, and this test never asserts the `on_commit` enqueue at all — reaching for the slow base class instead of `captureOnCommitCallbacks` both loses coverage and inflates runtime. Fix: keep `TestCase` and assert the callback with `captureOnCommitCallbacks(execute=True)`; reserve `TransactionTestCase` for real-commit/`LISTEN/NOTIFY` code.

### §5 — Structure mirrors source: test_services/test_selectors/test_apis
**Simple — right**
```python
from django.test import TestCase
from catalog.models import Article


class ArticlePublishServiceTests(TestCase):
    def test_publish_sets_status(self):
        article = Article.objects.create(title="t", status="draft")
        from catalog.services import article_publish
        article_publish(article=article)
        article.refresh_from_db()
        self.assertEqual(article.status, "published")
```

**Simple — wrong** — violates: "Each test asserts one behavior"
```python
from django.test import TestCase
from catalog.models import Article


class ArticleTests(TestCase):
    def test_everything(self):
        from catalog.services import article_publish, article_archive
        article = Article.objects.create(title="t", status="draft")
        article_publish(article=article)
        article.refresh_from_db()
        self.assertEqual(article.status, "published")
        article_archive(article=article)
        article.refresh_from_db()
        self.assertEqual(article.status, "archived")
```
Why it fails: one method asserts two distinct transitions, so a failure in publish and a failure in archive report as the same red test and can't be diagnosed independently. Fix: split into `test_publish_sets_status` and `test_archive_sets_status`, each asserting one behavior.

**Complex — right**
```python
from django.test import TestCase

from billing.factories import InvoiceFactory


class InvoiceSelectorTests(TestCase):
    def test_open_invoices_selector_excludes_finalized(self):
        InvoiceFactory(status="open")
        InvoiceFactory(finalized=True)
        from billing.selectors import invoice_list_open
        self.assertEqual(invoice_list_open().count(), 1)


class InvoiceFinalizeServiceTests(TestCase):
    def test_finalize_transitions_status(self):
        invoice = InvoiceFactory(status="open")
        from billing.services import invoice_finalize
        invoice_finalize(invoice=invoice)
        invoice.refresh_from_db()
        self.assertEqual(invoice.status, "finalized")
```

**Complex — wrong**
```python
from django.test import TestCase

from billing.factories import InvoiceFactory


class InvoiceTests(TestCase):
    def test_selector_and_finalize_together(self):
        from billing.selectors import invoice_list_open
        from billing.services import invoice_finalize
        open_invoice = InvoiceFactory(status="open")
        InvoiceFactory(finalized=True)
        self.assertEqual(invoice_list_open().count(), 1)
        invoice_finalize(invoice=open_invoice)
        open_invoice.refresh_from_db()
        self.assertEqual(open_invoice.status, "finalized")
        self.assertEqual(invoice_list_open().count(), 0)
```
Why it fails: selector filtering and the finalize transition are collapsed into one method in one undifferentiated `InvoiceTests` class, so structure no longer mirrors source (`test_selectors.py` vs `test_services.py`) and a single assertion break masks which layer regressed. Fix: separate selector tests from service tests, one behavior per method, in files mirroring the source modules.

### §6 — Speed budget: MD5PasswordHasher, --keepdb, setUpTestData
**Simple — right**
```python
# settings/test.py
from .base import *  # noqa

PASSWORD_HASHERS = ["django.contrib.auth.hashers.MD5PasswordHasher"]
```

**Simple — wrong** — violates: "PASSWORD_HASHERS=['django.contrib.auth.hashers.MD5PasswordHasher'] in test settings"
```python
# settings/test.py
from .base import *  # noqa

PASSWORD_HASHERS = ["django.contrib.auth.hashers.Argon2PasswordHasher"]
```
Why it fails: leaving the production-grade Argon2 hasher in test settings runs deliberately-slow key derivation on every user-creating test, inflating suite runtime with no test value. Fix: pin `MD5PasswordHasher` in the test settings module.

**Complex — right**
```python
from django.test import TestCase

from catalog.factories import ArticleFactory


class ArticleListTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.articles = [ArticleFactory() for _ in range(50)]

    def test_first_article_present(self):
        self.assertIn(self.articles[0], list(self.__class__.articles))

    def test_count_matches(self):
        from catalog.models import Article
        self.assertEqual(Article.objects.count(), 50)
```

**Complex — wrong**
```python
from django.test import TestCase

from catalog.factories import ArticleFactory


class ArticleListTests(TestCase):
    def setUp(self):
        self.articles = [ArticleFactory() for _ in range(50)]

    def test_first_article_present(self):
        self.assertIn(self.articles[0], self.articles)

    def test_count_matches(self):
        from catalog.models import Article
        self.assertEqual(Article.objects.count(), 50)
```
Why it fails: `setUp` re-creates all 50 read-only rows before every test method, so shared fixtures are rebuilt per test instead of once per class; the suite pays the insert cost N times. Fix: build shared read-only objects in `setUpTestData` (created once, wrapped in a class-level transaction).

### §7 — Pitfall: CELERY_TASK_ALWAYS_EAGER hides race; setUpTestData mutation
**Simple — right**
```python
import factory
from accounts.models import User


class UserFactory(factory.django.DjangoModelFactory):
    class Meta:
        model = User

    username = factory.Sequence(lambda n: f"user-{n}")
    email = factory.Sequence(lambda n: f"user-{n}@example.com")
```

**Simple — wrong** — violates: "factory.Faker with unconstrained values makes flaky tests on unique-constraint collisions — use sequences for unique fields"
```python
import factory
from accounts.models import User


class UserFactory(factory.django.DjangoModelFactory):
    class Meta:
        model = User

    username = factory.Faker("user_name")
    email = factory.Faker("email")
```
Why it fails: `Faker("user_name")`/`Faker("email")` draw from a finite pool, so a run that generates two identical values violates the unique constraint and the suite flakes non-deterministically. Fix: use `factory.Sequence` for every unique field.

**Complex — right**
```python
from unittest import mock
from django.test import TestCase, override_settings

from billing.factories import InvoiceFactory
from billing.services import invoice_finalize


@override_settings(CELERY_TASK_ALWAYS_EAGER=False)
class InvoiceFinalizeRaceTests(TestCase):
    @mock.patch("billing.services.send_receipt")
    def test_enqueue_ordered_after_commit(self, send_receipt):
        invoice = InvoiceFactory(status="open")
        with self.captureOnCommitCallbacks(execute=True):
            invoice_finalize(invoice=invoice)
        send_receipt.delay.assert_called_once_with(invoice.pk)
```

**Complex — wrong**
```python
from django.test import TestCase, override_settings

from billing.factories import InvoiceFactory
from billing.services import invoice_finalize


@override_settings(CELERY_TASK_ALWAYS_EAGER=True)
class InvoiceFinalizeSharedStateTests(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.invoice = InvoiceFactory(status="open")

    def test_finalize_marks_finalized(self):
        invoice_finalize(invoice=self.invoice)
        self.invoice.refresh_from_db()
        self.assertEqual(self.invoice.status, "finalized")

    def test_open_invoice_present(self):
        self.assertEqual(self.invoice.status, "open")
```
Why it fails: two compounding pitfalls — `ALWAYS_EAGER=True` runs the enqueued task inline inside the still-open transaction, hiding the exact delay-before-commit race `on_commit` guards; and `test_finalize_marks_finalized` mutates the `setUpTestData`-shared `cls.invoice`, so the sibling `test_open_invoice_present` sees leaked `finalized` state and fails order-dependently. Fix: keep eager mode off and assert enqueue via `captureOnCommitCallbacks`; never mutate `setUpTestData` objects — build per-test copies for write tests.
