# djg-30yr examples — security.md § SQL injection
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every SQL string reaching raw()/cursor.execute()
**Simple — right**
```python
from django.db import connection

def search_orders(customer_email):
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT id, total FROM orders WHERE customer_email = %s",
            [customer_email],
        )
        return cursor.fetchall()
```
**Simple — wrong** — violates: "Every SQL string reaching ... cursor.execute() MUST pass user data only through the params argument"
```python
from django.db import connection

def search_orders(customer_email):
    with connection.cursor() as cursor:
        cursor.execute(
            f"SELECT id, total FROM orders WHERE customer_email = '{customer_email}'"
        )
        return cursor.fetchall()
```
Why it fails: f-string interpolation places the value inside the SQL text at the driver layer, so a value containing `' OR '1'='1` turns the WHERE clause into a tautology the database executes. Fix: pass `[customer_email]` as the second positional `params` arg with an unquoted `%s` placeholder.

**Complex — right**
```python
from django.db import connection


def tally_daily_sales(start_ts, end_ts, region_key):
    with connection.cursor() as cursor:
        cursor.execute(
            """
            SELECT DATE(sold_at), SUM(gross)
              FROM shipment_line_items
             WHERE sold_at BETWEEN %s AND %s
               AND region = %s
             GROUP BY DATE(sold_at)
            """,
            [start_ts, end_ts, region_key],
        )
        return cursor.fetchall()
```
**Complex — wrong**
```python
from django.db import connection


def tally_daily_sales(start_ts, end_ts, region_key):
    window = "%s AND sold_at < %s"  # placeholder leak into SQL text
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT DATE(sold_at), SUM(gross) FROM shipment_line_items"
            f" WHERE sold_at >= {window} AND region = '{region_key}'"
            " GROUP BY DATE(sold_at)"
        )
        return cursor.fetchall()
```
Why it fails: the `{region_key}` interpolated into `region = '{region_key}'` is executed as SQL; the date window also mixes literal text and `%s`, so the params list is positional but the placeholders are interleaved mid-source, letting a quoted malicious region escape the string literal. Fix: keep every placeholder unquoted in the SQL string and pass all values only in the `params` list.

### §2 — Identifier allowlists: table names, column names, ORDER BY
**Simple — right**
```python
ALLOWED_COLUMNS = {
    "newest": "created_at",
    "cheapest": "unit_price",
    "alphabetical": "display_name",
}


def get_column(user_key):
    return ALLOWED_COLUMNS[user_key]  # KeyError -> 400 at the caller
```
**Simple — wrong** — violates: "Any dynamic identifier from user input MUST be validated against a hard-coded allowlist"
```python
def get_column(user_key):
    return user_key  # passed straight into ORDER BY / column position
```
Why it fails: the identifier never goes through the params mechanism (the driver binds only values, not identifiers), so an input of `display_name; drop table orders --` is emitted as part of the SQL text. Fix: map the user token through `ALLOWED_COLUMNS[user_key]` and surface a 400 on `KeyError`.

**Complex — right**
```python
SORTABLE = {"job": "title", "salary": "comp", "org": "company_name"}
DIRECTION = {"asc": "ASC", "desc": "DESC"}


class ListingSearch:
    def ordering_sql(self, req):
        key = req.GET["sort"] if "sort" in req.GET else "salary"
        direction = req.GET.get("dir", "desc")
        return SORTABLE[key], DIRECTION[direction]  # unknown key raises KeyError
```
**Complex — wrong**
```python
class ListingSearch:
    def ordering_sql(self, req):
        sort = req.GET.get("sort", "salary")
        direction = req.GET.get("dir", "desc")
        return sort, "ASC" if direction == "asc" else "DESC"
```
Why it fails: `sort` is emitted verbatim into the ORDER BY clause; the driver cannot bind a column name, so `sort = salary; select pg_sleep(5) --` runs as SQL after the semicolon. Fix: resolve `sort` through the `SORTABLE` dict and direction through the `DIRECTION` dict, letting unknown keys raise a 400.

### §3 — extra() is deprecated and a review red flag
**Simple — right**
```python
from django.db.models import F, Value


def items_with_weighted_score(queryset, weight):
    return queryset.annotate(score=F("qty") * Value(weight))
```
**Simple — wrong** — violates: "QuerySet.extra() is deprecated and is a review red flag on sight"
```python
def items_with_weighted_score(queryset, weight):
    return queryset.extra(select={"score": "qty * %s"}, select_params=[weight])
```
Why it fails: every `.extra()` call is a review red flag even when param-safe, because the injected select fragment bypasses ORM expression compilation and inspection. Fix: replace with `annotate(score=F("qty") * Value(weight))` using ORM expressions.

**Complex — right**
```python
from django.db.models import CharField, Value
from django.db.models.functions import Concat


def vendor_with_label(queryset):
    return queryset.annotate(label=Concat("account__handle", Value(" #"), "account__id", output_field=CharField()))
```
**Complex — wrong**
```python
def vendor_with_label(queryset):
    suffix = "# id"
    return queryset.extra(
        select={"label": "account.handle || %s || account.id"},
        tables=["account"],
        select_params=[suffix],
    )
```
Why it fails: `extra()` builds a raw `tables`/`select` SQL fragment that the ORM never parses, so joins and expressions live outside the compiled queryset and every occurrence needs manual audit; the raw `select` fragment with a `%s` placeholder bypasses expression compilation and inspection, so a refactor or copied fragment can silently slip past review. Fix: express the label with `Concat` + `Value` ORM functions and a normal `select_related`/`join` rather than `extra()`.

### §4 — ORDER BY allowlists: never pass raw request value
**Simple — right**
```python
ALLOWED_ORDERING = {"created", "due_date", "priority"}


def applied_ordering(queryset, raw_key):
    key = raw_key.lstrip("-")
    if key not in ALLOWED_ORDERING:
        raise ValueError(f"unsupported ordering: {key}")
    prefix = "-" if raw_key.startswith("-") else ""
    return queryset.order_by(prefix + key)
```
**Simple — wrong** — violates: "Never pass a raw request value into QuerySet.order_by()"
```python
def applied_ordering(queryset, raw_key):
    return queryset.order_by(raw_key)
```
Why it fails: `order_by(raw_key)` accepts a raw string that is spliced into ORDER BY; subqueries, functions, and expressions inside it are executed, and a crafted value is never parameterized because direction is an identifier. Fix: strip-and-match against a hard-coded `ALLOWED_ORDERING` set before re-deriving the leading `-`.

**Complex — right**
```python
class BoardViewSet(APIView):
    ordering_fields = ("created_at", "due", "priority")

    def _reorder(self, qs, items):
        if not items:
            return qs
        if not self._valid(order_source(items)):
            return qs
        return qs.order_by(*slice_to_order(items, ALLOWED_ORDERING))
```
**Complex — wrong**
```python
from django.db import models
from rest_framework import serializers
from rest_framework.filters import OrderingFilter
from rest_framework.generics import ListAPIView


class Item(models.Model):
    name = models.CharField(max_length=120)
    created_at = models.DateTimeField(auto_now_add=True)
    unit_price = models.DecimalField(max_digits=12, decimal_places=2)


class ItemSerializer(serializers.ModelSerializer):
    class Meta:
        model = Item
        fields = ["id", "name", "created_at", "unit_price"]


class ItemListView(ListAPIView):
    queryset = Item.objects.all()
    serializer_class = ItemSerializer
    filter_backends = [OrderingFilter]
    ordering_fields = "__all__"  # DRF accepts any model field, plus filterable direction
```
Why it fails: `OrderingFilter` reads the raw `?ordering=` query param and, with `ordering_fields = "__all__"`, resolves the requested key (any column, any orderable relational path) with no server-side allowlist and passes the token straight into `order_by()` — column/relation names are identifiers the parameter binding cannot quote, so a crafted value expands a relation or injects SQL text. Fix: enumerate `ordering_fields` to a fixed set and validate each requested key against that hard-coded tuple before `order_by()` runs.

### §5 — JSONField lookups: access via ORM __ syntax
**Simple — right**
```python
def prospects_with_plan(queryset, plan_name):
    return queryset.filter(preferences__plan_name=plan_name)
```
**Simple — wrong** — violates: "Never build a JSON key path via f-string into RawSQL"
```python
from django.db.models.expressions import RawSQL

def prospects_with_plan(queryset, plan_name, raw_key):
    return queryset.annotate(
        key_hit=RawSQL(f"preferences->>'{raw_key}' = %s", [plan_name])
    ).filter(key_hit=True)
```
Why it fails: the f-string splices `raw_key` into the JSON key path of the `->>` operator, so the key is emitted as literal SQL identifier text that the driver cannot bind; a key of `plan_name' OR 1=1 --` breaks out of the quote and runs as SQL. Fix: use the ORM `filter(preferences__plan_name=...)` `__` lookup, which compiles the key path safely.

**Complex — right**
```python
ALLOWED_JSON_KEYS = {"plan": "plan", "region": "region", "currency": "currency"}


def by_plan_region(queryset, raw_key, raw_value):
    if raw_key not in ALLOWED_JSON_KEYS:
        raise ValueError(f"unsupported json key: {raw_key}")
    lookup = ALLOWED_JSON_KEYS[raw_key]
    return queryset.filter(preferences__has_key=lookup).filter(**{f"preferences__{lookup}": raw_value})
```
**Complex — wrong**
```python
def by_plan_region(queryset, raw_key, raw_value):
    return queryset.filter(**{f"preferences__{raw_key}": raw_value})
```
Why it fails: the JSON **key** composes the lookup path itself, so `raw_key = '" OR 1=1 --'` shapes a lookup name that the JSON accessor materializes as SQL path segments, bypassing value-only parameterization. Fix: map `raw_key` through a hard-coded `ALLOWED_JSON_KEYS` before building the `__` lookup.

### §6 — Dynamic ORM kwargs: no client-controlled dict keys
**Simple — right**
```python
ALLOWED_FILTERS = {"status": "status", "region": "region_code", "sku": "sku"}


def apply_filters(queryset, params):
    for token, value in params.items():
        if token not in ALLOWED_FILTERS:
            raise ValueError(f"unsupported filter: {token}")
        queryset = queryset.filter(**{ALLOWED_FILTERS[token]: value})
    return queryset
```
**Simple — wrong** — violates: "Do not splat client-controlled dict keys into filter()/exclude()/annotate()"
```python
def apply_filters(queryset, params):
    return queryset.filter(**params)
```
Why it fails: only the lookup VALUE is parameterized; the lookup KEY names a column and a lookup, so `{"created_at__lt; drop table x--": 1}` places arbitrary SQL/identifiers into the queryset. Fix: map each client token to a fixed allowed lookup string and reject unknown keys with a 400.

**Complex — right**
```python
from django.db import models

from django_filters import filters


class Order(models.Model):
    status = models.CharField(max_length=16)
    total = models.DecimalField(max_digits=12, decimal_places=2)


class OrderFilterSet(filters.FilterSet):
    status = filters.CharFilter(field_name="status")
    min_total = filters.NumberFilter(field_name="total", lookup_expr="gte")

    class Meta:
        model = Order
        fields = ("status", "min_total")


def visible_orders(request):
    return OrderFilterSet(request.GET, queryset=Order.objects.all()).qs
```
**Complex — wrong**
```python
def visible_orders(request):
    qs = Order.objects.all()
    for key, value in request.GET.items():
        qs = qs.filter(**{key: value})
    return qs
```
Why it fails: every key in `request.GET` becomes a positional lookup name; crafted keys enumerate columns, joins through relations, or reference subqueries that Django compiles and runs, with no field allowlist. Fix: replace the `**kwargs` splat with a declared `FilterSet` (or an explicit token-to-field map) so only declared fields become lookups.

### §7 — OS command injection: never subprocess shell=True
**Simple — right**
```python
import subprocess


def report_sha256(file_path):
    return subprocess.run(["sha256sum", file_path], capture_output=True, check=True)
```
**Simple — wrong** — violates: "Never call subprocess with shell=True on input built from user/DB/network data"
```python
import subprocess


def report_sha256(file_path):
    return subprocess.run(f"sha256sum {file_path}", shell=True, capture_output=True, check=True)
```
Why it fails: `shell=True` hands the joined string to `/bin/sh`, so a `file_path` containing `; cat /etc/passwd` runs the appended snippet; even with `shlex.quote`, shell-mode parsing remains fragile. Fix: pass the command as a list with `shell=False` so argv is handed to the exec directly.

**Complex — right**
```python
import os
import subprocess


def archive_upload(source, dest_root):
    dest = os.path.join(dest_root, os.path.basename(source))
    subprocess.run(
        ["tar", "-czf", dest, source],
        cwd="/srv/uploads",
        shell=False,
        capture_output=True,
        check=True,
    )
```
**Complex — wrong**
```python
import subprocess


def archive_upload(source, dest_root):
    cmd = "tar -czf %s/%s %s" % (dest_root, os.path.basename(source), source)
    subprocess.run(cmd, shell=True, capture_output=True, check=True)
```
Why it fails: the interpolated filename is re-parsed by `sh`, so a source containing spaces, globs, or a `; <command>` suffix changes the executed argv; `%s` formatting also leaves user data embedded in the shell string unquoted. Fix: use the argv-list form with `shell=False` and resolve the destination with `os.path.basename`.

### §8 — Path traversal: safe_join() + get_valid_filename()
**Simple — right**
```python
import os
from django.utils._os import safe_join


def upload_path(user_file_id):
    return safe_join("/var/uploads", user_file_id)
```
**Simple — wrong** — violates: "Never build a filesystem path by joining a base dir with a user-supplied filename"
```python
import os


def upload_path(user_file_id):
    return os.path.join("/var/uploads", user_file_id)
```
Why it fails: `os.path.join` resolves `..` segments upward, so a `user_file_id` of `../../etc/passwd` escapes the base and reaches arbitrary files. Fix: use `django.utils._os.safe_join`, which raises `SuspiciousFileOperation` when the normalized result leaves base.

**Complex — right**
```python
from django.core.files.storage import default_storage
from django.utils.text import get_valid_filename


def store_invoice(uploaded, account_id):
    safe_name = get_valid_filename(uploaded.name)
    rel_path = f"invoices/{account_id}/{safe_name}"
    return default_storage.save(rel_path, uploaded)
```
**Complex — wrong**
```python
import os


def store_invoice(uploaded, account_id):
    rel_path = os.path.join("invoices", account_id, uploaded.name)
    return open(os.path.join("/data", rel_path), "wb").write(uploaded.read())
```
Why it fails: the upload filename and account segment are joined without validation, so `../../web2py`-style paths and control characters survive onto the OS path, and raw `open()` bypasses the storage backend's own guards. Fix: sanitize with `get_valid_filename(uploaded.name)` and write through the `Storage` API with `default_storage.save`.

### §9 — Email-header / CRLF injection: reject/strip \r and \n
**Simple — right**
```python
from django.core.exceptions import ValidationError


def validate_no_crlf(subject):
    if "\n" in subject or "\r" in subject:
        raise ValidationError("subject must not contain line breaks")
    return subject.strip()
```
**Simple — wrong** — violates: "Treat \r, \n, or encoded %0d/%0a inside any email header field"
```python
def build_payload(subject):
    return {"Personalization": [{"To": [{"Email": "to@example.com"}], "Subject": subject}]}
```
Why it fails: this payload goes to an external provider over HTTP, so Django's `EmailMessage`/`BadHeaderError` protection never runs; a subject containing an embedded encoded newline (`%0a`/`%0d`) or a raw CRLF is then delivered by the provider as injected headers. Fix: reject or strip `\r`/`\n` (and the `%0d`/`%0a` encodings) on the subject before placing it in any header or provider field.

**Complex — right**
```python
import base64


def prepare_outbound_message(request_headers):
    subject = request_headers.get("subject") or ""
    if any(ch in subject for ch in ("\r", "\n")):
        raise ValueError("invalid subject line")
    return {
        "Subject": subject,
        "References": base64.urlsafe_b64encode(b"thread-key").decode(),
    }
```
**Complex — wrong**
```python
def prepare_outbound_message(request_headers):
    system = "alerts"
    subject = request_headers.get("subject") or ""
    references = b"thread-key"
    return {"From": system, "Subject": subject, "References": references}
```
Why it fails: `subject` from the request is placed verbatim into a provider-bound header dictionary; an encoded `%0d%0a` or raw CRLF reaches the sending HTTP API with no Django `BadHeaderError` guard. Fix: reject or strip control characters on `subject` before assembling any external-API payload.
