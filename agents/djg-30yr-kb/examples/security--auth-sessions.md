# djg-30yr examples — security.md § Auth & sessions
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — AUTH_PASSWORD_VALIDATORS default is EMPTY LIST
**Simple — right**
```python
# settings.py (prod)
AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"},
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator", "OPTIONS": {"min_length": 10}},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]
```
**Simple — wrong** — violates: "`AUTH_PASSWORD_VALIDATORS` default is an EMPTY LIST — nothing is enforced unless explicitly populated"
```python
# settings.py (prod)
# no AUTH_PASSWORD_VALIDATORS defined anywhere — defaults to [] so startproject validators are absent
```
Why it fails: the framework default is an empty list, so `validate_password()` finds zero validators and any weak password passes. Fix: populate the list with the four startproject validators in settings.

**Complex — right**
```python
from django.contrib.auth.password_validation import validate_password
from rest_framework import serializers


class PasswordChangeSerializer(serializers.Serializer):
    old_password = serializers.CharField()
    new_password = serializers.CharField()

    def validate_new_password(self, value: str) -> str:
        validate_password(value, user=self.context["request"].user)
        return value
```
**Complex — wrong** — violates: "Any custom user-creation path that calls `User.set_password()` directly bypasses all validators — flag any `set_password()` not preceded by `validate_password()`"
```python
from django.contrib.auth.models import User
from rest_framework import serializers


class AdminResetSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = ["username", "password"]

    def create(self, validated_data: dict) -> User:
        user = User(username=validated_data["username"])
        user.set_password(validated_data["password"])  # no validate_password() first
        user.is_active = True
        user.save()
        return user
```
Why it fails: `set_password()` only hashes; it never runs `validate_password()`, so nothing in the list of validators is consulted on this direct write path. Fix: call `validate_password(validated_data["password"], user=user)` before `set_password()`.

### §2 — PASSWORD_HASHERS[0] is storage hasher
**Simple — right**
```python
# settings.py (prod)
PASSWORD_HASHERS = [
    "django.contrib.auth.hashers.Argon2PasswordHasher",
    "django.contrib.auth.hashers.PBKDF2PasswordHasher",
    "django.contrib.auth.hashers.PBKDF2SHA1PasswordHasher",
]
```
**Simple — wrong** — violates: "NEVER remove a hasher entry any stored password was hashed with"
```python
# settings.py (prod)
PASSWORD_HASHERS = [
    "django.contrib.auth.hashers.Argon2PasswordHasher",
    # PBKDF2PasswordHasher removed after adopting Argon2
]
```
Why it fails: on login `check_password()` selects the hasher by matching the algorithm name embedded in the stored hash string against `PASSWORD_HASHERS`; with PBKDF2 removed, historical accounts hashed with it have no matching hasher, `check_password()` raises `ValueError`, and the user cannot log in. (`set_password()` only stores a new hash using the first hasher; it never verifies existing hashes.) Fix: keep the legacy hasher entries and put the preferred hasher first.

**Complex — right**
```python
# apps/accounts/management/commands/import_legacy.py
from django.core.management.base import BaseCommand
from django.contrib.auth.models import User


class Command(BaseCommand):
    help = "Import users, preserving legacy password hashes"

    def handle(self, *args: str, **options: dict) -> None:
        for row in LEGACY_ROWS:
            user = User(username=row["username"])
            user.password = row["hash"]  # store the encoded hash verbatim, bypassing set_password()
            user.save(update_fields=["password"])
```
**Complex — wrong** — violates: "NEVER add `MD5PasswordHasher` or unsalted hashers to production"
```python
# settings.py (prod)
PASSWORD_HASHERS = [
    "django.contrib.auth.hashers.MD5PasswordHasher",  # added to match some legacy rows
    "django.contrib.auth.hashers.PBKDF2PasswordHasher",
]
```
Why it fails: MD5 is unsalted and brute-forceable in seconds; because it is listed, any `check_password()` for an MD5-stored hash succeeds, giving an auditor a reason to think MD5 is an acceptable production hash. Fix: rehash legacy MD5 rows with PBKDF2 at import time instead of enabling MD5PasswordHasher.

### §3 — Session flags: SESSION_COOKIE_SECURE, HTTPONLY, CSRF_COOKIE_SECURE
**Simple — right**
```python
# settings.py (prod)
SESSION_COOKIE_SECURE = True
SESSION_COOKIE_HTTPONLY = True
CSRF_COOKIE_SECURE = True
SESSION_COOKIE_SAMESITE = "Lax"
```
**Simple — wrong** — violates: "Set `SESSION_COOKIE_SECURE = True`, `SESSION_COOKIE_HTTPONLY = True`, `CSRF_COOKIE_SECURE = True` in production (all default to False)"
```python
# settings.py (prod)
# SESSION_COOKIE_SECURE, SESSION_COOKIE_HTTPONLY, CSRF_COOKIE_SECURE all omitted -> default False
```
Why it fails: all three flag settings default to False in Django, so an omitted production config ships a non-Secure, non-HttpOnly session cookie readable over plain HTTP by attacker-injected script. Fix: set all three to True and set `SESSION_COOKIE_SAMESITE` to Lax or Strict.

**Complex — right**
```python
# settings.py (prod)
SESSION_COOKIE_DOMAIN = ".app.example.com"  # only sibling subdomains we control
CSRF_COOKIE_DOMAIN = ".app.example.com"
CSRF_TRUSTED_ORIGINS = ["https://app.example.com"]
```
**Complex — wrong** — violates: "Do NOT set `SESSION_COOKIE_DOMAIN` to a shared parent domain when untrusted subdomains exist"
```python
# settings.py (prod)
SESSION_COOKIE_DOMAIN = ".example.com"  # parent domain shared with untrusted subdomains
CSRF_COOKIE_DOMAIN = ".example.com"
```
Why it fails: with the cookie scoped to the parent domain, a malicious sibling subdomain `evil.example.com` receives the session cookie on every request and can forward it. Fix: narrow `SESSION_COOKIE_DOMAIN` to the exact app subdomain (or leave it unset for host-only).

### §4 — Session rotation: all logins through django.contrib.auth.login()
**Simple — right**
```python
from django.contrib.auth import authenticate, login


def login_view(request):
    user = authenticate(request, username=request.POST["username"], password=request.POST["password"])
    if user is not None:
        login(request, user)  # calls request.session.cycle_key() to defeat fixation
        return redirect("dashboard")
    return redirect("login")
```
**Simple — wrong** — violates: "Route all logins through `django.contrib.auth.login()` — it calls `request.session.cycle_key()` to defeat session fixation"
```python
def login_view(request):
    user = authenticate(request, username=request.POST["username"], password=request.POST["password"])
    if user is not None:
        request.session["_auth_user_id"] = user.pk  # no cycle_key(), no auth hash set
    return redirect("dashboard")
```
Why it fails: manually writing the user id into the session keeps the attacker's pre-auth session id valid, so a fixation attacker who fixed the id before login remains authenticated. Fix: call `django.contrib.auth.login(request, user)`.

**Complex — right**
```python
from django.contrib.auth import update_session_auth_hash
from django.contrib.auth.decorators import login_required
from django.shortcuts import redirect


@login_required
def change_own_password(request):
    request.user.set_password(request.POST["new_password"])
    request.user.save()
    update_session_auth_hash(request, request.user)  # re-keys session so user stays logged in
    return redirect("password_done")
```
**Complex — wrong** — violates: "After a user changes their own password in a custom view, call `django.contrib.auth.update_session_auth_hash(request, user)` or the session is logged out"
```python
from django.contrib.auth.decorators import login_required
from django.shortcuts import redirect


@login_required
def change_own_password(request):
    request.user.set_password(request.POST["new_password"])
    request.user.save()  # no update_session_auth_hash()
    return redirect("password_done")
```
Why it fails: `SessionAuthentication` compares the stored auth hash to the hash on each request; after the password changes the old hash no longer matches, so the next request logs the user out. Fix: call `update_session_auth_hash(request, request.user)` only for a self-service password change (never on an admin-forced reset).

### §5 — Login throttling: Django core has NO rate-limiting
**Simple — right**
```python
# settings.py (prod)
AUTHENTICATION_BACKENDS = [
    "axes.backends.AxesStandaloneBackend",  # MUST be first, else lockout is silently disabled
    "django.contrib.auth.backends.ModelBackend",
]
# dict: group failures by username+ip pair together, so neither alone trips the lock
AXES_LOCKOUT_PARAMETERS = {"username": ["ip_address"]}
```
**Simple — wrong** — violates: "`AxesStandaloneBackend` MUST be listed FIRST in `AUTHENTICATION_BACKENDS`; omitting it silently disables lockout"
```python
# settings.py (prod)
AUTHENTICATION_BACKENDS = [
    "django.contrib.auth.backends.ModelBackend",
    "axes.backends.AxesStandaloneBackend",  # added last, silently inert
]
```
Why it fails: `authenticate()` returns on the first backend that succeeds; AxesStandaloneBackend returns `None` at the end, so when ModelBackend succeeds first the axes backend is never invoked and lockout is never applied. Fix: put `AxesStandaloneBackend` at index 0.

**Complex — right**
```python
from rest_framework.throttling import ScopedRateThrottle
from rest_framework.views import APIView


class TokenObtainView(APIView):
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "login"

    def post(self, request):
        # ... validate credentials ...
        return Response({"access": "..."})
```
**Complex — wrong** — violates: "DRF JWT/token login endpoints must have `ScopedRateThrottle` / `AnonRateThrottle` applied"
```python
from rest_framework.views import APIView


class TokenObtainView(APIView):
    # no throttle_classes -> DEFAULT_THROTTLE_CLASSES not set either, so no limit

    def post(self, request):
        # ... validate credentials ...
        return Response({"access": "..."})
```
Why it fails: DRF throttling is opt-in; an unthrottled login endpoint allows unbounded guessing of credentials. Fix: add `throttle_classes = [ScopedRateThrottle]` (or `AnonRateThrottle`) and define `DEFAULT_THROTTLE_RATES` for the scope.

### §6 — Auth backends: permissive custom backend can grant access
**Simple — right**
```python
# settings.py (prod)
AUTHENTICATION_BACKENDS = [
    "django.contrib.auth.backends.ModelBackend",
    "django.contrib.auth.backends.AllowAllUsersModelBackend",
]
```
**Simple — wrong** — violates: "Never use `AllowAllUsersModelBackend` without re-checking `is_active` elsewhere"
```python
# settings.py (prod)
AUTHENTICATION_BACKENDS = [
    "django.contrib.auth.backends.AllowAllUsersModelBackend",
]
```
Why it fails: `AllowAllUsersModelBackend` authenticates even inactive users, and here nothing re-enforces `is_active`. Fix: keep `ModelBackend` (which rejects inactive users) unless a permission gate elsewhere re-checks `is_active`.

**Complex — right**
```python
# apps/accounts/auth.py
from django.contrib.auth.backends import ModelBackend


class SsoBackend(ModelBackend):
    def authenticate(self, request, sso_email: str = None, **kwargs):
        if not sso_email:
            return None
        user = self.get_user_from_sso(sso_email)
        if not user or not user.is_active:
            return None
        return user
```
**Complex — wrong** — violates: "A permissive custom backend placed anywhere in the list can grant access even if ModelBackend would reject"
```python
# apps/accounts/auth.py
from django.contrib.auth.backends import BaseBackend
from django.contrib.auth.models import User


class DevBypassBackend(BaseBackend):
    def authenticate(self, request, username: str = None, **kwargs):
        return User.objects.filter(username=username).first()  # no password, no is_active check
```
Why it fails: because it sits before ModelBackend and returns a user with no credential check, any request that reaches it authenticates as that account regardless of the real password. Fix: remove the permissive backend or gate it behind a non-production flag with an explicit password and `is_active` check.

### §7 — DRF DEFAULT_PERMISSION_CLASSES defaults to AllowAny
**Simple — right**
```python
# settings.py (prod)
REST_FRAMEWORK = {
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
}
```
**Simple — wrong** — violates: "DRF `DEFAULT_PERMISSION_CLASSES` defaults to `['rest_framework.permissions.AllowAny']` — set it globally to `IsAuthenticated`"
```python
# settings.py (prod)
REST_FRAMEWORK = {}  # DEFAULT_PERMISSION_CLASSES left to AllowAny
```
Why it fails: every view without an explicit `permission_classes` silently allows anonymous access because the framework default is `AllowAny`. Fix: set `DEFAULT_PERMISSION_CLASSES` to `IsAuthenticated`.

**Complex — right**
```python
from django.shortcuts import get_object_or_404
from rest_framework.generics import RetrieveAPIView
from rest_framework.permissions import IsAuthenticated

from apps.projects.models import Project


class ProjectDetailView(RetrieveAPIView):
    serializer_class = ProjectSerializer
    permission_classes = [IsAuthenticated]

    def get_object(self):
        obj = get_object_or_404(Project, pk=self.kwargs["pk"])
        self.check_object_permissions(self.request, obj)  # object-level check runs here
        return obj
```
**Complex — wrong** — violates: "Every custom `get_object()` MUST call `check_object_permissions`"
```python
from django.shortcuts import get_object_or_404
from rest_framework.generics import RetrieveAPIView
from rest_framework.permissions import IsAuthenticated

from apps.projects.models import Project


class ProjectDetailView(RetrieveAPIView):
    serializer_class = ProjectSerializer
    permission_classes = [IsAuthenticated]

    def get_object(self):
        # no self.check_object_permissions(self.request, obj)
        return get_object_or_404(Project, pk=self.kwargs["pk"])
```
Why it fails: `has_object_permission()` only executes when the view explicitly calls `check_object_permissions`; a custom `get_object()` that skips it bypasses object-level authorization. Fix: call `self.check_object_permissions(self.request, obj)` before returning.

### §8 — Timing attacks: use constant_time_compare on secrets
**Simple — right**
```python
from django.utils.crypto import constant_time_compare


def verify_reset_token(token: str, expected: str) -> bool:
    return constant_time_compare(token, expected)
```
**Simple — wrong** — violates: "NEVER use `==`, `!=`, `in`, `.startswith()`, or `.endswith()` on session/CSRF tokens, API tokens, password-reset tokens, OTP codes, magic-link tokens, invite/coupon codes, webhook HMAC signatures, or signed-URL signatures"
```python
def verify_reset_token(token: str, expected: str) -> bool:
    return token == expected
```
Why it fails: `==` short-circuits on the first differing byte, letting an attacker measure how many leading bytes match and reconstruct the token byte by byte. Fix: use `constant_time_compare` (or `hmac.compare_digest`).

**Complex — right**
```python
from django.utils.crypto import constant_time_compare


def redeem_magic_link(raw_token: str, candidates: list[str]) -> bool:
    return any(constant_time_compare(raw_token, c) for c in candidates)
```
**Complex — wrong** — violates: "`in` and `.startswith()` are also forbidden — substring/prefix search short-circuits per byte"
```python
def redeem_magic_link(raw_token: str, candidates: list[str]) -> bool:
    return raw_token in candidates  # 'in' iterates candidates, but each equality is == again
```
Why it fails: `in` performs ordinary `==` per candidate, so it inherits the same byte-wise early-exit timing leak as a single `==`. Fix: iterate candidates with `constant_time_compare` and `any(...)`.

### §9 — Webhook HMAC verification against request.body
**Simple — right**
```python
import hashlib
import hmac

from django.utils.crypto import constant_time_compare


def verify_bot_webhook(request, secret: str) -> bool:
    expected = hmac.new(secret.encode(), request.body, hashlib.sha256).hexdigest()
    provided = request.headers.get("X-Bot-Signature", "")
    return constant_time_compare(expected, provided)
```
**Simple — wrong** — violates: "Verify signatures against `request.body` (raw bytes), NEVER `request.data` / a re-serialized dict — the HMAC will never match otherwise"
```python
import hashlib
import hmac
import json

from django.utils.crypto import constant_time_compare


def verify_bot_webhook(request, secret: str) -> bool:
    payload = json.dumps(request.data).encode()  # re-serialized dict -> different bytes than the wire
    expected = hmac.new(secret.encode(), payload, hashlib.sha256).hexdigest()
    provided = request.headers.get("X-Bot-Signature", "")
    return constant_time_compare(expected, provided)
```
Why it fails: the sender signed the exact raw request body, but `json.dumps(request.data)` re-serializes the parsed dict with different key ordering and whitespace, producing different bytes than the wire; the recomputed HMAC therefore never reproduces the signature and every webhook is rejected. Fix: verify against `request.body`.

**Complex — right**
```python
import hmac
import hashlib

from django.utils.crypto import constant_time_compare


def verify_github_webhook(request, secret: str) -> bool:
    header = request.headers.get("X-Hub-Signature-256", "")
    if not header.startswith("sha256="):
        return False
    provided = header[len("sha256="):]  # strip scheme prefix
    computed = hmac.new(secret.encode(), request.body, hashlib.sha256).hexdigest()
    return constant_time_compare(computed, provided)
```
**Complex — wrong** — violates: "never `header.startswith('sha256=' + computed)`"
```python
import hmac
import hashlib


def verify_github_webhook(request, secret: str) -> bool:
    header = request.headers.get("X-Hub-Signature-256", "")
    computed = hmac.new(secret.encode(), request.body, hashlib.sha256).hexdigest()
    return header.startswith("sha256=" + computed)  # prefix compare leaks length and is not constant-time
```
Why it fails: `.startswith()` is byte-short-circuiting, so an attacker learns the shared prefix length and can extend a valid prefix; it is also not a fixed-length digest comparison. Fix: compare the stripped hexdigest with `constant_time_compare`.

### §10 — TOCTOU: conditional atomic UPDATE for counters
**Simple — right**
```python
from django.db.models import F


def debit(balance_model, pk: int, cost: int) -> bool:
    updated = balance_model.objects.filter(pk=pk, balance__gte=cost).update(
        balance=F("balance") - cost
    )
    return updated == 1
```
**Simple — wrong** — violates: "Never decrement a numeric balance/quota/seat with the Python read-modify-write pattern"
```python
def debit(balance_model, pk: int, cost: int) -> bool:
    row = balance_model.objects.get(pk=pk)
    if row.balance >= cost:
        row.balance -= cost
        row.save()  # two queries, raced between the read and the write
        return True
    return False
```
Why it fails: two concurrent requests both read `balance == 5`, both pass the `>=` check, and both write `4`, allowing a double spend from a balance that should only cover one. Fix: use one conditional `update()` with `F("balance") - cost` and require `updated == 1`.

**Complex — right**
```python
from django.db import transaction
from django.db.models import F

from apps.licenses.models import Seat


def grant_seat(license_id: int) -> bool:
    updated = Seat.objects.filter(pk=license_id, used_seats__lt=F("total_seats")).update(
        used_seats=F("used_seats") + 1
    )
    return updated == 1


def revoke_seat(license_id: int) -> None:
    with transaction.atomic():
        Seat.objects.filter(pk=license_id, used_seats__gt=0).update(
            used_seats=F("used_seats") - 1
        )
```
**Complex — wrong** — violates: "Consume single-use tokens atomically: `claimed = Token.objects.filter(pk=pk, used=False).update(used=True)` then assert `claimed == 1`"
```python
from apps.payments.models import InviteToken


def claim_invite(token_id: int, email: str) -> bool:
    token = InviteToken.objects.get(pk=token_id)
    if not token.used:
        token.used = True
        token.claimed_by = email
        token.save()
        return True
    return False
```
Why it fails: two concurrent claims both read `used == False`, both set and save `used = True`, so the same token is consumed twice. Fix: `claimed = InviteToken.objects.filter(pk=token_id, used=False).update(used=True, claimed_by=email)` and assert `claimed == 1`.

### §11 — select_for_update() gotchas
**Simple — right**
```python
from django.db import transaction
from apps.accounts.models import Wallet


def locked_withdraw(wallet_id: int, amount: int) -> None:
    with transaction.atomic():
        wallet = Wallet.objects.select_for_update().get(pk=wallet_id)
        if wallet.balance >= amount:
            wallet.balance -= amount
            wallet.save()
```
**Simple — wrong** — violates: "It locks rows ONLY inside an active transaction — outside `with transaction.atomic():` on PostgreSQL it raises `TransactionManagementError`"
```python
from apps.accounts.models import Wallet


def locked_withdraw(wallet_id: int, amount: int) -> None:
    wallet = Wallet.objects.select_for_update().get(pk=wallet_id)  # outside atomic()
```
Why it fails: PostgreSQL only honors `SELECT ... FOR UPDATE` inside a transaction; outside one Django raises `TransactionManagementError`. Fix: wrap in `with transaction.atomic():`.

**Complex — right**
```python
from django.db import transaction
from apps.queue.models import Job


def claim_job() -> Job | None:
    with transaction.atomic():
        job = (
            Job.objects.select_for_update(skip_locked=True)
            .filter(state="pending")
            .order_by("created_at")
            .first()
        )
        if job is not None:
            job.state = "claimed"
            job.save()
        return job
```
**Complex — wrong** — violates: "On SQLite it is a silent NO-OP (no error, no lock), so SQLite-based tests give false confidence"
```python
# apps/queue/tests.py
from django.db import transaction
from django.test import TestCase

from apps.queue.models import Job


class ClaimLockTest(TestCase):  # TransactionTestCase is required for lock-path assertions
    def test_two_workers_do_not_double_claim(self):
        # on SQLite select_for_update() is a silent no-op, so both calls return the row
        with transaction.atomic():
            first = Job.objects.select_for_update().filter(state="pending").first()
            second = Job.objects.select_for_update().filter(state="pending").first()
        # TestCase also wraps the whole test in a transaction, hiding any misuse
        self.assertIsNotNone(first)
        self.assertIsNotNone(second)  # both saw the row: no lock was ever taken
```
Why it fails: `TestCase` wraps each test in a transaction that swallows the misuse, and on SQLite `select_for_update()` silently returns without locking, so the test asserts success where no lock was ever taken. Fix: test lock paths with `TransactionTestCase` on PostgreSQL.

### §12 — Permission/authorization TOCTOU: re-assert inside transaction
**Simple — right**
```python
from django.db import transaction, models
from django.db.models import F

from apps.subscriptions.models import Seat


def consume_seat(license_id: int) -> bool:
    updated = Seat.objects.filter(pk=license_id, used_seats__lt=F("total_seats")).update(
        used_seats=F("used_seats") + 1
    )
    return updated == 1
```
**Simple — wrong** — violates: "never an in-Python `if used_seats < total_seats` before an unconditional insert"
```python
from apps.subscriptions.models import Seat


def consume_seat(license_id: int) -> bool:
    seat = Seat.objects.get(pk=license_id)
    if seat.used_seats < seat.total_seats:  # read passes, then insert races
        seat.used_seats += 1
        seat.save()
        return True
    return False
```
Why it fails: the read and the write are separate statements; a concurrent request reads the same under-limit value and both insert, oversubscribing the seat. Fix: a single filtered `update()` that atomically bumps the counter and requires a rowcount of 1.

**Complex — right**
```python
from django.db import transaction
from apps.projects.models import Membership


def transfer_owner(project_id: int, new_owner_id: int, actor_id: int) -> None:
    with transaction.atomic():
        membership = (
            Membership.objects.select_for_update()
            .filter(project_id=project_id, user_id=actor_id, role="owner")
            .first()
        )
        if membership is None:
            raise PermissionError("actor is no longer an owner")
        Membership.objects.filter(project_id=project_id, user_id=actor_id).update(role="member")
        Membership.objects.update_or_create(
            project_id=project_id, user_id=new_owner_id, defaults={"role": "owner"}
        )
```
**Complex — wrong** — violates: "If a view checks authorization (role, membership, seat entitlement) at the top and then performs the privileged mutation later... re-fetch and re-assert the authorizing row INSIDE the same `transaction.atomic()` as the mutation"
```python
from apps.projects.models import Membership


def transfer_owner(project_id: int, new_owner_id: int, actor_id: int) -> None:
    if not Membership.objects.filter(
        project_id=project_id, user_id=actor_id, role="owner"
    ).exists():  # check at top, outside any guarding transaction
        raise PermissionError("actor is not an owner")
    # actor's ownership can be revoked between the check and this mutation
    Membership.objects.filter(project_id=project_id, user_id=actor_id).update(role="member")
    Membership.objects.update_or_create(
        project_id=project_id, user_id=new_owner_id, defaults={"role": "owner"}
    )
```
Why it fails: the authorization check happens outside the transaction, so a concurrent revocation between the `exists()` and the mutation leaves the mutation executing without the privilege it depended on. Fix: re-fetch and re-assert the membership inside the same `transaction.atomic()` (ideally `select_for_update`) that performs the mutation.

### §13 — durable=True/on_commit correctness
**Simple — right**
```python
from django.db import IntegrityError, transaction


def reserve_code(code: str) -> bool:
    try:
        with transaction.atomic():  # guarded write only; catch below
            create_code(code=code)
        return True
    except IntegrityError:
        return False
```
**Simple — wrong** — violates: "wrap ONLY the guarded write in an inner `with transaction.atomic():` and put `except IntegrityError` on the OUTSIDE of that block"
```python
from django.db import IntegrityError, transaction


def reserve_code(code: str) -> bool:
    with transaction.atomic():
        try:
            create_code(code=code)
        except IntegrityError:
            return False  # caught INSIDE the atomic block -> outer tx now needs-rollback
        mark_reservation_allocated(code)  # further DB work on the broken outer transaction
        return True
```
Why it fails: catching the `IntegrityError` inside the inner `atomic()` signals a rollback, so the exception rolls back the savepoint but leaves the enclosing transaction flagged needs-rollback; because the code keeps running, the flagged transaction is not rolled back at the block boundary. The very next DB operation — here the `mark_reservation_allocated(code)` write — is where Django surfaces `TransactionManagementError` for the broken atomic block. A bare return alone does not error the connection. Fix: catch `IntegrityError` outside the inner `atomic()`.

**Complex — right**
```python
from django.db import transaction

from apps.payments.models import Payment


def finalize_payment(payment_id: int) -> None:
    with transaction.atomic(durable=True):  # on_commit fires only on a real commit
        Payment.objects.filter(pk=payment_id).update(status="captured")
        transaction.on_commit(send_receipt_email, payment_id)
```
**Complex — wrong** — violates: "Use `durable=True` on the outermost `atomic()` when a `transaction.on_commit(...)` side effect must fire only on a real commit"
```python
from django.db import transaction

from apps.payments.models import Payment


def finalize_payment(payment_id: int) -> None:
    with transaction.atomic():  # without durable=True a rollback of the caller still runs callbacks
        Payment.objects.filter(pk=payment_id).update(status="captured")
        transaction.on_commit(send_receipt_email, payment_id)
```
Why it fails: `on_commit` callbacks run when the nearest transaction commits; if the caller later rolls back this non-durable block, `send_receipt_email` may fire despite the payment never being committed. Fix: mark the outermost write transaction `durable=True` so `on_commit` fires only on a real commit.
