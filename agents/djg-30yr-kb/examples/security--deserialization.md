# djg-30yr examples — security.md § Deserialization
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — SESSION_SERIALIZER MUST be JSONSerializer; NEVER pass serializer=PickleSerializer

**Simple — right**
```python
# settings/base.py
INSTALLED_APPS = [
    "django.contrib.contenttypes",
    "django.contrib.auth",
    "django.contrib.sessions",
    "django.contrib.admin",
]

MIDDLEWARE = [
    "django.contrib.sessions.middleware.SessionMiddleware",
]

# Django 4.1+ removed PickleSerializer; JSONSerializer is the only default.
# Leave it explicit so a downgrade or a custom serializer cannot silently re-enable pickle.
SESSION_SERIALIZER = "django.contrib.sessions.serializers.JSONSerializer"
```

**Simple — wrong** — violates: "NEVER pass `serializer=PickleSerializer` to any signing call"
```python
# settings/base.py  # Django 4.1 removed PickleSerializer from django.contrib.sessions.serializers
from django.core import signing
from django.contrib.sessions.serializers import PickleSerializer  # no longer importable in 4.1+

SESSION_SERIALIZER = "django.contrib.sessions.serializers.PickleSerializer"

payload = signing.dumps({"user_id": 42}, serializer=PickleSerializer)
```
Why it fails: `PickleSerializer` wraps `pickle.loads`; a signed value is only HMAC-protected, not encrypted, and if the key ever leaks (DB row, log, backup) a crafted pickled blob yields full deserialization RCE. Fix: use `JSONSerializer` (the Django 4.1+ default) and never hand a `serializer=` to `dumps`/`loads`/`TimestampSigner`.

**Complex — right**
```python
# sessions/views.py
import base64
import hmac
import json
from datetime import timedelta

from django.conf import settings
from django.core import signing
from django.http import HttpResponseBadRequest
from django.utils import timezone
from django.utils.http import url_has_allowed_host_and_scheme

from django.contrib.auth import authenticate, login

from .models import User  # hypothetical app models


def get_signed_exchange(user_id: int) -> str:
    trusted = User.objects.filter(pk=user_id).first()
    if trusted is None:
        raise ValueError("unknown user")
    return signing.dumps(
        {
            "uid": trusted.id,
            "issued": timezone.now().isoformat(),
            "exp": (timezone.now() + timedelta(minutes=15)).isoformat(),
        },
        salt="session-exchange",
    )


def redeem_exchange(request):
    token = request.GET.get("token")
    if not url_has_allowed_host_and_scheme(
        request.GET.get("next", "/"), allowed_hosts={request.get_host()}
    ):
        return HttpResponseBadRequest("bad redirect target")
    try:
        data = signing.loads(token, salt="session-exchange", max_age=900)
    except signing.BadSignature:
        return HttpResponseBadRequest("bad token")
    user = User.objects.filter(pk=data["uid"]).first()
    if user is not None:
        login(request, user)
    return HttpResponseBadRequest("done")
```
Why it works: the exchange token is serialized by Django's default `JSONSigner` (`serializer=JSONSerializer`), so forging a token would require first crafting valid JSON rather than a Python pickle object graph. No pickle is ever produced on this path. Fix: keep the default JSON serializer across every signing call and treat the DB session store as JSON.

**Complex — wrong**
```python
# sessions/views.py
from datetime import timedelta

from django.core import signing
from django.http import HttpResponseBadRequest
from django.utils import timezone

from django.contrib.sessions.serializers import PickleSerializer  # removed in Django 4.1
from django.contrib.auth import login

from .models import User


def issue_trust_token(user_id: int) -> str:
    user = User.objects.filter(pk=user_id).first()
    if user is None:
        raise ValueError("unknown user")
    # Historically done to preserve rich object graph; attacker can send
    # requests.get(...).content crafted with pickle.loads on this trust boundary.
    return signing.dumps({"uid": user.id, "at": timezone.now()}, serializer=PickleSerializer)


def redeem(request):
    token = request.GET.get("token")
    try:
        data = signing.loads(token, serializer=PickleSerializer)
    except Exception:
        return HttpResponseBadRequest("bad token")
    user = User.objects.filter(pk=data["uid"]).first()
    login(request, user)
    return HttpResponseBadRequest("ok")
```
Why it fails: the token is serialized with `PickleSerializer`; Django's signing only guarantees integrity (HMAC), not confidentiality, and the secret key is routinely present in configuration and backups. A leaked key plus a hand-crafted pickle (e.g. via `pickle.dumps` of an `os.system` gadget) means deserialization RCE at the trust boundary. Fix: drop the `serializer=` argument so the call falls back to JSON, and add a fresh `max_age` and a `salt`.

### §2 — NEVER call pickle.load/loads on attacker-influenceable bytes

**Simple — right**
```python
# data/repo.py
import json

from django.conf import settings
from django.core.cache import cache

from .models import ArchiveRow


def read_snapshot(key: str) -> dict:
    raw = cache.get(key)
    if raw is None:
        rows = ArchiveRow.objects.filter(kind="snapshot").order_by("-pk")[:100]
        snapshot = {
            "count": len(rows),
            "ids": [r.pk for r in rows],
            "generated_by": "archive-loader",
        }
        raw = json.dumps(snapshot)
        cache.set(key, raw, timeout=300)
        return snapshot
    return json.loads(raw)
```
Why it works: the cache value is plain JSON, so even a cache-poisoning write yields only a `json.JSONDecodeError`, never object construction. Fix: serialize to JSON, never to Python pickles, on any cache round-trip.

**Simple — wrong** — violates: "NEVER call `pickle.load`/`pickle.loads` ... on request-derived, cache-derived, cookie-derived"
```python
# data/repo.py
import pickle

from django.core.cache import cache


def read_session_attachment(key: str):
    raw = cache.get(key)
    if raw is None:
        return None
    # Unpickling bytes that came from the cache layer.
    return pickle.loads(raw)
```
Why it fails: the cache is an untrusted deserialization surface; Django's cache framework may itself store pickled blobs, and an attacker who can write any key (open Redis on :6379, writable file cache dir) replaces the value with a payload whose `__reduce__` runs arbitrary code at `pickle.loads`. Fix: store and load JSON or use Django's signed/gated formats; never `pickle.*` on cache, cookie, or request bytes.

**Complex — right**
```python
# import/imports.py
import csv
import io

from django.core.cache import cache
from django.db import transaction

from .models import LedgerEntry  # hypothetical


def ingest_rows_buffer(blob: bytes, job_id: str) -> int:
    cache_key = f"import:{job_id}"
    existing = cache.get(cache_key, [])
    text = blob.decode("utf-8-sig")
    reader = csv.DictReader(io.StringIO(text))
    new_rows = []
    with transaction.atomic():
        for idx, row in enumerate(reader):
            entry = LedgerEntry.objects.create(
                ref=row.get("ref"),
                gross=row.get("gross"),
                net=row.get("net"),
                source=job_id,
            )
            new_rows.append({"id": entry.pk, "ref": entry.ref})
    cache.set(cache_key, existing + new_rows, timeout=1800)
    return len(new_rows)


def resume_from_cache(job_id: str) -> list[dict]:
    rows = cache.get(f"import:{job_id}")
    if rows is None:
        return []
    # rows is a list of dicts from csv.DictReader — safe to cache and reload.
    return rows
```
Why it works: the parse happens from an explicit `csv.DictReader`, and the cache stores plain dicts that Django serializes as JSON strings. No code path turns user bytes into a Python object graph via pickle. Fix: prefer text-based formats (CSV/JSON) and keep them out of any pickle-capable container.

**Complex — wrong**
```python
# import/imports.py
import pickle

from django.core.cache import cache
from django.db import transaction

from .models import LedgerEntry


def ingest_rows_pickle(blob: bytes, job_id: str) -> int:
    # User uploads a binary blob; the naive way to restore a previous structure.
    object_graph = pickle.loads(blob)  # attacker-controlled bytes
    count = 0
    with transaction.atomic():
        for row in object_graph:
            LedgerEntry.objects.create(**row)
            count += 1
    cache.set(f"import:{job_id}", pickle.dumps(object_graph), timeout=1800)
    return count
```
Why it fails: `blob` comes straight from an upload, so the entire `pickle.loads` runs attacker-supplied bytecode; a crafted graph executes during rule evaluation of any class with a `__reduce__` (for example `os.system`). The follow-on `pickle.dumps` then stores an equally hostile graph in the cache for later deserialization. Fix: replace the binary structure with CSV/JSON parsing; never accept pickle from any request, cache, or cookie.

### §3 — Cache is untrusted deserialization surface; require AUTH/TLS

**Simple — right**
```python
# settings/prod.py
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        "LOCATION": "rediss://default:${REDIS_PASSWORD}@redis.internal:6379/0",
        "OPTIONS": {
            "ssl_cert_reqs": "required",  # require valid TLS chain on rediss://
            "parser_class": "redis.connection.HiredisParser",
        },
        "KEY_PREFIX": "prod",
        "TIMEOUT": 300,
    }
}
```
Why it works: `rediss://` forces TLS, the password forces AUTH, and `ssl_cert_reqs='required'` prevents a stripped-to-plaintext MITM from writing cache keys. An unauthenticated cache store never accepts an attacker write in the first place. Fix: always terminate Redis behind AUTH (or a network ACL) and TLS; never expose `:6379` without auth.

**Simple — wrong** — violates: "require AUTH/TLS on Redis/Memcached"
```python
# settings/base.py
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.redis.RedisCache",
        # Plaintext, no password — reachable on the default port from any
        # instance on the network that can reach the server.
        "LOCATION": "redis://10.0.0.15:6379/0",
    }
}
```
Why it fails: the Redis endpoint is plaintext and unauthenticated, so Django's pickling of values in the cache lets any network-local writer plant a malicious pickled value that is later deserialized server-side. Fix: add AUTH and TLS (`rediss://` with a password) and restrict the port via a security group / `iptables`.

**Complex — right**
```python
# rates/views.py
import hmac
import json

from django.conf import settings
from django.core.cache import cache
from django.http import JsonResponse

from .services import fetch_quotes  # hypothetical external API call


def quotes(request, symbol: str):
    key = f"rates:{symbol}"
    blob = cache.get(key)
    if blob is not None:
        return JsonResponse(json.loads(blob))
    data = fetch_quotes(symbol)
    cache.set(key, json.dumps(data), timeout=60)
    return JsonResponse(data)
```
Why it works: the Redis cluster requires AUTH/TLS (network side), and the app only ever stores JSON under `json.dumps`, so even a compromised-but-now-authenticated writer produces only JSON parse errors. Fix: combine network auth/TLS (rule host-side invariant) with JSON-only round-trips.

**Complex — wrong**
```python
# rates/views.py
from django.core.cache import cache
from django.http import JsonResponse

from .services import fetch_quotes  # hypothetical external API call


def quotes(request, symbol: str):
    key = f"rates:{symbol}"
    blob = cache.get(key)
    if blob is not None:
        # Unknown provenance: anything that wrote this key before a
        # mis-configuration could have put a pickle here.
        import pickle

        return JsonResponse(pickle.loads(blob))  # cache-derived bytes
    data = fetch_quotes(symbol)
    cache.set(key, data, timeout=60)
    return JsonResponse(data)
```
Why it fails: the cache holds raw Python objects the framework may pickle, and the handler blindly `pickle.loads` every cache hit. If Redis is reachable without AUTH/TLS (or a shared/file cache is writable), an arbitrary key write becomes RCE. Fix: force AUTH+TLS on the store AND stop calling `pickle.loads` on cache data; store `json.dumps(data)` instead.

### §4 — YAML: use yaml.safe_load(); NEVER yaml.load() without Loader

**Simple — right**
```python
# config/loader.py
import yaml
from pathlib import Path


def load_config(path: Path) -> dict:
    text = Path(path).read_text(encoding="utf-8")
    # Default Loader is FullLoader (constructs arbitrary objects) — never that.
    return yaml.safe_load(text)
```
Why it works: `safe_load` uses `SafeLoader`, which constructs only plain scalars, lists, dicts, and a small allowlist — never class instances. Fix: always `yaml.safe_load` (or `yaml.load(data, Loader=yaml.SafeLoader)`).

**Simple — wrong** — violates: "NEVER use `yaml.load()` without a Loader"
```python
# config/loader.py
import yaml
from pathlib import Path


def load_config(path: Path) -> dict:
    text = Path(path).read_text(encoding="utf-8")
    return yaml.load(text)  # default FullLoader instantiates arbitrary objects
```
Why it fails: the default loader is `FullLoader`, which resolves arbitrary YAML tags to real class constructions; a value like `!!python/object/apply:os.system ["cat /etc/passwd"]` executes on load. Fix: pass `Loader=yaml.SafeLoader` (or call `yaml.safe_load`).

**Complex — right**
```python
# rules/validate.py
import yaml

from django.core.exceptions import ValidationError

ALLOWED_KEYS = {"name", "enabled", "threshold", "notify"}


def parse_rule_text(text: str) -> dict:
    try:
        data = yaml.safe_load(text)
    except yaml.YAMLError as exc:
        raise ValidationError(f"invalid rule yaml: {exc}") from exc
    if not isinstance(data, dict):
        raise ValidationError("rule root must be a mapping")
    unknown = set(data) - ALLOWED_KEYS
    if unknown:
        raise ValidationError(f"unknown keys: {sorted(unknown)}")
    return data
```
Why it works: `yaml.safe_load` guarantees the returned value is a plain `dict`/`list`/scalar graph with no object instantiation, so "unknown keys" is a real schema concern rather than a smoke screen for `__reduce__`. Fix: enforce `safe_load` plus an explicit allowlist of expected keys.

**Complex — wrong**
```python
# rules/validate.py
import yaml

from django.core.exceptions import ValidationError

ALLOWED_KEYS = {"name", "enabled", "threshold", "notify"}


def parse_rule_upload(blob: bytes) -> dict:
    text = blob.decode("utf-8")
    # Uploaded policy documents parsed with the default loader.
    data = yaml.load(text)  # FullLoader constructs arbitrary classes
    data = data or {}
    if not isinstance(data, dict):
        raise ValidationError("rule root must be a mapping")
    unknown = set(data) - ALLOWED_KEYS
    if unknown:
        raise ValidationError(f"unknown keys: {sorted(unknown)}")
    return data
```
Why it fails: the bytes come from a user upload and `yaml.load` without a `Loader` defaults to `FullLoader`, which instantiates tagged classes before the schema check ever runs — so an arbitrary-object payload executes before any key validation. Fix: call `yaml.safe_load(text)` so only plain data structures survive to the allowlist check.

### §5 — XML: do NOT parse external XML with stdlib; use defusedxml

**Simple — right**
```python
# xmlin/ingest.py
from defusedxml.ElementTree import fromstring  # drop-in for xml.etree.ElementTree


def extract_title(blob: bytes) -> str:
    root = fromstring(blob)  # resolve_entities=False by default
    node = root.find(".//title")
    return node.text if node is not None else ""
```
Why it works: `defusedxml.ElementTree.fromstring` defaults to `resolve_entities=False` and rejects entity-extension and expansion attacks, so an XXE payload yields a `DefusedXmlException` instead of a file read. Fix: import `fromstring`/`parse` from `defusedxml.ElementTree`, not the stdlib.

**Simple — wrong** — violates: "Do NOT parse externally-sourced XML with default stdlib"
```python
# xmlin/ingest.py
from xml.etree.ElementTree import fromstring  # stdlib default expands entities


def extract_title(blob: bytes) -> str:
    root = fromstring(blob)
    node = root.find(".//title")
    return node.text if node is not None else ""
```
Why it fails: stdlib `ElementTree` resolves external entities and supports entity expansion out of the box, so an uploaded doc with `<!DOCTYPE foo [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>` discloses local files or triggers a billion-laughs memory blowup. Fix: parse with `defusedxml.ElementTree` instead of the stdlib module.

**Complex — right**
```python
# webhooks/inbound.py
from lxml import etree

BLOCKED_TYPES = {"link", "sub", "meta"}


def hardened_parse(blob: bytes) -> etree._Element:
    # Construct one explicitly hardened parser and reuse it for every parse.
    parser = etree.XMLParser(
        resolve_entities=False,
        no_network=True,
        load_dtd=False,
        huge_tree=False,
    )
    return etree.fromstring(blob, parser=parser)


def handle_webhook(body: bytes) -> dict:
    root = hardened_parse(body)
    return {ch.tag: ch.text for ch in root if ch.tag not in BLOCKED_TYPES}
```
Why it works: every DTD/entity feature that drives XXE, SSRF, and quadratic blowup is disabled at the parser level, so `resolve_entities=False` (load-bearing) means a `<!ENTITY>` can never read a file and `no_network=True` blocks any entity-fetch HTTP. Fix: hand every lxml call the same hardened `XMLParser`.

**Complex — wrong**
```python
# webhooks/inbound.py
from lxml import etree


def handle_webhook(body: bytes) -> dict:
    # Default lxml parser resolves entities and fetches external DTDs.
    root = etree.fromstring(body)
    return {ch.tag: ch.text for ch in root if ch.tag is not None}
```
Why it fails: the default lxml parser resolves external entities and will fetch network or local resources named in a DOCTYPE, so the webhook body can read local files, pivot an SSRF through the entity fetch, or expand entities until memory runs out. Fix: pass an explicit `etree.XMLParser(resolve_entities=False, no_network=True, load_dtd=False, huge_tree=False)` to every parse call.
