# djg-30yr examples — security.md § File uploads

Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — NEVER interpolate user-supplied filename into stored

**Simple — right**
```python
from django.db import models
from django.utils.text import get_valid_filename
from uuid import uuid4


def upload_to(instance, filename):
    safe = get_valid_filename(filename)
    return f"resumes/{instance.user_id}/{uuid4().hex}/{safe}"


class Resume(models.Model):
    user = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    file = models.FileField(upload_to=upload_to)
```

**Simple — wrong** — violates: "NEVER interpolate a user-supplied filename directly into a stored path ... Never pass the raw name to os.path.join/open"
```python
import os

from django.db import models


def unsafe_path(instance, filename):
    return os.path.join("resumes", instance.user_id, filename)


class Resume(models.Model):
    file = models.FileField(upload_to=unsafe_path)
```
Why it fails: the raw filename reaches the storage path; a name like `../../app/settings.py` or an upload that collides with another user's file yields path traversal or overwrite. Fix: pass the name through `get_valid_filename()` and prepend an opaque `uuid4().hex` segment via a callable `upload_to`.

**Complex — right**
```python
from uuid import uuid4

from django.core.files.base import ContentFile
from django.db import models
from django.utils.text import get_valid_filename
from rest_framework import serializers, viewsets

from core.models import Tenant


def upload_to(instance, filename):
    return f"documents/{instance.tenant_id}/{uuid4().hex}/{get_valid_filename(filename)}"


class Document(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE)
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    file = models.FileField(upload_to=upload_to)
    sha256 = models.CharField(max_length=64)


class DocumentSerializer(serializers.ModelSerializer):
    class Meta:
        model = Document
        fields = ["id", "tenant", "file", "sha256"]
        read_only_fields = ["tenant", "owner", "sha256"]
        extra_kwargs = {"file": {"write_only": True}}


class DocumentViewSet(viewsets.ModelViewSet):
    serializer_class = DocumentSerializer

    def get_queryset(self):
        return Document.objects.filter(tenant=self.request.user.tenant)

    def perform_create(self, serializer):
        raw = self.request.FILES["file"]
        digest = self._hash(raw)
        data = raw.read()
        serializer.save(
            tenant=self.request.user.tenant,
            owner=self.request.user,
            sha256=digest,
            file=ContentFile(data, name=get_valid_filename(raw.name)),
        )

    def _hash(self, raw):
        import hashlib

        h = hashlib.sha256()
        for chunk in raw.chunks():
            h.update(chunk)
        return h.hexdigest()
```

**Complex — wrong** — violates: "Never pass the raw name to os.path.join/open"
```python
import os
from pathlib import Path

from django.db import models, transaction
from rest_framework import serializers, viewsets

from core.models import Tenant

MEDIA_ROOT = Path("/srv/app/media")


class Document(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE)
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    rel_path = models.CharField(max_length=500)
    sha256 = models.CharField(max_length=64)


class DocumentSerializer(serializers.ModelSerializer):
    class Meta:
        model = Document
        fields = ["id", "tenant", "rel_path", "sha256"]
        read_only_fields = ["owner"]


class DocumentViewSet(viewsets.ModelViewSet):
    serializer_class = DocumentSerializer

    def perform_create(self, serializer):
        uploaded = self.request.FILES["file"]
        rel = os.path.join(str(self.request.user.tenant_id), uploaded.name)
        dest = MEDIA_ROOT / rel
        os.makedirs(dest.parent, exist_ok=True)
        with open(dest, "wb") as fh:
            for chunk in uploaded.chunks():
                fh.write(chunk)
        serializer.save(
            owner=self.request.user,
            rel_path=rel,
            sha256=self._hash(uploaded),
        )
```
Why it fails: `uploaded.name` flows straight into `os.path.join` and `open`; a crafted name containing `..` escapes `MEDIA_ROOT`, and the stored path is not namespaced by an opaque token, so two users with the same leaf name can overwrite each other. Fix: never pass the raw name to `open`; save through `default_storage.save` with a `uuid4().hex` prefixed key.

### §2 — NEVER trust client-supplied Content-Type or file extension; validate

**Simple — right**
```python
import io

from django.core.exceptions import ValidationError
from PIL import Image
from rest_framework import serializers


def validate_real_png(upload):
    upload.seek(0)
    ext = Image.open(upload).format
    if ext != "PNG":
        raise ValidationError("Only PNG files are accepted.")
    return upload


class AvatarSerializer(serializers.Serializer):
    file = serializers.ImageField(validators=[validate_real_png])
```

**Simple — wrong** — violates: "NEVER trust the client-supplied Content-Type header or file extension"
```python
from django.core.validators import FileExtensionValidator
from rest_framework import serializers


class AvatarSerializer(serializers.Serializer):
    file = serializers.FileField(
        validators=[FileExtensionValidator(allowed_extensions=["png"])]
    )
```
Why it fails: `FileExtensionValidator` inspects only the filename extension, so a renamed executable or a polyglot file with a `.png` suffix is accepted regardless of actual bytes. Fix: combine the extension check with magic-byte inspection / Pillow decode in a validator.

**Complex — right**
```python
import io
import warnings

from django.core.exceptions import ValidationError
from django.db import models
from PIL import Image, ImageFile
from rest_framework import serializers, viewsets

from core.models import User

ImageFile.LOAD_TRUNCATED_IMAGES = True
warnings.simplefilter("error", Image.DecompressionBombWarning)


def validate_photo(photo):
    photo.seek(0)
    try:
        img = Image.open(io.BytesIO(photo.read()))
        img.verify()
        if img.format != "JPEG":
            raise ValidationError("Only JPEG is allowed.")
    except (Image.DecompressionBombError, Image.UnidentifiedImageError):
        raise ValidationError("Image is unreadable or too large.")
    photo.seek(0)
    return photo


class Profile(models.Model):
    user = models.OneToOneField(User, on_delete=models.CASCADE)
    photo = models.ImageField(upload_to="photos")


class PhotoSerializer(serializers.ModelSerializer):
    class Meta:
        model = Profile
        fields = ["id", "user", "photo"]
        read_only_fields = ["user"]
        extra_kwargs = {"photo": {"validators": [validate_photo]}}


class PhotoViewSet(viewsets.ModelViewSet):
    serializer_class = PhotoSerializer

    def get_queryset(self):
        return Profile.objects.filter(user=self.request.user)
```

**Complex — wrong** — violates: "NEVER trust the client-supplied Content-Type header or file extension"
```python
import io

from django.core.exceptions import ValidationError
from django.core.validators import FileExtensionValidator
from django.db import models
from PIL import Image
from rest_framework import serializers, viewsets

from core.models import User


class Profile(models.Model):
    user = models.OneToOneField(User, on_delete=models.CASCADE)
    photo = models.ImageField(upload_to="photos")


class PhotoSerializer(serializers.ModelSerializer):
    class Meta:
        model = Profile
        fields = ["id", "user", "photo"]
        read_only_fields = ["user"]
        extra_kwargs = {
            "photo": {
                "validators": [
                    FileExtensionValidator(allowed_extensions=["jpg", "jpeg"])
                ]
            }
        }


class PhotoViewSet(viewsets.ModelViewSet):
    serializer_class = PhotoSerializer

    def get_queryset(self):
        return Profile.objects.filter(user=self.request.user)
```
Why it fails: the only guard is the filename extension, which a client controls; a file whose first bytes are not a JPEG (or a decompression bomb sized past the pixel cap) is stored and later decoded at serve time, exhausting memory. Fix: decode with Pillow, confirm `img.format`, and let `MAX_IMAGE_PIXELS` plus `DecompressionBombWarning`-as-error reject oversized images before persisting.

### §3 — DoS limits: keep DATA_UPLOAD_MAX_MEMORY_SIZE at 2.5MB; never set

**Simple — right**
```python  # Django 5.0+
# settings/base.py
DATA_UPLOAD_MAX_MEMORY_SIZE = 2.5 * 1024 * 1024
DATA_UPLOAD_MAX_NUMBER_FIELDS = 1000
DATA_UPLOAD_MAX_NUMBER_FILES = 100
```

**Simple — wrong** — violates: "Never set any of these to None globally"
```python  # Django 5.0+
# settings/base.py
DATA_UPLOAD_MAX_MEMORY_SIZE = None
DATA_UPLOAD_MAX_NUMBER_FIELDS = 1000
DATA_UPLOAD_MAX_NUMBER_FILES = 100
```
Why it fails: a `None` memory cap lets a request buffer an unbounded body into memory, so a single connection can exhaust the worker. Fix: restore the 2.5 MB default (or lower) and keep the field and file count limits; enforce a matching upstream `client_max_body_size` in the reverse proxy.

**Complex — right**
```python
from django.conf import settings
from rest_framework import status
from rest_framework.response import Response
from rest_framework.views import exception_handler


def custom_exception_handler(exc, context):
    response = exception_handler(exc, context)
    if response is None:
        return response
    if response.status_code == status.HTTP_413_REQUEST_ENTITY_TOO_LARGE:
        return Response(
            {"detail": "Upload exceeds the maximum allowed size."},
            status=response.status_code,
        )
    return response


class AssetUploadIsTooLarge(Exception):
    pass


def validate_upload_size(upload):
    if upload.size > settings.DATA_UPLOAD_MAX_MEMORY_SIZE:
        raise AssetUploadIsTooLarge
    return upload
```

**Complex — wrong** — violates: "Never set any of these to None globally"
```python
from django.conf import settings


class AssetUploadIsTooLarge(Exception):
    pass


def validate_upload_size(upload):
    if upload.size > settings.DATA_UPLOAD_MAX_MEMORY_SIZE:
        raise AssetUploadIsTooLarge
    return upload
```
Why it fails: relaxed the boundary in settings so the validator compares against a `None` cap, so the check is a no-op and large bodies still land in memory. Fix: keep `DATA_UPLOAD_MAX_MEMORY_SIZE` numeric (2.5 MB or lower); `None` disables the cap the validator is meant to enforce.

### §4 — Serving uploads: use distinct domain; force download; signed URLs

**Simple — right**
```python
from django.http import FileResponse


def download_report(request, path):
    f = open(path, "rb")
    return FileResponse(f, as_attachment=True, filename="report.csv")
```

**Simple — wrong** — violates: "Never stream via a view that trusts a user-supplied path parameter"
```python
from django.http import FileResponse


def download_report(request, path):
    f = open(f"/srv/app/media/{path}", "rb")
    return FileResponse(f)
```
Why it fails: the view builds a filesystem path straight from a client-supplied `path`, opening a path-traversal vector, and the in-memory `FileResponse` streams without `as_attachment`, so HTML uploads render inline. Fix: resolve the stored name through the storage API (never the raw parameter) and force `as_attachment=True`.

**Complex — right**
```python
from django.conf import settings
from django.core.files.storage import storages
from django.db import models
from rest_framework import serializers, viewsets


class Invoice(models.Model):
    payer = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    pdf = models.FileField(upload_to="invoices")


class InvoiceSerializer(serializers.ModelSerializer):
    signed_url = serializers.SerializerMethodField()

    class Meta:
        model = Invoice
        fields = ["id", "payer", "pdf", "signed_url"]
        read_only_fields = ["payer", "signed_url"]

    def get_signed_url(self, obj):
        storage = storages["usercontent"]
        url = storage.url(obj.pdf.name)
        return url if url.startswith("https://usercontent.example.com/") else ""


class InvoiceViewSet(viewsets.ModelViewSet):
    serializer_class = InvoiceSerializer

    def get_queryset(self):
        return Invoice.objects.filter(payer=self.request.user)
```

**Complex — wrong** — violates: "Use signed, short-lived URLs ... Never stream via a view that trusts a user-supplied path parameter"
```python
from django.conf import settings
from django.db import models
from django.http import FileResponse
from rest_framework import viewsets
from rest_framework.decorators import action


class Invoice(models.Model):
    payer = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    pdf = models.FileField(upload_to="invoices")


class InvoiceViewSet(viewsets.ModelViewSet):
    queryset = Invoice.objects.all()

    @action(detail=False, methods=["get"], url_path="stream")
    def stream(self, request):
        rel = request.query_params["path"]
        f = open(f"{settings.MEDIA_ROOT}/{rel}", "rb")
        return FileResponse(f)
```
Why it fails: the endpoint reads a caller-chosen `path` and opens it directly inside the app document root, combining path traversal with an unbounded open stream, and bypasses the tenant-scoped `queryset`. Fix: serve through the storage layer with a signed short-lived URL generated on the content domain, and never resolve a raw path parameter from the request.
