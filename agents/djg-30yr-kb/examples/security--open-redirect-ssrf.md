# djg-30yr examples — security.md § Open redirect & SSRF
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Every redirect influenced by user input MUST be validated with url_has_allowed_host_and_scheme()
**Simple — right**
```python
from django.http import HttpResponseRedirect
from django.utils.http import url_has_allowed_host_and_scheme


def after_login(request):
    next_url = request.GET.get("next", "/")
    if not url_has_allowed_host_and_scheme(
        next_url, allowed_hosts={request.get_host()}, require_https=request.is_secure()
    ):
        next_url = "/"
    return HttpResponseRedirect(next_url)
```
**Simple — wrong** — violates: "Every redirect whose target is influenced by user input must be validated ... BEFORE passing to redirect"
```python
from django.http import HttpResponseRedirect


def after_login(request):
    next_url = request.GET.get("next", "/")
    return HttpResponseRedirect(next_url)
```
Why it fails: `next` is echoed straight into the `Location` header, so `?next=//evil.com` (protocol-relative) or `?next=https://evil.com` redirects the victim off-site; hand-rolled guards cannot catch `'//'` and `'\/\/'` forms. Fix: validate with `url_has_allowed_host_and_scheme` against `{request.get_host()}` and fall back to `"/"`.

**Complex — right**
```python
from django.conf import settings
from django.http import HttpResponseRedirect
from django.views.decorators.cache import never_cache
from django.views.decorators.csrf import csrf_exempt
from django.utils.http import url_has_allowed_host_and_scheme


@csrf_exempt
@never_cache
def sso_callback(request):
    redirect_to = request.POST.get("redirect_uri", settings.LOGIN_LANDING_URL)
    if not url_has_allowed_host_and_scheme(
        redirect_to,
        allowed_hosts={request.get_host(), settings.PUBLIC_HOST},
        require_https=True,
    ):
        redirect_to = settings.LOGIN_LANDING_URL
    return HttpResponseRedirect(redirect_to)
```
**Complex — wrong** — violates: "Never build redirects by string-concatenating a user value into a Location header"
```python
from django.http import HttpResponse
from django.views.decorators.csrf import csrf_exempt


@csrf_exempt
def sso_callback(request):
    redirect_to = request.POST.get("redirect_uri")
    response = HttpResponse(status=302)
    response["Location"] = "/auth/" + redirect_to
    return response
```
Why it fails: the user value is spliced into the header, so `redirect_uri=../../evil.com` or an absolute/double-slash value lands the browser off-domain; the leading `/auth/` prefix is cosmetic. Fix: validate with `url_has_allowed_host_and_scheme` and `HttpResponseRedirect`, falling back to a hardcoded default.

### §2 — SSRF: allowlist scheme to http/https only; resolve hostname and reject non-global IPs; block metadata
**Simple — right**
```python
import ipaddress
import socket

import requests


def fetch(url, timeout=5.0):
    parsed = requests.utils.urlparse(url)
    if parsed.scheme not in {"http", "https"}:
        raise ValueError("scheme not allowed")
    host = parsed.hostname
    if host in {"metadata.google.internal", "metadata.amazonaws.com"}:
        raise ValueError("metadata endpoint blocked")
    ips = socket.getaddrinfo(host, parsed.port or (443 if parsed.scheme == "https" else 80))
    for _family, _type, _proto, _canon, sockaddr in ips:
        ip = sockaddr[0]
        if ipaddress.ip_address(ip).is_private or ipaddress.ip_address(ip).is_loopback:
            raise ValueError("non-global IP blocked")
    return requests.get(url, timeout=timeout, allow_redirects=False)
```
**Simple — wrong** — violates: "allowlist the scheme to http/https only — reject file://, gopher://, ftp://, data://, dict://"
```python
import requests


def fetch(url, timeout=5.0):
    return requests.get(url, timeout=timeout, allow_redirects=False)
```
Why it fails: `requests.get("file:///etc/passwd")` and `gopher://`/`dict://` schemes are honored by the client or its transport, and no IP resolution blocks RFC1918/loopback targets such as `http://169.254.169.254/latest/meta-data/`. Fix: gate the scheme to `{"http","https"}`, resolve the host, and reject any resolved IP that is not `is_global`.

**Complex — right**
```python
import ipaddress
import socket
from urllib.parse import urlparse

import requests
from django.core.validators import URLValidator
from django.core.exceptions import ValidationError
from django.utils.functional import cached_property


class SafeFetcher:
    BLOCKED_HOSTS = {"metadata.google.internal", "metadata.amazonaws.com"}

    def __init__(self):
        self._validate = URLValidator()

    @cached_property
    def _pinned_ip(self):
        return None  # populated per-request in fetch

    def _resolve_pinned(self, host, port):
        info = socket.getaddrinfo(host, port)
        addresses = []
        for _family, _type, _proto, _canon, sockaddr in info:
            raw = sockaddr[0]
            ip = ipaddress.ip_address(raw)
            if ip.is_global and raw not in {"169.254.169.254"}:
                addresses.append(raw)
        addresses = list(dict.fromkeys(addresses))
        if not addresses:
            raise ValueError("no globally routable address")
        return addresses[0]

    def fetch(self, url, timeout=5.0):
        try:
            self._validate(url)
        except ValidationError as exc:
            raise ValueError("invalid url") from exc
        parsed = urlparse(url)
        if parsed.scheme not in {"http", "https"}:
            raise ValueError("scheme not allowed")
        if parsed.hostname in self.BLOCKED_HOSTS:
            raise ValueError("metadata endpoint blocked")
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        pinned = self._resolve_pinned(parsed.hostname, port)
        # connect to the pinned IP, forwarding the original Host for TLS/SNI
        response = requests.get(
            url.replace(parsed.hostname, pinned),
            headers={"Host": parsed.hostname},
            timeout=timeout,
            allow_redirects=False,
        )
        return response
```
**Complex — wrong** — violates: "resolve the hostname to IP(s) and reject any where not ipaddress.ip_address(ip).is_global"
```python
import requests
from django.core.validators import URLValidator
from django.core.exceptions import ValidationError


def fetch_avatar(url):
    URLValidator()(url)  # syntax-only validation
    return requests.get(url, timeout=5.0, allow_redirects=False).content
```
Why it fails: `URLValidator` checks syntax only and cannot see the resolved address, so `http://127.0.0.1:8000/admin/` or `http://169.254.169.254/latest/meta-data/` passes validation and lets the server read internal endpoints. Fix: resolve the host to IPs and reject any that are not `ipaddress.ip_address(ip).is_global`, and block the metadata IP explicitly.

### §3 — SSRF disable redirect following; always set connect+read timeout; enforce response size cap
**Simple — right**
```python
import requests

MAX_BYTES = 2 * 1024 * 1024


def fetch(url):
    with requests.get(url, timeout=(3.0, 10.0), allow_redirects=False, stream=True) as r:
        r.raise_for_status()
        content = b""
        for chunk in r.iter_content(chunk_size=8192):
            content += chunk
            if len(content) > MAX_BYTES:
                raise ValueError("response too large")
        return content
```
**Simple — wrong** — violates: "ALWAYS set a connect+read timeout"
```python
import requests


def fetch(url):
    return requests.get(url).content
```
Why it fails: no `timeout` means a slow or stalled peer holds the worker thread open indefinitely, tying up concurrency slots. Fix: pass a `timeout=(connect, read)` tuple and cap the decoded body size.

**Complex — right**
```python
import requests
from django.conf import settings


class ExternalLinkPreview:
    MAX_BYTES = settings.LINK_PREVIEW_MAX_BYTES  # 512_000

    def fetch_preview(self, url):
        # connect timeout 2s, read timeout 5s; never follow the attacker's chain
        resp = requests.get(
            url,
            timeout=(2.0, 5.0),
            allow_redirects=False,
            stream=True,
            headers={"User-Agent": "preview-bot/1.0"},
        )
        with resp:
            if resp.status_code >= 400:
                raise ValueError("upstream error")
            if "content-length" in resp.headers:
                try:
                    if int(resp.headers["content-length"]) > self.MAX_BYTES:
                        raise ValueError("response too large")
                except ValueError:
                    raise
            body = b""
            for chunk in resp.iter_content(chunk_size=16384):
                body += chunk
                if len(body) > self.MAX_BYTES:
                    raise ValueError("response too large")
            return {"url": resp.url, "body": body[: self.MAX_BYTES]}
```
**Complex — wrong** — violates: "disable redirect following ... enforce a response size cap"
```python
import requests


def link_preview(url):
    resp = requests.get(url, timeout=5.0, stream=True)  # redirects followed by default
    body = b""
    for chunk in resp.iter_content(chunk_size=65536):
        body += chunk
    return {"url": resp.url, "body": body}
```
Why it fails: default `allow_redirects=True` lets the peer chain you through `http://169.254.169.254/`, turning the initial allowlist check (if any) into a no-op once the first hop returns a Location to a private address; the unbounded body accumulates memory. Fix: set `allow_redirects=False`, pass both `connect` and `read` timeouts, and cap the response size while streaming.
