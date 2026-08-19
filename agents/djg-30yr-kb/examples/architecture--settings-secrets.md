# djg-30yr examples — architecture.md § Settings & secrets
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Settings are a package: base.py, production.py, development.py, test.py
**Simple — right**
```python  # settings/production.py
from .base import *

DEBUG = False
ALLOWED_HOSTS = env.list("ALLOWED_HOSTS")
SECURE_SSL_REDIRECT = True
```

**Simple — wrong** — violates: "each starting with `from .base import *` and overriding only deltas"
```python  # settings/production.py
import os

DEBUG = False
INSTALLED_APPS = ["django.contrib.admin", "django.contrib.auth", "app.core"]
DATABASES = {"default": {"ENGINE": "django.db.backends.postgresql"}}
```
Why it fails: production redefines the whole config instead of importing base, so any app added to `base.INSTALLED_APPS` silently vanishes in production and the two files drift. Fix: start with `from .base import *` and override only the deltas.

**Complex — right**
```python  # settings/base.py
import environ

env = environ.Env()

BASE_DIR = __import__("pathlib").Path(__file__).resolve().parent.parent

INSTALLED_APPS = [
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "orders",
    "billing",
]

MIDDLEWARE = ["django.middleware.security.SecurityMiddleware"]

DATABASES = {"default": env.db("DATABASE_URL")}
```
```python  # settings/development.py
from .base import *

DEBUG = True
INSTALLED_APPS += ["debug_toolbar"]
MIDDLEWARE = ["debug_toolbar.middleware.DebugToolbarMiddleware", *MIDDLEWARE]
INTERNAL_IPS = ["127.0.0.1"]
```

**Complex — wrong**
```python  # settings/development.py
import environ

env = environ.Env()

DEBUG = True
INSTALLED_APPS = [
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "orders",
    "debug_toolbar",
]
MIDDLEWARE = ["debug_toolbar.middleware.DebugToolbarMiddleware"]
DATABASES = {"default": env.db("DATABASE_URL")}
```
Why it fails: development re-lists apps and middleware from scratch, dropping `billing` and the `SecurityMiddleware` — the dev environment no longer mirrors base, so bugs that depend on that app or middleware never reproduce locally. Fix: `from .base import *` then append/prepend only what dev adds.

### §2 — All environment-varying values come from process environment via django-environ
**Simple — right**
```python  # settings/base.py
import environ

env = environ.Env()

DEBUG = env.bool("DEBUG", default=False)
DATABASES = {"default": env.db("DATABASE_URL")}
CACHES = {"default": env.cache("CACHE_URL", default="locmemcache://")}
```

**Simple — wrong** — violates: "come from the process environment (12-factor) ... never hardcoded per-file forks"
```python  # settings/base.py
DEBUG = True
DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "HOST": "db.internal.example.com",
        "PASSWORD": "s3cr3t-prod-pw",
    }
}
```
Why it fails: the database host and password are hardcoded in a committed file, so the same file cannot serve staging/prod without editing code, and the credential is now in VCS history. Fix: read them via `env.db("DATABASE_URL")`.

**Complex — right**
```python  # settings/base.py
import environ

env = environ.Env()

SECRET_KEY = env("SECRET_KEY")
ALLOWED_HOSTS = env.list("ALLOWED_HOSTS", default=[])
DATABASES = {"default": env.db("DATABASE_URL")}
CACHES = {"default": env.cache("REDIS_URL")}
EMAIL_BACKEND = env(
    "EMAIL_BACKEND",
    default="django.core.mail.backends.smtp.EmailBackend",
)
STRIPE_API_KEY = env("STRIPE_API_KEY")
```

**Complex — wrong**
```python  # settings/base.py
import environ

env = environ.Env()

SECRET_KEY = env("SECRET_KEY")
DATABASES = {"default": env.db("DATABASE_URL")}


def get_stripe_key():
    import socket
    if socket.gethostname().startswith("prod-"):
        return "sk_live_9aZ2hardcodedliteral"
    return "sk_test_localdefault"


STRIPE_API_KEY = get_stripe_key()
```
Why it fails: the API key is chosen by inspecting the hostname and returning a hardcoded literal instead of reading the environment — a per-file fork that bakes a live secret into VCS and breaks on any host not named `prod-*`. Fix: `STRIPE_API_KEY = env("STRIPE_API_KEY")` and set the value in each environment.

### §3 — Secrets NEVER in VCS; production secret resolution through secret manager; missing = fail at boot
**Simple — right**
```python  # settings/base.py
import environ

env = environ.Env()

SECRET_KEY = env("SECRET_KEY")
```

**Simple — wrong** — violates: "a missing production secret must fail at boot, not fall back silently"
```python  # settings/production.py
from .base import *

SECRET_KEY = env("SECRET_KEY", default="django-insecure-fallback-key")
```
Why it fails: the `default` makes a missing `SECRET_KEY` boot successfully with a known-weak key, so a misconfigured deploy runs with a guessable signing key instead of crashing. Fix: drop the default so `env("SECRET_KEY")` raises `ImproperlyConfigured` at boot.

**Complex — right**
```python  # settings/production.py
import boto3
import environ
from botocore.exceptions import ClientError
from django.core.exceptions import ImproperlyConfigured

from .base import *

env = environ.Env()


def resolve_secret(name):
    client = boto3.client("secretsmanager")
    try:
        return client.get_secret_value(SecretId=name)["SecretString"]
    except ClientError as exc:
        raise ImproperlyConfigured(f"missing production secret: {name}") from exc


SECRET_KEY = resolve_secret("app/prod/SECRET_KEY")
STRIPE_API_KEY = resolve_secret("app/prod/STRIPE_API_KEY")
```
```python  # settings/development.py
from .base import *

SECRET_KEY = env("SECRET_KEY", default="dev-only-not-secret")
```

**Complex — wrong**
```python  # settings/production.py
import boto3
import environ

from .base import *

env = environ.Env()


def resolve_secret(name, fallback_env):
    try:
        client = boto3.client("secretsmanager")
        return client.get_secret_value(SecretId=name)["SecretString"]
    except Exception:
        return env(fallback_env, default="")


SECRET_KEY = resolve_secret("app/prod/SECRET_KEY", "SECRET_KEY")
STRIPE_API_KEY = resolve_secret("app/prod/STRIPE_API_KEY", "STRIPE_API_KEY")
```
Why it fails: the bare `except Exception` swallows a secret-manager outage or a typo'd `SecretId` and falls back to an env var defaulting to `""`, so production boots with an empty `SECRET_KEY` and no signal that resolution failed — the env-var fallback is for local dev only. Fix: in production let a missing secret raise `ImproperlyConfigured` at boot; reserve the env-var fallback for the development settings file.

### §4 — CI must run python manage.py check --deploy — catches DEBUG=True, missing HSTS, weak SECRET_KEY
**Simple — right**
```bash
python manage.py check --deploy --settings=app.settings.production --fail-level=WARNING
```

**Simple — wrong** — violates: "CI must run `python manage.py check --deploy --settings=<prod settings>`"
```bash
python manage.py check --settings=app.settings.production
```
Why it fails: plain `check` runs system checks but omits the `--deploy` tag, so the `security.*` warnings (`DEBUG=True`, missing `SECURE_HSTS_SECONDS`, weak `SECRET_KEY`, empty `ALLOWED_HOSTS`) are never evaluated and an insecure deploy passes CI. Fix: add `--deploy` (and `--fail-level=WARNING` so warnings break the build).

**Complex — right**
```python  # settings/production.py
from .base import *

DEBUG = False
SECURE_HSTS_SECONDS = 31536000
SECURE_HSTS_INCLUDE_SUBDOMAINS = True
SECURE_SSL_REDIRECT = True
SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
ALLOWED_HOSTS = env.list("ALLOWED_HOSTS")
```
```bash
# ci step: fail the pipeline on any deploy-security warning
python manage.py check --deploy --settings=app.settings.production --fail-level=WARNING
```

**Complex — wrong**
```python  # settings/production.py
from .base import *

DEBUG = False
ALLOWED_HOSTS = env.list("ALLOWED_HOSTS")
```
```bash
# ci step
python manage.py check --settings=app.settings.production || true
```
Why it fails: the settings omit HSTS and secure-cookie flags, and the CI step both drops `--deploy` and appends `|| true`, so the command's exit code is discarded — the security regression ships silently. Fix: run `check --deploy` without `|| true`, at `--fail-level=WARNING`, and add the missing `SECURE_*`/`*_COOKIE_SECURE` settings.

### §5 — Never branch on if settings.DEBUG for behavioral logic; read settings lazily
**Simple — right**
```python  # billing/services.py
from django.conf import settings


def charge_customer(customer_id, amount_cents):
    gateway = settings.PAYMENT_GATEWAY
    return gateway.charge(customer_id, amount_cents)
```

**Simple — wrong** — violates: "Never branch on `if settings.DEBUG` for behavioral logic"
```python  # billing/services.py
from django.conf import settings


def charge_customer(customer_id, amount_cents):
    if settings.DEBUG:
        return {"status": "faked", "amount": amount_cents}
    return settings.PAYMENT_GATEWAY.charge(customer_id, amount_cents)
```
Why it fails: `DEBUG` is a template/error-reporting flag, not a feature switch; branching business behavior on it means the charge path is never exercised whenever `DEBUG=True`, and a staging box left on `DEBUG=True` silently stops charging. Fix: gate behavior on a dedicated setting (`PAYMENT_GATEWAY` / `FEATURE_FAKE_CHARGES`), not `DEBUG`.

**Complex — right**
```python  # notifications/services.py
from django.conf import settings


def get_webhook_timeout():
    return settings.WEBHOOK_TIMEOUT_SECONDS


def send_webhook(url, payload):
    import requests
    return requests.post(url, json=payload, timeout=get_webhook_timeout())
```
```python  # notifications/tests/test_services.py
from django.test import override_settings

from notifications.services import get_webhook_timeout


@override_settings(WEBHOOK_TIMEOUT_SECONDS=1)
def test_timeout_is_read_lazily():
    assert get_webhook_timeout() == 1
```

**Complex — wrong**
```python  # notifications/services.py
from django.conf import settings

WEBHOOK_TIMEOUT = settings.WEBHOOK_TIMEOUT_SECONDS


def send_webhook(url, payload):
    import requests
    return requests.post(url, json=payload, timeout=WEBHOOK_TIMEOUT)
```
```python  # notifications/tests/test_services.py
from django.test import override_settings

from notifications import services


@override_settings(WEBHOOK_TIMEOUT_SECONDS=1)
def test_timeout_can_be_overridden():
    assert services.WEBHOOK_TIMEOUT == 1
```
Why it fails: `WEBHOOK_TIMEOUT` snapshots the setting into a module-level constant at import time, so `override_settings` mutates `settings` but never re-runs the assignment — the test asserts `5 == 1` and fails, and the production code can never be reconfigured without a reimport. Fix: read `settings.WEBHOOK_TIMEOUT_SECONDS` at call time (via a helper), not into a module constant.

### §6 — Test settings must pin fast hashers, in-memory email backend, committed file
**Simple — right**
```python  # settings/test.py
from .base import *

PASSWORD_HASHERS = ["django.contrib.auth.hashers.MD5PasswordHasher"]
EMAIL_BACKEND = "django.core.mail.backends.locmem.EmailBackend"
```

**Simple — wrong** — violates: "must pin fast hashers (`MD5PasswordHasher`), in-memory email backend"
```python  # settings/test.py
from .base import *

EMAIL_BACKEND = "django.core.mail.backends.smtp.EmailBackend"
```
Why it fails: without an overridden `PASSWORD_HASHERS` the suite runs the default PBKDF2 hasher on every `create_user`, and the SMTP backend means tests either hit a real mail server or raise connection errors instead of collecting mail in `mail.outbox`. Fix: pin `MD5PasswordHasher` and the `locmem` email backend in test settings.

**Complex — right**
```python  # settings/test.py
from .base import *

PASSWORD_HASHERS = ["django.contrib.auth.hashers.MD5PasswordHasher"]
EMAIL_BACKEND = "django.core.mail.backends.locmem.EmailBackend"
CELERY_TASK_ALWAYS_EAGER = True
DATABASES = {"default": env.db("TEST_DATABASE_URL", default="sqlite://:memory:")}


class DummyPaymentGateway:
    def charge(self, customer_id, amount_cents):
        return {"status": "ok", "id": "test_charge"}


PAYMENT_GATEWAY = DummyPaymentGateway()
```
```python  # committed alongside the package
# settings/__init__.py, settings/base.py, settings/production.py,
# settings/development.py, settings/test.py all tracked in VCS
```

**Complex — wrong**
```python  # conftest.py (test.py deliberately left out of VCS / gitignored)
import os

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "app.settings.base")


def pytest_configure():
    from django.conf import settings
    settings.EMAIL_BACKEND = "django.core.mail.backends.locmem.EmailBackend"
```
Why it fails: mutating `settings` from `pytest_configure` bypasses the settings package, leaves `PASSWORD_HASHERS` and the payment gateway on their real base values (slow hashing, live gateway calls), and because there is no committed `settings/test.py`, CI and every developer get different, unreproducible test config. Fix: commit a `settings/test.py` that inherits base and pins hashers, the locmem email backend, and dummy external clients.
