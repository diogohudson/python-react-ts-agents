# djg-30yr examples — security.md § CSRF
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — CsrfViewMiddleware MUST be present in MIDDLEWARE
**Simple — right**

```python
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
]
```

**Simple — wrong** — violates: "CsrfViewMiddleware MUST be present in MIDDLEWARE"

```python
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
]
```

Why it fails: without `CsrfViewMiddleware` the per-request CSRF protection for cookie/session-authenticated forms is absent, and `check --deploy` reports `security.W003`. Nothing validates the `csrftoken` on POST, so a cross-site attacker can forge valid-state mutations. Fix: restore `django.middleware.csrf.CsrfViewMiddleware` in MIDDLEWARE and run `manage.py check --deploy` to confirm W003 is gone.

**Complex — right**

```python
from django.http import HttpResponse
from django.views import View
from django.views.decorators.csrf import csrf_exempt
from django.views.decorators.http import require_http_methods

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
]


class StripeWebhookView(View):
    def post(self, request):
        return HttpResponse("ok")


# Bearer-token webhook: exempted for a documented reason, not the default.
csrf_exempt_webhook = csrf_exempt(StripeWebhookView.as_view())
```

**Complex — wrong** — violates: "@csrf_exempt is a hard red flag"

```python
from django.http import HttpResponse
from django.views import View
from django.views.decorators.csrf import csrf_exempt

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
]


@csrf_exempt
class AccountSettingsView(View):
    def post(self, request):
        return HttpResponse("ok")
```

Why it fails: `@csrf_exempt` on a session-cookie-authenticated form endpoint removes CSRF protection with no bearer-token or signed-webhook justification, leaving the cookie-authenticated POST open to cross-site request forgery. Fix: drop `@csrf_exempt` so `CsrfViewMiddleware` enforces the token; reserve the decorator only for endpoints authenticated out-of-band (bearer token, signed webhook) with a documented reason.

### §2 — CSRF_TRUSTED_ORIGINS: every value MUST include scheme
**Simple — right**

```python
CSRF_COOKIE_SECURE = True
CSRF_COOKIE_SAMESITE = "Lax"
CSRF_TRUSTED_ORIGINS = [
    "https://app.example.com",
    "https://*.example.com",
]
```

**Simple — wrong** — violates: "every value MUST include a scheme"

```python
CSRF_COOKIE_SECURE = True
CSRF_TRUSTED_ORIGINS = [
    "app.example.com",
    "sub.example.com",
]
```

Why it fails: Django 4.0+ rejects `CSRF_TRUSTED_ORIGINS` entries that lack a scheme — a bare origin is never matched, so cross-origin AJAX under host-header auth fails CSRF, and a misconfiguration like `CSRF_TRUSTED_ORIGINS = ['localhost']` matches nothing. Fix: write each entry as `https://...` (or `http://` for non-prod) with a wildcard only when you control the whole subdomain tree, `https://*.example.com`.

**Complex — right**

```python
from django.http import JsonResponse
from django.views.decorators.csrf import ensure_csrf_cookie
from django.views.decorators.http import require_POST

CSRF_COOKIE_SECURE = True
CSRF_COOKIE_SAMESITE = "Lax"
CSRF_TRUSTED_ORIGINS = [
    "https://app.example.com",
    "https://*.example.com",
]


@require_POST
@ensure_csrf_cookie
def save_profile(request):
    return JsonResponse({"status": "ok"})
```

**Complex — wrong** — violates: "SameSite='None' requires Secure"

```python
# SameSite=None permits cross-site cookie delivery; without a Secure flag the
# browser refuses to set the cookie at all.
CSRF_COOKIE_SAMESITE = "None"
CSRF_TRUSTED_ORIGINS = [
    "https://app.example.com",
]
```

Why it fails: `SameSite=None` always requires the cookie to be marked Secure; dropping `CSRF_COOKIE_SECURE = True` makes the browser reject the cookie entirely, so cross-site requests send no `csrftoken` and authentication/csrf breaks even though `CSRF_TRUSTED_ORIGINS` is correct. Fix: keep `CSRF_COOKIE_SAMESITE = "Lax"` (or `"Strict"`) unless a genuine cross-site need exists, and only pair `"None"` with `CSRF_COOKIE_SECURE = True` on an HTTPS deployment.

### §3 — SPA/AJAX: send token in X-CSRFToken header
**Simple — right**

```javascript
function getCookie(name) {
  let cookieValue = null;
  if (document.cookie && document.cookie !== '') {
    const cookies = document.cookie.split(';');
    for (let i = 0; i < cookies.length; i++) {
      const cookie = cookies[i].trim();
      if (cookie.startsWith(name + '=')) {
        cookieValue = decodeURIComponent(cookie.substring(name.length + 1));
        break;
      }
    }
  }
  return cookieValue;
}

async function saveProfile(payload) {
  const response = await fetch('/api/profile/', {
    method: 'POST',
    credentials: 'same-origin',
    mode: 'same-origin',
    headers: {
      'Content-Type': 'application/json',
      'X-CSRFToken': getCookie('csrftoken'),
    },
    body: JSON.stringify(payload),
  });
  return response;
}
```

**Simple — wrong** — violates: "send the token in the X-CSRFToken header"

```python
# Settings that force the browser to read the token from the DOM, not document.cookie.
CSRF_USE_SESSIONS = True
CSRF_COOKIE_HTTPONLY = True
```

```javascript
async function saveProfile(payload) {
  const response = await fetch('/api/profile/', {
    method: 'POST',
    credentials: 'same-origin',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
  return response;
}
```

Why it fails: with `CSRF_USE_SESSIONS = True` (or `CSRF_COOKIE_HTTPONLY = True`) the CSRF token is not readable from `document.cookie`, so `getCookie('csrftoken')` returns null, no `X-CSRFToken` header is sent, and Django rejects the POST with 403. Fix: for the SPA, do not set `CSRF_COOKIE_HTTPONLY = True` and read the token from the DOM form field `[name=csrfmiddlewaretoken]` instead, sending it as `X-CSRFToken`.

**Complex — right**

```javascript
function getCookie(name) {
  let cookieValue = null;
  if (document.cookie && document.cookie !== '') {
    const cookies = document.cookie.split(';');
    for (let i = 0; i < cookies.length; i++) {
      const cookie = cookies[i].trim();
      if (cookie.startsWith(name + '=')) {
        cookieValue = decodeURIComponent(cookie.substring(name.length + 1));
        break;
      }
    }
  }
  return cookieValue;
}

async function login() {
  const resp = await fetch('/accounts/login/', {
    method: 'POST',
    credentials: 'same-origin',
    mode: 'same-origin',
    headers: {
      'Content-Type': 'application/json',
      'X-CSRFToken': getCookie('csrftoken'),
    },
    body: JSON.stringify({ username, password }),
  });
  if (resp.ok) {
    refreshCsrf();  // token ROTATED on login — re-read before the next request
  }
}

function refreshCsrf() {
  window.csrftoken = getCookie('csrftoken');
}
```

**Complex — wrong** — violates: "CSRF tokens ROTATE on login — re-fetch after login/logout"

```javascript
let csrftoken = getCookie('csrftoken');  // captured once at page load

async function login() {
  await fetch('/accounts/login/', {
    method: 'POST',
    credentials: 'same-origin',
    mode: 'same-origin',
    headers: {
      'Content-Type': 'application/json',
      'X-CSRFToken': csrftoken,
    },
    body: JSON.stringify({ username, password }),
  });
}

async function createDocument() {
  // Reuses the stale pre-login token.
  return fetch('/api/documents/', {
    method: 'POST',
    credentials: 'same-origin',
    mode: 'same-origin',
    headers: { 'Content-Type': 'application/json', 'X-CSRFToken': csrftoken },
    body: JSON.stringify({ name: 'draft' }),
  });
}
```

Why it fails: `django.contrib.auth.login()` calls `request.session.cycle_key()`, which rotates the CSRF token secret, so the cached pre-login token no longer matches and every post-login write returns 403. Fix: re-read `getCookie('csrftoken')` after each login and logout instead of caching the token once at page load.

### §4 — DRF APIView is csrf_exempt at Django-middleware level
**Simple — right**

```python
REST_FRAMEWORK = {
    "DEFAULT_PERMISSION_CLASSES": [
        "rest_framework.permissions.IsAuthenticated",
    ],
}
```

**Simple — wrong** — violates: "the DRF default is AllowAny"

```python
REST_FRAMEWORK = {
    # DEFAULT_PERMISSION_CLASSES left unset -> AllowAny
}
```

Why it fails: DRF's `APIView` is `csrf_exempt` at the middleware level, and inside it CSRF is enforced only by `SessionAuthentication.enforce_csrf()`; leaving `DEFAULT_PERMISSION_CLASSES` unset makes every view `AllowAny`, so an unauthenticated POST that bypasses CSRF is also permitted. Fix: set `DEFAULT_PERMISSION_CLASSES` to a restrictive class (e.g. `IsAuthenticated`) and scope each view explicitly.

**Complex — right**

```python
from rest_framework.permissions import IsAuthenticated
from rest_framework.views import APIView
from rest_framework.response import Response

REST_FRAMEWORK = {
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
}


class ProfileDetailView(APIView):
    permission_classes = [IsAuthenticated]

    def patch(self, request):
        # SessionAuthentication.enforce_csrf() checks the token for an
        # already-session-authenticated request.
        return Response({"status": "ok"})
```

**Complex — wrong** — violates: "only for already-session-authenticated requests"

```python
from rest_framework.permissions import AllowAny
from rest_framework.views import APIView
from rest_framework.response import Response

REST_FRAMEWORK = {
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.AllowAny"],
}


class UserSignupView(APIView):
    permission_classes = [AllowAny]

    def post(self, request):
        return Response({"status": "ok"})
```

Why it fails: this endpoint is `AllowAny`, so the request is not session-authenticated when it reaches the view, and `SessionAuthentication.enforce_csrf()` does not run — the CSRF token is never checked on a state-changing POST, enabling cross-site request forging of signups. Fix: never leave state-changing DRF endpoints `AllowAny` under cookie auth; require `IsAuthenticated` (or an explicit CSRF-enforcing authentication) and scope `DEFAULT_PERMISSION_CLASSES` to `IsAuthenticated`.
