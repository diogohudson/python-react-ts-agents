# djg-30yr examples — architecture.md § Modular monolith vs microservices
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Default at scale is modular monolith; extract a service only with concrete criteria

**Simple — right**

```python  # Django 4.2+
from django.apps import AppConfig


class MediaConfig(AppConfig):
    name = "apps.media"
    default_auto_field = "django.db.models.BigAutoField"
```
Media processing stays an in-process app; it is only a candidate for extraction because it is CPU-bound (independent scaling profile) — a documented criterion, not a guess.

**Simple — wrong** — violates: "Team pain alone ('the codebase is big') is NOT a criterion."

```python  # Django 4.2+
import requests


def create_invoice(*, order_id: int) -> dict:
    return requests.post(
        "https://billing.internal.svc/invoices",
        json={"order_id": order_id},
        timeout=5,
    ).json()
```
Why it fails: billing was carved into a network service because "the repo got too big," with no independent scaling/deploy/tech/team-contract driver — every invoice now costs a synchronous cross-process hop and a new failure mode. Fix: keep billing an in-process module until one of the four concrete extraction criteria actually holds.

**Complex — right**

```python  # Django 4.2+
from django.db import models, transaction


class Transcode(models.Model):
    source_key = models.CharField(max_length=512)
    status = models.CharField(max_length=16, default="pending")


class TranscodeQuerySet(models.QuerySet):
    def pending(self) -> "TranscodeQuerySet":
        return self.filter(status="pending")


class TranscodeManager(models.Manager.from_queryset(TranscodeQuerySet)):
    pass


class TranscodeModel(Transcode):
    class Meta:
        proxy = True

    objects = TranscodeManager()


def enqueue_transcode(*, source_key: str) -> Transcode:
    with transaction.atomic():
        job = Transcode.objects.create(source_key=source_key)
        transaction.on_commit(lambda: run_transcode.delay(job.pk))
    return job


def run_transcode(pk: int) -> None:
    ...
```
Media transcoding is CPU-bound with a distinct scaling profile (criterion a), so it runs on its own Celery queue/worker while still living in the monolith; a real service extraction is deferred until that scaling need forces a separate deployable.

**Complex — wrong**

```python  # Django 4.2+
import requests
from django.db import models, transaction


class Upload(models.Model):
    source_key = models.CharField(max_length=512)


def enqueue_transcode(*, source_key: str) -> Upload:
    with transaction.atomic():
        upload = Upload.objects.create(source_key=source_key)

        def _dispatch() -> None:
            requests.post(
                "https://transcode.svc/jobs",
                json={"key": source_key},
                timeout=3,
            )

        transaction.on_commit(_dispatch)
    return upload
```
Why it fails: transcoding was split into a standalone HTTP service purely to shrink the codebase, with no measured scaling or deploy-cadence driver — the team now owns a distributed monolith (synchronous coupling, no autonomy) that is strictly worse than the in-process module. Fix: run it as a dedicated queue inside the monolith and extract only when a named criterion (independent scaling/deploy/tech/team contract) is demonstrated.

### §2 — Module boundaries only real if enforced by tooling: import-linter with layers contracts in CI

**Simple — right**

```toml  # import-linter contract in pyproject.toml
[tool.importlinter]
root_package = "apps"

[[tool.importlinter.contracts]]
name = "Layered architecture"
type = "layers"
layers = ["apps.api", "apps.billing", "apps.core"]
```
`lint-imports` runs in CI; a higher layer importing a lower one is allowed, the reverse fails the build.

**Simple — wrong** — violates: "Module boundaries are only real if enforced by tooling ... Unenforced boundaries decay in months."

```markdown
# CONTRIBUTING.md
Please do not import from `apps.api` inside `apps.core`.
Keep the layers clean — reviewers will catch violations.
```
Why it fails: a boundary documented only in prose and left to reviewer vigilance has no enforcement, so the first hurried PR that reaches across it merges and the layering rots within months. Fix: encode the same rule as an `import-linter` `layers` contract and run `lint-imports` in CI.

**Complex — right**

```python  # Django 4.2+ — enforced by the import-linter contract above
from apps.billing.services import invoice_create
from apps.core.models import Account
from rest_framework import serializers, viewsets


class InvoiceInputSerializer(serializers.Serializer):
    account_id = serializers.IntegerField()
    amount_cents = serializers.IntegerField(min_value=1)


class InvoiceViewSet(viewsets.ViewSet):
    def create(self, request):
        payload = InvoiceInputSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        account = Account.objects.get(pk=payload.validated_data["account_id"])
        invoice = invoice_create(
            account=account, amount_cents=payload.validated_data["amount_cents"]
        )
        return serializers.Serializer(invoice).data
```
`apps.api` (top layer) imports downward into `apps.billing` and `apps.core`; the `layers` contract mechanically guarantees `apps.core` can never import back up into `apps.api`.

**Complex — wrong**

```python  # Django 4.2+ — reverse import; no CI contract catches it
from apps.api.serializers import InvoiceInputSerializer
from django.db import models


class Account(models.Model):
    email = models.EmailField(unique=True)

    def build_invoice_payload(self, amount_cents: int) -> dict:
        serializer = InvoiceInputSerializer(
            data={"account_id": self.pk, "amount_cents": amount_cents}
        )
        serializer.is_valid(raise_exception=True)
        return serializer.validated_data
```
Why it fails: `apps.core` (lowest layer) imports upward into `apps.api`, inverting the dependency direction; with no `import-linter` contract in CI the cycle merges silently and the layering is boundary-in-name-only. Fix: add the `layers` contract and run `lint-imports` in CI so the reverse import fails the build.

### §3 — Each module exposes public interface; other modules import ONLY that surface

**Simple — right**

```python  # Django 4.2+
from apps.billing.selectors import invoice_get


def render_receipt(*, invoice_id: int) -> str:
    invoice = invoice_get(invoice_id=invoice_id)
    return f"Receipt #{invoice.number}"
```
The consumer imports `apps.billing.selectors` — the module's declared public surface — and nothing else.

**Simple — wrong** — violates: "other modules import ONLY that surface, never another module's models, serializers, or internals."

```python  # Django 4.2+
from apps.billing.models import Invoice


def render_receipt(*, invoice_id: int) -> str:
    invoice = Invoice.objects.get(pk=invoice_id)
    return f"Receipt #{invoice.number}"
```
Why it fails: reaching into `apps.billing.models` binds this consumer to billing's private ORM shape, so any rename or manager change inside billing breaks a caller billing does not know exists. Fix: import through `apps.billing.selectors` (the public interface), not the model.

**Complex — right**

```python  # Django 4.2+
# apps/billing/selectors.py  — the public surface
from django.db import models


class Invoice(models.Model):
    number = models.CharField(max_length=32, unique=True)
    account_id = models.IntegerField()
    total_cents = models.IntegerField()


class InvoiceQuerySet(models.QuerySet):
    def for_account(self, account_id: int) -> "InvoiceQuerySet":
        return self.filter(account_id=account_id)


def invoice_list_for_account(*, account_id: int) -> list["Invoice"]:
    return list(Invoice.objects.filter(account_id=account_id).order_by("-id"))


# apps/reporting/services.py  — the consumer
from apps.billing.selectors import invoice_list_for_account


def account_statement(*, account_id: int) -> dict:
    invoices = invoice_list_for_account(account_id=account_id)
    return {"account_id": account_id, "count": len(invoices)}
```
`apps.reporting` calls `invoice_list_for_account`, letting billing own the queryset shape and `order_by`; the reporting module never touches `Invoice.objects` directly.

**Complex — wrong**

```python  # Django 4.2+
from apps.billing.selectors import Invoice, InvoiceQuerySet


def account_statement(*, account_id: int) -> dict:
    qs = InvoiceQuerySet(model=Invoice).for_account(account_id).order_by("-id")
    return {"account_id": account_id, "count": qs.count()}
```
Why it fails: `apps.reporting` instantiates billing's queryset class and re-implements the fetch ordering internally, so it depends on billing internals (`InvoiceQuerySet`, `.for_account`) that are not part of the sanctioned public function surface. Fix: import and call the public `invoice_list_for_account` selector instead of billing's internal queryset.

### §4 — Cross-module writes go through owning module's service, never by importing other module's Model

**Simple — right**

```python  # Django 4.2+
from apps.billing.services import invoice_create


def checkout(*, account_id: int, amount_cents: int) -> None:
    invoice_create(account_id=account_id, amount_cents=amount_cents)
```
The write is delegated to billing's own `invoice_create` service, which owns the `Invoice` table.

**Simple — wrong** — violates: "never by importing the other module's Model and calling `.objects.create()` — table ownership is per-module even inside one database."

```python  # Django 4.2+
from apps.billing.models import Invoice


def checkout(*, account_id: int, amount_cents: int) -> None:
    Invoice.objects.create(account_id=account_id, total_cents=amount_cents)
```
Why it fails: writing another module's table directly bypasses billing's invariants (number generation, validation, tax rules) that live in `invoice_create`, so rows land in an inconsistent state that billing never intended. Fix: call `apps.billing.services.invoice_create` — the owning module's write path.

**Complex — right**

```python  # Django 4.2+
# apps/billing/services.py — owns the Invoice write path
from django.core.exceptions import ValidationError
from django.db import models, transaction


class Invoice(models.Model):
    number = models.CharField(max_length=32, unique=True)
    account_id = models.IntegerField()
    total_cents = models.IntegerField()

    def clean(self) -> None:
        if self.total_cents <= 0:
            raise ValidationError("total_cents must be positive")


def invoice_create(*, account_id: int, amount_cents: int) -> Invoice:
    with transaction.atomic():
        invoice = Invoice(
            number=f"INV-{account_id}-{amount_cents}",
            account_id=account_id,
            total_cents=amount_cents,
        )
        invoice.full_clean()
        invoice.save()
    return invoice


# apps/orders/services.py — cross-module consumer
from apps.billing.services import invoice_create


def order_complete(*, order_id: int, account_id: int, amount_cents: int) -> None:
    invoice_create(account_id=account_id, amount_cents=amount_cents)
```
The orders module completes an order by calling billing's service, which runs `full_clean()` and number assignment inside billing's own transaction and ownership.

**Complex — wrong**

```python  # Django 4.2+
from apps.billing.services import Invoice
from django.db import transaction


def order_complete(*, order_id: int, account_id: int, amount_cents: int) -> None:
    with transaction.atomic():
        Invoice.objects.create(
            number=f"INV-{account_id}",
            account_id=account_id,
            total_cents=amount_cents,
        )
```
Why it fails: the orders module imports billing's `Invoice` and calls `.objects.create()` directly, skipping `invoice_create`'s `full_clean()` and number-format logic — billing's invariants are silently unenforced on this write path even though both live in one database. Fix: route the write through `invoice_create`, never through `Invoice.objects.create()`.

### §5 — Before extraction: candidate module must achieve zero inbound imports, service-API communication, no cross-module JOINs

**Simple — right**

```python  # Django 4.2+
from apps.billing.selectors import invoice_get


def notify_paid(*, invoice_id: int) -> None:
    invoice = invoice_get(invoice_id=invoice_id)
    send_receipt(account_id=invoice.account_id)
```
The consumer talks to billing only through its public selector and reads no cross-module rows via JOIN — the module is import-clean and extraction-ready.

**Simple — wrong** — violates: "the candidate module must already run in-process with ... (3) no cross-module JOINs in its queries."

```python  # Django 4.2+
from apps.orders.models import Order


def unpaid_order_emails() -> list[str]:
    return list(
        Order.objects.filter(invoice__status="unpaid").values_list(
            "account__email", flat=True
        )
    )
```
Why it fails: this billing-side query JOINs across `Order` and `Account` tables owned by other modules, so extracting billing to a service is impossible without schema surgery — the JOIN would become a cross-network query that no longer exists. Fix: fetch the needed data through the owning modules' service/selector APIs so the candidate has no cross-module JOINs before extraction.

**Complex — right**

```python  # Django 4.2+
# apps/billing/tasks.py — extraction-ready: no cross-module JOIN, API-only reads
from apps.accounts.selectors import account_get
from apps.billing.selectors import invoice_list_unpaid


def dunning_run() -> int:
    sent = 0
    for invoice in invoice_list_unpaid():
        account = account_get(account_id=invoice.account_id)
        send_reminder(email=account.email)
        sent += 1
    return sent
```
Billing's dunning job reads its own unpaid invoices from its selector and resolves each account through `apps.accounts`'s public API — one selector call per module, zero cross-module JOINs, so the module can be lifted out later.

**Complex — wrong**

```python  # Django 4.2+
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey("accounts.Account", on_delete=models.PROTECT)
    status = models.CharField(max_length=16)


def dunning_run() -> int:
    rows = Invoice.objects.filter(status="unpaid").select_related("account")
    sent = 0
    for invoice in rows:
        send_reminder(email=invoice.account.email)
        sent += 1
    return sent
```
Why it fails: `select_related("account")` emits a SQL JOIN into the `accounts` module's table, so billing cannot run without directly reading another module's rows — the prerequisite of no cross-module JOINs is unmet and a network extraction would break this query. Fix: drop the JOIN and resolve accounts through `apps.accounts`'s selector API before considering extraction.

### §6 — Do not share Django ORM models package between separately deployed services

**Simple — right**

```python  # Django 4.2+ — extracted service talks over a contract, not shared models
import requests


def fetch_invoice(*, invoice_id: int) -> dict:
    return requests.get(
        f"https://billing.svc/api/v1/invoices/{invoice_id}", timeout=3
    ).json()
```
The separately deployed consumer reads billing over a versioned HTTP contract; it does not import billing's ORM classes.

**Simple — wrong** — violates: "Do not share the Django ORM models package between separately deployed services — it couples schemas and deploys."

```python  # Django 4.2+
from shared_models.billing import Invoice


def fetch_invoice(*, invoice_id: int) -> dict:
    invoice = Invoice.objects.get(pk=invoice_id)
    return {"number": invoice.number, "total_cents": invoice.total_cents}
```
Why it fails: importing a shared `Invoice` model package means every schema migration in one service forces a coordinated redeploy of the other, re-coupling the two deployables they were split to decouple. Fix: give each deployed service its own schema and communicate over a contract-based API.

**Complex — right**

```python  # Django 4.2+ — reporting service owns its own schema, reads billing via API
import requests
from django.db import models


class InvoiceSnapshot(models.Model):
    external_invoice_id = models.IntegerField(unique=True)
    number = models.CharField(max_length=32)
    total_cents = models.IntegerField()


def sync_invoice(*, external_invoice_id: int) -> InvoiceSnapshot:
    data = requests.get(
        f"https://billing.svc/api/v1/invoices/{external_invoice_id}", timeout=3
    ).json()
    snapshot, _ = InvoiceSnapshot.objects.update_or_create(
        external_invoice_id=external_invoice_id,
        defaults={"number": data["number"], "total_cents": data["total_cents"]},
    )
    return snapshot
```
The reporting service defines its own `InvoiceSnapshot` schema and hydrates it from billing's HTTP contract; the two services migrate and deploy independently.

**Complex — wrong**

```python  # Django 4.2+ — reporting deploy imports billing's ORM package directly
from billing_orm.models import Invoice
from django.db import models


class ReportRow(models.Model):
    invoice = models.ForeignKey(Invoice, on_delete=models.DO_NOTHING)
    computed_total = models.IntegerField()


def build_report_row(*, invoice_id: int) -> ReportRow:
    invoice = Invoice.objects.get(pk=invoice_id)
    return ReportRow.objects.create(
        invoice=invoice, computed_total=invoice.total_cents
    )
```
Why it fails: the reporting service imports billing's `Invoice` ORM package and even FKs to it, so a column change in billing's `Invoice` breaks reporting's migrations and boot — the two "separate" services are schema-coupled and can no longer deploy independently. Fix: replace the shared model with a local schema populated from billing's contract-based API.

### §7 — Pitfall: cross-module FK constraints make later extraction schema surgery; signals hide dependency graph

**Simple — right**

```python  # Django 4.2+ — soft reference across a planned future split boundary
from django.db import models


class Invoice(models.Model):
    account_id = models.IntegerField(db_index=True)
    total_cents = models.IntegerField()
```
Where billing may later split from accounts, an indexed `IntegerField` reference plus service-level integrity replaces a hard cross-module FK, so extraction is not schema surgery.

**Simple — wrong** — violates: "cross-module FK constraints make later extraction a schema surgery ... use `IntegerField`/UUID reference + service-level integrity instead of a hard FK."

```python  # Django 4.2+
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey("accounts.Account", on_delete=models.PROTECT)
    total_cents = models.IntegerField()
```
Why it fails: a hard FK to another module's table binds the two schemas at the database level, so extracting billing later requires dropping the constraint and rewriting integrity across a network boundary — exactly the schema surgery the rule warns against. Fix: use an indexed `IntegerField`/UUID reference with integrity enforced in the service, and make the tradeoff explicit.

**Complex — right**

```python  # Django 4.2+ — cross-module effect is an explicit service call, not a hidden signal
from apps.audit.services import audit_record
from django.db import models, transaction


class Invoice(models.Model):
    account_id = models.IntegerField(db_index=True)
    total_cents = models.IntegerField()


def invoice_create(*, account_id: int, total_cents: int) -> Invoice:
    with transaction.atomic():
        invoice = Invoice.objects.create(
            account_id=account_id, total_cents=total_cents
        )
        transaction.on_commit(
            lambda: audit_record(entity="invoice", entity_id=invoice.pk)
        )
    return invoice
```
The audit side effect is a visible call to `apps.audit.services.audit_record` inside the service, so the billing→audit dependency appears in the import graph `import-linter` reads.

**Complex — wrong**

```python  # Django 4.2+ — the same cross-module write hidden behind a signal
from apps.audit.models import AuditEntry
from django.db import models
from django.db.models.signals import post_save
from django.dispatch import receiver


class Invoice(models.Model):
    account_id = models.IntegerField(db_index=True)
    total_cents = models.IntegerField()


@receiver(post_save, sender=Invoice)
def _write_audit(sender, instance, created, **kwargs) -> None:
    if created:
        AuditEntry.objects.create(entity="invoice", entity_id=instance.pk)
```
Why it fails: the billing→audit write happens through a `post_save` receiver mutating another module's `AuditEntry` table, and `import-linter` cannot see a signal receiver in the dependency graph — the cross-module coupling is invisible to boundary tooling and would silently break on any bulk path. Fix: make the cross-module effect an explicit service call so the dependency is both visible to tooling and enforced on all write paths.
