# djg-30yr examples — security.md § CORS, clickjacking, admin & DEBUG

Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — NEVER combine CORS_ALLOW_ALL_ORIGINS=True with CORS_ALLOW_CREDENTIALS=True

**Simple — right**
```python
# Django 4.2+
CORS_ALLOW_CREDENTIALS = True
CORS_ALLOWED_ORIGINS = [
    "https://app.example.com",
    "https://app.example.org",
]
```
**Simple — wrong** — violates: "NEVER combine CORS_ALLOW_ALL_ORIGINS=True with CORS_ALLOW_CREDENTIALS=True"
```python
CORS_ALLOW_CREDENTIALS = True
CORS_ALLOW_ALL_ORIGINS = True
```
Why it fails: with `CORS_ALLOW_ALL_ORIGINS = True` and `CORS_ALLOW_CREDENTIALS = True`, django-cors-headers reflects whatever `Origin` the browser sent instead of failing closed, so the `Allow-Credentials` header is honored for any origin regardless of the explicit-list gate. Fix: enumerate the exact origins in `CORS_ALLOWED_ORIGINS` and drop the wildcard.

**Complex — right**
```python
# conftest/admin settings
CORS_ORIGIN_ALLOW_ALL = False
CORS_ALLOWED_ORIGINS = [
    "https://front.example.com",
    "https://admin.example.com",
]
CORS_ALLOWED_ORIGIN_REGEXES = [
    (r"^https://(?:[a-z0-9-]+)\.dashboard\.example\.com$"),
]
CORS_ALLOW_CREDENTIALS = True
CORS_ALLOW_PRIVATE_NETWORK = False
MIDDLEWARE = [
    "corsheaders.middleware.CorsMiddleware",
    "django.middleware.common.CommonMiddleware",
] + MIDDLEWARE
```
**Complex — wrong** — violates: "NEVER combine CORS_ALLOW_ALL_ORIGINS=True with CORS_ALLOW_CREDENTIALS=True"
```python
CORS_ALLOW_ALL_ORIGINS = True
CORS_ALLOW_CREDENTIALS = True
CORS_ALLOWED_ORIGIN_REGEXES = [r"https://.*\.example\.com"]
```
Why it fails: the wildcard plus credentials echoes any `Origin`, and the unanchored regex also matches sibling domains an attacker controls; both paths ship the session cookie cross-origin. Fix: pin `CORS_ALLOWED_ORIGINS` to explicit origins and keep regexes anchored and dot-escaped so only intended subdomains match.

### §2 — Clickjacking: XFrameOptionsMiddleware must be in MIDDLEWARE; X_FRAME_OPTIONS='DENY'

**Simple — right**
```python
X_FRAME_OPTIONS = "DENY"
MIDDLEWARE = [
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
    "django.middleware.common.CommonMiddleware",
]
```
**Simple — wrong** — violates: "X_FRAME_OPTIONS = 'DENY' (the default)" and middleware absence
```python
X_FRAME_OPTIONS = "SAMEORIGIN"
```
Why it fails: the framing policy is weakened globally to satisfy one embed, and if `XFrameOptionsMiddleware` is absent from `MIDDLEWARE` the header is never emitted at all, leaving every page frameable. Fix: keep `XFrameOptionsMiddleware` in `MIDDLEWARE` with the `DENY` default and carve out the few views via decorators.

**Complex — right**
```python
from django.http import HttpResponse
from django.views.decorators.clickjacking import xframe_options_exempt
from django.views import View


@xframe_options_exempt
class LeadFormEmbed(View):
    def get(self, request):
        return HttpResponse("<form>...")

# settings.py
X_FRAME_OPTIONS = "DENY"
MIDDLEWARE = [
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
] + MIDDLEWARE
```
**Complex — wrong** — violates: "never globally weaken to 'SAMEORIGIN' to satisfy one embed"
```python
# report.js on the partner portal must frame the chart page
X_FRAME_OPTIONS = "SAMEORIGIN"
```
Why it fails: dropping the whole site to `SAMEORIGIN` only blocks cross-site frames while allowing same-site clickjacking, and it ships as a global setting instead of a per-view exemption. Fix: leave `DENY` global and decorate the single embeddable view with `@xframe_options_exempt` or `@xframe_options_sameorigin`.

### §3 — Django admin hardening: network IP allowlist, MFA via django-otp, login rate-limiting via django-axes

**Simple — right**
```python
# middleware.py
class AdminIPAllowlistMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.path.startswith("/backoffice/") and request.META.get("REMOTE_ADDR") not in ADMIN_NETWORKS:
            return HttpResponseForbidden("blocked")
        return self.get_response(request)
```
**Simple — wrong** — violates: "Relocating the admin URL off '/admin/' is obfuscation, not security"
```python
# settings.py
urlpatterns = [path("sEcReT-uRl/", admin.site.urls)]
```
Why it fails: changing the admin prefix hides the login endpoint from cursory scans but adds no authentication barrier; the superuser login still has no built-in rate limiting and remains reachable. Fix: keep the admin reachable but layer network allowlisting, MFA, and rate limiting on top.

**Complex — right**
```python
# settings.py
SESSION_COOKIE_AGE = 1800  # short admin sessions
INSTALLED_APPS = [
    "django.contrib.admin",
    "django_otp",
    "django_otp.plugins.otp_totp",
    "axes",
] + INSTALLED_APPS
AUTHENTICATION_BACKENDS = [
    "axes.backends.AxesBackend",
    "django.contrib.auth.backends.ModelBackend",
]
AXES_FAILURE_LIMIT = 5
OTP_ADMIN_LOGIN = True
```
**Complex — wrong** — violates: "Django's admin login has NO built-in rate limiting"
```python
# settings.py — no django-axes, no django-otp, no IP gate
SESSION_COOKIE_AGE = 86400
INSTALLED_APPS = ["django.contrib.admin"] + INSTALLED_APPS
```
Why it fails: the admin login endpoint accepts unlimited credential guesses with a day-long session cookie and no second factor, so a brute-force or credential-stuffing run is bounded only by the password itself. Fix: enable `django-axes` for lockout, `django-otp`/two-factor for a second factor, an IP allowlist, and a shorter admin `SESSION_COOKIE_AGE`.

### §4 — API schema/docs in production MUST NOT be publicly reachable; drf-spectacular SERVE_PERMISSIONS default AllowAny

**Simple — right**
```python
SPECTACULAR_SETTINGS = {
    "SERVE_PERMISSIONS": ["rest_framework.permissions.IsAdminUser"],
    "SERVE_PUBLIC": False,
}
```
**Simple — wrong** — violates: "SERVE_PERMISSIONS defaults to AllowAny"
```python
SPECTACULAR_SETTINGS = {}
```
Why it fails: with no override, `SERVE_PERMISSIONS` resolves to `AllowAny`, so `/api/schema/` and the Swagger/ReDoc UIs serve route and field documentation to unauthenticated visitors. Fix: set `SERVE_PERMISSIONS` to `IsAdminUser` (or your authenticated admin class) and `SERVE_PUBLIC = False`.

**Complex — right**
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_RENDERER_CLASSES": ["rest_framework.renderers.JSONRenderer"],
}
SPECTACULAR_SETTINGS = {
    "SERVE_PERMISSIONS": ["rest_framework.permissions.IsAdminUser"],
    "SERVE_PUBLIC": False,
}
```
**Complex — wrong** — violates: "Disable BrowsableAPIRenderer in production"
```python
# settings.py
REST_FRAMEWORK = {
    "DEFAULT_RENDERER_CLASSES": [
        "rest_framework.renderers.BrowsableAPIRenderer",
        "rest_framework.renderers.JSONRenderer",
    ],
}
SPECTACULAR_SETTINGS = {"SERVE_PUBLIC": True}
```
Why it fails: the browsable API renderer exposes the interactive forms and available endpoints, and `SERVE_PUBLIC: True` makes the OpenAPI docs reachable without auth, handing an attacker a complete endpoint map. Fix: keep only `JSONRenderer` in production and gate the schema with `SERVE_PERMISSIONS` instead of leaving it public.

### §5 — DEBUG=False in every deployed environment; custom 404/500/403/400 templates must exist

**Simple — right**
```python
# settings_prod.py
DEBUG = False
ALLOWED_HOSTS = ["app.example.com"]
```
**Simple — wrong** — violates: "DEBUG=True ... exposes local variables, the full settings dump"
```python
DEBUG = True
```
Why it fails: an unhandled exception in production renders the technical 500 page, which dumps `settings`, `request.META` (including cookies and host headers), loaded template config, installed apps, and file paths to any visitor. Fix: ship `DEBUG = False` and `ALLOWED_HOSTS` locked down in every deployed environment.

**Complex — right**
```python
# settings.py
DEBUG = False
ALLOWED_HOSTS = ["app.example.com"]

# templates/ with fallback error pages
# 404.html, 500.html, 403.html, 400.html
```
**Complex — wrong** — violates: "Custom 404.html / 500.html templates must exist so error pages never fall back to a debug-style response"
```python
# settings.py
DEBUG = True
ALLOWED_HOSTS = ["*"]
```
Why it fails: with `DEBUG = True` and no custom error templates, a 404 triggers the django-debug technical page showing settings, querystring, and a traceback to the anonymous visitor, and `ALLOWED_HOSTS = ["*"]` widens the heads-up display to any host. Fix: set `DEBUG = False`, pin `ALLOWED_HOSTS`, and add `404.html`/`500.html`/`403.html`/`400.html` so failures render a controlled page.

### §6 — Exception handler MUST NOT put str(exc) or tracebacks into response body for uncaught/500 errors

**Simple — right**
```python
import logging

from rest_framework.views import exception_handler

logger = logging.getLogger(__name__)


def guarded_exception_handler(exc, context):
    response = exception_handler(exc, context)
    if response is None:
        logger.exception("unhandled error", exc_info=exc)
        from rest_framework.response import Response
        from rest_framework import status
        return Response({"detail": "internal error"}, status=status.HTTP_500_INTERNAL_SERVER_ERROR)
    return response
```
**Simple — wrong** — violates: "MUST NOT put str(exc), tracebacks, or DB error messages into the response body"
```python
from rest_framework.views import exception_handler


def leaky_handler(exc, context):
    from rest_framework.response import Response
    from rest_framework import status
    return Response({"detail": str(exc)}, status=status.HTTP_500_INTERNAL_SERVER_ERROR)
```
Why it fails: the uncaught exception's `str()` echoes the DB error (table name, query, constraint) back in the HTTP body, giving any caller schema and data-layout knowledge. Fix: return a generic message and log the full traceback server-side.

**Complex — right**
```python
import logging

from rest_framework.views import exception_handler
from rest_framework.response import Response
from rest_framework import status

logger = logging.getLogger(__name__)


def selective_handler(exc, context):
    response = exception_handler(exc, context)
    if response is not None:
        return response
    logger.error("unhandled exception", exc_info=True, extra={"path": context["request"].path})
    return Response({"detail": "internal server error"}, status=status.HTTP_500_INTERNAL_SERVER_ERROR)
```
**Complex — wrong** — violates: "MUST NOT put ... tracebacks ... into the response body"
```python
import traceback

from rest_framework.views import exception_handler
from rest_framework.response import Response
from rest_framework import status


def raw_handler(exc, context):
    tb = traceback.format_exc()
    from api.celery import app  # noqa
    return Response({"traceback": tb, "detail": str(exc)}, status=status.HTTP_500_INTERNAL_SERVER_ERROR)
```
Why it fails: rendering `traceback.format_exc()` and `str(exc)` into the body leaks module names, file paths, and the failing query to the caller, and the error detail never reaches the logs for diagnosis. Fix: send the stack trace to the application logger (or the error-reporting backend) and return a stable generic body.
