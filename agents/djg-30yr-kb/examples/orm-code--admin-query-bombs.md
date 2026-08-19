# djg-30yr examples — orm-code.md § Admin query bombs
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every ModelAdmin list_display or __str__ touching FK

**Simple — right**
```python
from django.contrib import admin
from django.db import models


class Order(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE)
    warehouse = models.ForeignKey("Warehouse", on_delete=models.PROTECT)


@admin.register(Order)
class OrderAdmin(admin.ModelAdmin):
    list_display = ("id", "customer", "warehouse")
    list_select_related = ("customer", "warehouse")
```

**Simple — wrong** — violates: "list_display ... touches a FK MUST set list_select_related"
```python
from django.contrib import admin
from django.db import models


class Order(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE)
    warehouse = models.ForeignKey("Warehouse", on_delete=models.PROTECT)


@admin.register(Order)
class OrderAdmin(admin.ModelAdmin):
    list_display = ("id", "customer", "warehouse")
```
Why it fails: each `customer`/`warehouse` cell lazy-loads its row per changelist line, so a 100-row page runs 1 + 200 queries. Fix: add `list_select_related = ("customer", "warehouse")`.

**Complex — right**
```python
from django.contrib import admin
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE)
    issued_by = models.ForeignKey("Employee", on_delete=models.PROTECT)

    def __str__(self):
        return f"{self.account.name} / {self.issued_by.full_name}"


@admin.register(Invoice)
class InvoiceAdmin(admin.ModelAdmin):
    list_display = ("id", "__str__", "account")

    def get_queryset(self, request):
        return super().get_queryset(request).select_related("account", "issued_by")
```

**Complex — wrong**
```python
from django.contrib import admin
from django.db import models


class Invoice(models.Model):
    account = models.ForeignKey("Account", on_delete=models.CASCADE)
    issued_by = models.ForeignKey("Employee", on_delete=models.PROTECT)

    def __str__(self):
        return f"{self.account.name} / {self.issued_by.full_name}"


@admin.register(Invoice)
class InvoiceAdmin(admin.ModelAdmin):
    list_display = ("id", "__str__", "account")
```
Why it fails: `__str__` reads `account` and `issued_by`, and neither `list_select_related` nor a `get_queryset` override joins them, so every row fires two extra lazy loads. Fix: override `get_queryset` with `select_related("account", "issued_by")` covering both `__str__` relations.

### §2 — Every FK/M2M on admin forms pointing at large table

**Simple — right**
```python
from django.contrib import admin
from django.db import models


class Shipment(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE)


@admin.register(Shipment)
class ShipmentAdmin(admin.ModelAdmin):
    raw_id_fields = ("customer",)
```

**Simple — wrong** — violates: "MUST be in raw_id_fields or autocomplete_fields"
```python
from django.contrib import admin
from django.db import models


class Shipment(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE)


@admin.register(Shipment)
class ShipmentAdmin(admin.ModelAdmin):
    fields = ("customer",)
```
Why it fails: the default `ModelChoiceField` renders a `<select>` with every `Customer` row, stringifying each via `__str__`. Fix: add `raw_id_fields = ("customer",)` (or `autocomplete_fields`).

**Complex — right**
```python
from django.contrib import admin
from django.db import models


class Customer(models.Model):
    name = models.CharField(max_length=200)


class Ticket(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE)
    watchers = models.ManyToManyField("Customer", related_name="watched_tickets")


@admin.register(Customer)
class CustomerAdmin(admin.ModelAdmin):
    search_fields = ("name",)


@admin.register(Ticket)
class TicketAdmin(admin.ModelAdmin):
    autocomplete_fields = ("customer", "watchers")
```

**Complex — wrong**
```python
from django.contrib import admin
from django.db import models


class Customer(models.Model):
    name = models.CharField(max_length=200)


class Ticket(models.Model):
    customer = models.ForeignKey("Customer", on_delete=models.CASCADE)
    watchers = models.ManyToManyField("Customer", related_name="watched_tickets")


@admin.register(Ticket)
class TicketAdmin(admin.ModelAdmin):
    fields = ("customer", "watchers")
```
Why it fails: both the FK `<select>` and the M2M `<select multiple>` materialize and stringify every `Customer` row on each add/change form. Fix: set `autocomplete_fields = ("customer", "watchers")` (requires `search_fields` on `CustomerAdmin`).

### §3 — FK fields in list_filter render all related objects

**Simple — right**
```python
from django.contrib import admin
from django.db import models


class Sale(models.Model):
    region = models.ForeignKey("Region", on_delete=models.PROTECT)


@admin.register(Sale)
class SaleAdmin(admin.ModelAdmin):
    list_filter = (("region", admin.RelatedOnlyFieldListFilter),)
```

**Simple — wrong** — violates: "FK fields in list_filter render a sidebar listing all related objects — use admin.RelatedOnlyFieldListFilter"
```python
from django.contrib import admin
from django.db import models


class Sale(models.Model):
    region = models.ForeignKey("Region", on_delete=models.PROTECT)


@admin.register(Sale)
class SaleAdmin(admin.ModelAdmin):
    list_filter = ("region",)
```
Why it fails: the bare FK filter lists every `Region` row in the sidebar, not just the ones present in `Sale`. Fix: use `("region", admin.RelatedOnlyFieldListFilter)`.

**Complex — right**
```python
from django.contrib import admin
from django.db import models


class Region(models.Model):
    name = models.CharField(max_length=120)


class Order(models.Model):
    region = models.ForeignKey("Region", on_delete=models.PROTECT)
    status = models.CharField(max_length=20)


@admin.register(Region)
class RegionAdmin(admin.ModelAdmin):
    search_fields = ("name",)


@admin.register(Order)
class OrderAdmin(admin.ModelAdmin):
    autocomplete_fields = ("region",)
    list_filter = (
        "status",
        ("region", admin.RelatedOnlyFieldListFilter),
    )
```

**Complex — wrong**
```python
from django.contrib import admin
from django.db import models


class Region(models.Model):
    name = models.CharField(max_length=120)


class Order(models.Model):
    region = models.ForeignKey("Region", on_delete=models.PROTECT)
    status = models.CharField(max_length=20)


@admin.register(Order)
class OrderAdmin(admin.ModelAdmin):
    list_filter = ("status", "region")
```
Why it fails: the plain `"region"` entry enumerates the whole `Region` table into the filter sidebar on every changelist render. Fix: swap the entry for `("region", admin.RelatedOnlyFieldListFilter)`.

### §4 — Set show_full_result_count = False on large-table

**Simple — right**
```python
from django.contrib import admin
from django.db import models


class Event(models.Model):
    name = models.CharField(max_length=200)


@admin.register(Event)
class EventAdmin(admin.ModelAdmin):
    show_full_result_count = False
```

**Simple — wrong** — violates: "Set show_full_result_count = False on large-table ModelAdmins"
```python
from django.contrib import admin
from django.db import models


class Event(models.Model):
    name = models.CharField(max_length=200)


@admin.register(Event)
class EventAdmin(admin.ModelAdmin):
    list_display = ("id", "name")
```
Why it fails: with the default `True`, a filtered changelist runs a second unfiltered `COUNT(*)` over the whole table to render "x of y total". Fix: set `show_full_result_count = False`.

**Complex — right**
```python
from django.contrib import admin
from django.db import models


class LogEntry(models.Model):
    actor = models.ForeignKey("Account", on_delete=models.CASCADE)
    level = models.CharField(max_length=10)


@admin.register(LogEntry)
class LogEntryAdmin(admin.ModelAdmin):
    list_display = ("id", "actor", "level")
    list_select_related = ("actor",)
    list_filter = (("actor", admin.RelatedOnlyFieldListFilter),)
    show_full_result_count = False
```

**Complex — wrong**
```python
from django.contrib import admin
from django.db import models


class LogEntry(models.Model):
    actor = models.ForeignKey("Account", on_delete=models.CASCADE)
    level = models.CharField(max_length=10)


@admin.register(LogEntry)
class LogEntryAdmin(admin.ModelAdmin):
    list_display = ("id", "actor", "level")
    list_select_related = ("actor",)
    list_filter = (("actor", admin.RelatedOnlyFieldListFilter),)
```
Why it fails: the FK join and related-only filter are handled, but the default `show_full_result_count = True` still fires an unfiltered full-table `COUNT(*)` on every filtered view of this high-volume table. Fix: add `show_full_result_count = False`.

### §5 — Inlines execute own queryset per request

**Simple — right**
```python
from django.contrib import admin
from django.db import models


class OrderLine(models.Model):
    order = models.ForeignKey("Order", on_delete=models.CASCADE)
    product = models.ForeignKey("Product", on_delete=models.PROTECT)


class OrderLineInline(admin.TabularInline):
    model = OrderLine

    def get_queryset(self, request):
        return super().get_queryset(request).select_related("product")
```

**Simple — wrong** — violates: "give InlineModelAdmin.get_queryset the same select_related treatment"
```python
from django.contrib import admin
from django.db import models


class OrderLine(models.Model):
    order = models.ForeignKey("Order", on_delete=models.CASCADE)
    product = models.ForeignKey("Product", on_delete=models.PROTECT)


class OrderLineInline(admin.TabularInline):
    model = OrderLine
    fields = ("product",)
```
Why it fails: the inline runs its own queryset and renders `product` per row without a join, so each inline row lazy-loads its `Product`. Fix: override the inline's `get_queryset` with `select_related("product")`.

**Complex — right**
```python
from django.contrib import admin
from django.db import models


class Membership(models.Model):
    team = models.ForeignKey("Team", on_delete=models.CASCADE)
    person = models.ForeignKey("Person", on_delete=models.PROTECT)

    def __str__(self):
        return self.person.full_name


class MembershipInline(admin.TabularInline):
    model = Membership
    autocomplete_fields = ("person",)

    def get_queryset(self, request):
        return super().get_queryset(request).select_related("person")


@admin.register(getattr(Membership, "_meta").get_field("team").related_model)
class TeamAdmin(admin.ModelAdmin):
    inlines = (MembershipInline,)
    date_hierarchy = None
```

**Complex — wrong**
```python
from django.contrib import admin
from django.db import models


class Membership(models.Model):
    team = models.ForeignKey("Team", on_delete=models.CASCADE)
    person = models.ForeignKey("Person", on_delete=models.PROTECT)
    joined_at = models.DateTimeField()

    def __str__(self):
        return self.person.full_name


class MembershipInline(admin.TabularInline):
    model = Membership


@admin.register(getattr(Membership, "_meta").get_field("team").related_model)
class TeamAdmin(admin.ModelAdmin):
    inlines = (MembershipInline,)
    date_hierarchy = "joined_at"
```
Why it fails: the inline renders `person` (via `__str__`) with no `select_related`, so each inline row lazy-loads `Person`, and `date_hierarchy = "joined_at"` adds aggregate date queries across the full `Membership` table. Fix: give the inline a `select_related("person")` `get_queryset` and drop `date_hierarchy` on the large table.

### §6 — Admin is where __str__-based N+1 detonates

**Simple — right**
```python
from django.contrib import admin
from django.db import models


class Comment(models.Model):
    author = models.ForeignKey("Account", on_delete=models.CASCADE)
    post = models.ForeignKey("Post", on_delete=models.CASCADE)


@admin.register(Comment)
class CommentAdmin(admin.ModelAdmin):
    list_display = ("id", "author", "post")
    list_editable = ("author", "post")
    raw_id_fields = ("author", "post")
    list_select_related = ("author", "post")
```

**Simple — wrong** — violates: "list_editable + FK columns renders a form per row ... unless raw_id/autocomplete is set"
```python
from django.contrib import admin
from django.db import models


class Comment(models.Model):
    author = models.ForeignKey("Account", on_delete=models.CASCADE)
    post = models.ForeignKey("Post", on_delete=models.CASCADE)


@admin.register(Comment)
class CommentAdmin(admin.ModelAdmin):
    list_display = ("id", "author", "post")
    list_editable = ("author", "post")
```
Why it fails: `list_editable` FK columns render an editable choice widget per row, and with no `raw_id_fields`/`autocomplete_fields` each widget enumerates and stringifies the related table for every row. Fix: add `raw_id_fields = ("author", "post")` and `list_select_related`.

**Complex — right**
```python
from django.contrib import admin
from django.db import models


class Reservation(models.Model):
    guest = models.ForeignKey("Guest", on_delete=models.CASCADE)
    room = models.ForeignKey("Room", on_delete=models.PROTECT)
    status = models.CharField(max_length=20)

    def __str__(self):
        return f"{self.guest.full_name} in {self.room.code}"


@admin.register(Reservation)
class ReservationAdmin(admin.ModelAdmin):
    list_display = ("__str__", "status")
    list_editable = ("status",)
    list_select_related = ("guest", "room")
    show_full_result_count = False
```

**Complex — wrong**
```python
from django.contrib import admin
from django.db import models


class Reservation(models.Model):
    guest = models.ForeignKey("Guest", on_delete=models.CASCADE)
    room = models.ForeignKey("Room", on_delete=models.PROTECT)
    status = models.CharField(max_length=20)

    def __str__(self):
        return f"{self.guest.full_name} in {self.room.code}"


@admin.register(Reservation)
class ReservationAdmin(admin.ModelAdmin):
    list_display = ("__str__", "status")
    list_editable = ("status",)
```
Why it fails: `__str__` reads `guest` and `room` on every changelist line with no `list_select_related`, so a 100-row page silently runs 1 + 200 lazy loads before the editable `status` widgets even render. Fix: add `list_select_related = ("guest", "room")` so the `__str__` relations are joined once.
