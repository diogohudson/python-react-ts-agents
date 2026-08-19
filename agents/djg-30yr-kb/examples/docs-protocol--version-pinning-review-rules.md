# djg-30yr examples — docs-protocol.md § Version-pinning review rules
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Step 0 of every review: resolve exact deployed Django series

**Simple — right**

```bash
docker compose exec api python -c "import django; print(django.get_version())"
# -> 5.2.16 ; review opens: "Project is on Django 5.2.16; all advice pinned to /en/5.2/."
```

**Simple — wrong** — violates: "resolve the exact deployed Django series ... and state it in the review"

```bash
# review opens with an API critique but never states the series or cites evidence
# "You should use db_default here instead of a signal."
```

Why it fails: no series was resolved, so every downstream link and API check is unanchored — `db_default` is 5.0+ and the reviewer cannot know if it exists in the project. Fix: run the detection command and state the resolved series with its evidence before any other comment.

**Complex — right**

```bash
find . -maxdepth 3 \( -name 'poetry.lock' -o -name 'Pipfile.lock' -o -name 'requirements*.txt' \) -not -path '*/node_modules/*'
# -> ./api/Pipfile.lock
python -c "import json; print(json.load(open('api/Pipfile.lock'))['default']['django']['version'])"
# -> ==5.2.16
# container sanity check confirms:
docker compose exec api python -c "import django; print(django.VERSION)"
# -> (5, 2, 16, 'final', 0)
# review states: "Project is on Django 5.2.16 (api/Pipfile.lock, confirmed in api container); advice pinned to /en/5.2/."
```

**Complex — wrong**

```bash
# monorepo: host venv resolves a different Django than the app container
python -c "import django; print(django.get_version())"   # host venv
# -> 6.1
# reviewer states "Project is on 6.1" and recommends FETCH_PEERS,
# but api/Pipfile.lock pins ==5.2.16 and the app runs in Docker
```

Why it fails: the host interpreter is irrelevant when the app runs in Docker; the lockfile inside `api/` pins 5.2.16, so `FETCH_PEERS` (6.1) does not exist in the deployed series. Fix: resolve the series from the container/lockfile the app actually uses, not the host venv, and cite that source.

### §2 — All doc links in review comment must carry project's version segment

**Simple — right**

```bash
# project is on 5.2; cite the version-matched path
echo "See https://docs.djangoproject.com/en/5.2/ref/models/querysets/"
```

**Simple — wrong** — violates: "must carry the project's version segment ... never /en/stable/ or /en/dev/"

```bash
echo "See https://docs.djangoproject.com/en/stable/ref/models/querysets/"
```

Why it fails: `/en/stable/` redirects to the current stable series and drifts as new releases land, silently invalidating the review after the next Django release. Fix: rewrite the version segment to the project's series, e.g. `/en/5.2/ref/models/querysets/`.

**Complex — right**

```bash
# grep every cited URL in a drafted review body and fail closed on dev/stable
draft="review_body.md"
if grep -nE 'docs\.djangoproject\.com/en/(dev|stable)/' "$draft"; then
  echo "BLOCK: rewrite these to /en/5.2/ before posting"; exit 1
fi
# after rewrite, verify the anchor exists in the project version:
curl -s https://docs.djangoproject.com/en/5.2/ref/models/querysets/ | grep -i 'update_or_create'
```

**Complex — wrong**

```bash
# review mixes one version-matched link with one stable link copied from a search result
cat <<'EOF' > review_body.md
For the constraint: https://docs.djangoproject.com/en/5.2/ref/models/constraints/
For pooling: https://docs.djangoproject.com/en/stable/ref/databases/#connection-pool
EOF
# posted as-is; the stable link resolves to /en/6.1/ today and to a later series next release
```

Why it fails: the `stable` link resolves to whatever the current series is (6.1 as of Aug 2026) and drifts, so a reader following it later sees APIs that never existed in the 5.2 project. Fix: rewrite every `/en/stable/` and `/en/dev/` URL to `/en/5.2/` and re-verify each anchor before posting.

### §3 — Before recommending any API: confirm it exists at /en/<X.Y>/<path>

**Simple — right**

```bash
# project on 5.2: verify the API's anchor is present in the 5.2 docs page before citing it
curl -s https://docs.djangoproject.com/en/5.2/ref/models/fields/#django.db.models.CompositePrimaryKey \
  | grep -i 'CompositePrimaryKey'
```

**Simple — wrong** — violates: "confirm it exists at /en/<project X.Y>/<path> ... current docs will not warn you when an API is new"

```python  # recommended to a Django 4.2 project — db_default is 5.0+
from django.db import models
from django.db.models.functions import Now


class AuditRow(models.Model):
    created_at = models.DateTimeField(db_default=Now())
```

Why it fails: `db_default` is new in 5.0; the two-release annotation-removal policy means the current-stable docs no longer show a "New in 5.0" banner, so an unchecked recommendation lands a nonexistent argument on a 4.2 model. Fix: open `/en/4.2/ref/models/fields/` — the `db_default` anchor is absent, so recommend a `default=`/signal approach instead.

**Complex — right**

```python  # Django 5.2 — CompositePrimaryKey confirmed present at /en/5.2/ before recommending
from django.db import models


class LedgerEntry(models.Model):
    pk = models.CompositePrimaryKey("period", "account")
    period = models.CharField(max_length=7)
    account = models.CharField(max_length=32)
    amount = models.DecimalField(max_digits=12, decimal_places=2)


class LedgerEntryQuerySet(models.QuerySet):
    def for_period(self, period):
        return self.filter(period=period)
```

**Complex — wrong**

```python  # Django 5.2 project — recommending 6.1-only fetch_mode across model + queryset + view
from django.db import models
from rest_framework import viewsets


class LedgerEntry(models.Model):
    period = models.CharField(max_length=7)
    account = models.CharField(max_length=32)


class LedgerEntryViewSet(viewsets.ModelViewSet):
    def get_queryset(self):
        return LedgerEntry.objects.fetch_mode(models.FETCH_PEERS)
```

Why it fails: `fetch_mode`/`FETCH_PEERS` are new in 6.1; opening `/en/5.2/topics/db/fetch-modes/` returns no such page, so the anchor is absent and the API does not exist in 5.2. Fix: confirm the anchor at `/en/5.2/` first; use `prefetch_related`/`select_related` for N+1 on 5.2 and drop the `fetch_mode` recommendation.

### §4 — Before approving any API a PR introduces: check /en/dev/internals/deprecation/ for next two releases

**Simple — right**

```python  # Django 5.1+ — condition= is the sanctioned keyword; check= is deprecated since 5.1
from django.db import models


class Invoice(models.Model):
    total = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=models.Q(total__gte=0),
                name="invoice_total_non_negative",
            )
        ]
```

**Simple — wrong** — violates: "Block introductions of already-deprecated APIs ... CheckConstraint(check=...) — deprecated in 5.1, removed in 6.0"

```python  # a PR introducing check= on a 5.1+ project — deprecated since 5.1, on the timeline for removal in 6.0
from django.db import models


class Invoice(models.Model):
    total = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        constraints = [
            models.CheckConstraint(
                check=models.Q(total__gte=0),
                name="invoice_total_non_negative",
            )
        ]
```

Why it fails: `CheckConstraint(check=...)` is deprecated in 5.1 and scheduled for removal in 6.0; the deprecation timeline lists it, so approving it introduces an API the project will have to migrate off of. Fix: require `condition=` in the PR before approval.

**Complex — right**

```python  # Django 5.2 — index via models.Index (not index_together), CheckConstraint via condition=
from django.db import models


class ShipmentQuerySet(models.QuerySet):
    def pending(self):
        return self.filter(status="pending")


class Shipment(models.Model):
    carrier = models.CharField(max_length=32)
    region = models.CharField(max_length=8)
    status = models.CharField(max_length=16)
    weight_kg = models.DecimalField(max_digits=8, decimal_places=2)

    objects = ShipmentQuerySet.as_manager()

    class Meta:
        indexes = [models.Index(fields=["carrier", "region"], name="shipment_carrier_region")]
        constraints = [
            models.CheckConstraint(
                condition=models.Q(weight_kg__gte=0),
                name="shipment_weight_non_negative",
            )
        ]
```

**Complex — wrong**

```python  # Django 5.2 PR — index_together (removed in 5.1) + check= (deprecated since 5.1, removed in 6.0) in one model
from django.db import models
from django.db.migrations import Migration, operations


class Shipment(models.Model):
    carrier = models.CharField(max_length=32)
    region = models.CharField(max_length=8)
    weight_kg = models.DecimalField(max_digits=8, decimal_places=2)

    class Meta:
        index_together = [["carrier", "region"]]
        constraints = [
            models.CheckConstraint(
                check=models.Q(weight_kg__gte=0),
                name="shipment_weight_non_negative",
            )
        ]


class AddShipment(Migration):
    operations = [operations.AlterIndexTogether("shipment", {("carrier", "region")})]
```

Why it fails: `index_together` was removed in 5.1 (a 4.2-era deprecation) so this model and its `AlterIndexTogether` migration break on the deployed 5.2 series, and `CheckConstraint(check=...)` is deprecated since 5.1 with removal scheduled for 6.0. Fix: block the PR; require `Meta.indexes = [models.Index(...)]` and `condition=` before approval.

### §5 — EOL projects: lead the review with that finding

**Simple — right**

```bash
# project resolves to 4.2 (EOL as of Aug 2026): lead the review with the security finding
curl -s 'https://www.djangoproject.com/download/#supported-versions' | grep -i '4.2'
echo "FINDING (lead): Django 4.2 is EOL — no security fixes. Upgrade 4.2 -> 5.0 -> 5.1 -> 5.2, latest patch each."
```

**Simple — wrong** — violates: "when the project version is EOL ... lead the review with that finding"

```bash
# project on 4.2; review buries EOL status under style nits and never leads with it
echo "nit: rename this variable"
echo "nit: add a docstring"
# (no security finding; EOL status omitted)
```

Why it fails: a project on 4.2 or older is running EOL Django with no security fixes — that is a security finding, not a style nit, and must lead the review. Fix: open with the EOL finding and the incremental upgrade path before any style comment.

**Complex — right**

```bash
# EOL 4.2 audit: verify status live, then map the incremental path clearing -Wa at each step
curl -sI https://docs.djangoproject.com/en/4.2/ | grep -i 'insecure version' || true
grep -rn 'RemovedInDjango' --include='*.py' .
python -Wa manage.py test 2>&1 | grep -E 'RemovedInDjango[0-9]+Warning' | sort | uniq -c | sort -rn
# review leads: "Django 4.2 is EOL (no security fixes). Upgrade feature-by-feature
# 4.2 -> 5.0 -> 5.1 -> 5.2 on the latest patch of each, resolving -Wa warnings before each step."
```

**Complex — wrong**

```bash
# EOL 4.2 project: reviewer skips the jump-check and recommends a direct 4.2 -> 5.2 upgrade
pip install 'django==5.2.16'   # skips 5.0 and 5.1 entirely
python manage.py migrate       # run without -Wa; DeprecationWarning is silent by default
# review never flags EOL as the lead security finding
```

Why it fails: upgrades must be incremental through each feature release (4.2 -> 5.0 -> 5.1 -> 5.2), and `DeprecationWarning` is silent by default so a green suite proves nothing about deprecation debt — a direct jump skips the 5.1 removals (e.g. `index_together`) and clears no warnings. Fix: lead with the EOL security finding and prescribe the feature-release-by-feature-release path run under `python -Wa` at each step.
