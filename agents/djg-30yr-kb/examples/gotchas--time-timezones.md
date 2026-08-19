# djg-30yr examples — gotchas.md § Time & timezones
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — With USE_TZ=True, every datetime in code MUST be aware

**Simple — right**
```python
from django.utils import timezone


def cutoff():
    return timezone.now()
```

**Simple — wrong** — violates: "use `timezone.now()`, never `datetime.datetime.now()`"
```python
import datetime


def cutoff():
    return datetime.datetime.now()
```
Why it fails: `datetime.now()` returns a naive datetime; under USE_TZ=True the ORM interprets it in `settings.TIME_ZONE` and only emits a RuntimeWarning, so writes land at the wrong instant. Fix: return `timezone.now()`.

**Complex — right**
```python
import datetime

from django.db import models
from django.utils import timezone


class Invoice(models.Model):
    due_at = models.DateTimeField()

    class Meta:
        indexes = [models.Index(fields=["due_at"])]


class InvoiceQuerySet(models.QuerySet):
    def overdue(self):
        return self.filter(due_at__lt=timezone.now())


def close_overdue_invoices():
    return Invoice.objects.all().overdue().update(
        status="overdue",
        acted_on_at=timezone.now(),
    )
```

**Complex — wrong**
```python
import datetime

from django.db import models


class Invoice(models.Model):
    due_at = models.DateTimeField()

    class Meta:
        indexes = [models.Index(fields=["due_at"])]


class InvoiceQuerySet(models.QuerySet):
    def overdue(self):
        return self.filter(due_at__lt=datetime.datetime.now())


def close_overdue_invoices():
    return Invoice.objects.all().overdue().update(
        status="overdue",
        acted_on_at=datetime.datetime.now(),
    )
```
Why it fails: `datetime.now()` is naive; the ORM binds it as `settings.TIME_ZONE`-local, so a server in a non-UTC TIME_ZONE shifts the `due_at__lt` boundary by the UTC offset and selects the wrong rows. Fix: use `timezone.now()` in the queryset method and the `.update()`.

### §2 — Naive datetime passed to ORM silently interpreted in TIME_ZONE; escalate RuntimeWarning to error in CI

**Simple — right**
```python
import warnings

warnings.filterwarnings(
    "error",
    r"DateTimeField .* received a naive datetime",
    RuntimeWarning,
    r"django\.db\.models\.fields",
)
```

**Simple — wrong** — violates: "Escalate in CI: `warnings.filterwarnings('error', ...)`"
```python
import warnings

warnings.filterwarnings(
    "ignore",
    r"DateTimeField .* received a naive datetime",
    RuntimeWarning,
)
```
Why it fails: with the warning left at default (or ignored), a naive-datetime write only logs a RuntimeWarning and the row persists at a silently shifted instant, so CI stays green over corrupt data. Fix: register the `"error"` filter so any naive write raises.

**Complex — right**
```python
import warnings

from django.test.runner import DiscoverRunner


class StrictTimezoneRunner(DiscoverRunner):
    def setup_test_environment(self, **kwargs):
        super().setup_test_environment(**kwargs)
        warnings.filterwarnings(
            "error",
            r"DateTimeField .* received a naive datetime",
            RuntimeWarning,
            r"django\.db\.models\.fields",
        )
```

**Complex — wrong**
```python
from django.test.runner import DiscoverRunner


class StrictTimezoneRunner(DiscoverRunner):
    def setup_test_environment(self, **kwargs):
        super().setup_test_environment(**kwargs)
```
Why it fails: without the escalation filter installed by the test runner, a code path that writes a naive datetime never fails a test; the RuntimeWarning is swallowed and the naive-datetime leak reaches production undetected. Fix: install the `"error"` warnings filter in `setup_test_environment`.

### §3 — Never call .date() on aware datetime without first converting to local timezone

**Simple — right**
```python
from django.utils import timezone


def local_calendar_date(value):
    local = value.astimezone(timezone.get_current_timezone())
    return local.date()
```

**Simple — wrong** — violates: "Never call `.date()` on an aware datetime without first converting"
```python
from django.utils import timezone


def local_calendar_date(value):
    return value.date()
```
Why it fails: `.date()` on an aware datetime uses the stored (UTC) wall clock, so an instant at 19:30 New York time reads as the next UTC day; the same instant yields different calendar dates in different zones. Fix: `value.astimezone(timezone.get_current_timezone()).date()`.

**Complex — right**
```python
from django.db import models
from django.utils import timezone


class Reading(models.Model):
    recorded_at = models.DateTimeField()


def daily_buckets(readings):
    buckets = {}
    tz = timezone.get_current_timezone()
    for reading in readings:
        day = reading.recorded_at.astimezone(tz).date()
        buckets.setdefault(day, []).append(reading)
    return buckets
```

**Complex — wrong**
```python
from django.db import models


class Reading(models.Model):
    recorded_at = models.DateTimeField()


def daily_buckets(readings):
    buckets = {}
    for reading in readings:
        day = reading.recorded_at.date()
        buckets.setdefault(day, []).append(reading)
    return buckets
```
Why it fails: `.date()` on the UTC-aware `recorded_at` groups by UTC calendar day, so a reading stored at 23:30 local (already past midnight UTC) drops into the next day's bucket. Fix: convert with `.astimezone(get_current_timezone())` before `.date()`.

### §4 — __date/__year/__month lookups convert in CURRENT timezone — pin intended zone explicitly

**Simple — right**
```python
from datetime import date
from zoneinfo import ZoneInfo

from django.utils import timezone


def signups_on(qs, day: date, zone: str):
    timezone.activate(ZoneInfo(zone))
    try:
        return list(qs.filter(created_at__date=day))
    finally:
        timezone.deactivate()
```

**Simple — wrong** — violates: "'yesterday's signups' queries must pin the intended zone explicitly"
```python
from datetime import date


def signups_on(qs, day: date):
    return qs.filter(created_at__date=day)
```
Why it fails: `__date` converts in whatever timezone is `activate()`d (or `TIME_ZONE`); if the request thread has no zone pinned, a UTC-stored row created at 23:30 local lands on the wrong calendar day. Fix: `timezone.activate(ZoneInfo(...))` around the query, or use `TruncDate(..., tzinfo=zone)`.

**Complex — right**
```python
from zoneinfo import ZoneInfo

from django.db import models
from django.db.models.functions import TruncDate


class Signup(models.Model):
    created_at = models.DateTimeField()


class SignupQuerySet(models.QuerySet):
    def counted_by_local_day(self, zone: str):
        tz = ZoneInfo(zone)
        return (
            self.annotate(day=TruncDate("created_at", tzinfo=tz))
            .values("day")
            .annotate(total=models.Count("id"))
            .order_by("day")
        )
```

**Complex — wrong**
```python
from django.db import models
from django.db.models.functions import TruncDate


class Signup(models.Model):
    created_at = models.DateTimeField()


class SignupQuerySet(models.QuerySet):
    def counted_by_local_day(self, zone: str):
        return (
            self.annotate(day=TruncDate("created_at"))
            .values("day")
            .annotate(total=models.Count("id"))
            .order_by("day")
        )
```
Why it fails: `TruncDate` without `tzinfo` truncates in the active/`TIME_ZONE` zone, so a report meant for a caller in `zone` mis-buckets every row created near local midnight and the daily totals shift by one day. Fix: pass `tzinfo=ZoneInfo(zone)` to `TruncDate`.

### §5 — Comparing naive vs aware raises TypeError — treat as naive-datetime leak not data bug

**Simple — right**
```python
from django.utils import timezone


def is_stale(seen_at):
    return seen_at < timezone.now()
```

**Simple — wrong** — violates: "Comparing naive vs aware raises `TypeError` — treat any such TypeError as a naive-datetime leak"
```python
import datetime


def is_stale(seen_at):
    return seen_at < datetime.datetime.now()
```
Why it fails: `datetime.now()` is naive; comparing it to an aware `seen_at` raises `TypeError: can't compare offset-naive and offset-aware datetimes`. The defect is the naive right operand, not `seen_at`. Fix: compare against `timezone.now()`.

**Complex — right**
```python
from django.db import models
from django.utils import timezone


class Session(models.Model):
    last_active_at = models.DateTimeField()


def expire_idle(sessions, max_idle):
    now = timezone.now()
    return [s for s in sessions if now - s.last_active_at > max_idle]
```

**Complex — wrong**
```python
import datetime

from django.db import models


class Session(models.Model):
    last_active_at = models.DateTimeField()


def expire_idle(sessions, max_idle):
    now = datetime.datetime.utcnow()
    return [s for s in sessions if now - s.last_active_at > max_idle]
```
Why it fails: `datetime.utcnow()` returns a naive datetime, so `now - s.last_active_at` (aware, from a DateTimeField) raises `TypeError` on the first element; chasing the DB row wastes time when the leak is the naive `now`. Fix: `now = timezone.now()`.

### §6 — Use zoneinfo.ZoneInfo, never pytz: pytz support removed in Django 5.0

**Simple — right**
```python  # Django 5.0+
from datetime import datetime, timezone as dt_timezone
from zoneinfo import ZoneInfo

paris = datetime(2012, 3, 3, 1, 30, tzinfo=ZoneInfo("Europe/Paris"))
as_utc = paris.astimezone(dt_timezone.utc)
```

**Simple — wrong** — violates: "Use `zoneinfo.ZoneInfo`, never pytz: pytz support was removed in Django 5.0"
```python  # Django 5.0+
import datetime
import pytz

paris = pytz.timezone("Europe/Paris").localize(datetime.datetime(2012, 3, 3, 1, 30))
```
Why it fails: on Django 5.0+ pytz support is gone; the `.localize()` pattern is dead code and `django.utils.timezone.utc` no longer exists. Fix: build zones with `zoneinfo.ZoneInfo` and use `datetime.timezone.utc`.

**Complex — right**
```python  # Django 5.0+
from datetime import timezone as dt_timezone
from zoneinfo import ZoneInfo

from django.db import models
from django.utils import timezone


class Booking(models.Model):
    starts_at = models.DateTimeField()

    def local_start(self, zone: str):
        return self.starts_at.astimezone(ZoneInfo(zone))


def normalize_to_utc(naive_dt, zone: str):
    aware = timezone.make_aware(naive_dt, ZoneInfo(zone))
    return aware.astimezone(dt_timezone.utc)
```

**Complex — wrong**
```python  # Django 5.0+
import pytz

from django.db import models


class Booking(models.Model):
    starts_at = models.DateTimeField()

    def local_start(self, zone):
        return self.starts_at.astimezone(pytz.timezone(zone))


def normalize_to_utc(naive_dt, zone):
    aware = pytz.timezone(zone).localize(naive_dt)
    return aware.astimezone(pytz.utc)
```
Why it fails: `pytz.timezone(...).localize(...)` and `pytz.utc` were removed as supported paths in Django 5.0; the module may not even be installed, and `astimezone(pytz.timezone(zone))` produces the wrong offset near DST because pytz zones need `.localize()`/`.normalize()`. Fix: replace pytz with `zoneinfo.ZoneInfo` and `datetime.timezone.utc`.

### §7 — On PostgreSQL you may flip USE_TZ freely; on MySQL/SQLite refuse without migration plan — not code-expressible
This rule governs a settings/operational decision (whether flipping `USE_TZ` is safe on a given backend and whether a data-conversion migration plan exists), not a code or anti-code pattern.

### §8 — DST pitfalls: some local datetimes don't exist or ambiguous; naive arithmetic over/under-bills one hour

**Simple — right**
```python
from datetime import timedelta

from django.utils import timezone


def bill_window(start_aware):
    end = start_aware + timedelta(hours=1)
    return (end - start_aware).total_seconds() / 3600
```

**Simple — wrong** — violates: "naive-datetime arithmetic over/under-bills by exactly one hour"
```python
import datetime


def bill_window(start_naive):
    end = start_naive + datetime.timedelta(hours=1)
    return (end - start_naive).total_seconds() / 3600
```
Why it fails: doing wall-clock arithmetic on a naive local datetime across a DST boundary counts a spring-forward/fall-back hour incorrectly, over- or under-billing by exactly one hour. Fix: keep the datetime aware and do arithmetic in UTC (aware `timedelta` math is DST-correct).

**Complex — right**
```python
from datetime import timedelta

from django.db import models
from django.utils import timezone


class Meter(models.Model):
    started_at = models.DateTimeField()


def usage_hours(meter):
    start_utc = meter.started_at.astimezone(timezone.utc)
    end_utc = timezone.now().astimezone(timezone.utc)
    return (end_utc - start_utc).total_seconds() / 3600
```

**Complex — wrong**
```python
import datetime

from django.db import models


class Meter(models.Model):
    started_at = models.DateTimeField()


def usage_hours(meter):
    start_local = meter.started_at.astimezone(
        __import__("zoneinfo").ZoneInfo("America/New_York")
    ).replace(tzinfo=None)
    end_local = datetime.datetime.now()
    return (end_local - start_local).total_seconds() / 3600
```
Why it fails: stripping tzinfo with `.replace(tzinfo=None)` and subtracting naive local wall-clocks counts the DST transition hour wrong, so a window spanning the fall-back day bills 25 wall-clock hours as 24 (or spring-forward as 23). Fix: subtract aware UTC datetimes and never drop tzinfo for arithmetic.

### §9 — auto_now and auto_now_add ALWAYS use current time — cannot be overridden at creation

**Simple — right**
```python
from django.db import models
from django.utils import timezone


class Import(models.Model):
    created_at = models.DateTimeField(default=timezone.now)
```

**Simple — wrong** — violates: "a value set explicitly at creation is silently ignored for `auto_now_add`"
```python
from django.db import models


class Import(models.Model):
    created_at = models.DateTimeField(auto_now_add=True)
```
Why it fails: `auto_now_add` "is not just a default value that you can override"; a backfill passing `created_at=<historical>` is silently discarded and the row is stamped with the current time. Fix: use `default=timezone.now` (the callable) so callers can backdate.

**Complex — right**
```python
from django.db import models
from django.utils import timezone


class LegacyRecord(models.Model):
    external_id = models.CharField(max_length=64, unique=True)
    created_at = models.DateTimeField(default=timezone.now)


def import_legacy(rows):
    LegacyRecord.objects.bulk_create(
        [
            LegacyRecord(external_id=r["id"], created_at=r["created_at"])
            for r in rows
        ]
    )
```

**Complex — wrong**
```python
from django.db import models


class LegacyRecord(models.Model):
    external_id = models.CharField(max_length=64, unique=True)
    created_at = models.DateTimeField(auto_now_add=True)


def import_legacy(rows):
    LegacyRecord.objects.bulk_create(
        [
            LegacyRecord(external_id=r["id"], created_at=r["created_at"])
            for r in rows
        ]
    )
```
Why it fails: `auto_now_add=True` ignores the explicitly supplied `created_at`, so every imported historical row is stamped with the import moment and the original timeline is lost with no error. Fix: model the field as `default=timezone.now` so the import can set real historical timestamps.

### §10 — auto_now fields only updated by Model.save() — QuerySet.update() must explicitly pass updated_at

**Simple — right**
```python
from django.utils import timezone


def mark_read(qs):
    return qs.update(is_read=True, updated_at=timezone.now())
```

**Simple — wrong** — violates: "any `.update()` on a model with `auto_now` MUST explicitly pass `updated_at=timezone.now()`"
```python
def mark_read(qs):
    return qs.update(is_read=True)
```
Why it fails: `QuerySet.update()` never calls `save()`, so an `auto_now` `updated_at` is not touched; the row's data changes while its timestamp stays stale. Fix: add `updated_at=timezone.now()` to the `.update()` call.

**Complex — right**
```python
from django.db import models
from django.utils import timezone


class Notification(models.Model):
    is_read = models.BooleanField(default=False)
    updated_at = models.DateTimeField(auto_now=True)


class NotificationQuerySet(models.QuerySet):
    def mark_all_read(self):
        return self.update(is_read=True, updated_at=timezone.now())


def dismiss_for_user(user):
    return Notification.objects.filter(user=user).mark_all_read()
```

**Complex — wrong**
```python
from django.db import models


class Notification(models.Model):
    is_read = models.BooleanField(default=False)
    updated_at = models.DateTimeField(auto_now=True)


class NotificationQuerySet(models.QuerySet):
    def mark_all_read(self):
        return self.update(is_read=True)


def dismiss_for_user(user):
    return Notification.objects.filter(user=user).mark_all_read()
```
Why it fails: `bulk_update`/`QuerySet.update` skip `auto_now`, so after `mark_all_read()` the `updated_at` still reflects the previous per-row `save()`, corrupting any "recently changed" sort or sync cursor built on it. Fix: pass `updated_at=timezone.now()` inside the queryset's `.update()`.

### §11 — Never write default=timezone.now() with parens: freezes module-import time for every row

**Simple — right**
```python
from django.db import models
from django.utils import timezone


class Token(models.Model):
    issued_at = models.DateTimeField(default=timezone.now)
```

**Simple — wrong** — violates: "Never write `default=timezone.now()` (with parens): it freezes the module-import time as the default"
```python
from django.db import models
from django.utils import timezone


class Token(models.Model):
    issued_at = models.DateTimeField(default=timezone.now())
```
Why it fails: `timezone.now()` is evaluated once at class-definition (import) time; that single frozen instant becomes the default for every row created until the process restarts. Fix: pass the callable `default=timezone.now` (no parens).

**Complex — right**
```python
from datetime import timedelta

from django.db import models
from django.utils import timezone


def default_expiry():
    return timezone.now() + timedelta(days=30)


class ApiKey(models.Model):
    created_at = models.DateTimeField(default=timezone.now)
    expires_at = models.DateTimeField(default=default_expiry)
```

**Complex — wrong**
```python
from datetime import timedelta

from django.db import models
from django.utils import timezone


class ApiKey(models.Model):
    created_at = models.DateTimeField(default=timezone.now())
    expires_at = models.DateTimeField(
        default=timezone.now() + timedelta(days=30)
    )
```
Why it fails: both defaults are computed once at import; every `ApiKey` gets the same frozen `created_at` and an `expires_at` measured from process start, so keys created days apart share identical, already-drifting expiries. Fix: use the callable `default=timezone.now` and a named `def default_expiry()` callable.

### §12 — In tests, never assert equality between auto_now timestamp and timezone.now() — use freezegun

**Simple — right**
```python
import datetime

from django.test import TestCase
from freezegun import freeze_time

from bookstore.models import Article


class ArticleTimestampTests(TestCase):
    @freeze_time("2026-01-15 12:00:00")
    def test_created_at_is_frozen_now(self):
        article = Article.objects.create(title="x")
        self.assertEqual(
            article.created_at,
            datetime.datetime(2026, 1, 15, 12, 0, 0, tzinfo=datetime.timezone.utc),
        )
```

**Simple — wrong** — violates: "never assert equality between an `auto_now` timestamp and `timezone.now()` captured in the test"
```python
from django.test import TestCase
from django.utils import timezone

from bookstore.models import Article


class ArticleTimestampTests(TestCase):
    def test_created_at_equals_now(self):
        article = Article.objects.create(title="x")
        self.assertEqual(article.created_at, timezone.now())
```
Why it fails: the model's `auto_now_add` calls `now()` at save time and the test calls `now()` again microseconds later; the sub-millisecond skew makes the equality flaky. Fix: freeze time with `freeze_time`/`time-machine` and assert against the frozen value.

**Complex — right**
```python
import datetime

from django.test import TestCase
from freezegun import freeze_time

from bookstore.models import Ledger


class LedgerTests(TestCase):
    @freeze_time("2026-01-15 12:00:00")
    def test_updated_at_matches_frozen_instant(self):
        entry = Ledger.objects.create(amount=10)
        entry.amount = 20
        entry.save()
        self.assertEqual(
            entry.updated_at,
            datetime.datetime(2026, 1, 15, 12, 0, 0, tzinfo=datetime.timezone.utc),
        )
```

**Complex — wrong**
```python
from django.test import TestCase
from django.utils import timezone

from bookstore.models import Ledger


class LedgerTests(TestCase):
    def test_updated_at_matches_now(self):
        entry = Ledger.objects.create(amount=10)
        entry.amount = 20
        entry.save()
        self.assertEqual(entry.updated_at, timezone.now())
```
Why it fails: `updated_at` (`auto_now`) is stamped inside `save()`, and the test's own `timezone.now()` runs afterward, so the two instants differ by the elapsed microseconds and the assertion fails intermittently under load or slow CI. Fix: wrap the test in `freeze_time(...)` and compare against that exact frozen datetime.
