# djg-30yr examples — security.md § XSS & template safety
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Rely on Django's default autoescape; mark_safe/|safe/{% autoescape off %} must be justified
**Simple — right**
```python
from django.shortcuts import render
from django.db import models


class Announcement(models.Model):
    title = models.CharField(max_length=200)
    message = models.TextField()


def index(request):
    items = Announcement.objects.order_by("-id")[:5]
    return render(request, "announcements/index.html", {"items": items})
```
```html
{# templates/announcements/index.html — autoescape is on by default #}
{% for item in items %}
  <h2>{{ item.title }}</h2>
  <p>{{ item.message }}</p>
{% endfor %}
```
**Simple — wrong** — violates: "Every one of the following voids autoescape ... MUST be justified as operating on developer-controlled (never user) data"
```python
from django.shortcuts import render
from django.utils.safestring import mark_safe
from django.db import models


class Announcement(models.Model):
    message = models.TextField()


def index(request):
    item = Announcement.objects.last()
    body = mark_safe(item.message)  # user-authored text promoted to raw HTML
    return render(request, "announcements/index.html", {"body": body})
```
```html
{# templates/announcements/index.html #}
<div>{{ body }}</div>
```
Why it fails: `mark_safe` on a user field lifts the stored `Text` into a `SafeString`, so autoescape is skipped and the browser parses any HTML the user typed. Fix: drop the `mark_safe` wrapper and let the template's default autoescape interpolate `{{ item.message }}`.
**Complex — right**
```python
from django.db import models
from django.shortcuts import render


class ProfileNote(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="profile_notes")
    body = models.CharField(max_length=1000)


def team_digest(request):
    notes = ProfileNote.objects.filter(owner__is_active=True)[:20]
    for note in notes:
        note.display = note.body  # rendered through template autoescape only
    return render(request, "team/digest.html", {"notes": notes})
```
```html
{# templates/team/digest.html #}
<ul>
  {% for note in notes %}
    <li class="note" data-owner="{{ note.owner_id }}">{{ note.body }}</li>
  {% endfor %}
</ul>
```
**Complex — wrong** — violates: "Only call mark_safe() on static literals or output you have already escaped"
```python
from django.db import models
from django.shortcuts import render
from django.utils.safestring import mark_safe


class ProfileNote(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="profile_notes")
    body = models.CharField(max_length=1000)


def team_digest(request):
    notes = ProfileNote.objects.filter(owner__is_active=True)[:20]
    wrapped = []
    for note in notes:
        wrapped.append(mark_safe(f"<p>{note.body}</p>"))  # hand-built HTML promoted raw
    return render(request, "team/digest.html", {"notes": wrapped})
```
```html
{# templates/team/digest.html #}
<ul>
  {% for note in notes %}
    <li>{{ note }}</li>  <!-- note is a SafeString: raw override of autoescape -->
  {% endfor %}
</ul>
```
Why it fails: an unescaped string is promoted to `SafeString` before the template renders, so each user `body` is emitted verbatim as HTML. Fix: render the model field directly under autoescape (or build the fragment with `format_html`) and drop `mark_safe`.

### §2 — Build every HTML fragment with format_html(); NEVER hand-build HTML with % or f-strings then mark_safe
**Simple — right**
```python
from django.utils.html import format_html
from django.shortcuts import render


def help_page(request):
    tagline = "Welcome"
    banner = format_html('<p class="hero">{}</p>', tagline)
    return render(request, "help/index.html", {"banner": banner})
```
**Simple — wrong** — violates: "NEVER hand-build HTML with %, f-strings, or .format() then wrap in mark_safe"
```python
from django.utils.safestring import mark_safe
from django.shortcuts import render


def help_page(request):
    query = request.GET.get("q", "")
    banner = mark_safe('<p class="hero">Results for: %s</p>' % query)
    return render(request, "help/index.html", {"banner": banner})
```
Why it fails: the user-supplied search term is spliced into an HTML string with `%` and the whole thing marked safe, so `<script>` in `q` executes. Fix: pass the value through `format_html`, which escapes each argument and only then marks the assembled fragment safe.
**Complex — right**
```python
from django.utils.html import format_html, format_html_join
from django.db.models import Q
from django.contrib.auth import get_user_model
from django.shortcuts import render


def roster_card(roster):
    heads = format_html('<span class="card-title">{}</span>', roster.name)
    members = get_user_model().objects.filter(
        Q(profile__roster=roster) | Q(groups__name="roster-members")
    ).distinct()[:50]
    rows = format_html_join(
        "\n",
        '<li>{}</li>',
        ((format_html("<b>{}</b>", m.get_full_name()),) for m in members),
    )
    return format_html('<div class="roster">{}{}</div>', heads, format_html("<ul>{}</ul>", rows))
```
**Complex — wrong** — violates: "NEVER hand-build HTML with %, f-strings, or .format() then wrap in mark_safe"
```python
from django.utils.safestring import mark_safe
from django.db.models import Q
from django.contrib.auth import get_user_model


def roster_card(roster):
    members = get_user_model().objects.filter(
        Q(profile__roster=roster) | Q(groups__name="roster-members")
    ).distinct()[:50]
    lis = "".join(
        "<li><b>%s</b></li>" % m.get_full_name() for m in members
    )
    return mark_safe('<div class="roster"><span class="card-title">%s</span><ul>%s</ul></div>'
                     % (roster.name, lis))
```
Why it fails: display names and roster names are interpolated into HTML source with `%` inside a single `mark_safe`, compounding unescaped user data into markup. Fix: rebuild with `format_html`/`format_html_join` so every argument is escaped and the assembled block is the last safe step.

### §3 — HTML autoescape NOT sufficient inside <script> blocks; use {{ value|json_script }} for server data
**Simple — right**
```python
from django.shortcuts import render


def dashboard(request):
    series = [1, 2, 3, 4]
    return render(request, "dashboard/index.html", {"series": series})
```
```html
{# templates/dashboard/index.html #}
{{ series|json_script:"chart-data" }}
<script>
  const data = JSON.parse(document.getElementById("chart-data").textContent);
  renderChart(data);
</script>
```
**Simple — wrong** — violates: "To pass server data into JS, use {{ value|json_script }} ... HTML autoescape is NOT sufficient inside <script>"
```python
from django.shortcuts import render


def dashboard(request):
    series = [1, 2, 3, 4]
    return render(request, "dashboard/index.html", {"series": series})
```
```html
{# templates/dashboard/index.html #}
<script>
  const data = [{% for v in series %}{{ v }},{% endfor %}];
  renderChart(data);
</script>
```
Why it fails: autoescape HTML-encodes entities but does not protect the `</script>` boundary; a value containing `</script><script>...` terminates the block and injects new JS. Fix: emit `{{ series|json_script:"chart-data" }}` and decode with `JSON.parse` on the script element's text.
**Complex — right**
```python
from django.db import models
from django.shortcuts import render
import json


class RoutePoint(models.Model):
    route = models.ForeignKey("Route", on_delete=models.CASCADE, related_name="points")
    label = models.CharField(max_length=100)
    lat = models.FloatField()
    lng = models.FloatField()


def route_map(request, route_id):
    points = RoutePoint.objects.filter(route_id=route_id).order_by("id")
    payload = [{"label": p.label, "lat": p.lat, "lng": p.lng} for p in points]
    return render(request, "routes/map.html", {"payload": payload})
```
```html
{# templates/routes/map.html #}
{{ payload|json_script:"route-points" }}
<script>
  const points = JSON.parse(document.getElementById("route-points").textContent);
  points.forEach((p) => map.addMarker(p.label, p.lat, p.lng));
</script>
```
**Complex — wrong** — violates: "Always quote HTML attribute values in templates — an unquoted attribute ... is XSS-exploitable even with autoescape on"
```python
from django.shortcuts import render


def route_map(request, route_id):
    mode = request.GET.get("mode", "view")
    return render(request, "routes/map.html", {"mode": mode})
```
```html
{# templates/routes/map.html — unquoted attribute feeds a URL scheme #}
<a href={{ mode }}/>Open map</a>
```
Why it fails: autoescape does not quote the attribute, and the value is interpolated into an href context where a `javascript:` string survives HTML escaping. Fix: always quote template attributes (`href="{{ mode }}"`) and validate or allowlist the URL scheme before output.

### §4 — strip_tags is NOT a sanitizer; never mark_safe(strip_tags(x)); use dedicated allowlist sanitizer
**Simple — right**
```python
from django.shortcuts import render
from django.db import models
import nh3


class Bio(models.Model):
    user = models.OneToOneField("auth.User", on_delete=models.CASCADE, related_name="bio")
    html = models.TextField(default="")


def profile(request, user_id):
    bio = Bio.objects.get_or_create(user_id=user_id)[0]
    cleaned = nh3.clean(bio.html)  # allowlist sanitizer
    return render(request, "profiles/show.html", {"cleaned": cleaned})
```
```html
{# templates/profiles/show.html #}
<div class="bio">{{ cleaned|safe }}</div>
```
**Simple — wrong** — violates: "Never mark_safe(strip_tags(x))"
```python
from django.shortcuts import render
from django.utils.html import strip_tags
from django.utils.safestring import mark_safe


def profile(request):
    raw = request.POST.get("bio", "")
    # strip_tags is NOT a sanitizer; the result is marked safe anyway
    return render(request, "profiles/show.html", {"bio": mark_safe(strip_tags(raw))})
```
Why it fails: `strip_tags` uses a regex heuristic and does not normalize entities or neutralize attribute/event-handler context; `mark_safe(strip_tags(x))` still renders attacker-crafted markup. Fix: run the user HTML through a dedicated allowlist sanitizer such as `nh3`/`bleach`, then treat only its output as safe.
**Complex — right**
```python
from django.db import models
from django.shortcuts import render
import nh3


ALLOWED_TAGS = {"p", "strong", "em", "ul", "ol", "li", "a", "code", "pre", "blockquote", "br"}
ALLOWED_ATTRS = {"a": {"href", "title"}}


class Comment(models.Model):
    author = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="comments")
    body = models.TextField()


def thread(request, post_id):
    comments = Comment.objects.filter(author__is_active=True).order_by("id")
    sanitized = []
    for c in comments:
        sanitized.append((c.author_id, nh3.clean(c.body, tags=ALLOWED_TAGS, attributes=ALLOWED_ATTRS)))
    return render(request, "forums/thread.html", {"comments": sanitized})
```
**Complex — wrong** — violates: "Never mark_safe(strip_tags(x))"
```python
from django.db import models
from django.utils.html import strip_tags
from django.utils.safestring import mark_safe


class Comment(models.Model):
    author = models.ForeignKey("auth.User", on_delete=models.CASCADE, related_name="comments")
    body = models.TextField()


def thread(request, post_id):
    comments = Comment.objects.filter(author__is_active=True).order_by("id")
    rendered = [(c.author_id, mark_safe(strip_tags(c.body))) for c in comments]
    return render(request, "forums/thread.html", {"comments": rendered})
```
Why it fails: each comment body is passed to regex-based `strip_tags` then promoted to a `SafeString`, so the template emits the unescaped remainder verbatim and event-handler/entity attacks survive. Fix: sanitize with `nh3.clean(c.body, tags=..., attributes=...)` and mark safe only that output.

### §5 — Custom template filters emitting HTML MUST use needs_autoescape=True and conditional_escape
**Simple — right**
```python
from django import template
from django.utils.html import conditional_escape, format_html
from django.utils.safestring import mark_safe

register = template.Library()


@register.filter(needs_autoescape=True)
def render_status(value, autoescape=True):
    if value == "open":
        label = "Open, click to act"
        result = format_html('<span class="badge">{}</span>', label)
    else:
        result = format_html("<span>{}</span>", value if autoescape else mark_safe(value))
    return result
```
**Simple — wrong** — violates: "A filter that emits HTML markup MUST be registered with needs_autoescape=True, take autoescape as a parameter"
```python
from django import template
from django.utils.html import format_html

register = template.Library()


@register.filter
def render_status(value):
    return format_html("<span>{}</span>", value)
```
Why it fails: without `needs_autoescape=True` the filter cannot see whether the caller disabled autoescape, and with no `autoescape` parameter it escapes or emits unconditionally; for markup like `|safe`-style output the boundary is unmanaged, and the rule requires the filter to honor the autoescape toggle. Fix: register with `needs_autoescape=True`, accept `autoescape`, and route inputs through `conditional_escape`.
**Complex — right**
```python
from django import template
from django.utils.html import conditional_escape, format_html
from django.utils.safestring import mark_safe

register = template.Library()


@register.filter(needs_autoescape=True)
def titlecase_link(value, url, autoescape=True):
    esc = conditional_escape if autoescape else (lambda x: x)
    return format_html('<a href="{}">{}</a>', esc(url), esc(value))
```
```html
{# templates/news/box.html — args always escaped via format_html regardless of autoescape #}
{{ headline|titlecase_link:target }}
```
**Complex — wrong** — violates: "Set is_safe=True ONLY when the filter cannot introduce < > ' " &"
```python
from django import template
from django.utils.html import conditional_escape
from django.utils.safestring import mark_safe

register = template.Library()


@register.filter(needs_autoescape=True, is_safe=True)
def badge(value, autoescape=True):
    # is_safe=True while the filter emits literal angle-bracket markup
    return format_html('<span class="badge">{}</span>', conditional_escape(value) if autoescape else value)
```
Why it fails: `is_safe=True` promises the filter output cannot introduce `& < > ' "`, but this filter always emits a `<span>` tag, so the mistaken flag lets Django skip output escaping and the raw markup reaches the page. Fix: set `is_safe` only for a filter that truly cannot produce HTML characters; for markup-producing filters return `format_html(...)`/`mark_safe(result)` and keep `is_safe` false.

### §6 — CSP is defense-in-depth; avoid 'unsafe-inline'; use nonces; complement with XFrameOptionsMiddleware
**Simple — right**
```python  # Django 4.2/5.x (django-csp); Django 6.0+ swaps to django.middleware.csp.ContentSecurityPolicyMiddleware + SECURE_CSP
# settings.py — Django 4.2/5.x via django-csp
from csp.constants import NONCE  # the NONCE sentinel, not a literal string

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "csp.middleware.CSPMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
    "django.middleware.common.CommonMiddleware",
]

CSP_DEFAULT_SRC = ("'self'",)
CSP_SCRIPT_SRC = ("'self'", NONCE)  # per-request nonce, no 'unsafe-inline'
SECURE_CONTENT_TYPE_NOSNIFF = True
X_FRAME_OPTIONS = "DENY"
```
```html
{# templates/base.html — attribute nonce populated by the middleware #}
<script src="{% static 'app.js' %}" nonce="{{ request.csp_nonce }}"></script>
```
**Simple — wrong** — violates: "Avoid 'unsafe-inline' for script-src; use nonces via CSP.NONCE"
```python  # Django 4.2/5.x (django-csp); Django 6.0+ swaps to django.middleware.csp.ContentSecurityPolicyMiddleware + SECURE_CSP
# settings.py — CSP configured but script-src relaxed to unsafe-inline
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.middleware.csp.CSPMiddleware",
]

CSP_SCRIPT_SRC = ("'self'", "'unsafe-inline'")
```
Why it fails: `'unsafe-inline'` lets any inline `<script>` or event-handler attribute run, so a single escaping miss defeats the whole policy and the intended defense-in-depth collapses to escaping alone. Fix: drop `'unsafe-inline'` and add the `NONCE` sentinel from `csp.constants` to `CSP_SCRIPT_SRC`, then tag inline scripts with `{{ request.csp_nonce }}`.
**Complex — right**
```python  # Django 4.2/5.x (django-csp); Django 6.0+ swaps to django.middleware.csp.ContentSecurityPolicyMiddleware + SECURE_CSP
# settings/base.py — CSP applied after SecurityMiddleware, with frame/cache/type hardening
from csp.constants import NONCE  # the NONCE sentinel, not a literal string

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
    "csp.middleware.CSPMiddleware",
]

SECURE_CONTENT_TYPE_NOSNIFF = True
X_FRAME_OPTIONS = "DENY"
CSP_DEFAULT_SRC = ("'self'",)
CSP_SCRIPT_SRC = ("'self'", NONCE)
CSP_OBJECT_SRC = ("'none'",)
CSP_BASE_URI = ("'none'",)
CSP_FORM_ACTION = ("'self'",)
CSP_FRAME_ANCESTORS = ("'none'",)
```
```html
{# templates/panels/report.html — every static script carries the nonce #}
{% for src in js_bundle %}
  <script src="{{ src }}" nonce="{{ request.csp_nonce }}" defer></script>
{% endfor %}
<div id="report-root"></div>
```
**Complex — wrong** — violates: "Complement with XFrameOptionsMiddleware and SECURE_CONTENT_TYPE_NOSNIFF"
```python  # Django 4.2/5.x (django-csp); Django 6.0+ swaps to django.middleware.csp.ContentSecurityPolicyMiddleware + SECURE_CSP
# settings/base.py — CSP present, clickjacking and MIME sniffing hardening omitted
MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.middleware.csp.CSPMiddleware",
]

CSP_SCRIPT_SRC = ("'self'",)
SECURE_CONTENT_TYPE_NOSNIFF = False
```
Why it fails: with `XFrameOptionsMiddleware` absent the page is frameable and `SECURE_CONTENT_TYPE_NOSNIFF = False` lets the browser sniff a misleading content type, both of which CSP does not cover. Fix: keep `XFrameOptionsMiddleware` (with `X_FRAME_OPTIONS = "DENY"`) in `MIDDLEWARE` and set `SECURE_CONTENT_TYPE_NOSNIFF = True` alongside any CSP.
