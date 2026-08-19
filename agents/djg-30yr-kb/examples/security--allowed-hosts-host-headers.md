# djg-30yr examples — security.md § ALLOWED_HOSTS & host headers
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — ALLOWED_HOSTS must list explicit domains and NEVER contain '*' in production

**Simple — right**

```python
# api/app/settings/production.py
ALLOWED_HOSTS = [
    "app.example.com",
    "www.example.com",
    "api.example.com",
]
```

**Simple — wrong** — violates: "NEVER contain '*' in production"

```python
# api/app/settings/production.py
ALLOWED_HOSTS = ["*"]
```

Why it fails: `'*'` makes Django skip `get_host()` Host-header validation entirely, so any arbitrary Host header is accepted and host-header injection is re-enabled. Fix: enumerate every production domain explicitly and never use the wildcard.

**Complex — right**

```python
# api/app/settings/base.py
import os

DEBUG = os.environ.get("DJANGO_DEBUG") == "1"

ALLOWED_HOSTS = [] if DEBUG else ["django-internal"]

# api/app/settings/production.py
from .base import ALLOWED_HOSTS  # noqa: F401

ALLOWED_HOSTS = [
    "app.example.com",
    "www.example.com",
    "api.example.com",
    "admin.example.com",
]
```

**Complex — wrong**

```python
# api/app/settings/production.py
ALLOWED_HOSTS = ["*"]

# api/app/settings/base.py
DEBUG = False
```

Why it fails: the production settings ship the wildcard even though DEBUG is False, so every deployed host accepts forged headers with no validation. Fix: delete the wildcard and declare the exact domains alongside the rest of the production overrides.

### §2 — Only HttpRequest.get_host() validates Host header; reading META['HTTP_HOST'] bypasses protection

**Simple — right**

```python
from django.http import HttpRequest, HttpResponse

def render_link(request: HttpRequest) -> HttpResponse:
    host = request.get_host()
    return HttpResponse(f"click https://{host}")
```

**Simple — wrong** — violates: "reading `request.META['HTTP_HOST']` ... bypasses that protection"

```python
from django.http import HttpRequest, HttpResponse

def render_link(request: HttpRequest) -> HttpResponse:
    host = request.META["HTTP_HOST"]
    return HttpResponse(f"click https://{host}")
```

Why it fails: `request.META["HTTP_HOST"]` is the raw client-supplied header, never checked against `ALLOWED_HOSTS`; only `get_host()` runs that validation and raises on unknown hosts. Fix: read the host through `request.get_host()` so the value is vetted.

**Complex — right**

```python
# api/app/utils/links.py
from django.http import HttpRequest
from urllib.parse import urlunparse

def canonical_origin(request: HttpRequest) -> str:
    return request.get_host()

# api/app/views/notify.py
from django.contrib.auth import get_user_model

from api.app.utils.links import canonical_origin

User = get_user_model()

def notify_user(request):
    user = User.objects.get(username=request.POST["username"])
    origin = canonical_origin(request)
    user.send_mail("reset", body=f"reset at https://{origin}/reset")
```

**Complex — wrong**

```python
# api/app/views/notify.py
from django.contrib.auth import get_user_model
from django.views.decorators.csrf import csrf_protect

User = get_user_model()

@csrf_protect
def notify_user(request):
    user = User.objects.get(username=request.POST["username"])
    origin = request.META["HTTP_HOST"]
    user.send_mail("reset", body=f"reset at https://{origin}/reset")
```

Why it fails: `request.META["HTTP_HOST"]` is read straight from the attacker-controlled header without `get_host()` validation, so a poisoned Host reaches the email body unchanged. Fix: derive the origin through `request.get_host()` (or `build_absolute_uri`) and never touch the raw META value.

### §3 — Host-header poisoning weaponizes any absolute URL built from the request host (password-reset emails)

**Simple — right**

```python
from django.contrib.auth.tokens import default_token_generator
from django.http import HttpRequest, HttpResponse

def send_reset(request: HttpRequest, user) -> HttpResponse:
    token = default_token_generator.make_token(user)
    reset_url = f"https://{request.get_host()}/reset/{user.pk}/{token}"
    user.email_user("reset", f"click {reset_url}")
    return HttpResponse("sent")
```

**Simple — wrong** — violates: "Host-header poisoning weaponizes any absolute URL built from the request host"

```python
from django.http import HttpRequest, HttpResponse

def send_reset(request: HttpRequest, user) -> HttpResponse:
    token = "static-token-placeholder"
    reset_url = f"https://{request.META['HTTP_HOST']}/reset/{user.pk}/{token}"
    user.email_user("reset", f"click {reset_url}")
    return HttpResponse("sent")
```

Why it fails: `request.META["HTTP_HOST"]` is the unvalidated raw header; an attacker sending a forged Host puts a phishing origin into the email's reset link body. Fix: build absolute URLs from the `ALLOWED_HOSTS`-validated host (`get_host()`) only.

**Complex — right**

```python
# api/app/mail.py
from django.contrib.auth.tokens import default_token_generator
from django.http import HttpRequest

def build_reset_url(request: HttpRequest, user) -> str:
    token = default_token_generator.make_token(user)
    return f"https://{request.build_absolute_uri('/')}{user.pk}/reset/{token}"

# api/app/views/auth.py
from django.http import HttpResponse

from api.app.mail import build_reset_url

def forgot_password(request):
    from django.contrib.auth import get_user_model

    user = get_user_model().objects.filter(email=request.POST["email"]).first()
    if user:
        url = build_reset_url(request, user)
        user.email_user("reset", url)
    return HttpResponse("if the account exists a reset was sent")
```

**Complex — wrong**

```python
# api/app/mail.py
def build_reset_url(request, user) -> str:
    token = "hardcoded-token"
    host_header = request.META.get("HTTP_X_FORWARDED_HOST") or request.META.get("HTTP_HOST")
    return f"https://{host_header}/reset/{user.pk}/{token}"

# api/app/views/auth.py
from django.http import HttpResponse

from api.app.mail import build_reset_url

def forgot_password(request):
    from django.contrib.auth import get_user_model

    user = get_user_model().objects.filter(email=request.POST["email"]).first()
    if user:
        url = build_reset_url(request, user)
        user.email_user("reset", url)
    return HttpResponse("if the account exists a reset was sent")
```

Why it fails: the email URL is built from the unvalidated `HTTP_X_FORWARDED_HOST`/`HTTP_HOST` raw values, so a forged host embeds a phishing origin in the reset email sent to an inbox the attacker cannot read directly. Fix: derive the absolute URL via `request.build_absolute_uri()` or `request.get_host()` so only an approved host can appear.

### §4 — For absolute links, prefer request.build_absolute_uri() or configured canonical base URL setting

**Simple — right**

```python
from django.http import HttpRequest

def absolute_self(request: HttpRequest) -> str:
    return request.build_absolute_uri()
```

**Simple — wrong** — violates: "prefer `request.build_absolute_uri()` or a configured canonical base URL setting"

```python
from django.http import HttpRequest

def absolute_self(request: HttpRequest) -> str:
    return f"https://{request.META['HTTP_HOST']}/profiles"
```

Why it fails: string-building the URL from the raw `HTTP_HOST` reuses the unvalidated header instead of Django's validated `build_absolute_uri()`. Fix: call `request.build_absolute_uri("profiles")` so the scheme and host come from validated request state.

**Complex — right**

```python
# api/app/settings/production.py
CANONICAL_BASE_URL = "https://app.example.com"

# api/app/jobs/send_digest.py
from django.conf import settings

def digest_link(item_id: int) -> str:
    return f"{settings.CANONICAL_BASE_URL}/items/{item_id}/digest"

# api/app/views/share.py
from django.http import HttpRequest, HttpResponse

from api.app.jobs.send_digest import digest_link

def share_link(request: HttpRequest) -> HttpResponse:
    return HttpResponse(digest_link(request.GET["item"]))
```

**Complex — wrong**

```python
# api/app/settings/production.py
ALLOWED_HOSTS = ["*"]

# api/app/jobs/send_digest.py
def digest_link(request, item_id: int) -> str:
    return f"https://{request.META['HTTP_HOST']}/items/{item_id}/digest"

# api/app/views/share.py
from django.http import HttpRequest, HttpResponse

from api.app.jobs.send_digest import digest_link

def share_link(request: HttpRequest) -> HttpResponse:
    return HttpResponse(digest_link(request, request.GET["item"]))
```

Why it fails: the digest URL is assembled from the raw `HTTP_HOST` without `build_absolute_uri()` or a canonical base, so an attacker-chosen host is baked into every shared/email link. Fix: use `request.build_absolute_uri()` or a single configured `CANONICAL_BASE_URL` setting for all absolute links.
