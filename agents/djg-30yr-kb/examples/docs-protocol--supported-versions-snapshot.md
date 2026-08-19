# djg-30yr examples — docs-protocol.md § Supported-versions snapshot
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Table is snapshot as of 2026-08 — re-verify EOL dates online

**Simple — right**

```bash
# EOL status is time-sensitive; fetch the one authoritative source before asserting it
curl -s https://www.djangoproject.com/download/ | grep -iA2 'supported-versions'
```

**Simple — wrong** — violates: "re-verify EOL dates online before relying on them"

```bash
# asserts a hard-coded EOL cutoff from a stale in-file snapshot with no live check
echo "4.2 is still supported through April 2026 — safe to stay on it"
```

Why it fails: the snapshot line is dated 2026-08 and explicitly self-describes as re-verify-required; quoting it as a live fact ships a claim that drifts the moment a new release or EOL date lands. Fix: curl `djangoproject.com/download/` and cite the fetched date, not the table.

**Complex — right**

```python  # Django 4.2+
import datetime
import subprocess
import django


def resolved_django_series() -> str:
    return ".".join(str(n) for n in django.VERSION[:2])


def eol_advisory(series: str) -> dict:
    live = subprocess.run(
        ["curl", "-s", "https://www.djangoproject.com/download/"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    return {
        "series": series,
        "checked_at": datetime.date.today().isoformat(),
        "source": "https://www.djangoproject.com/download/",
        "download_page_mentions_series": series in live,
    }


def review_banner() -> str:
    advisory = eol_advisory(resolved_django_series())
    return (
        f"EOL status for Django {advisory['series']} verified live on "
        f"{advisory['checked_at']} against {advisory['source']}."
    )
```

**Complex — wrong**

```python  # Django 4.2+
import django

SNAPSHOT_EOL = {
    "6.1": "2027-12",
    "5.2": "2028-04",
    "4.2": "2026-04",
    "3.2": "2024-04",
}


def resolved_django_series() -> str:
    return ".".join(str(n) for n in django.VERSION[:2])


def eol_advisory() -> dict:
    series = resolved_django_series()
    return {
        "series": series,
        "eol": SNAPSHOT_EOL[series],
        "source": "in-repo snapshot table",
    }


def review_banner() -> str:
    advisory = eol_advisory()
    return f"Django {advisory['series']} is supported until {advisory['eol']}."
```

Why it fails: `SNAPSHOT_EOL` freezes a dated table into code and the advisory never touches the network, so every review it emits repeats a claim the rule says must be re-verified; `endoflife.date`-style lag or a new release silently invalidates it. Fix: replace the frozen dict with a live fetch of `djangoproject.com/download/` and stamp the check date.

### §2 — LTS ≠ mainstream: 5.2 mainstream support ended 2025-12-03

**Simple — right**

```python  # Django 5.2
def support_note(series: str) -> str:
    if series == "5.2":
        return (
            "5.2 is LTS but mainstream support ended 2025-12-03 when 6.0 shipped; "
            "it now receives only security and data-loss fixes."
        )
    return f"{series}: verify support phase against djangoproject.com/download/."
```

**Simple — wrong** — violates: "after that it receives only security/data-loss fixes; ordinary ORM bugs found on 5.2 will not be fixed in 5.2"

```python  # Django 5.2
def support_note(series: str) -> str:
    if series == "5.2":
        return "5.2 is LTS, fully supported until April 2028 — ordinary ORM bugs get fixed."
    return f"{series}: unknown support phase."
```

Why it fails: it conflates the LTS extended window (security/data-loss only, to April 2028) with mainstream support, which ended 2025-12-03; an ordinary ORM bug found on 5.2 will not be patched in 5.2. Fix: state the extended window is security/data-loss only and mainstream ended when 6.0 shipped.

**Complex — right**

```python  # Django 5.2
import django


class ReleaseWorkaroundPlanner:
    def __init__(self) -> None:
        self.series = ".".join(str(n) for n in django.VERSION[:2])

    def is_mainstream(self) -> bool:
        return self.series not in {"5.2", "6.0"}

    def orm_bug_guidance(self, ticket_summary: str) -> str:
        if self.series == "5.2" and not self.is_mainstream():
            return (
                f"'{ticket_summary}' is an ORM correctness bug on 5.2 (LTS, extended-only "
                "since 2025-12-03). Django will not ship a 5.2 fix for a non-security bug — "
                "carry an in-repo workaround or plan the 6.x upgrade; do not wait on an upstream point release."
            )
        return f"'{ticket_summary}': mainstream 5.2 phase — upstream fix expected in a point release."
```

**Complex — wrong**

```python  # Django 5.2
import django


class ReleaseWorkaroundPlanner:
    def __init__(self) -> None:
        self.series = ".".join(str(n) for n in django.VERSION[:2])

    def is_mainstream(self) -> bool:
        return self.series.split(".")[1] == "2"

    def orm_bug_guidance(self, ticket_summary: str) -> str:
        if self.is_mainstream():
            return (
                f"'{ticket_summary}': 5.2 is LTS so it is mainstream — remove the local workaround "
                "and wait for the fix in the next 5.2 point release."
            )
        return f"'{ticket_summary}': plan a workaround."
```

Why it fails: `is_mainstream` treats any `.2` LTS as mainstream, so it green-lights waiting for a 5.2 point release to fix an ordinary ORM bug — but 5.2 left mainstream on 2025-12-03 and now only ships security/data-loss fixes. Fix: exclude 5.2/6.0 from mainstream and keep the local workaround for non-security bugs.

### §3 — Enforceable review rule: project on 4.2 or older is running EOL Django

**Simple — right**

```python  # Django 4.2+
def review_lead_finding(series: str) -> dict:
    eol_series = {"4.2", "4.1", "4.0", "3.2", "3.1", "3.0"}
    if series in eol_series:
        return {
            "severity": "security",
            "message": (
                f"Django {series} is EOL as of Aug 2026 — no security fixes are issued. "
                "This is a security finding, not a style nit; lead the review with it."
            ),
        }
    return {"severity": "info", "message": f"Django {series}: verify support phase live."}
```

**Simple — wrong** — violates: "A project on 4.2 or older is running EOL Django (no security fixes) — flag as a security finding, not a style nit"

```python  # Django 4.2+
def review_lead_finding(series: str) -> dict:
    if series == "4.2":
        return {
            "severity": "nit",
            "message": "Django 4.2 is a mature LTS — consider bumping to 5.x when convenient.",
        }
    return {"severity": "info", "message": f"Django {series}."}
```

Why it fails: the rule classifies 4.2-or-older as EOL with no security fixes and mandates a security-severity lead finding; downgrading it to a convenience "nit" buries an unpatched-CVE-exposure risk. Fix: emit severity `security` and lead the review with the EOL finding.

**Complex — right**

```python  # Django 4.2+
import django


class DjangoVersionAudit:
    EOL_SERIES = {"4.2", "4.1", "4.0", "3.2", "3.1", "3.0", "2.2"}

    def __init__(self) -> None:
        self.series = ".".join(str(n) for n in django.VERSION[:2])

    def is_eol(self) -> bool:
        return self.series in self.EOL_SERIES

    def findings(self) -> list[dict]:
        findings: list[dict] = []
        if self.is_eol():
            findings.append(
                {
                    "severity": "security",
                    "order": 0,
                    "title": f"Django {self.series} is EOL — no security patches",
                    "detail": (
                        "Per djangoproject.com/download, 4.2 and older receive no security fixes. "
                        "Upgrade incrementally through each feature release using the latest patch of each, "
                        "clearing `python -Wa manage.py test` warnings at every step."
                    ),
                }
            )
        return sorted(findings, key=lambda f: f["order"])


def sort_key_leads_with_security(findings: list[dict]) -> bool:
    return bool(findings) and findings[0]["severity"] == "security"
```

**Complex — wrong**

```python  # Django 4.2+
import django


class DjangoVersionAudit:
    def __init__(self) -> None:
        self.series = ".".join(str(n) for n in django.VERSION[:2])

    def is_supported_lts(self) -> bool:
        return self.series in {"4.2", "5.2"}

    def findings(self) -> list[dict]:
        findings: list[dict] = []
        if not self.is_supported_lts():
            findings.append(
                {
                    "severity": "warning",
                    "order": 5,
                    "title": f"Django {self.series} may be aging",
                    "detail": "Consider planning an upgrade.",
                }
            )
        return findings
```

Why it fails: `is_supported_lts` lumps 4.2 in with 5.2 as "supported," so an EOL 4.2 project produces zero findings and its unpatched-security exposure never surfaces; even for other old series it emits a low `warning`, not the mandated security lead. Fix: classify 4.2-or-older as EOL and emit an `order:0` security-severity finding.
