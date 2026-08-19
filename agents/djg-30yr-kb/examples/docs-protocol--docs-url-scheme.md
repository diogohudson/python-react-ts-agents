# djg-30yr examples — docs-protocol.md § Docs URL scheme
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — All docs at docs.djangoproject.com/en/<version>/<path>/

**Simple — right**

```python  # Django 5.2
DOCS_QUERYSET_REF = "https://docs.djangoproject.com/en/5.2/ref/models/querysets/"
```

**Simple — wrong** — violates: "The `<lang>` segment is `en`; the `<version>` segment is the series."

```python
DOCS_QUERYSET_REF = "https://docs.djangoproject.com/ref/models/querysets/"
```

Why it fails: the URL omits both the `<lang>` and `<version>` path segments, so it resolves to a redirect or 404 and pins no series. Fix: build every docs link as `/en/<series>/<path>/`.

**Complex — right**

```python  # Django 5.2
from django.db import models


class InvoiceLine(models.Model):
    amount = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        indexes = [models.Index(fields=["amount"])]


def cite_docs_for(field_name: str, series: str) -> str:
    base = "https://docs.djangoproject.com"
    return f"{base}/en/{series}/ref/models/fields/#{field_name}"


REVIEW_LINK = cite_docs_for("decimalfield", "5.2")
```

**Complex — wrong**

```python
from django.db import models


class InvoiceLine(models.Model):
    amount = models.DecimalField(max_digits=12, decimal_places=2)

    class Meta:
        indexes = [models.Index(fields=["amount"])]


def cite_docs_for(field_name: str) -> str:
    base = "https://docs.djangoproject.com"
    return f"{base}/{field_name}"


REVIEW_LINK = cite_docs_for("ref/models/fields/#decimalfield")
```

Why it fails: `cite_docs_for` builds a URL with no `/en/<version>/` prefix, so the emitted review link never resolves to a versioned docs page. Fix: interpolate `/en/{series}/` into the builder and pass the resolved series.

### §2 — Never use /en/stable/ or /en/dev/ when advising a pinned project

**Simple — right**

```python  # Django 4.2
PROJECT_SERIES = "4.2"
DOCS_LINK = f"https://docs.djangoproject.com/en/{PROJECT_SERIES}/ref/models/fields/"
```

**Simple — wrong** — violates: "Never use `/en/stable/` or `/en/dev/` when advising a pinned project."

```python
DOCS_LINK = "https://docs.djangoproject.com/en/stable/ref/models/fields/"
```

Why it fails: `/en/stable/` redirects to whatever series is current and drifts as new releases land, so a link written for a 4.2 project silently starts citing a newer series. Fix: hard-code the project's own series segment (`/en/4.2/`).

**Complex — right**

```python  # Django 4.2
from django.db import models
from django.db.models import QuerySet


class Order(models.Model):
    placed_at = models.DateTimeField()
    total = models.DecimalField(max_digits=10, decimal_places=2)


class OrderQuerySet(QuerySet):
    def recent(self) -> "OrderQuerySet":
        return self.order_by("-placed_at")


def docs_url_for_series(path: str, series: str) -> str:
    if series in {"stable", "dev"}:
        raise ValueError("pin the project's series, not a drifting alias")
    return f"https://docs.djangoproject.com/en/{series}/{path}"


ORDER_BY_DOC = docs_url_for_series("ref/models/querysets/#order-by", "4.2")
```

**Complex — wrong**

```python
from django.db import models
from django.db.models import QuerySet


class Order(models.Model):
    placed_at = models.DateTimeField()
    total = models.DecimalField(max_digits=10, decimal_places=2)


class OrderQuerySet(QuerySet):
    def recent(self) -> "OrderQuerySet":
        return self.order_by("-placed_at")


def docs_url_for_series(path: str) -> str:
    return f"https://docs.djangoproject.com/en/stable/{path}"


ORDER_BY_DOC = docs_url_for_series("ref/models/querysets/#order-by")
```

Why it fails: `docs_url_for_series` bakes `/en/stable/` into every generated link, so the review for a 4.2 project cites a series that changes after the next Django release. Fix: require the resolved series as an argument and reject `stable`/`dev`.

### §3 — To version-match any doc page, edit only the version segment

**Simple — right**

```python  # Django 4.2
import re


def version_match(url: str, series: str) -> str:
    return re.sub(r"/en/[^/]+/", f"/en/{series}/", url, count=1)


MATCHED = version_match("https://docs.djangoproject.com/en/6.1/ref/models/querysets/", "4.2")
```

**Simple — wrong** — violates: "edit only the version segment."

```python
def version_match(url: str, series: str) -> str:
    return url.replace("querysets", series)


MATCHED = version_match("https://docs.djangoproject.com/en/6.1/ref/models/querysets/", "4.2")
```

Why it fails: the replacement rewrites the `<path>` segment instead of the `<version>` segment, corrupting the path while leaving `/en/6.1/` intact. Fix: substitute only the segment between `/en/` and the next slash.

**Complex — right**

```python  # Django 4.2
import re
from dataclasses import dataclass


@dataclass
class DocCitation:
    url: str

    def for_series(self, series: str) -> str:
        return re.sub(r"(/en/)[^/]+(/)", rf"\g<1>{series}\g<2>", self.url, count=1)


def anchor_present(html: str, anchor: str) -> bool:
    return f'id="{anchor}"' in html


CITATION = DocCitation("https://docs.djangoproject.com/en/6.1/ref/models/querysets/#order-by")
PINNED = CITATION.for_series("4.2")
```

**Complex — wrong**

```python
import re
from dataclasses import dataclass


@dataclass
class DocCitation:
    url: str

    def for_series(self, series: str) -> str:
        return re.sub(r"/en/6\.1/[^#]*", f"/en/{series}/", self.url)


def anchor_present(html: str, anchor: str) -> bool:
    return f'id="{anchor}"' in html


CITATION = DocCitation("https://docs.djangoproject.com/en/6.1/ref/models/querysets/#order-by")
PINNED = CITATION.for_series("4.2")
```

Why it fails: the regex greedily consumes the path along with the version segment, so `for_series` strips `ref/models/querysets/` and the resulting URL points at the series index instead of the same page. Fix: match and replace only the version token between the `/en/` slashes.

### §4 — There is no /en/latest/ alias on docs.djangoproject.com (that is Read the Docs convention)

**Simple — right**

```python  # Django 5.2
DOCS_LINK = "https://docs.djangoproject.com/en/5.2/topics/db/queries/"
```

**Simple — wrong** — violates: "There is no `/en/latest/` alias on `docs.djangoproject.com`."

```python
DOCS_LINK = "https://docs.djangoproject.com/en/latest/topics/db/queries/"
```

Why it fails: `docs.djangoproject.com` serves no `latest` alias (that path is a Read the Docs convention on `django.readthedocs.io`), so the link 404s. Fix: use the project's series segment, or `stable` only on the Read the Docs host.

**Complex — right**

```python  # Django 5.2
from urllib.parse import urlsplit


def normalize_docs_url(url: str, series: str) -> str:
    parts = urlsplit(url)
    if parts.netloc != "docs.djangoproject.com":
        raise ValueError("expected the official docs host")
    segments = parts.path.strip("/").split("/")
    segments[1] = series
    return f"https://{parts.netloc}/{'/'.join(segments)}/"


CANONICAL = normalize_docs_url(
    "https://docs.djangoproject.com/en/5.2/topics/db/queries/", "5.2"
)
```

**Complex — wrong**

```python
from urllib.parse import urlsplit


def normalize_docs_url(url: str, series: str) -> str:
    parts = urlsplit(url)
    if parts.netloc != "docs.djangoproject.com":
        raise ValueError("expected the official docs host")
    segments = parts.path.strip("/").split("/")
    segments[1] = "latest"
    return f"https://{parts.netloc}/{'/'.join(segments)}/"


CANONICAL = normalize_docs_url(
    "https://docs.djangoproject.com/en/5.2/topics/db/queries/", "5.2"
)
```

Why it fails: `normalize_docs_url` rewrites the version segment to `latest`, an alias the official host does not serve, so every normalized link on that host 404s. Fix: write the resolved `series` into the version segment instead of the literal `latest`.

### §5 — Pitfall: search engines rank mismatched doc versions; verify stable resolution via curl

**Simple — right**

```bash
curl -sI https://docs.djangoproject.com/en/stable/ | grep -i location
```

**Simple — wrong** — violates: "Grep any cited URL for `/en/(dev|stable)/` and replace with `/en/<project X.Y>/` before trusting it."

```bash
open "https://docs.djangoproject.com/en/5.1/ref/databases/"  # top search hit, 4.2 project
```

Why it fails: trusting the top-ranked `/en/5.1/` page for a 4.2 project copies APIs (such as `'pool': True`) that do not exist in 4.2, without ever verifying `stable` resolution. Fix: grep the cited URL for `/en/(dev|stable|<other series>)/` and rewrite to the project's series before quoting it.

**Complex — right**

```python  # Django 4.2
import re


def audit_cited_urls(urls: list[str], project_series: str) -> list[str]:
    findings = []
    for url in urls:
        match = re.search(r"/en/([^/]+)/", url)
        if match and match.group(1) != project_series:
            findings.append(
                f"{url}: cites /en/{match.group(1)}/, project is on {project_series}"
            )
    return findings


REVIEW_FINDINGS = audit_cited_urls(
    ["https://docs.djangoproject.com/en/5.1/ref/databases/#connection-pool"],
    "4.2",
)
```

**Complex — wrong**

```python
import re


def audit_cited_urls(urls: list[str], project_series: str) -> list[str]:
    findings = []
    for url in urls:
        if "/en/dev/" in url:
            findings.append(f"{url}: dev docs")
    return findings


REVIEW_FINDINGS = audit_cited_urls(
    ["https://docs.djangoproject.com/en/5.1/ref/databases/#connection-pool"],
    "4.2",
)
```

Why it fails: the audit flags only literal `/en/dev/`, so a search-ranked `/en/5.1/` link cited to a 4.2 project passes clean and recommends a nonexistent API. Fix: compare the extracted version segment against the project series and flag every mismatch, not just `dev`.
