# djg-30yr examples — security.md § Cookies
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Production cookie baseline: SESSION_COOKIE_SECURE=True, CSRF_COOKIE_SECURE=True
**Simple — right**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False
ALLOWED_HOSTS = ["app.example.com"]

SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
```
**Simple — wrong** — violates: "SESSION_COOKIE_SECURE=True, CSRF_COOKIE_SECURE=True (both default False)"
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

# Secure flags never set: both default to False on Django 4.2+
# SESSION_COOKIE_SECURE = True
# CSRF_COOKIE_SECURE = True
```
Why it fails: Django defaults both flags to False, so the session and CSRF cookies are transmitted over any channel, including plain HTTP, and can be steered out of an HTTPS session. Fix: set both `SESSION_COOKIE_SECURE` and `CSRF_COOKIE_SECURE` to `True` for every non-local deployment.

**Complex — right**
```python
import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent

def _flag(name: str, default: bool = False) -> bool:
    return os.environ.get(name, "1" if default else "0") == "1"

DEBUG = _flag("DJANGO_DEBUG")
SESSION_COOKIE_SECURE = not DEBUG
CSRF_COOKIE_SECURE = not DEBUG

MODULE = os.environ.get("DJANGO_MODULE", "common")
DATABASES = {"default": {"ENGINE": "django.db.backends.postgresql", "NAME": os.environ["PGDATABASE"]}}
```
**Complex — wrong**
```python
import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
DEBUG = os.environ.get("DJANGO_DEBUG", "True") == "True"

# HTTPS is enforced by the load balancer, so the app does not set Secure.
MIGRATION_MODULES = {}
REST_FRAMEWORK = {"DEFAULT_AUTHENTICATION_CLASSES": ["rest_framework.authentication.SessionAuthentication"]}
DATABASES = {"default": {"ENGINE": "django.db.backends.postgresql", "NAME": os.environ["PGDATABASE"]}}
```
Why it fails: TLS termination at a reverse proxy does not mark cookies Secure; the value still rides in a cleartext Set-Cookie header that an off-path attacker can force across the plaintext HTTP listener or replay. Fix: derive both flags from `not DEBUG` (or a per-env setting) so `Secure=True` is guaranteed on every production configuration.

### §2 — SESSION_COOKIE_SAMESITE and CSRF_COOKIE_SAMESITE default Lax
**Simple — right**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
SESSION_COOKIE_SAMESITE = "Lax"
CSRF_COOKIE_SAMESITE = "Lax"
```
**Simple — wrong** — violates: "set to None ONLY with Secure=True and a genuine cross-site need"
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_COOKIE_SECURE = True
SESSION_COOKIE_SAMESITE = None

# Cross-site form flow, so CSRF cookie is also None.
CSRF_COOKIE_SAMESITE = None
```
Why it fails: the session cookie is already `Secure=True`, so it would not be rejected; the operative defect is that `None` is set without a demonstrated genuine cross-site need, and the CSRF cookie is relaxed to `None` without `Secure=True`, so modern browsers discard that cookie entirely and the cross-site flow silently fails. Fix: keep `Lax`/`Strict` by default and set `None` only in a documented cross-site integration while both cookies are marked `Secure=True`.

**Complex — right**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_COOKIE_SECURE = True
SESSION_COOKIE_SAMESITE = "Strict"
CSRF_COOKIE_SECURE = True
CSRF_COOKIE_SAMESITE = "Strict"

# Payment postback posts from pay.example.com to /payments/callback.
CSRF_TRUSTED_ORIGINS = ["https://app.example.com", "https://pay.example.com"]
```
**Complex — wrong**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_COOKIE_SECURE = True
# Needed because the payment postback arrives cross-site.
CSRF_COOKIE_SAMESITE = None
CSRF_TRUSTED_ORIGINS = ["https://pay.example.com"]
```
Why it fails: `CSRF_COOKIE_SECURE` is left at its default `False`, and browsers discard a `SameSite=None` cookie that lacks `Secure=True`, so the CSRF cookie never reaches the client at all and the cross-site payment flow silently breaks. Relaxing the SameSite value globally also widens the attack surface of the CSRF token. Fix: keep `Strict`/`Lax` by default and, where a genuine cross-site need exists, set both `CSRF_COOKIE_SAMESITE = None` and `CSRF_COOKIE_SECURE = True` while handling the callback with a scoped, token-validated path.

### §3 — Restrict SESSION_COOKIE_DOMAIN/CSRF_COOKIE_DOMAIN
**Simple — right**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_COOKIE_DOMAIN = "app.example.com"
CSRF_COOKIE_DOMAIN = "app.example.com"
```
**Simple — wrong** — violates: "Restrict SESSION_COOKIE_DOMAIN / CSRF_COOKIE_DOMAIN to avoid sharing cookies with untrusted sibling subdomains"
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

# Broad parent-domain scope so the session works on every subdomain.
SESSION_COOKIE_DOMAIN = ".example.com"
CSRF_COOKIE_DOMAIN = ".example.com"
```
Why it fails: a parent-level domain scope ships the session and CSRF cookies to every sibling subdomain, including untrusted ones an attacker can host, letting them read or replay the session. Fix: scope both cookies to the exact trusted host (`app.example.com`) instead of a wildcard parent.

**Complex — right**
```python
import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

DOMAIN = "app.example.com"
SESSION_COOKIE_DOMAIN = DOMAIN
CSRF_COOKIE_DOMAIN = DOMAIN
ALLOWED_HOSTS = ["app.example.com"]
CSRF_TRUSTED_ORIGINS = ["https://app.example.com"]
```
**Complex — wrong**
```python
import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

# Employee wiki and the anonymous avatar site share the registrable domain.
SESSION_COOKIE_DOMAIN = ".example.com"
CSRF_COOKIE_DOMAIN = ".example.com"
ALLOWED_HOSTS = ["app.example.com", "wiki.example.com", "static.example.com"]
```
Why it fails: the session cookie ends up readable by `wiki.example.com` and `static.example.com`, sibling hosts that may not enforce the same controls, turning any XSS there into a full session compromise. Fix: pin both cookies to `app.example.com` and rely on the per-host scoping rather than a parent-domain cookie.

### §4 — Do NOT use SESSION_ENGINE='signed_cookies'
**Simple — right**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_ENGINE = "django.contrib.sessions.backends.db"
SESSION_COOKIE_SECURE = True
```
**Simple — wrong** — violates: "Do NOT use SESSION_ENGINE = 'django.contrib.sessions.backends.signed_cookies'"
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_ENGINE = "django.contrib.sessions.backends.signed_cookies"
```
Why it fails: the `signed_cookies` backend stores the full session payload client-side as a signed-but-unencrypted cookie, so sensitive session data is readable by anyone who captures the cookie, and logout cannot revoke it server-side. Fix: switch to the `db` or `cached_db` backend so the payload stays server-side and is revocable.

**Complex — right**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

SESSION_ENGINE = "django.contrib.sessions.backends.cached_db"
SESSION_CACHE_ALIAS = "default"
SESSION_COOKIE_HTTPONLY = True
SESSION_COOKIE_SECURE = True
SESSION_COOKIE_SAMESITE = "Lax"

CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        "LOCATION": "redis://127.0.0.1:6379/1",
    }
}
```
**Complex — wrong**
```python
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-insecure"
DEBUG = False

# Stateless sessions keep the DB load flat on the broker panel.
SESSION_ENGINE = "django.contrib.sessions.backends.signed_cookies"
SESSION_COOKIE_SECURE = True
```
Why it fails: the session is serialized into the cookie itself, so an intercepted or leaked cookie reveals a readable transcript of stored data and cannot be invalidated on logout no matter how many DB reads it saves. Fix: use `db` or `cached_db` (tolerating the server-side read) so session data is not broadcast to the client and remains revocable.
