# djg-30yr examples — docs-protocol.md § Version detection precedence
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Resolve exact Django series before reading any docs
**Simple — right**
```bash
docker compose exec api python -c "import django; print(django.get_version())"
# 5.2.16  -> read /en/5.2/ , advice pinned to that series
```
**Simple — wrong** — violates: "Resolve the project's exact Django series before reading any docs"
```bash
grep -E 'django *>' pyproject.toml   # 'django >= 4.2,<6'  -> assume "it's 4.2"
```
Why it fails: a constraint range is precedence rule 4 (last resort, explicitly unresolved), not a resolved version; dev, CI, and prod can each resolve a different series from the same range. Fix: exec the running interpreter (rule 1) before touching the lockfile-or-lower tiers.

**Complex — right**
```python
from django.db import models


class Reservation(models.Model):
    created_at = models.DateTimeField(db_default=models.functions.Now())

    class Meta:
        indexes = [models.Index(fields=["created_at"], name="reservation_created_idx")]
```
```bash
# Precedence rule 1 first — running container is highest confidence
docker compose exec api python -c "import django; print(django.get_version())"   # 5.2.16
# db_default confirmed available: /en/5.2/ has it (>=5.0). Advice pinned to /en/5.2/.
```
**Complex — wrong**
```python
from django.db import models


class Reservation(models.Model):
    created_at = models.DateTimeField(db_default=models.functions.Now())

    class Meta:
        indexes = [models.Index(fields=["created_at"], name="reservation_created_idx")]
```
```bash
# No version resolved at all — reviewer reads current-stable /en/6.1/ and approves db_default
# from memory, never confirming the deployed series
```
Why it fails: skipping detection lets you cite an API against the wrong series; here `db_default` happens to exist on the real (unknown) series only by luck, and the same omission approves 6.1-only APIs on a 4.2 project. Fix: state the resolved series with cited container/lockfile evidence as step 0.

### §2 — Monorepo: dependency files may live in subdirs; grep all
**Simple — right**
```bash
find . -maxdepth 3 \( -name 'requirements*.txt' -o -name 'poetry.lock' -o -name 'uv.lock' \
  -o -name 'Pipfile.lock' -o -name 'pyproject.toml' \) -not -path '*/node_modules/*'
grep -riE '^django[=<>~!\[ ]' requirements*.txt requirements/*.txt
```
**Simple — wrong** — violates: "Dependency files may live in subdirs ... grep all of them and flag any divergence"
```bash
grep -riE '^django[=<>~!\[ ]' requirements.txt   # root file only; api/requirements.txt ignored
```
Why it fails: the resolved pin lives in a subdir file (`api/requirements.txt`) the single-file grep never reads, so the series is read off the wrong or absent file. Fix: `find` all dependency files to depth 3 and grep every match.

**Complex — right**
```python
from django.db import models


class Invoice(models.Model):
    number = models.CharField(max_length=32)
    total = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=models.Q(total__gte=0), name="invoice_total_nonneg"
            )
        ]
```
```bash
# Two requirements files pin different series — grep BOTH and flag the divergence
grep -riE '^django[=<>~!\[ ]' requirements/base.txt requirements/prod.txt
# requirements/base.txt: Django==5.1.6
# requirements/prod.txt : Django==6.0.2
# DIVERGENCE flagged: condition= kwarg is correct on 5.1+ AND 6.0; but any 5.0-pinned
# file in the tree would make it invalid — resolve which file the prod image installs.
```
**Complex — wrong**
```python
from django.db import models


class Invoice(models.Model):
    number = models.CharField(max_length=32)
    total = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=models.Q(total__gte=0), name="invoice_total_nonneg"
            )
        ]
```
```bash
grep -riE '^django[=<>~!\[ ]' requirements/base.txt   # Django==4.2.11 only
# concludes "project is 4.2" -> condition= flagged as a 5.1-only error, wrong call,
# because requirements/prod.txt pinning Django==6.0.2 was never read
```
Why it fails: reading one requirements file in a base/dev/prod split hides a divergent prod pin, so the series (and every API verdict downstream) is decided from the wrong file. Fix: grep base/dev/prod together and report any version divergence as an unresolved finding.

### §3 — Only MAJOR.MINOR series selects docs/feature availability
**Simple — right**
```bash
# Resolved 5.2.16 -> docs series is 5.2; the patch digit .16 does not change the docs path
echo "Project on 5.2.16; all advice pinned to /en/5.2/ ; .16 tracked only for advisories"
```
**Simple — wrong** — violates: "Only the `MAJOR.MINOR` series selects docs/feature availability"
```bash
# Resolved 5.2.16 -> tries to open a per-patch docs page
curl -s https://docs.djangoproject.com/en/5.2.16/ref/models/fields/   # wrong: no per-patch docs tree
```
Why it fails: docs and feature availability are keyed on `MAJOR.MINOR` only; there is no `/en/5.2.16/` reference tree, so the fetch resolves nothing usable. Fix: map `5.2.16` -> `/en/5.2/` and reserve the patch digit for security/bugfix advisories.

**Complex — right**
```python
from django.db import models


class AuditEntry(models.Model):
    payload = models.JSONField()
    keys = models.JSONField()


def entries_with_null_meta():
    from django.db.models.functions import JSONObject  # 4.2+, present in /en/4.2/

    return AuditEntry.objects.annotate(meta=JSONObject(k="payload"))
```
```bash
# Interpreter says 4.2.20 -> series 4.2; verify the cited API on the SERIES page, not the patch
curl -s https://docs.djangoproject.com/en/4.2/ref/models/expressions/ | grep -i 'JSONObject'
# patch .20 only matters for the security archive: /en/4.2/releases/security/
```
**Complex — wrong**
```python
from django.db import models


class AuditEntry(models.Model):
    payload = models.JSONField()
    keys = models.JSONField()


def entries_with_null_meta():
    from django.db.models.functions import JSONObject

    return AuditEntry.objects.annotate(meta=JSONObject(k="payload"))
```
```bash
# Interpreter says 4.2.20 -> reviewer verifies the API against a per-patch URL
curl -s https://docs.djangoproject.com/en/4.2.20/ref/models/expressions/ | grep -i 'JSONObject'
# empty output -> reviewer wrongly concludes JSONObject is unavailable and blocks valid 4.2 code
```
Why it fails: keying doc lookups on the patch digit hits a nonexistent `/en/4.2.20/` tree, returns nothing, and turns an available `MAJOR.MINOR` API into a false "does not exist" finding. Fix: collapse to `/en/4.2/` for every existence check and use the patch digit solely for the security release archive.
