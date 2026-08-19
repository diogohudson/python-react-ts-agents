# djg-30yr examples — security.md § Headers & deploy gate
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Run manage.py check --deploy --fail-level WARNING in CI
**Simple — right**
```yaml
# .circleci/config.yml
version: 2.1
jobs:
  security-gate:
    docker:
      - image: python:3.12
    steps:
      - checkout
      - run: pip install -r api/requirements.txt
      - run: python -m pip install --upgrade pip
      - run: python -m compileall api
      - run:
          name: deploy security gate
          command: python api/manage.py check --deploy --fail-level WARNING --settings=app.settings.prod
```
**Simple — wrong** — violates: "block the deploy on non-zero exit. Default --fail-level is ERROR"
```yaml
# .circleci/config.yml
version: 2.1
jobs:
  security-gate:
    docker:
      - image: python:3.12
    steps:
      - checkout
      - run: pip install -r api/requirements.txt
      - run:
          name: deploy security gate
          command: python api/manage.py check --deploy --settings=app.settings.prod
```
Why it fails: the default `--fail-level` is ERROR, and nearly every deploy security check emits at WARNING level, so the command exits 0 and the gate never blocks. Fix: pass `--fail-level WARNING`.

**Complex — right**
```bash
# scripts/ci_security_gate.sh
set -euo pipefail

PROD_SETTINGS="${PROD_SETTINGS:-app.settings.prod}"

echo "Running Django deploy security gate against ${PROD_SETTINGS}"
python api/manage.py check --deploy --fail-level WARNING --settings="${PROD_SETTINGS}"

echo "Checking for silenced W-codes (should be empty)"
if grep -rn "SILENCED_SYSTEM_CHECKS" --include='*.py' api/ ; then
  echo "ERROR: blanket W-code silencing found — fix, don't silence" >&2
  exit 1
fi
```
**Complex — wrong** — violates: "Block the deploy on non-zero exit. Default --fail-level is ERROR"
```bash
# scripts/ci_security_gate.sh
set -euo pipefail

PROD_SETTINGS="${PROD_SETTINGS:-app.settings.prod}"

# Note the missing --fail-level: ERROR default lets WARNING-class checks pass.
python api/manage.py check --deploy --settings="${PROD_SETTINGS}"
echo "Security gate passed"
```
Why it fails: W008/W012/W016 and the other config checks report at WARNING severity, and the ERROR default ignores them, so a production DB deployed with `DEBUG=True` and `SESSION_COOKIE_SECURE=False` passes the gate. Fix: add `--fail-level WARNING` and make a non-zero exit abort the pipeline via `set -e`.

### §2 — Never blanket-add W-codes to SILENCED_SYSTEM_CHECKS
**Simple — right**
```python
# api/app/settings/prod.py
from pathlib import Path

from .base import *
import os

SECRET_KEY = os.environ["SECRET_KEY"]
DEBUG = False
ALLOWED_HOSTS = ["app.example.com"]
SECURE_SSL_REDIRECT = True
SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
```
**Simple — wrong** — violates: "Never blanket-add W-codes to SILENCED_SYSTEM_CHECKS"
```python
# api/app/settings/prod.py
from pathlib import Path

from .base import *
import os

SECRET_KEY = os.environ["SECRET_KEY"]

SILENCED_SYSTEM_CHECKS = ["security.W018", "security.W020", "security.W012", "security.W016"]
```
Why it fails: `SILENCED_SYSTEM_CHECKS` hides `DEBUG`/`ALLOWED_HOSTS`/cookie-secure violations, so `check --deploy` reports green while the site runs with `DEBUG=True` and non-Secure cookies. Fix: delete the silencing and set `DEBUG = False`, `ALLOWED_HOSTS`, `SESSION_COOKIE_SECURE = True`, `CSRF_COOKIE_SECURE = True`.

**Complex — right**
```python
# api/app/settings/__init__.py
def _load_secret(name):
    value = os.environ.get(name)
    if not value:
        raise ImproperlyConfigured(f"Missing required env var {name}")
    return value

# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403
from .shared_security import SECURE_HEADERS

DEBUG = False
SECRET_KEY = _load_secret("SECRET_KEY")
ALLOWED_HOSTS = ["app.example.com"]
SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
SECURE_SSL_REDIRECT = True
```
**Complex — wrong** — violates: "Never blanket-add W-codes to SILENCED_SYSTEM_CHECKS. Fix, don't silence"
```python
# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403

SECRET_KEY = os.environ.get("SECRET_KEY", "dev-only-fallback")
DEBUG = False

SILENCED_SYSTEM_CHECKS = [
    "security.W009",  # relies on dev-only fallback key
    "security.W020",
    "security.W012",
    "security.W016",
]
```
Why it fails: silencing W009 lets a deterministic fallback `SECRET_KEY` ship to production, and the cookie W-codes keep secure-cookie flags off; the warnings are the report, so hiding them removes the only signal. Fix: remove the silencer list, require `SECRET_KEY` from the environment, and set the four secure flags the codes point at.

### §3 — HSTS is one-way commitment: ship small value first
**Simple — right**
```python
# api/app/settings/prod.py
import os

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
SECURE_HSTS_SECONDS = 3600  # browser caches HSTS for this full window
SECURE_SSL_REDIRECT = True
```
**Simple — wrong** — violates: "HSTS is a one-way commitment: browsers cache it for the full SECURE_HSTS_SECONDS"
```python
# api/app/settings/prod.py
import os

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
SECURE_HSTS_SECONDS = 31536000  # one year, day one of rollout
```

Why it fails: once a browser caches `max-age=31536000` it refuses plain-HTTP connections to that host for a year even after you flip a mixed-content page or abandon HTTPS, and you cannot retract it client-side. Fix: start with `3600`, confirm the HTTPS posture for some days, then raise toward `31536000`.

**Complex — right**
```python
# api/app/settings/base.py
SECURE_HSTS_SECONDS = 0

# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
SECURE_SSL_REDIRECT = True
# Stage 1: small value so a bad rollout expires in an hour.
SECURE_HSTS_SECONDS = 3600
SECURE_HSTS_INCLUDE_SUBDOMAINS = os.environ.get("HSTS_INCLUDE_SUBDOMAINS", "") == "1"
```
**Complex — wrong** — violates: "Ship a small value first. Browsers cache it for the full SECURE_HSTS_SECONDS"
```python
# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
SECURE_SSL_REDIRECT = True
SECURE_HSTS_SECONDS = 31536000
SECURE_HSTS_INCLUDE_SUBDOMAINS = True  # subdomains assumed HTTPS-ready
```
Why it fails: a year-long `max-age` with subdomains included locks every sibling subdomain into forced HTTPS with no server-side revocation, so one non-HTTPS subdomain (a docs CDN, an asset host) becomes unreachable until the window lapses. Fix: stage the rollout — `3600` first, enable `INCLUDE_SUBDOMAINS` only once every subdomain is verified HTTPS-ready, then raise to the long value.

### §4 — SECURE_PROXY_SSL_HEADER only when proxy strips header
**Simple — right**
```python
# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
# Load balancer overwrites X-Forwarded-Proto from client traffic before Django sees it.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
USE_X_FORWARDED_HOST = False
```
**Simple — wrong** — violates: "Set SECURE_PROXY_SSL_HEADER ONLY when the proxy unconditionally strips that header from inbound clients"
```python
# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
# Client could set X-Forwarded-Proto directly; turning on the proxy header
# then makes request.is_secure() attacker-controlled.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
```
Why it fails: when the proxy forwards client-supplied `X-Forwarded-Proto` instead of overwriting it, an attacker who sends `X-Forwarded-Proto: https` makes `request.is_secure()` return True, so TLS-only redirects and cookie logic can operate over a plaintext channel. Fix: only set the header when the proxy unconditionally strips/overwrites it from inbound clients, and keep `USE_X_FORWARDED_HOST` off unless a trusted proxy overwrites the Host header.

**Complex — right**
```python
# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
SECURE_SSL_REDIRECT = True
# nginx config strips any inbound X-Forwarded-Proto and replaces it from
# the terminating TLS connection, so trusting it here is safe.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
USE_X_FORWARDED_HOST = False
```
**Complex — wrong** — violates: "If the header can pass through from a client, request.is_secure() becomes attacker-controlled"
```python
# api/app/settings/prod.py
import os
from pathlib import Path

from .base import *  # noqa: F403

DEBUG = False
SECRET_KEY = os.environ["SECRET_KEY"]
ALLOWED_HOSTS = ["app.example.com"]
SECURE_SSL_REDIRECT = True
# No upstream guarantee that X-Forwarded-Proto is rewritten; client value survives.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
USE_X_FORWARDED_HOST = True  # host also taken from forwarders
```
Why it fails: both trusted-header flags are enabled without a proxy that overwrites them, so a client can spoof `X-Forwarded-Proto: https` to bypass the SSL redirect and `X-Forwarded-Host` to re-open host-header poisoning, while URL building reads attacker-chosen hosts via `HTTP_HOST`/`HTTP_X_FORWARDED_HOST`. Fix: only enable each setting behind a proxy that strips/overwrites the corresponding header, and use `request.build_absolute_uri()` so URLs come from the validated host.

### §5 — Old CSP_* settings ignored after django-csp 4.x upgrade
**Simple — right**
```python  # django-csp 4.x+
# api/app/settings/base.py
CONTENT_SECURITY_POLICY = {
    "DIRECTIVES": {
        "default-src": ["'self'"],
        "script-src": ["'self'"],
        "style-src": ["'self'"],
        "img-src": ["'self'", "data:"],
    }
}
```
**Simple — wrong** — violates: "The old per-directive CSP_* settings are gone and moved into the two dict settings"
```python  # django-csp 4.x+
# api/app/settings/base.py
CSP_DEFAULT_SRC = ("'self'",)
CSP_SCRIPT_SRC = ("'self'",)
CSP_STYLE_SRC = ("'self'", "https://cdn.example.com")
CSP_IMG_SRC = ("'self'", "data:")
```
Why it fails: django-csp 4.x ignores the legacy `CSP_*` keys with no error, so CSP silently stops being emitted and the app loads without a Content-Security-Policy header, while the deploy still reports configured. Fix: migrate each directive into `CONTENT_SECURITY_POLICY["DIRECTIVES"]` (and reuse the policy-name dict when needed), then grep for leftover `^CSP_[A-Z]` settings and remove them.

**Complex — right**
```python  # django-csp 4.x+
# api/app/settings/base.py
CONTENT_SECURITY_POLICY = {
    "DIRECTIVES": {
        "default-src": ["'self'"],
        "script-src": ["'self'"],
        "frame-ancestors": ["'self'"],
        "upgrade-insecure-requests": [],
    }
}
CSRF_TRUSTED_ORIGINS = ["https://app.example.com"]

# api/app/settings/prod.py
from .base import *  # noqa: F403

# Report-only is off: the empty dict emits no Content-Security-Policy-Report-Only
# header, so the enforced policy above is what browsers apply.
CONTENT_SECURITY_POLICY_REPORT_ONLY = {}
```
**Complex — wrong** — violates: "Upgrading to 4.x while keeping old CSP_* settings silently disables CSP"
```python  # django-csp 4.x+
# api/app/settings/base.py
CSP_DEFAULT_SRC = ("'self'",)
CSP_SCRIPT_SRC = ("'self'",)
CSP_FRAME_ANCESTORS = ("'self'",)
CSP_UPGRADE_INSECURE_REQUESTS = True

# api/app/settings/prod.py
from .base import *  # noqa: F403

CONTENT_SECURITY_POLICY = {
    "DIRECTIVES": {
        "default-src": ["'self'"],
        "script-src": ["'self'"],
    }
}
```
Why it fails: the `CSP_*` keys in `base.py` are ignored by 4.x, and the partial `CONTENT_SECURITY_POLICY` in `prod.py` drops the frame-ancestors and upgrade directives, silently weakening clickjacking and insecurely-mixed resources. Fix: consolidate every directive into the dict setting in one file, delete all leftover `^CSP_[A-Z]` keys, and add a detection grep that fails CI on any remaining legacy setting.
