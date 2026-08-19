# djg-30yr examples — architecture.md § Project layout & app boundaries
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Apps MUST form a directed acyclic graph
**Simple — right**
```python  # settings/base.py
INSTALLED_APPS = [
    "catalog",   # domain layer, imports only common
    "common",    # base layer, imports nothing app-local
]
# catalog/models.py
from django.db import models


class Product(models.Model):
    sku = models.CharField(max_length=32, unique=True)
```

**Simple — wrong** — violates: "forbid any import from a lower layer into a higher one"
```python  # common/models.py  (common is the LOWER/base layer)
from catalog.models import Product


class AuditEntry(models.Model):
    product = models.ForeignKey(Product, on_delete=models.CASCADE)
```
Why it fails: `common` (base layer) importing `catalog` (domain layer) reverses the layer order; `catalog` already imports `common`, so the two modules import each other and Python raises `ImportError`/partially-initialized-module at startup. Fix: point the FK the other direction — put `AuditEntry` in the higher layer, or extract the shared concept into a third base app both depend on.

**Complex — right**
```python  # billing/services.py  (domain layer: billing → accounts → common)
from django.db import transaction

from accounts.selectors import account_get_for_update
from billing.models import Invoice


@transaction.atomic
def invoice_issue(*, account_id: int, cents: int) -> Invoice:
    account = account_get_for_update(account_id=account_id)
    return Invoice.objects.create(account=account, amount_cents=cents)
```
```python  # accounts/selectors.py  (accounts imports only common, never billing)
from accounts.models import Account


def account_get_for_update(*, account_id: int) -> Account:
    return Account.objects.select_for_update().get(pk=account_id)
```

**Complex — wrong**
```python  # accounts/selectors.py  (accounts is LOWER than billing)
from accounts.models import Account
from billing.models import Invoice


def account_with_last_invoice(*, account_id: int) -> tuple[Account, Invoice]:
    account = Account.objects.get(pk=account_id)
    last = Invoice.objects.filter(account=account).latest("created_at")
    return account, last
```
Why it fails: `billing/services.py` imports `accounts.selectors`, and now `accounts.selectors` imports `billing.models` — an A↔B cycle; whichever app initializes first hits a half-loaded partner module. Fix: keep the reverse-direction read in `billing` (the higher layer that already owns `Invoice`), leaving `accounts` cycle-free.

### §2 — Cross-app model relations MUST use string references
**Simple — right**
```python  # orders/models.py
from django.db import models


class Order(models.Model):
    customer = models.ForeignKey(
        "customers.Customer", on_delete=models.PROTECT, related_name="orders"
    )
```

**Simple — wrong** — violates: "never a direct class import in models.py"
```python  # orders/models.py
from django.db import models

from customers.models import Customer


class Order(models.Model):
    customer = models.ForeignKey(
        Customer, on_delete=models.PROTECT, related_name="orders"
    )
```
Why it fails: importing `customers.models` at module top forces `customers` to be fully loaded before `orders` finishes; if `customers` also relates back to `orders`, the app registry cannot resolve either during population. Fix: reference the target as the string `"customers.Customer"` so the registry defers resolution.

**Complex — right**
```python  # shipments/models.py
from django.db import models


class ShipmentQuerySet(models.QuerySet):
    def for_order(self, order_id: int) -> "ShipmentQuerySet":
        return self.filter(order_id=order_id)


class Shipment(models.Model):
    order = models.ForeignKey(
        "orders.Order", on_delete=models.CASCADE, related_name="shipments"
    )
    carrier = models.ForeignKey(
        "logistics.Carrier", on_delete=models.PROTECT, related_name="shipments"
    )

    objects = ShipmentQuerySet.as_manager()
```

**Complex — wrong**
```python  # shipments/models.py
from django.db import models

from logistics.models import Carrier
from orders.models import Order


class Shipment(models.Model):
    order = models.ForeignKey(
        Order, on_delete=models.CASCADE, related_name="shipments"
    )
    carrier = models.ForeignKey(
        Carrier, on_delete=models.PROTECT, related_name="shipments"
    )
```
Why it fails: `orders.models` FK-references `shipments`, so `orders` importing `shipments` and `shipments` importing `orders.models`/`logistics.models` at top forms a load-order cycle the registry cannot untangle during `apps.populate`. Fix: use `"orders.Order"` and `"logistics.Carrier"` string targets so no cross-app model import runs at import time.

### §3 — Module-level imports of another app's models outside models.py are #1 circular-import source
**Simple — right**
```python  # notifications/apps.py
from django.apps import AppConfig


class NotificationsConfig(AppConfig):
    name = "notifications"

    def ready(self) -> None:
        from django.db.models.signals import post_save

        from accounts.models import Account
        from notifications.handlers import on_account_created

        post_save.connect(
            on_account_created, sender=Account, dispatch_uid="notif_account_created"
        )
```

**Simple — wrong** — violates: "Imports needed only for signal registration or startup wiring go inside `AppConfig.ready()`, never at module top of apps.py"
```python  # notifications/apps.py
from django.apps import AppConfig
from django.db.models.signals import post_save

from accounts.models import Account
from notifications.handlers import on_account_created


class NotificationsConfig(AppConfig):
    name = "notifications"

    def ready(self) -> None:
        post_save.connect(
            on_account_created, sender=Account, dispatch_uid="notif_account_created"
        )
```
Why it fails: `apps.py` is imported during app registry population, before models are ready; the top-level `from accounts.models import Account` runs too early and triggers `AppRegistryNotReady` or a partial-import cycle. Fix: move the model/handler imports inside `ready()`, where the registry is fully populated.

**Complex — right**
```python  # reporting/tasks.py
from celery import shared_task


@shared_task
def rebuild_daily_rollup(store_id: int) -> None:
    from analytics.services import rollup_recompute  # deferred cross-app import

    rollup_recompute(store_id=store_id)
```
```python  # reporting/apps.py
from django.apps import AppConfig


class ReportingConfig(AppConfig):
    name = "reporting"

    def ready(self) -> None:
        from reporting import signals  # noqa: F401  registers receivers
```

**Complex — wrong**
```python  # reporting/apps.py
from django.apps import AppConfig

from analytics.models import DailyRollup
from analytics.services import rollup_recompute


class ReportingConfig(AppConfig):
    name = "reporting"

    def ready(self) -> None:
        rollup_recompute  # wired via module-top imports


def bootstrap_first_rollup() -> None:
    DailyRollup.objects.first()
```
Why it fails: pulling `analytics.models`/`analytics.services` at the top of `apps.py` runs those imports the moment the registry loads `reporting`; if `analytics` wires back to `reporting` the two `apps.py` modules deadlock during population. Fix: import the analytics symbols lazily inside `ready()` (or inside the task/function body) so nothing cross-app resolves at module top.

### §4 — Every app has explicit apps.py with default_auto_field and idempotent ready(); NEVER run queries in ready()
**Simple — right**
```python  # inventory/apps.py
from django.apps import AppConfig


class InventoryConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "inventory"

    def ready(self) -> None:
        from django.db.models.signals import post_save

        from inventory.handlers import reindex_item

        post_save.connect(reindex_item, sender="inventory.Item", dispatch_uid="inv_reindex")
```

**Simple — wrong** — violates: "NEVER run queries or cache warms in `ready()` — it runs during `migrate`, test collection, and management commands"
```python  # inventory/apps.py
from django.apps import AppConfig
from django.core.cache import cache


class InventoryConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "inventory"

    def ready(self) -> None:
        from inventory.models import Item

        cache.set("item_count", Item.objects.count())
```
Why it fails: `ready()` runs during `migrate` (before the `inventory_item` table may exist) and during every management command, so `Item.objects.count()` raises `ProgrammingError`/`OperationalError` or hits the DB on `makemigrations`. Fix: remove the query — warm the cache lazily on first request or in a management command, never in `ready()`.

**Complex — right**
```python  # search/apps.py
from django.apps import AppConfig


class SearchConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "search"

    def ready(self) -> None:
        from django.db.models.signals import post_save, post_delete

        from search.indexers import upsert_document, remove_document

        for signal, receiver, uid in (
            (post_save, upsert_document, "search_upsert"),
            (post_delete, remove_document, "search_remove"),
        ):
            signal.connect(receiver, sender="catalog.Product", dispatch_uid=uid)
```

**Complex — wrong**
```python  # search/apps.py
from django.apps import AppConfig
from django.db.models.signals import post_save


class SearchConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "search"

    def ready(self) -> None:
        from catalog.models import Product
        from search.indexers import upsert_document, warm_synonym_cache

        warm_synonym_cache(list(Product.objects.values_list("category", flat=True)))
        post_save.connect(upsert_document, sender=Product)
```
Why it fails: two defects — `Product.objects.values_list(...)` queries during `migrate`/test collection when the table may not exist, and `post_save.connect` without `dispatch_uid` double-registers if `ready()` runs twice, firing `upsert_document` twice per save. Fix: drop the query and pass `dispatch_uid="search_upsert"` to make registration idempotent.

### §5 — AppConfig.name must be full dotted path if apps live under package prefix
**Simple — right**
```python  # apps/users/apps.py
from django.apps import AppConfig


class UsersConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "apps.users"
```

**Simple — wrong** — violates: "`AppConfig.name` must be the full dotted path (`'apps.users'`)"
```python  # apps/users/apps.py
from django.apps import AppConfig


class UsersConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "users"
```
Why it fails: the module lives at `apps.users` but `name = "users"` tells the registry to import a top-level `users` package that does not exist, so `apps.populate` raises `ModuleNotFoundError`. Fix: set `name = "apps.users"`, the actual dotted import path.

**Complex — right**
```python  # settings/base.py
INSTALLED_APPS = [
    "apps.users.apps.UsersConfig",
    "apps.billing.apps.BillingConfig",
]
```
```python  # apps/billing/apps.py
from django.apps import AppConfig


class BillingConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "apps.billing"
    label = "billing"
```

**Complex — wrong**
```python  # settings/base.py
INSTALLED_APPS = [
    "apps.users.apps.UsersConfig",
    "billing",
]
```
```python  # apps/billing/apps.py
from django.apps import AppConfig


class BillingConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "billing"
    label = "billing"
```
Why it fails: `INSTALLED_APPS` lists the config path for `users` but the bare `"billing"` for the package-prefixed app, and the config's `name = "billing"` disagrees with the real path `apps.billing`; the registry cannot import `billing` as a top-level module and migrations/label resolution drift. Fix: list `"apps.billing.apps.BillingConfig"` and set `name = "apps.billing"` so `INSTALLED_APPS` and `AppConfig.name` both carry the full dotted path.

### §6 — Split criteria: split when own noun vocabulary, different migration cadence, or independent team ownership
**Simple — right**
```python  # apps/shipping/models.py  — its own noun vocabulary (Shipment, Carrier)
from django.db import models


class Shipment(models.Model):
    order = models.ForeignKey("orders.Order", on_delete=models.CASCADE)
    carrier = models.ForeignKey("shipping.Carrier", on_delete=models.PROTECT)


class Carrier(models.Model):
    name = models.CharField(max_length=100)
```

**Simple — wrong** — violates: "Do NOT split by technical type (all-models app, all-views app)"
```python  # apps/all_models/models.py  — no bounded context, split by technical type
from django.db import models


class Order(models.Model):
    total_cents = models.PositiveIntegerField()


class Shipment(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE)


class Invoice(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE)
```
Why it fails: `all_models` groups unrelated bounded contexts (ordering, shipping, billing) by the technical fact that they are "models," so every context migrates on the same cadence and no team can own a slice independently — the exact anti-split the rule names. Fix: split by noun vocabulary into `orders`, `shipping`, and `billing` apps.

**Complex — right**
```python  # apps/payments/services.py  — payments is its own bounded context
from django.db import transaction

from apps.payments.models import Charge


@transaction.atomic
def charge_capture(*, order_id: int, cents: int) -> Charge:
    return Charge.objects.create(order_id=order_id, amount_cents=cents, status="captured")
```
```python  # apps/payments/migrations/0002_charge_status_index.py
from django.contrib.postgres.operations import AddIndexConcurrently
from django.db import migrations, models


class Migration(migrations.Migration):
    atomic = False
    dependencies = [("payments", "0001_initial")]
    operations = [
        AddIndexConcurrently(
            "charge", models.Index(fields=["status"], name="charge_status_idx")
        ),
    ]
```

**Complex — wrong**
```python  # apps/core_all/services.py  — one app absorbing payments + catalog contexts
from django.db import transaction

from apps.core_all.models import Charge, Product


@transaction.atomic
def charge_capture(*, order_id: int, cents: int) -> Charge:
    Product.objects.filter(featured=True).update(rank=1)
    return Charge.objects.create(order_id=order_id, amount_cents=cents, status="captured")
```
```python  # apps/core_all/migrations/0002_mixed.py
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core_all", "0001_initial")]
    operations = [
        migrations.AddField("charge", "refunded", models.BooleanField(default=False)),
        migrations.AddField("product", "rank", models.PositiveIntegerField(default=0)),
    ]
```
Why it fails: `core_all` fuses two distinct bounded contexts (payments and catalog) into one app, so a catalog field change and a payments field change ship in a single migration on a shared cadence and neither context can be owned independently — violating all three split criteria at once. Fix: separate into `payments` and `catalog` apps so each migrates and is owned on its own cadence.
