# djg-30yr examples — djg-30yr.md § Security
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Parameterized SQL only: user input reaches SQL exclusively through ORM or explicit params=

**Simple — right**
```python
from django.db import connection


def find_members(company_slug: str) -> list[tuple[str, str]]:
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT display_name, email FROM member WHERE company_slug = %s",
            [company_slug],
        )
        return cursor.fetchall()
```

**Simple — wrong** — violates: "any f-string/`%`/`.format`/concatenation into `raw()`, `extra()`, `RawSQL`, or `cursor.execute` is a defect regardless of current input source"
```python
from django.db import connection


def find_members(company_slug: str) -> list[tuple[str, str]]:
    with connection.cursor() as cursor:
        cursor.execute(
            f"SELECT display_name, email FROM member WHERE company_slug = '{company_slug}'"
        )
        return cursor.fetchall()
```
Why it fails: the f-string interpolates the user-supplied value directly into the SQL text, so a value like `' OR '1'='1` escapes the literal and changes the query's predicate. Fix: pass the value in `params` so the driver binds it as a parameter.

**Complex — right**
```python
import logging
from django.db import connection, transaction

logger = logging.getLogger(__name__)


def bulk_set_billing_region(region_code: str, member_ids: list[int]) -> int:
    with transaction.atomic():
        with connection.cursor() as cursor:
            cursor.execute(
                """
                UPDATE member
                SET billing_region = %s,
                    updated_at = NOW()
                WHERE id = ANY(%s)
                """,
                [region_code, list(member_ids)],
            )
            updated = cursor.rowcount
        logger.info("billing region set for %d members", updated)
        return updated
```

**Complex — wrong**
```python
import logging
from django.db import connection, transaction

logger = logging.getLogger(__name__)


def bulk_set_billing_region(region_code: str, member_ids: list[int]) -> int:
    ids = ",".join(str(i) for i in member_ids)
    with transaction.atomic():
        with connection.cursor() as cursor:
            cursor.execute(
                "UPDATE member SET billing_region = '%s', updated_at = NOW() WHERE id IN (%s)"
                % (region_code, ids)
            )
            updated = cursor.rowcount
        logger.info("billing region set for %d members", updated)
        return updated
```
Why it fails: both `region_code` and the `id IN (...)` list are spliced into the statement via `%`, so either a crafted region string or a non-numeric list element changes the SQL text; the values never reach the server as parameters. Fix: bind both values with `params`.

### §2 — Escape-hatch red flags: mark_safe, |safe, csrf_exempt, Template(user_input), pickle.loads require justification

**Simple — right**
```python
from django.utils.html import escape


def render_annotation(text: str) -> str:
    return f"<p class='annotation'>{escape(text)}</p>"
```

**Simple — wrong** — violates: "`mark_safe`, `|safe`, `csrf_exempt`, `Template(user_input)`, `pickle.loads`, non-safe `yaml.load` are exceptions requiring written justification; each found without one is a finding with the safe rewrite provided"
```python
from django.utils.safestring import mark_safe


def render_annotation(text: str) -> str:
    return mark_safe(f"<p class='annotation'>{text}</p>")
```
Why it fails: `mark_safe` tells Django to skip autoescaping, so a stored value like `<script>...` renders as live HTML; markup intended as text becomes an injection surface with no documented reason. Fix: use `escape()` (or `format_html`) so the text is escaped at render time.

**Complex — right**
```python
from django.template import Template
from django.template.exceptions import TemplateSyntaxError


def build_mail_rendered(template_source: str, context: dict) -> str:
    if "{{" in template_source and "{%" in template_source:
        return render_trusted_template(template_source, context)
    raise ValueError("template_source is not a trusted template path")


def render_trusted_template(template_source: str, context: dict) -> str:
    t = Template(template_source)
    return t.render(context)


def send_followup(member_name: str) -> str:
    # template_source is a checked-in constant, never request data
    template_source = "Hello {{ member_name }}, here is your digest."
    rendered = render_trusted_template(template_source, {"member_name": member_name})
    return rendered
```

**Complex — wrong**
```python
from django.template import Template


def send_followup(raw_body: str) -> str:
    # raw_body arrives from an HTTP request
    t = Template(raw_body)
    return t.render({"member_name": "Ada"})
```
Why it fails: `Template(user_input)` compiles attacker-controlled text as a template, giving code/markup execution inside the template engine; nothing vets the source string. Fix: only feed `Template` checked-in constants and escape dynamic data for output.

### §3 — Deploy gate: manage.py check --deploy is clean; ALLOWED_HOSTS explicit; DEBUG never True in deployed env

**Simple — right**
```python
import os

SECRET_KEY = os.environ["DJANGO_SECRET_KEY"]
DEBUG = os.environ.get("DJANGO_DEBUG") == "True"
ALLOWED_HOSTS = os.environ.get("DJANGO_ALLOWED_HOSTS", "").split(",")
```

**Simple — wrong** — violates: "ALLOWED_HOSTS explicit; DEBUG never True in a deployed environment"
```python
import os

DEBUG = os.environ.get("DJANGO_DEBUG") != "False"
ALLOWED_HOSTS = []
```
Why it fails: DEBUG defaults to True when the env var is absent, so a deployment without the flag runs in debug mode and `ALLOWED_HOSTS = []` lets Django accept any Host header (debug mode ignores the empty allowlist). Fix: default DEBUG off and set explicit host names.

**Complex — right**
```python
import os

ENV = os.environ.get("DJANGO_ENV", "local")

DEBUG = ENV in {"local", "dev"}
ALLOWED_HOSTS = (
    ["*"] if DEBUG else os.environ["DJANGO_ALLOWED_HOSTS"].split(",")
)
SECRET_KEY = os.environ["DJANGO_SECRET_KEY"]

# verified with: python manage.py check --deploy --fail-level=WARNING
```

**Complex — wrong**
```python
import os

ENV = os.environ.get("DJANGO_ENV", "local")

DEBUG = ENV != "prod"
ALLOWED_HOSTS = ["localhost", "127.0.0.1", "*.example.internal"]
SECRET_KEY = "dev-only-fallback-key-for-quick-starts"
```
Why it fails: every env other than "prod" — including a malformed or unset value — runs with DEBUG on, and the allowlist omits any public host the app actually serves, while a hardcoded SECRET_KEY ships to every environment; `check --deploy` flags each of these. Fix: permit DEBUG only for named non-production envs, list real FQDNs, and read the key from the environment.

### §4 — Secrets hygiene: no credentials in code/settings/fixtures/logs; SECRET_KEY rotation via FALLBACKS

**Simple — right**
```python
import os

SECRET_KEY = os.environ["DJANGO_SECRET_KEY"]
SECRET_KEY_FALLBACKS = [
    v for v in os.environ.get("DJANGO_SECRET_KEY_FALLBACKS", "").split(",") if v
]
```

**Simple — wrong** — violates: "No credentials in code, settings defaults, fixtures, or logs"
```python
SECRET_KEY = "django-insecure-replace-me-0123456789abcdef"
```
Why it fails: a committed default key is the same in every deployment, so any session token or password hash signed with it is forgeable by anyone reading the repo. Fix: omit any default and load the key from the environment.

**Complex — right**
```python
import logging
import os

from django.core.files.storage import default_storage

logger = logging.getLogger(__name__)


def fetch_parsed_config(bucket: str, blob: str) -> dict:
    with default_storage.open(f"{bucket}/{blob}") as handle:
        return parse_redacted(handle.read())


def parse_redacted(payload: bytes) -> dict:
    # keys like "api_key" are redacted before logging
    stored = {"api_key": payload.decode()[:4] + "...", "region": "none"}
    logger.info("parsed config blob")
    return stored
```

**Complex — wrong**
```python
import logging

API_KEY = "sk-live-9f8a7b6c5d4e3f2a1b0c"
logger = logging.getLogger(__name__)


def report_parsed(payload: dict) -> None:
    logger.info("config payload received: %s", payload)
```
Why it fails: a live API key is written into source and the full payload — including any secret field — is logged verbatim, so the credential lands both in the repo and in log storage. Fix: load the key from secrets storage and redact values before logging.
