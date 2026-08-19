# djg-30yr knowledge base — Django security
Part of the djg-30yr agent. Read IN FULL at every dispatch, together with the other six KB files. Rules are mandatory unless the project's own conventions override them.

## SQL injection

**Raw SQL / cursor parameterization.** Every SQL string reaching `QuerySet.raw()`, `Manager.raw()`, `connection.cursor().execute()` / `executemany()`, or `django.db.models.expressions.RawSQL` MUST pass user data only through the `params` argument (list/tuple/dict) — never interpolated. Use unquoted `%s` placeholders; `WHERE col = '%s'` with quotes is injectable. Ban `f-strings`, `%-formatting`, `.format()`, `.join()`, or `+` concatenation on SQL fragments from user input. For LIKE, put wildcards in the param value: `cursor.execute("... WHERE name LIKE %s", ['%' + term + '%'])`.

**Identifier allowlists.** The DB driver can parameterize only VALUES, never IDENTIFIERS. Table names, column names, ORDER BY fields, and sort direction cannot be bound via `params`. Any dynamic identifier from user input MUST be validated against a hard-coded allowlist before use: `column = ALLOWED_COLS[user_key]` (KeyError → 400). Map sort direction explicitly: `{'asc': 'ASC', 'desc': 'DESC'}[user_dir]`.

**`extra()` is a red flag.** `QuerySet.extra()` is deprecated and is a review red flag on sight. Prefer ORM expressions. If `extra()` must stay: user values in `where=` use `%s` with `params=`; values in `select=` use `%s` with `select_params=`. Never quote the placeholder.

**ORDER BY allowlists.** Never pass a raw request value into `QuerySet.order_by()`. Strip/re-derive the leading `-` yourself before checking an allowlist: `if key.lstrip('-') not in ALLOWED_ORDERING: raise`. In DRF, restrict `OrderingFilter` with an explicit `ordering_fields` list on every view; do not ship `ordering_fields = '__all__'`. Never let user input name a `FilteredRelation` alias.

**JSONField lookups.** Access JSON keys via ORM `__` lookup syntax (`.filter(data__somekey=...)`) — parameter-safe. Do NOT construct `HasKey(lhs, rhs)` or `KeyTransform` directly with untrusted data as the lhs. Never build a JSON key path via f-string into `RawSQL`. If keys are dynamic, allowlist them before passing to the lookup.

**Dynamic ORM kwargs.** Do not splat client-controlled dict keys into `filter()`/`exclude()`/`annotate()`. Lookup KEYS name columns and lookups; only VALUES are parameterized. Map a client token to a fixed lookup string: `field = ALLOWED_FILTERS[key]; qs.filter(**{field: value})`. Reject unknown keys with 400. Prefer `django-filter` FilterSet with declared fields over hand-rolled `**kwargs` splatting.

**OS command injection.** Never call `subprocess` with `shell=True` on input built from user/DB/network data. Use list-form with `shell=False`. Ban `os.system()`, `os.popen()`, and `subprocess.*(shell=True)` with interpolated input. Do not pass user input as the executable/first list element even in list form.

**Path traversal.** Never build a filesystem path by joining a base dir with a user-supplied filename. Use `django.utils._os.safe_join(base, *paths)` — raises `SuspiciousFileOperation` when the result escapes base. Sanitize upload filenames with `django.utils.text.get_valid_filename(name)`. Do file I/O through the Storage API; subclasses of `Storage` that override `generate_filename()` MUST call `super().generate_filename()`.

**Email-header / CRLF injection.** Treat `\r`, `\n`, or encoded `%0d/%0a` inside any email header field (Subject, From, Cc, Bcc, Reply-To, display-name) as an injection vector. Django's `EmailMessage` raises `BadHeaderError` (a `ValueError` subclass) on `\n`/`\r` in subject/from_email/recipients — but only when using Django's own mail backend. Code that POSTs a JSON/dict payload to Gmail API, Microsoft Graph, SendGrid, SES, etc. gets ZERO CRLF protection from Django. For external-API paths: before placing any user-derived value in a header or provider payload, either reject (`if '\n' in subject or '\r' in subject: raise ValidationError`) or strip control characters. DRF `CharField(trim_whitespace=True)` strips only leading/trailing whitespace, not interior `\r\n`. DRF `EmailField` validates addresses but not the sibling subject/display-name field. On Django 6.0+, `BadHeaderError` is deprecated and Python's `email` module raises plain `ValueError`; accept either in `try/except`.

Detection:
```
grep -rnE '\.(raw|execute|executemany)\(\s*f"' api/
grep -rnE '\.extra\(' api/
grep -rnE 'order_by\(' api/ | grep -iE 'request\.(GET|POST|query_params|data)'
grep -rnE 'OrderingFilter' api/  # verify ordering_fields is explicit
grep -rnE '\.(filter|exclude|annotate)\(\*\*' api/
grep -rnE 'shell\s*=\s*True' api/
grep -rnE 'os\.path\.join\([^)]*(request|filename|name|upload)' api/
grep -rnE 'HasKey\(|KeyTransform\(' api/
grep -rnE 'MIMEText|MIMEMultipart|send_mail_payload|sendMail' api/  # manual MIME / external API paths
```
Examples: examples/security--sql-injection.md (§N = Nth rule above)

## XSS & template safety

**Autoescape and mark_safe.** Rely on Django's default autoescape for all HTML text interpolation. Every one of the following voids autoescape and MUST be justified as operating on developer-controlled (never user) data: `mark_safe()`, `|safe`, `|safeseq`, `{% autoescape off %}`, custom filters with `is_safe=True`. Only call `mark_safe()` on static literals or output you have already escaped. SafeString is fragile: any `str` operation (strip, upper, slicing, `+` with a plain str) can downgrade it — mark safe as the last step only.

**`format_html`.** Build every HTML fragment in Python with `django.utils.html.format_html(format_string, *args)`. NEVER hand-build HTML with `%`, f-strings, or `.format()` then wrap in `mark_safe`. Use `format_html_join` for repeated fragments. `format_html` escapes for HTML but not for URL schemes — a `javascript:` URL survives.

**Context-specific escaping.** HTML autoescape is NOT sufficient inside `<script>` blocks. To pass server data into JS, use `{{ value|json_script:"elem-id" }}` and read with `JSON.parse(document.getElementById('elem-id').textContent)`. Always quote HTML attribute values in templates — an unquoted attribute like `<div class={{ v }}>` is XSS-exploitable even with autoescape on. For URL contexts (`href`, `src`, `action`), validate/allowlist the scheme before output; a user-supplied `javascript:` or `data:` URL survives HTML escaping. Do NOT interpolate user data into a `<style>` block or inline `style=""` attribute — CSS context is not covered by autoescape and can be used for data exfiltration / JS execution in older engines.

**`strip_tags` is NOT a sanitizer.** `django.utils.html.strip_tags(value)` carries no HTML-safety guarantee. Never `mark_safe(strip_tags(x))`. For user-authored rich HTML, use a dedicated allowlist sanitizer (e.g. `nh3`/`bleach`), then treat the sanitized output as the only thing to `mark_safe`.

**Custom template filters/tags.** A filter that emits HTML markup MUST be registered with `needs_autoescape=True`, take `autoescape` as a parameter, escape inputs via `conditional_escape` when `autoescape` is true, and return `format_html(...)` or `mark_safe(result)`. Set `is_safe=True` ONLY when the filter cannot introduce `< > ' " &`. `simple_tag` output is auto-escaped; other custom `Node.render` tags are NOT.

**CSP.** CSP is defense-in-depth, not a substitute for escaping. On Django 6.0+ use `django.middleware.csp.ContentSecurityPolicyMiddleware` with `SECURE_CSP`. On Django 4.2/5.x use `django-csp`. Avoid `'unsafe-inline'` for `script-src`; use nonces via `CSP.NONCE`. Complement with `XFrameOptionsMiddleware` and `SECURE_CONTENT_TYPE_NOSNIFF = True`.

Detection:
```
grep -rn 'mark_safe' --include='*.py' api/
grep -rn '|safe\b' --include='*.html' api/
grep -rnE 'mark_safe\(.*(\+|%|format|f")' --include='*.py' api/
grep -rn 'strip_tags(' --include='*.py' api/
grep -rnE 'SECURE_CSP|ContentSecurityPolicyMiddleware|CSP_|CSPMiddleware' api/*/settings/*.py
```
Examples: examples/security--xss-template-safety.md (§N = Nth rule above)

## CSRF

**Middleware mechanics.** `django.middleware.csrf.CsrfViewMiddleware` MUST be present in MIDDLEWARE (`check --deploy` flags its absence as `security.W003`). `@csrf_exempt` is a hard red flag — every occurrence needs a documented reason (typically a bearer-token/signed-webhook endpoint, never a session-cookie endpoint).

**CSRF_TRUSTED_ORIGINS.** Every value MUST include a scheme (`https://app.example.com`). Wildcard subdomains: `https://*.example.com`. Only add cross-origin hosts you control. CSRF_COOKIE_SECURE = True (security.W016); CSRF_COOKIE_SAMESITE = 'Lax' (default) or 'Strict'. SameSite='None' requires Secure; 'None' without Secure → browser drops the cookie.

**SPA/AJAX.** For AJAX/fetch under cookie auth, send the token in the `X-CSRFToken` header. Read it via `getCookie('csrftoken')`. Always send with `mode: 'same-origin'`. If `CSRF_USE_SESSIONS=True` or `CSRF_COOKIE_HTTPONLY=True`, read from the DOM (`[name=csrfmiddlewaretoken]`) instead. CSRF tokens ROTATE on login — re-fetch after login/logout.

**DRF interplay.** DRF's `APIView` is `csrf_exempt` at the Django-middleware level; CSRF is enforced only inside `SessionAuthentication.enforce_csrf()` and only for already-session-authenticated requests. Unauthenticated POSTs under SessionAuthentication are not CSRF-checked by default. Set `DEFAULT_PERMISSION_CLASSES` to something restrictive — the DRF default is `AllowAny`.

Detection:
```
grep -rn 'csrf_exempt' --include='*.py' api/
grep -rn 'CsrfViewMiddleware' api/*/settings/*.py
grep -rnE 'CSRF_TRUSTED_ORIGINS' api/*/settings/*.py
grep -rnE 'CSRF_COOKIE_SECURE|CSRF_COOKIE_SAMESITE|SESSION_COOKIE_SECURE' api/*/settings/*.py
python manage.py check --deploy 2>&1 | grep -E 'W003|W016'
```
Examples: examples/security--csrf.md (§N = Nth rule above)

## SSTI

**User input must NEVER reach template source.** Ban passing request data into any of: `django.template.Template(user_string)`, `Engine.from_string(user_string)`, any Jinja2 `Environment.from_string(user_string)` / `Template(user_string)`. Jinja2 SSTI is RCE-grade via `__class__.__mro__.__subclasses__()`. Do not build a template file path from user input for `get_template()`/`select_template()`. Do not construct template source by string-concatenating user data into `{% %}` or `{{ }}` fragments.

User input goes only into the template CONTEXT (variables), where it is treated as data.

For user-provided 'templates' (email/notification customization), use a restricted placeholder mechanism (`str.format` allowlist or `string.Template.safe_substitute`) or a sandboxed engine — not the Django/Jinja compiler on raw input.

The `{% ssi %}` tag was removed in Django 2.0. Any occurrence is a hard reject. Do not pass user-controlled variables as the template name to `{% include var %}` or `{% extends var %}` — resolve through a hard-coded allowlist.

Detection:
```
grep -rnE 'Template\(|from_string\(' --include='*.py' api/
grep -rnE 'from_string\(.*\b(request|body|data|params|GET|POST)\b' --include='*.py' api/
grep -rnE '\{%\s*ssi' api/
grep -rnE '\{%\s*(include|extends)\s+[a-zA-Z_]' api/  # unquoted/variable template name
```
Examples: examples/security--ssti.md (§N = Nth rule above)

## Auth & sessions

**Password validators.** `AUTH_PASSWORD_VALIDATORS` default is an EMPTY LIST — nothing is enforced unless explicitly populated. Require all four startproject validators. Any custom user-creation path that calls `User.set_password()` directly bypasses all validators — flag any `set_password()` not preceded by `validate_password()`.

**Password hashers.** `PASSWORD_HASHERS[0]` is the storage hasher. To adopt Argon2: install `django[argon2]` and put `Argon2PasswordHasher` FIRST. NEVER remove a hasher entry any stored password was hashed with. NEVER add `MD5PasswordHasher` or unsalted hashers to production. Transparent upgrade-on-login re-hashes with the preferred config during `check_password()` on success.

**Session flags.** Set `SESSION_COOKIE_SECURE = True`, `SESSION_COOKIE_HTTPONLY = True`, `CSRF_COOKIE_SECURE = True` in production (all default to False). Set `SESSION_COOKIE_SAMESITE` to 'Lax' or 'Strict'. Do NOT set `SESSION_COOKIE_DOMAIN` to a shared parent domain when untrusted subdomains exist. Do NOT use `SESSION_ENGINE = 'django.contrib.sessions.backends.signed_cookies'` for authenticated apps — the payload is signed but not encrypted, not server-side revocable, and with pickle backends a leaked `SECRET_KEY` is RCE.

**Session rotation.** Route all logins through `django.contrib.auth.login()` — it calls `request.session.cycle_key()` to defeat session fixation. On privilege escalation that does not re-run `login()`, call `cycle_key()` explicitly. After a user changes their own password in a custom view, call `django.contrib.auth.update_session_auth_hash(request, user)` or the session is logged out. Do NOT call `update_session_auth_hash` on an admin-forced reset (that would keep the attacker session alive).

**Login throttling.** Django core has NO login rate-limiting. Require `django-axes` or DRF throttles. With `django-axes`: `AxesStandaloneBackend` MUST be listed FIRST in `AUTHENTICATION_BACKENDS`; omitting it silently disables lockout. Set `AXES_LOCKOUT_PARAMETERS` to lock by username+IP, not IP-only. DRF JWT/token login endpoints must have `ScopedRateThrottle` / `AnonRateThrottle` applied.

**Auth backends.** `authenticate()` tries backends in order and returns on first success. A permissive custom backend placed anywhere in the list can grant access even if ModelBackend would reject. Never use `AllowAllUsersModelBackend` without re-checking `is_active` elsewhere. ModelBackend caches permissions on the user instance after first check; after granting a permission mid-request, re-fetch the user — `refresh_from_db()` does NOT clear `_perm_cache`.

**Permission coverage.** DRF `DEFAULT_PERMISSION_CLASSES` defaults to `['rest_framework.permissions.AllowAny']` — set it globally to `IsAuthenticated`. Object-level auth is NOT automatic: `has_object_permission()` only runs if the view calls `self.check_object_permissions(request, obj)`. Every custom `get_object()` MUST call `check_object_permissions`. On list endpoints, `has_object_permission()` is NEVER called — scope `get_queryset()` instead.

**Timing attacks.** Any equality comparison where one operand is a secret or attacker-influenced authenticator MUST use `django.utils.crypto.constant_time_compare(a, b)` or `hmac.compare_digest(a, b)`. NEVER use `==`, `!=`, `in`, `.startswith()`, or `.endswith()` on session/CSRF tokens, API tokens, password-reset tokens, OTP codes, magic-link tokens, invite/coupon codes, webhook HMAC signatures, or signed-URL signatures. `in` and `.startswith()` are also forbidden — substring/prefix search short-circuits per byte. For membership checks: `any(constant_time_compare(token, t) for t in candidates)`. `constant_time_compare` and `compare_digest` still leak LENGTH — compare fixed-length digests (hexdigests), never raw variable-length secrets.

**Webhook HMAC verification.** Verify signatures against `request.body` (raw bytes), NEVER `request.data` / a re-serialized dict — the HMAC will never match otherwise. Generic pattern: `expected = hmac.new(secret.encode(), request.body, hashlib.sha256).hexdigest()` then `if not constant_time_compare(expected, provided_signature): reject`. For Stripe use `stripe.Webhook.construct_event(payload=request.body, sig_header=..., secret=...)` as the ONLY verification path — do not re-implement it as `if computed_sig == header_sig:`. For GitHub (`X-Hub-Signature-256 = 'sha256=<hex>'`) and Slack (`v0=<hex>`) strip the scheme prefix, recompute the hexdigest, and `constant_time_compare` — never `header.startswith('sha256=' + computed)`. A webhook endpoint that skips other auth (`AllowAny`, `csrf_exempt`) makes the constant-time HMAC compare the sole auth boundary, so a non-constant-time compare there is directly exploitable.

**TOCTOU / race conditions** (cross-ref orm-code.md race rules). Never decrement a numeric balance/quota/seat with the Python read-modify-write pattern. Use a conditional atomic UPDATE: `updated = M.objects.filter(pk=pk, balance__gte=cost).update(balance=F('balance') - cost)` and require `updated == 1`. For multi-field mutations, use `with transaction.atomic():` and `.select_for_update()`. Consume single-use tokens atomically: `claimed = Token.objects.filter(pk=pk, used=False).update(used=True)` then assert `claimed == 1`. `get_or_create()` and `update_or_create()` are atomic ONLY IF the DB enforces uniqueness via a `UniqueConstraint`/`unique_together`/`unique=True`. After an F() save, call `obj.refresh_from_db()` before reading the updated value.

**`select_for_update()` gotchas.** It locks rows ONLY inside an active transaction — outside `with transaction.atomic():` on PostgreSQL it raises `TransactionManagementError`. On SQLite it is a silent NO-OP (no error, no lock), so SQLite-based tests give false confidence. `TestCase` wraps each test in a transaction, so misuse outside `atomic()` never raises there — test lock paths with `TransactionTestCase`, not `TestCase`. Use `select_for_update(skip_locked=True)` (`FOR UPDATE SKIP LOCKED`) for queue/claim patterns so each worker grabs a different unlocked row; `nowait=True` raises immediately instead of blocking (the two are mutually exclusive). `select_for_update()` cannot be applied to the nullable side of an outer join (`select_related('nullable_fk').select_for_update()` raises `NotSupportedError`) — use `of=('self',)` to lock only the base row.

**Permission/authorization TOCTOU.** If a view checks authorization (role, membership, seat entitlement) at the top and then performs the privileged mutation later, and the privilege can be revoked concurrently, re-fetch and re-assert the authorizing row INSIDE the same `transaction.atomic()` as the mutation, ideally with `select_for_update()` on the entitlement row. For "consume one of N entitlements", use a filtered `update()` (`filter(pk=..., used_seats__lt=F('total_seats')).update(used_seats=F('used_seats')+1)` requiring rowcount == 1) — never an in-Python `if used_seats < total_seats` before an unconditional insert. `ATOMIC_REQUESTS` wrapping the view does NOT add row locks. A cached permission decision widens the TOCTOU window — the cached grant may outlive a revocation.

**`durable=True` / `on_commit` correctness.** When you rely on a UNIQUE constraint as the concurrency guard, wrap ONLY the guarded write in an inner `with transaction.atomic():` and put `except IntegrityError` on the OUTSIDE of that block — catching it inside the same atomic block and then running more queries raises `TransactionManagementError`. The inner `atomic()` rolls back to a savepoint so the outer transaction stays usable. Use `durable=True` on the outermost `atomic()` when a `transaction.on_commit(...)` side effect must fire only on a real commit; `on_commit` callbacks do not run if the transaction rolls back.

Detection:
```
grep -rn 'AUTH_PASSWORD_VALIDATORS' --include=*.py
grep -rn 'set_password(' api/ | grep -v test
grep -rn 'PASSWORD_HASHERS' --include=*.py
grep -rn 'SESSION_ENGINE' --include=*.py  # must NOT be signed_cookies
grep -rn 'update_session_auth_hash' api/
grep -rn 'AUTHENTICATION_BACKENDS' --include=*.py  # AxesStandaloneBackend must be index 0
grep -rnE '(token|signature|secret|digest|hmac)\s*(==|!=)' api/ --include='*.py'
grep -rnE '\.hexdigest\(\)\s*(==|!=)' api/ --include='*.py'
grep -rn 'select_for_update' api/ --include='*.py' | grep -v migrations  # verify each is inside transaction.atomic()
grep -rn 'select_for_update' api/ --include='*test*.py'  # lock-path tests must use TransactionTestCase
grep -rnE 'select_related\([^)]*\).*select_for_update|select_for_update.*select_related' api/ --include='*.py'  # nullable-join NotSupportedError risk
grep -rn 'except IntegrityError' api/ --include='*.py' | grep -v test  # verify each is OUTSIDE the atomic() wrapping the write
grep -rn 'on_commit\|durable=True' api/ --include='*.py' | grep -v test
grep -rn 'F(' api/ --include='*.py'  # verify counter decrements use F()
```
Examples: examples/security--auth-sessions.md (§N = Nth rule above)

## Secrets

**SECRET_KEY.** Signs/validates sessions, session auth hash, password-reset tokens, messages, signed cookies, CSRF token secret, and all `django.core.signing` usage. `check --deploy` security.W009 fails if < 50 chars, < 5 unique chars, or prefixed `django-insecure-`. Load from env/secret store — never commit. Rotate with `SECRET_KEY_FALLBACKS`: move the old key into fallbacks, set the new key as `SECRET_KEY`, deploy, then remove the old fallback after sessions/signed tokens using it expire.

**Secrets hygiene.** All secrets (SECRET_KEY, DB passwords, API tokens, AWS keys) MUST come from the environment or a secret manager. A default fallback literal (`os.environ.get('X', 'realsecret')`) is itself a hardcoded credential. Do not log credentials/tokens: audit `logger.*()` / `print` / `repr` of request bodies, `request.POST`, `Authorization` headers. `DEBUG` MUST be False in every deployed environment — with `DEBUG=True` the technical 500 page exposes settings, SQL, and local variables.

**Sensitive variables / traceback leakage.** Decorate custom auth/payment views with `@sensitive_post_parameters('password','token',...)` and `@sensitive_variables('pw','cc',...)` so POST values and locals are redacted in error reports. `SafeExceptionReporterFilter` auto-cleanses settings/META keys matching the regex `API|AUTH|TOKEN|KEY|SECRET|PASS|SIGNATURE|HTTP_COOKIE`. Name your sensitive settings so they MATCH this pattern — settings named without these tokens (e.g. `STRIPE_LIVE`, `MAILGUN_CREDS`) leak cleartext into 500 error emails.

**Signing discipline.** For time-limited tokens use `TimestampSigner` and ALWAYS pass an explicit `max_age` to `unsign()`/`loads()`. ALWAYS pass a distinct, purpose-specific `salt` to every `Signer`/`TimestampSigner`/`dumps`/`loads` call — the default shared salt allows cross-feature token replay. Always catch both `django.core.signing.BadSignature` and `SignatureExpired` around `unsign`/`loads`. Signed output carries NO confidentiality — the payload is base64-readable; never put secrets or PII in `signing.dumps()` output.

Detection:
```
grep -rn 'SECRET_KEY' --include=*.py | grep -v 'os.environ\|os.getenv\|env(\|config('
grep -rn 'django-insecure-' --include=*.py
grep -rn 'SECRET_KEY_FALLBACKS' --include=*.py
grep -rnE '(password|secret|token|api_?key)\s*=\s*[\x27\"][^\x27\"]{6,}' api/ --include=*.py | grep -viE 'os.environ|getenv|env\(|<|placeholder'
grep -rnE 'TimestampSigner|signing\.loads|\.unsign\(' api/ | grep -v 'max_age'
grep -rnE 'signing\.(dumps|loads)|Signer\(' api/ | grep -v 'salt='
python manage.py check --deploy 2>&1 | grep -E 'security\.W009|security\.W025'
```
Examples: examples/security--secrets.md (§N = Nth rule above)

## Headers & deploy gate

**`manage.py check --deploy` as a CI gate.** Run `python manage.py check --deploy --fail-level WARNING --settings=<prod-settings>` in CI and block the deploy on non-zero exit. Default `--fail-level` is ERROR — nearly all deploy security checks emit at WARNING level, so the default silently passes them. Never blanket-add W-codes to `SILENCED_SYSTEM_CHECKS`. Fix, don't silence, the core six: W009 (SECRET_KEY), W018 (DEBUG), W020 (ALLOWED_HOSTS empty), W008 (SECURE_SSL_REDIRECT), W012 (SESSION_COOKIE_SECURE), W016 (CSRF_COOKIE_SECURE).

**W-code → setting map.**
- W004 → `SECURE_HSTS_SECONDS` (roll out small first, e.g. 3600, then 31536000)
- W005 → `SECURE_HSTS_INCLUDE_SUBDOMAINS = True` (only when every subdomain is HTTPS-ready)
- W006 → `SECURE_CONTENT_TYPE_NOSNIFF = True` (default True; W006 fires only if turned off)
- W008 → `SECURE_SSL_REDIRECT = True` (or silence if an upstream LB does the 301)
- W010/W011/W012 → `SESSION_COOKIE_SECURE = True`
- W016 → `CSRF_COOKIE_SECURE = True`
- W018 → `DEBUG = False`
- W019 → `X_FRAME_OPTIONS = 'DENY'` (default, when XFrameOptionsMiddleware is enabled)
- W020 → `ALLOWED_HOSTS` non-empty with explicit domains
- W021 → `SECURE_HSTS_PRELOAD = True` (only after W004+W005 are correct and stable)
- W022 → `SECURE_REFERRER_POLICY` set (default 'same-origin')
- W001/W002/W003 → `SecurityMiddleware` / `XFrameOptionsMiddleware` / `CsrfViewMiddleware` present

HSTS is a one-way commitment: browsers cache it for the full `SECURE_HSTS_SECONDS`. Ship a small value first.

**Proxy SSL header.** Set `SECURE_PROXY_SSL_HEADER = ('HTTP_X_FORWARDED_PROTO', 'https')` ONLY when the proxy unconditionally strips that header from inbound clients. If the header can pass through from a client, `request.is_secure()` becomes attacker-controlled. Enable `USE_X_FORWARDED_HOST = True` ONLY behind a trusted proxy that overwrites the header — otherwise it re-opens host-header poisoning.

**django-csp 4.x migration trap.** django-csp 4.x is a backward-incompatible rewrite: the old per-directive `CSP_*` settings are gone and moved into the two dict settings. Upgrading to 4.x while keeping old `CSP_*` settings silently disables CSP — the old keys are ignored with no error. After upgrading, grep for leftover per-directive settings and migrate them into the dict form.

Detection:
```
python manage.py check --deploy --fail-level WARNING --settings=app.settings.prod
grep -rn "SILENCED_SYSTEM_CHECKS" --include=*.py api/
grep -rn "check --deploy" .circleci/ .github/ Makefile scripts/
grep -nE "SECURE_HSTS_SECONDS|SECURE_SSL_REDIRECT|SECURE_PROXY_SSL_HEADER|USE_X_FORWARDED_HOST" api/app/settings/*.py
grep -rnE '^CSP_[A-Z]' api/*/settings/*.py  # stale django-csp<4 per-directive settings that 4.x silently ignores
```
Examples: examples/security--headers-deploy-gate.md (§N = Nth rule above)

## ALLOWED_HOSTS & host headers

`ALLOWED_HOSTS` must list explicit domains and NEVER contain `'*'` in production. `'*'` disables `get_host()` validation and re-enables host-header injection.

Only `HttpRequest.get_host()` validates the Host header against `ALLOWED_HOSTS`. Reading `request.META['HTTP_HOST']` / `HTTP_X_FORWARDED_HOST` directly bypasses that protection — never build URLs from raw META host values.

Host-header poisoning weaponizes any absolute URL built from the request host — Django's password-reset email uses the request host to build the reset link. Enforced `ALLOWED_HOSTS` + not reading raw host headers closes this.

For absolute links in emails/notifications, prefer `request.build_absolute_uri()` (uses the validated host) or a configured canonical base URL setting.

Detection:
```
grep -rnE "ALLOWED_HOSTS\s*=\s*\[?\s*['\"]\*" api/app/settings/*.py
grep -rnE "META\[['\"]HTTP_HOST|HTTP_X_FORWARDED_HOST" api/
grep -rnE "build_absolute_uri\(" api/
python manage.py check --deploy 2>&1 | grep W020
```
Examples: examples/security--allowed-hosts-host-headers.md (§N = Nth rule above)

## Cookies

Production cookie baseline:
- `SESSION_COOKIE_SECURE = True` and `CSRF_COOKIE_SECURE = True` (both default False)
- `SESSION_COOKIE_HTTPONLY = True` (default True) — keep it; do NOT set `CSRF_COOKIE_HTTPONLY = True` if the SPA reads the CSRF token from the cookie
- `SESSION_COOKIE_SAMESITE` and `CSRF_COOKIE_SAMESITE` default 'Lax' — keep 'Lax' or 'Strict'. Set to 'None' ONLY with `Secure=True` and a genuine cross-site need; 'None' without Secure is rejected by browsers
- Restrict `SESSION_COOKIE_DOMAIN` / `CSRF_COOKIE_DOMAIN` to avoid sharing cookies with untrusted sibling subdomains
- For DRF SPAs on a different origin, configure `CSRF_TRUSTED_ORIGINS` with full origins including scheme (Django 4.0+ requires the scheme, e.g. `https://app.example.com`)

Do NOT use `SESSION_ENGINE = 'django.contrib.sessions.backends.signed_cookies'` — the payload is signed but not encrypted, and there is no server-side revocation on logout. Prefer `'db'` or `'cached_db'`.

Detection:
```
grep -nE "SESSION_COOKIE_(SECURE|HTTPONLY|SAMESITE|DOMAIN)|CSRF_COOKIE_(SECURE|HTTPONLY|SAMESITE|DOMAIN)" api/app/settings/*.py
grep -nE "CSRF_TRUSTED_ORIGINS" api/app/settings/*.py | grep -vE "https?://"  # entries missing scheme
grep -rn 'SESSION_ENGINE' --include=*.py
python manage.py check --deploy 2>&1 | grep -E 'W012|W016'
```
Examples: examples/security--cookies.md (§N = Nth rule above)

## Deserialization

**Pickle bans.** `SESSION_SERIALIZER` MUST be `'django.contrib.sessions.serializers.JSONSerializer'` (the Django default since 4.1 when `PickleSerializer` was removed). NEVER pass `serializer=PickleSerializer` to any signing call. NEVER call `pickle.load`/`pickle.loads`, `cloudpickle`, `dill`, `jsonpickle`, `shelve`, or `marshal.loads` on request-derived, cache-derived, cookie-derived, or otherwise attacker-influenceable bytes. The cache is an untrusted deserialization surface: Django's cache framework pickles values, so an attacker who can write to the cache (unauthenticated Redis/Memcached, shared cache, writable FileBasedCache directory) gets pickle-deserialization RCE. Require AUTH/TLS on Redis/Memcached.

**YAML.** Use `yaml.safe_load()` / `yaml.safe_dump()` or `yaml.load(data, Loader=yaml.SafeLoader)`. NEVER use `yaml.load()` without a Loader, `yaml.unsafe_load()`, or `yaml.full_load()` on untrusted input — `FullLoader`/`UnsafeLoader` instantiate arbitrary Python objects.

**XML.** Do NOT parse externally-sourced XML (uploaded files, webhook payloads, RSS/Atom/SOAP/third-party API responses, request body) with `xml.etree.ElementTree`, `xml.dom.minidom`, `xml.sax`, `xmlrpc`, or `lxml.etree` with default settings. Use `defusedxml` drop-in replacements: `from defusedxml.ElementTree import fromstring, parse`. If `lxml` is used directly, construct an explicit hardened parser: `etree.XMLParser(resolve_entities=False, no_network=True, load_dtd=False, huge_tree=False)` and pass it to every parse call. `resolve_entities=False` is the load-bearing flag (blocks XXE and local-file disclosure); `no_network=True` blocks SSRF via DTD/entity fetch; `huge_tree=False` prevents quadratic memory blowup. `BeautifulSoup(x, 'html.parser')` is NOT an XML parser and is out of scope; `BeautifulSoup(x, 'xml')` or `'lxml-xml'` IS in scope.

Detection:
```
grep -rn 'SESSION_SERIALIZER' api/app/settings/
grep -rnE '\bpickle\.(load|loads)|cPickle|cloudpickle|jsonpickle|shelve\.' api/
grep -rnE 'yaml\.(load|unsafe_load|full_load)\b' api/ | grep -viE 'safe_load|Loader=(yaml\.)?SafeLoader'
grep -rnE 'xml\.etree|ElementTree|minidom|xml\.sax|xmlrpc|lxml' api/ --include='*.py' | grep -vE '/tests/|test_'
grep -rn 'defusedxml' api/ --include='*.py'  # 0 import sites = vendored-but-unused
```
Examples: examples/security--deserialization.md (§N = Nth rule above)

## Open redirect & SSRF

**Open redirects.** Every redirect whose target is influenced by user input (`next=`, `return_to=`, `redirect_uri=`, `?url=`, referer-derived) MUST be validated with `django.utils.http.url_has_allowed_host_and_scheme(url, allowed_hosts, require_https=...)` BEFORE passing to `redirect()`/`HttpResponseRedirect()`. Fall back to a hardcoded safe default when it returns False. Pass a concrete `allowed_hosts` set (e.g. `{request.get_host()}`). On HTTPS deployments set `require_https=True`. Never build redirects by string-concatenating a user value into a Location header. `'//evil.com'` and `'\/\/evil.com'` are protocol-relative and redirect off-site — the helper handles these, but hand-rolled `startswith('/')` checks do not.

**SSRF.** Any server-side HTTP fetch of a user-supplied URL MUST: (1) allowlist the scheme to `{'http', 'https'}` only — reject `file://`, `gopher://`, `ftp://`, `data://`, `dict://`; (2) resolve the hostname to IP(s) and reject any where `not ipaddress.ip_address(ip).is_global` (covers RFC1918, loopback, link-local 169.254/16, IPv6 unique-local, multicast); (3) explicitly block the cloud metadata endpoint `169.254.169.254` and `metadata.google.internal`/`metadata.amazonaws.com`. Disable redirect following: `requests: allow_redirects=False`; `httpx: follow_redirects=False`. ALWAYS set a connect+read timeout. Mitigate DNS rebinding: resolve the host once, validate the resolved IP, then connect to that pinned IP. Enforce a response size cap. Django's `URLValidator` validates syntax only — it does not resolve or block private IPs.

Detection:
```
grep -rnE 'redirect\(|HttpResponseRedirect' api/ | grep -iE 'next|url|return|redirect_uri'
grep -rn 'url_has_allowed_host_and_scheme' api/
grep -rnE 'requests\.(get|post|put|head|request)\(' api/ | grep -v 'timeout='
grep -rnE 'requests\.(get|post|request)\(' api/ | grep -viE 'allow_redirects\s*=\s*False'
grep -rn 'ipaddress' api/
```
Examples: examples/security--open-redirect-ssrf.md (§N = Nth rule above)

## File uploads

**Filename sanitization.** NEVER interpolate a user-supplied filename directly into a stored path. Use `FileField.upload_to` (string prefix or callable) and let `Storage` sanitize — default storage runs names through `django.utils.text.get_valid_filename()`. If you build any path from a user filename yourself, call `get_valid_filename()` and prefer generating an opaque name (`uuid4`). Never pass the raw name to `os.path.join`/`open`. Set `FILE_UPLOAD_PERMISSIONS = 0o644` and `FILE_UPLOAD_DIRECTORY_PERMISSIONS` explicitly. Never store uploads inside the web-server document root as an executable path.

**Content validation.** NEVER trust the client-supplied Content-Type header or file extension. `FileExtensionValidator` checks only the filename extension — combine it with real content inspection. Validate actual content by magic bytes (`python-magic` / libmagic) and, for images, use `validate_image_file_extension` or a DRF `ImageField` (which invoke Pillow). Enforce a maximum decoded image size: `PIL.Image.MAX_IMAGE_PIXELS` (default ~89M px); configure `warnings.simplefilter('error', Image.DecompressionBombWarning)` so the warning becomes a hard failure.

**DoS limits.** Keep `DATA_UPLOAD_MAX_MEMORY_SIZE` at 2.5 MB (or lower). Keep `DATA_UPLOAD_MAX_NUMBER_FIELDS` at 1000. Keep `DATA_UPLOAD_MAX_NUMBER_FILES` at 100 (Django 5.0+). Never set any of these to `None` globally. Enforce reverse-proxy body caps (nginx `client_max_body_size`).

**Serving uploaded files.** Serve user-uploaded content from a distinct top-level or second-level domain (e.g. `example-usercontent.com`), NOT a subdomain of the app. Force download for non-viewer files: `FileResponse(f, as_attachment=True)` or set `Content-Disposition: attachment`. Use signed, short-lived URLs (e.g. `django-storages` signed S3 URLs) for access-controlled files. Never stream via a view that trusts a user-supplied path parameter.

Detection:
```
grep -rnE 'upload_to\s*=' api/
grep -rnE 'os\.path\.join\([^)]*(name|filename|request)' api/
grep -rnE 'FileExtensionValidator|validate_image_file_extension' api/
grep -rnE 'MAX_IMAGE_PIXELS|DecompressionBomb' api/
grep -rnE '(DATA_UPLOAD_MAX_(MEMORY_SIZE|NUMBER_FIELDS|NUMBER_FILES))\s*=\s*None' api/
grep -rnE 'FileResponse|as_attachment|content_disposition_header' api/
```
Examples: examples/security--file-uploads.md (§N = Nth rule above)

## Mass assignment & DRF exposure

**Serializer field allowlists.** Ban `fields = '__all__'` and `exclude = [...]` on any `ModelSerializer`/`ModelForm`. Enumerate `fields = ['id', 'name', ...]` explicitly. Every field that must never be client-writable goes in `Meta.read_only_fields` or is declared `read_only=True`. Server-owned columns — `id`, `pk`, `created_at`/`updated_at`, `owner`/`user` FK, `is_staff`, `is_superuser`, `is_active`, status/role/tier fields, balance/credit fields — MUST be read-only. Secrets must have `write_only=True` or be excluded entirely. `depth = N` on a `ModelSerializer` auto-nests related objects with `__all__`-style exposure — use explicit sub-serializers instead.

**Mass assignment.** NEVER pass `request.data` directly into a model constructor, `Model.objects.create(**request.data)`, `queryset.update(**request.data)`, or `setattr` loops. The only sanctioned write path: `serializer = XSerializer(data=request.data); serializer.is_valid(raise_exception=True); serializer.save()`. Inject server-owned values in `perform_create`: `serializer.save(owner=request.user)`. Any custom `create()`/`update()` that iterates `self.initial_data` instead of `validated_data` re-opens mass assignment.

**Multi-tenant isolation.** List/search/count/aggregate endpoints MUST scope the base queryset to the caller's tenant BEFORE any user-supplied filtering. `has_object_permission()` is NEVER called for list actions. The queryset is the authoritative gate for lists — object permissions are defense-in-depth for detail/write actions only. When the tenant discriminator is absent (empty states, no Broker object, NULL state field), the queryset MUST resolve to `.none()` — never fall through to an unfiltered queryset. Detail reads of an out-of-scope object MUST 404-mask (not 403 — a 403 confirms the id exists). Annotations / `Subquery` / `Exists` / `OuterRef` that reference a related tenant-owned table MUST filter the inner queryset by the caller's tenant too — the outer scope does not propagate into a `Subquery`.

**Relational field scoping.** Every writable relational field (`PrimaryKeyRelatedField`, `SlugRelatedField`) MUST supply a `queryset=` scoped to what the current user may reference, or override `get_queryset()` to filter by `self.context['request'].user`. An unscoped `queryset=Model.objects.all()` on a writable relation is an IDOR.

**Serializer information leaks.** Never include `is_staff`, `is_superuser`, `is_active`, `password`/hash, session/token, or PII of OTHER users in user-facing serializers. Avoid email/username enumeration: login, password-reset, and signup endpoints MUST return an identical response (same status, same body) whether or not the account exists. For object-not-found, return 404 (mask existence), not 403.

**Versioning security parity.** When a security fix changes serializer fields or permissions, apply it across ALL exposed API versions, not just the latest. A deprecated `/v1/` route sharing the vulnerable serializer/view stays exploitable. Audit every version's URLConf and versioned serializer for the same field/permission gap; `permission_classes` and queryset scoping must be identical across versions so a versioning scheme never becomes an authorization bypass.

Detection:
```
grep -rn "fields = ['\"]__all__['\"]" api/ --include=*.py
grep -rn "exclude = " api/ --include=*.py
grep -rnE "\.objects\.(create|update)\(\*\*request\.(data|POST)" api/ --include=*.py
grep -rnE "queryset\s*=\s*[A-Za-z_]+\.objects\.all\(\)" api/ --include=*.py  # unscoped writable relation
grep -rn "def get_queryset" api/ --include=*.py -A 6 | grep 'objects.all()'  # unscoped list
grep -rn "def get_object" api/ --include=*.py -A 12 | grep -L "check_object_permissions"
grep -rniE "does not exist|no user|not found|no account" api/ --include=*.py  # enumeration strings
grep -rnE "v1|v2|version" api/ --include=*urls*.py  # enumerate exposed versions; confirm each carries the fix
```
Examples: examples/security--mass-assignment-drf-exposure.md (§N = Nth rule above)

## CORS, clickjacking, admin & DEBUG

**CORS.** NEVER combine `CORS_ALLOW_ALL_ORIGINS = True` with `CORS_ALLOW_CREDENTIALS = True`. Use `django-cors-headers` with an explicit `CORS_ALLOWED_ORIGINS = ['https://app.example.com', ...]` list. Place `CorsMiddleware` BEFORE `CommonMiddleware` in MIDDLEWARE. Use `CORS_ALLOWED_ORIGIN_REGEXES` only with anchored, dot-escaped patterns — a loose regex can match attacker-controlled hosts. Enable `CORS_ALLOW_PRIVATE_NETWORK = True` only when a public site legitimately must call a private/localhost API; default is False.

**Clickjacking.** `django.middleware.clickjacking.XFrameOptionsMiddleware` must be in MIDDLEWARE and `X_FRAME_OPTIONS = 'DENY'` (the default). Use per-view `@xframe_options_exempt` / `@xframe_options_sameorigin` for the few views that need framing — never globally weaken to 'SAMEORIGIN' to satisfy one embed.

**Django admin hardening.** Relocating the admin URL off `/admin/` is obfuscation, not security. Layer real controls: network IP allowlist (VPN/security group), MFA via `django-otp` / `django-two-factor-auth`, and login rate-limiting via `django-axes`. Django's admin login has NO built-in rate limiting. Keep `SESSION_COOKIE_AGE` short for admin sessions. Admin over plain HTTP is never acceptable.

**API schema/docs in production.** OpenAPI schema and Swagger/ReDoc UIs MUST NOT be publicly reachable. `drf-spectacular`'s `SERVE_PERMISSIONS` defaults to `['rest_framework.permissions.AllowAny']` — override it (e.g. `IsAdminUser`) or set `SPECTACULAR_SETTINGS['SERVE_PERMISSIONS'] = ['rest_framework.permissions.IsAdminUser']`. Disable `BrowsableAPIRenderer` in production `DEFAULT_RENDERER_CLASSES` (leave only `JSONRenderer`).

**DEBUG in production.** `DEBUG = False` in every deployed environment. With `DEBUG=True`, an unhandled exception renders the technical 500 page exposing local variables, the full settings dump, installed apps/versions, SQL queries, and file paths to any visitor. Custom `404.html` / `500.html` / `403.html` / `400.html` templates must exist so error pages never fall back to a debug-style response.

**Exception handler discipline.** A custom `EXCEPTION_HANDLER` MUST NOT put `str(exc)`, tracebacks, or DB error messages into the response body for uncaught/500 errors — return a generic message and log the detail server-side.

Detection:
```
grep -rnE "CORS_ALLOW_ALL_ORIGINS|CORS_ORIGIN_ALLOW_ALL" api/ --include=*.py
grep -rn "CORS_ALLOW_CREDENTIALS" api/ --include=*.py
grep -nE "XFrameOptionsMiddleware|X_FRAME_OPTIONS" api/app/settings/*.py
grep -rn "xframe_options_exempt" api/
grep -rnE "SpectacularAPIView|SpectacularSwaggerView|get_schema_view" api/ --include=*.py
grep -rn "SERVE_PERMISSIONS\|SERVE_PUBLIC" api/ --include=*.py
grep -rn "BrowsableAPIRenderer" api/ --include=*.py
grep -rnE "^DEBUG\s*=\s*True" api/app/settings/*.py
grep -rn "EXCEPTION_HANDLER" api/ --include=*.py
grep -rnE "admin\.site\.urls|path\(['\"]admin/" api/
grep -rnE "django_otp|two_factor|OTPAdminSite|axes|adminrestrict" api/
python manage.py check --deploy 2>&1 | grep -E 'W002|W018|W019'
```
Examples: examples/security--cors-clickjacking-admin-debug.md (§N = Nth rule above)
