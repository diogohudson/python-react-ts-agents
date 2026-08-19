# djg-30yr examples — security.md § SSTI
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — User input must NEVER reach template source
**Simple — right**
```python
from django.shortcuts import render
from django.views.decorators.http import require_POST
from .models import Announcement


@require_POST
def announce(request):
    text = request.POST.get("text", "")
    announcement = Announcement.objects.create(text=text)
    return render(request, "announcements/detail.html", {"announcement": announcement})
```

**Simple — wrong** — violates: "ban passing request data into `django.template.Template(user_string)`"
```python
from django.template import Template, Context
from django.shortcuts import render


def announce(request):
    text = request.POST.get("text", "")
    tpl = Template(text)
    html = tpl.render(Context({"text": text}))
    return render(request, "announcements/detail.html", {"html": html})
```
Why it fails: `request.POST["text"]` is passed directly as the source to `django.template.Template(source)`, so the Django template compiler parses the attacker-supplied text and executes any `{% %}`/`{{ }}` fragments it contains during render instead of treating them as data; under Jinja2 the same sink escalates to arbitrary attribute chains. Fix: compile a hard-coded template literal and pass request data only through the render context dict, never into `Template(...)`.

**Complex — right**
```python
from django.shortcuts import render
from django.views import View
from .models import Draft


class DraftView(View):
    def get(self, request):
        drafts = Draft.objects.filter(author=request.user)
        return render(request, "drafts/list.html", {"drafts": drafts})
```

**Complex — wrong** — violates: "Do not build a template file path from user input for `get_template()`/`select_template()`"
```python
from django.template.loader import get_template
from django.views import View
from .models import Draft


class DraftView(View):
    def get(self, request):
        path = request.GET.get("theme", "list")
        tpl = get_template(f"drafts/{path}.html")
        drafts = Draft.objects.filter(author=request.user)
        return render(request, "drafts/list_view.html", {"drafts": drafts, "body": tpl.render()})
```
Why it fails: the template path is built by concatenating a user-controlled query value, so an attacker picks a different `.html` file (or traverses) that the server compiles and renders. Fix: map allowed theme keys through a hard-coded dict and feed only the mapping result into `get_template`.

### §2 — User input goes only into template CONTEXT
**Simple — right**
```python
from django.shortcuts import render
from django.utils.html import escape
from .models import Snippet


def snippet_view(request):
    snippet = Snippet.objects.get(pk=request.GET["pk"])
    return render(request, "snippets/detail.html", {"snippet": snippet})
```

**Simple — wrong** — violates: "User input goes only into the template CONTEXT"
```python
from django.template import Template, Context
from .models import Snippet


def snippet_view(request):
    snippet = Snippet.objects.get(pk=request.GET["pk"])
    tpl = Template("{% load custom_tags %}" + snippet.raw_source)
    html = tpl.render(Context({"snippet": snippet}))
    return render(request, "snippets/detail.html", {"body": html})
```
Why it fails: the snippet body (derived from data the user could influence) is concatenated into template source, so any `{% %}`/`{{ }}` fragments inside it are compiled and executed instead of rendered as data. Fix: render the snippet as a plain context variable and let the template's built-in autoescaping treat it as data.

**Complex — right**
```python
from django.shortcuts import render
from django.views.generic import DetailView
from .models import Post


class PostDetailView(DetailView):
    model = Post
    template_name = "posts/detail.html"
    context_object_name = "post"

    def get_context_data(self, **kwargs):
        context = super().get_context_data(**kwargs)
        context["comment"] = self.request.GET.get("comment", "")
        return context
```

**Complex — wrong** — violates: "User input goes only into the template CONTEXT"
```python
from django.template import Template, Context
from django.views.generic import DetailView
from .models import Post


class PostDetailView(DetailView):
    model = Post
    template_name = "posts/detail.html"

    def get(self, request, *args, **kwargs):
        self.object = self.get_object()
        source = "{% load static %}{% static 'js/app.js' %} " + request.GET.get("comment", "")
        body = Template(source).render(Context({"post": self.object}))
        return render(request, "posts/wrapped.html", {"post": self.object, "body": body})
```
Why it fails: the user-supplied `comment` query value is string-concatenated into a template source string that is then compiled by `django.template.Template(source)`, so any `{% %}`/`{{ }}` fragments in the comment execute during render rather than being treated as data. Fix: pass `comment` and the static path as independent context variables and let `posts/wrapped.html` emit them, with an allowlisted `{% static '' %}` call site only.

### §3 — For user-provided templates, use a restricted placeholder mechanism
**Simple — right**
```python
import string
from django.http import JsonResponse
from django.views.decorators.http import require_POST
from .models import EmailPreference


@require_POST
def save_draft(request):
    pref = EmailPreference.objects.get(user=request.user)
    body = request.POST.get("body", "")
    safe = string.Template(body).safe_substitute({"name": request.user.first_name})
    pref.save()
    return JsonResponse({"preview": safe})
```

**Simple — wrong** — violates: "use a restricted placeholder mechanism ... not the Django/Jinja compiler on raw input"
```python
from django.template import Engine
from django.views.decorators.http import require_POST
from .models import EmailPreference
from django.http import JsonResponse


@require_POST
def save_draft(request):
    pref = EmailPreference.objects.get(user=request.user)
    body = request.POST.get("body", "")
    tpl = Engine().from_string(body)
    html = tpl.render({})
    return JsonResponse({"preview": html})
```
Why it fails: `Engine.from_string(body)` compiles the attacker-controlled `body` under the full Django template engine, so template tags and variable lookups inside the input execute during render instead of staying literal placeholder text. Fix: run `body` through `string.Template.safe_substitute` with an allowlist of context keys, never through `Engine.from_string`/`render_to_string`.

**Complex — right**
```python
import string
from django.http import JsonResponse
from django.views import View
from django.core.exceptions import ValidationError
from .models import CalloutTemplate


class CalloutPreviewView(View):
    ALLOWED = {"team_name", "member_count", "due_date"}

    def post(self, request):
        tpl = CalloutTemplate.objects.get(owner=request.user)
        body = request.POST.get("body", "")
        out = string.Template(body).safe_substitute(self._context(tpl))
        return JsonResponse({"preview": out})

    def _context(self, tpl):
        return {k: v for k, v in tpl.team.joined_snapshot().items() if k in self.ALLOWED}
```

**Complex — wrong** — violates: "use a restricted placeholder mechanism ... not the Django/Jinja compiler on raw input"
```python
from django.http import JsonResponse
from django.views import View
from django.template import Template, Context
from .models import CalloutTemplate


class CalloutPreviewView(View):
    def post(self, request):
        tpl = CalloutTemplate.objects.get(owner=request.user)
        body = request.POST.get("body", "")
        tpl_source = "{% load i18n %}" + body
        html = Template(tpl_source).render(Context(tpl.team.joined_snapshot()))
        return JsonResponse({"preview": html})
```
Why it fails: user-supplied `body` is compiled by the full Django template compiler; template tags such as `{% include 'secret.html' %}` or attribute lookups on context objects resolve during render, giving the caller read access well beyond a placeholder. Fix: replace the compiler with `string.Template.safe_substitute` gated on an allowlist of context keys, so unknown `$placeholders` stay literal.

### §4 — Do not pass user-controlled variables as template name to include/extends
**Simple — right**
```python
from django.shortcuts import render
from django.core.exceptions import SuspiciousOperation
from .models import Card


def card_view(request):
    card = Card.objects.get(pk=request.GET["pk"])
    return render(request, "cards/detail.html", {"card": card, "panel": "metrics"})
```

**Simple — wrong** — violates: "Do not pass user-controlled variables as the template name to `{% include var %}`"
```python
from django.shortcuts import render
from .models import Card


def card_view(request):
    card = Card.objects.get(pk=request.GET["pk"])
    return render(request, "cards/detail.html", {"card": card, "panel": request.GET.get("panel", "metrics")})
```
Why it fails: the template resolves `{% include panel %}` against a client-controlled value, so an attacker names an arbitrary template (cross-file include or sensitive partial) that gets parsed and rendered. Fix: resolve `panel` through a hard-coded allowlist dict and pass only the allowlisted filename.

**Complex — right**
```python
from django.shortcuts import render
from django.views import View
from django.core.exceptions import SuspiciousOperation
from .models import Book


class ChapterView(View):
    LAYOUTS = {"full": "books/full.html", "compact": "books/compact.html"}

    def get(self, request):
        book = Book.objects.get(pk=request.GET["pk"])
        layout = self.LAYOUTS[request.GET.get("layout", "full")]
        return render(request, layout, {"book": book})
```

**Complex — wrong** — violates: "Do not pass user-controlled variables as the template name to `{% extends var %}`"
```python
from django.shortcuts import render
from django.views import View
from .models import Book


class ChapterView(View):
    def get(self, request):
        book = Book.objects.get(pk=request.GET["pk"])
        return render(
            request,
            "books/chapter.html",
            {"book": book, "base": request.GET.get("base", "books/base_full.html")},
        )
```
Why it fails: `{% extends base %}` dynamically resolves the parent template from a client-supplied value, letting a caller chain inclusion of arbitrary template files on the server. Fix: derive `base` from a hard-coded allowlist; reject requests whose `base` parameter is not a key of that allowlist.
