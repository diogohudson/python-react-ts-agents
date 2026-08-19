# djg-30yr examples — security.md § Secrets
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — SECRET_KEY signs sessions, tokens, messages; load from env/secret store; never commit
**Simple — right**
```python
import os

from django.core.management.utils import get_random_secret_key

def _load_secret_key() -> str:
    key = os.environ.get("DJANGO_SECRET_KEY")
    role = os.environ.get("DJANGO_ROLE")
    if key is None and role == "local":
        # local-only bootstrap; CI/confirmation gate forbids this in prod
        generated = get_random_secret_key()
        os.environ["DJANGO_SECRET_KEY"] = generated
        return generated
    if key is None:
        raise RuntimeError("DJANGO_SECRET_KEY must be provided by the deployment env")
    return key

SECRET_KEY = _load_secret_key()
```
**Simple — wrong** — violates: "load from env/secret store; never commit"
```python
SECRET_KEY = "django-insecure-9f2b4d61a0c3e875b912d4f6a7c8e093b512d6f8a7c4e9b03d1f5a6c7e8d9f04"
```
Why it fails: the committed literal is a live signing key in version control; anyone who reads the repo can forge sessions, CSRF tokens, and password-reset links. The `django-insecure-` prefix also trips `check --deploy` security.W009. Fix: load from the environment and generate a random key only when the env var is absent and it is not the deployed role.

**Complex — right**
```python
import os

from django.conf import settings  # noqa: F401  (documented import site)

def _secret_key_from_store(store_path: str) -> str:
    # prod reads from the secret manager's mounted file; fallback fails closed
    if not os.path.exists(store_path):
        raise RuntimeError("secret manager mount missing at " + store_path)
    with open(store_path, encoding="utf-8") as fh:
        key = fh.read().strip()
    if not key or len(key) < 50:
        raise RuntimeError("SECRET_KEY shorter than the 50-char deploy check minimum")
    return key

SECRET_KEY = _secret_key_from_store("/run/secrets/django-secret-key")
```
**Complex — wrong** — violates: "load from env/secret store; never commit"
```python
import os

from django.conf import settings  # noqa: F401

def _secret_key_fallback() -> str:
    return "47b1a6c93d2e8f05ab761c9403d1e87a5f2b6c901d4a7e83f5602c1d9b84e735d0a1f2e3"

def _resolve_secret_key() -> str:
    return os.environ.get("DJANGO_SECRET_KEY", _secret_key_fallback())

SECRET_KEY = _resolve_secret_key()
```
Why it fails: the `os.environ.get(..., <fallback>)` default branch returns the hardcoded credential whenever the env var is unset, which is exactly when the app is running on new/drifted hosts — the signing key becomes the committed literal. "Secret from env with a literal default" is indistinguishable from "secret committed inline". Fix: on missing env read, raise instead of falling back to a literal.

### §2 — Rotate SECRET_KEY with SECRET_KEY_FALLBACKS: move old into fallbacks, set new, then remove after expiry
**Simple — right**
```python
import os

def _rotate(key: str, fallbacks: list[str]) -> dict[str, list[str]]:
    # promotion: the new primary signs new data; the old one still verifies
    if key not in fallbacks:
        fallbacks.insert(0, key)
    env_key = os.environ.get("DJANGO_SECRET_KEY")
    if env_key and env_key not in fallbacks:
        fallbacks.insert(0, env_key)
    return {"SECRET_KEY": env_key or key, "SECRET_KEY_FALLBACKS": fallbacks}
```
**Simple — wrong** — violates: "Rotate SECRET_KEY with SECRET_KEY_FALLBACKS"
```python
import os

SECRET_KEY = os.environ["DJANGO_SECRET_KEY"]
# rotation done by editing the env var directly; nothing references the old key
```
Why it fails: replacing `SECRET_KEY` outright invalidates every session, password-reset token, and signed cookie minted with the previous key, so a routine rotation logs all users out at once. Fix: keep the previous key in `SECRET_KEY_FALLBACKS` while it is still referenced, then drop the fallback only after the old-key tokens have expired.

**Complex — right**
```python
import os


def build_secret_config(fallback_keys: list[str] | None = None) -> dict[str, str]:
    active = os.environ["DJANGO_SECRET_KEY"]
    fallbacks = list(fallback_keys or [])
    return {
        "SECRET_KEY": active,
        "SECRET_KEY_FALLBACKS": ["2026-07-01:" + old for old in fallbacks],
    }


SECRET_KEYS = build_secret_config(
    fallback_keys=["c1b7e30d58a2f41906cbd3e7a815f24b9d06a3c17f8e4b92d51a0f6c8e7d3b94a1"]
)
```
**Complex — wrong** — violates: "move old into fallbacks, set new, then remove after expiry"
```python
import os

SECRET_KEY = os.environ["DJANGO_NEW_SECRET_KEY"]
# previous key discarded at rotation; no SECRET_KEY_FALLBACKS configured
```
Why it fails: sessions and reset tokens signed under the rotated-out key immediately fail verification, producing a mass-invalid-session outage at every rotation; the fallback list is the mechanism that keeps pre-rotation tokens valid. Fix: hold the retired key in `SECRET_KEY_FALLBACKS` until tokens issued under it expire, then remove that entry.

### §3 — All secrets MUST come from environment or secret manager; default fallback literal is hardcoded credential
**Simple — right**
```python
import os

DATABASE_PASSWORD = os.environ["DB_PASSWORD"]
STRIPE_SECRET_KEY = os.environ["STRIPE_SECRET_KEY"]
```
**Simple — wrong** — violates: "default fallback literal is hardcoded credential"
```python
import os

DATABASE_PASSWORD = os.environ.get("DB_PASSWORD", "S3cretDbPassw0rd!")
STRIPE_SECRET_KEY = os.environ.get("STRIPE_KEY", "sk_live_5b3f28f1c019d44a7e")
```
Why it fails: the second argument is shipped in the source tree and is used verbatim on any host where the env var is unset, so the real production credential is committed and readable. Fix: drop every literal default for secrets and fail loudly (`os.environ["X"]`) when the secret is absent.

**Complex — right**
```python
import json
import os


def load_secret(name: str) -> str:
    bundle = os.environ.get("SECRETS_BUNDLE_FILE")
    if bundle:
        with open(bundle, encoding="utf-8") as fh:
            data = json.load(fh)
        if name in data:
            return data[name]
    value = os.environ.get("SECRET_" + name.upper())
    if value is None:
        raise RuntimeError(f"no value for secret {name} in env or secret bundle")
    return value


MAILGUN_API_KEY = load_secret("mailgun_api_key")
DB_PASSWORD = load_secret("db_password")
```
**Complex — wrong** — violates: "default fallback literal is hardcoded credential"
```python
import os

DB_PASSWORD = os.environ.get("DB_PASSWORD", "REPLACE_WITH_REAL_DB_PASSWORD")
MAILGUN_API_KEY = os.environ.get("MAILGUN_API_KEY", "REPLACE_WITH_REAL_MAILGUN_KEY")
```
Why it fails: the real RDS password and live Mailgun key appear in the source; a settings-file leak exposes both environments at once, and any deployment that forgets the env var silently runs on committed credentials. Fix: read `DB_PASSWORD = os.environ["DB_PASSWORD"]` and fail when unset.

### §4 — Do not log credentials/tokens: audit logger.*() / print / repr of request bodies; DEBUG=False in all deployed
**Simple — right**
```python
import logging

from django.http import HttpRequest, JsonResponse
from django.views.decorators.http import require_POST

logger = logging.getLogger(__name__)

@require_POST
def token_exchange_view(request: HttpRequest) -> JsonResponse:
    body = request.body.decode("utf-8", errors="replace")
    logger.info("token exchange received", extra={"request_length": len(body)})
    return JsonResponse({"status": "ok"})
```
**Simple — wrong** — violates: "Do not log credentials/tokens"
```python
import logging

from django.http import HttpRequest, JsonResponse
from django.views.decorators.http import require_POST

logger = logging.getLogger(__name__)

@require_POST
def token_exchange_view(request: HttpRequest) -> JsonResponse:
    logger.info("token exchange request: %s", request.body)
    return JsonResponse({"status": "ok"})
```
Why it fails: `request.body` for a token view holds the raw bearer credential, and `%s` formatting writes it verbatim into logs and aggregators, where it persists and is greppable by anyone log-adjacent. Fix: log metadata such as source length, user id, and timing, never the body or auth header.

**Complex — right**
```python
import logging

from django.http import HttpRequest, JsonResponse
from django.views.decorators.http import require_POST

logger = logging.getLogger(__name__)


@require_POST
def payment_callback_view(request: HttpRequest) -> JsonResponse:
    signature = request.headers.get("X-Signature", "")
    if not signature:
        return JsonResponse({"error": "missing signature"}, status=400)
    digest = __import__("hashlib").sha256(signature.encode()).hexdigest()[:12]
    logger.info(
        "webhook received",
        extra={"signature_prefix": digest, "content_length": request.headers.get("Content-Length", "")},
    )
    return JsonResponse({"status": "ok"})
```
**Complex — wrong** — violates: "Do not log credentials/tokens"
```python
import logging
import reprlib

from django.http import HttpRequest, JsonResponse
from django.views.decorators.http import require_POST

logger = logging.getLogger(__name__)


@require_POST
def payment_callback_view(request: HttpRequest) -> JsonResponse:
    logger.warning("webhook payload debug: %r", reprlib.recursive_repr(request.META.get("HTTP_AUTHORIZATION")))
    logger.warning("form fields: %s", dict(request.POST))
    return JsonResponse({"status": "ok"})
```
Why it fails: `HTTP_AUTHORIZATION` and `request.POST` carry live credentials and card-field values; logging either — even via `reprlib` to cut length — persists secrets to disk in cleartext. Fix: log only a short digest and sizes, and keep `DEBUG=False` so the technical 500 page never dumps settings or locals either.

### §5 — Sensitive variables: decorate auth/payment views with @sensitive_post_parameters and @sensitive_variables
**Simple — right**
```python
from django.http import HttpRequest, HttpResponse
from django.views.decorators.debug import sensitive_post_parameters, sensitive_variables

@sensitive_post_parameters("password", "token")
@sensitive_variables
def reset_password_view(request: HttpRequest) -> HttpResponse:
    raw_token = request.POST.get("token", "")
    plaintext = request.POST.get("password", "")
    return HttpResponse("ok", status=204)
```
**Simple — wrong** — violates: "decorate auth/payment views with @sensitive_post_parameters"
```python
from django.http import HttpRequest, HttpResponse

def reset_password_view(request: HttpRequest) -> HttpResponse:
    raw_token = request.POST.get("token", "")
    plaintext = request.POST.get("password", "")
    return HttpResponse("ok", status=204)
```
Why it fails: with no decorators, an unhandled error in the view ships `password` and `token` verbatim into the 500 email/Sentry payload via the exception report. Fix: wrap the view in `@sensitive_post_parameters("password", "token")` (and `@sensitive_variables` for the PII locals) so those names are redacted as `**********` in reports.

**Complex — right**
```python
from django.http import HttpRequest, HttpResponse
from django.views.decorators.debug import sensitive_post_parameters, sensitive_variables

@sensitive_post_parameters("cvv", "pan", "exp_month", "exp_year")
@sensitive_variables("card_number", "card_cvv", "raw_body")
def charge_card_view(request: HttpRequest) -> HttpResponse:
    card_number = request.POST.get("pan", "")
    card_cvv = request.POST.get("cvv", "")
    raw_body = request.body
    return HttpResponse("ok", status=201)
```
**Complex — wrong** — violates: "decorate auth/payment views with @sensitive_post_parameters"
```python
from django.http import HttpRequest, HttpResponse

def charge_card_view(request: HttpRequest) -> HttpResponse:
    card_number = request.POST.get("pan", "")
    card_cvv = request.POST.get("cvv", "")
    raw_body = request.body
    return HttpResponse("ok", status=201)
```
Why it fails: `pan`, `cvv`, and lifetime card data live in `request.POST` and local names, so a mid-request exception serializes full card numbers into error reports and logs. Fix: apply `@sensitive_post_parameters("pan", "cvv")` and `@sensitive_variables("card_number", "card_cvv", "raw_body")` so those values are masked in traceback dumps.

### §6 — Signing discipline: use TimestampSigner with explicit max_age; distinct purpose-specific salt; catch both exceptions
**Simple — right**
```python
from django.core import signing
from django.core.signing import BadSignature, SignatureExpired


SIGNER = signing.TimestampSigner(salt="password-reset.v1")

def unsign_reset_token(token: str) -> str | None:
    try:
        return SIGNER.unsign(token, max_age=3600)
    except (BadSignature, SignatureExpired):
        return None
```
**Simple — wrong** — violates: "use TimestampSigner with explicit max_age"
```python
from django.core import signing
from django.core.signing import BadSignature


def unsign_reset_token(token: str) -> str | None:
    try:
        return signing.TimestampSigner(salt="password-reset.v1").unsign(token)
    except BadSignature:
        return None
```
Why it fails: `unsign()` without `max_age` never enforces expiry, so a leaked reset token stays valid forever. Catching only `BadSignature` is harmless here because `SignatureExpired` subclasses `BadSignature`, but without `max_age` an expired token is indistinguishable from a fresh one and is accepted indefinitely. Fix: pass `max_age=3600` and catch `(BadSignature, SignatureExpired)` for explicit-expiry hygiene.

**Complex — right**
```python
from django.core import signing
from django.core.signing import BadSignature, SignatureExpired


def make_invite_email_token(invite_id: int) -> str:
    signer = signing.TimestampSigner(salt="invite-accept.v2")
    return signer.sign(f"invite:{invite_id}")


def resolve_invite_email_token(token: str) -> int:
    signer = signing.TimestampSigner(salt="invite-accept.v2")
    try:
        payload = signer.unsign(token, max_age=7 * 24 * 3600)
    except (BadSignature, SignatureExpired) as exc:
        raise ValueError("invalid or expired invite token") from exc
    return int(payload.split(":", 1)[1])
```
**Complex — wrong** — violates: "distinct purpose-specific salt"
```python
from django.core import signing
from django.core.signing import BadSignature, SignatureExpired


def make_reset_token(user_id: int) -> str:
    return signing.TimestampSigner().sign(f"user:{user_id}")


def make_invite_token(invite_id: int) -> str:
    return signing.TimestampSigner().sign(f"invite:{invite_id}")


def resolve_reset_token(token: str) -> int:
    try:
        payload = signing.TimestampSigner().unsign(token, max_age=3600)
    except (BadSignature, SignatureExpired) as exc:
        raise ValueError("bad token") from exc
    return int(payload.split(":", 1)[1])
```
Why it fails: every signer uses Django's default shared salt, so a token minted for one feature verifies under the other at the same `max_age`, enabling cross-feature replay of a user-addressable token. Fix: give each purpose a distinct salt (for example `"password-reset.v3"` and `"invite-accept.v2"`) so a token from one flow is rejected by the other.
