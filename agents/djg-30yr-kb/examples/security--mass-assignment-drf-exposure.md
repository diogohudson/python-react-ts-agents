# djg-30yr examples — security.md § Mass assignment & DRF exposure
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Ban fields='__all__' and exclude=[...] on any

**Simple — right**
```python
from django.contrib.auth.models import AbstractUser
from django.db import models
from rest_framework import serializers


class Account(AbstractUser):
    balance_cents = models.PositiveIntegerField(default=0)
    tier = models.CharField(max_length=16, default="free")


class AccountSerializer(serializers.ModelSerializer):
    class Meta:
        model = Account
        fields = ["id", "username", "email", "tier"]
        read_only_fields = ["id", "tier"]
```

**Simple — wrong** — violates: "Ban fields='__all__' and exclude=[...] on any ModelSerializer/ModelForm; enumerate fields explicitly"
```python
from django.contrib.auth.models import AbstractUser
from django.db import models
from rest_framework import serializers


class Account(AbstractUser):
    balance_cents = models.PositiveIntegerField(default=0)


class AccountSerializer(serializers.ModelSerializer):
    class Meta:
        model = Account
        fields = "__all__"
```
Why it fails: `fields="__all__"` exposes every model column including `password`, `is_staff`, `is_superuser`, and `balance_cents`, and makes them client-writable so a caller can self-elevate or zero out a balance. Fix: enumerate `fields` explicitly and move `password`/`is_staff`/`balance_cents` into `read_only_fields` (or set `write_only=True` for the password).

**Complex — right**
```python
from django.db import models
from django.contrib.auth.models import AbstractUser
from rest_framework import serializers


class Subscription(models.Model):
    plan = models.CharField(max_length=16, default="free")
    autorenew = models.BooleanField(default=False)


class Member(AbstractUser):
    subscription = models.OneToOneField(
        Subscription, on_delete=models.CASCADE, related_name="member", null=True
    )
    role = models.CharField(max_length=16, default="viewer")
    credit_balance = models.PositiveIntegerField(default=0)


class MemberReadSerializer(serializers.ModelSerializer):
    subscription_plan = serializers.CharField(source="subscription.plan", read_only=True)

    class Meta:
        model = Member
        fields = [
            "id",
            "username",
            "email",
            "role",
            "credit_balance",
            "subscription_plan",
        ]
        read_only_fields = ["id", "role", "credit_balance"]


class MemberWriteSerializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ["username", "email", "password"]
        extra_kwargs = {"password": {"write_only": True}}
```

**Complex — wrong**
```python
from django.db import models
from django.contrib.auth.models import AbstractUser
from rest_framework import serializers


class Subscription(models.Model):
    plan = models.CharField(max_length=16, default="free")
    autorenew = models.BooleanField(default=False)


class Member(AbstractUser):
    subscription = models.OneToOneField(
        Subscription, on_delete=models.CASCADE, related_name="member", null=True
    )
    role = models.CharField(max_length=16, default="viewer")
    credit_balance = models.PositiveIntegerField(default=0)


class MemberSerializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = "__all__"
        depth = 1
```
Why it fails: `fields="__all__"` exposes the top-level `password`, `is_staff`, `is_superuser`, `role`, and `credit_balance` columns and makes each client-writable, so an attacker escalates roles and consumes credits; `depth=1` additionally renders the nested `Subscription` (already a read-only representation, so it is not the writable vector itself). Fix: replace `fields="__all__"` with explicit top-level `fields` plus a sub-serializer when the relation must be written, and mark every server-owned column `read_only=True`.

### §2 — Mass assignment: NEVER pass request.data directly into

**Simple — right**
```python
from django.db import models
from rest_framework import serializers, viewsets
from rest_framework.permissions import IsAuthenticated


class Draft(models.Model):
    author = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    body = models.TextField()


class DraftSerializer(serializers.ModelSerializer):
    class Meta:
        model = Draft
        fields = ["id", "title", "body"]
        read_only_fields = ["id"]


class DraftViewSet(viewsets.ModelViewSet):
    serializer_class = DraftSerializer

    def get_queryset(self):
        return Draft.objects.filter(author=self.request.user)

    def perform_create(self, serializer):
        serializer.save(author=self.request.user)
```

**Simple — wrong** — violates: "NEVER pass request.data directly into a model constructor, Model.objects.create(**request.data), queryset.update(**request.data), or setattr loops"
```python
def create_draft(user, request_data):
    return Draft.objects.create(author=user, **request_data)
```
Why it fails: `Model.objects.create(**request.data)` lets a client inject any writable model field (including `author` if present in the payload) straight into the constructor, bypassing serializer validation and read-only enforcement. Fix: build a `DraftSerializer(data=request.data)`, validate, then `serializer.save(author=user)`.

**Complex — right**
```python
from django.db import models
from rest_framework import generics, serializers
from rest_framework.permissions import IsAuthenticated


class Note(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    text = models.TextField()
    starred = models.BooleanField(default=False)


class NoteSerializer(serializers.ModelSerializer):
    class Meta:
        model = Note
        fields = ["id", "text", "starred"]
        read_only_fields = ["id"]


class NoteUpdateView(generics.UpdateAPIView):
    serializer_class = NoteSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        return Note.objects.filter(owner=self.request.user)

    def perform_update(self, serializer):
        serializer.save()
```

**Complex — wrong**
```python
from django.db import models
from rest_framework import generics
from rest_framework.response import Response


class Note(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    text = models.TextField()
    starred = models.BooleanField(default=False)


class NoteUpdateView(generics.UpdateAPIView):
    model = Note

    def update(self, request, *args, **kwargs):
        note = self.get_object()
        for field, value in request.data.items():
            setattr(note, field, value)
        note.save()
        return Response(status=204)
```
Why it fails: the `setattr` loop over `request.data` applies every submitted key to the fetched instance, so a client can rewrite `owner` (stolen IDOR) or any server-managed flag with no validation. Fix: go through `NoteSerializer(data=request.data, instance=note)`, validate, then `serializer.save()`.

### §3 — Multi-tenant isolation: list endpoints MUST scope base

**Simple — right**
```python
from django.db import models
from rest_framework import serializers, viewsets


class Tenant(models.Model):
    name = models.CharField(max_length=200)


class Task(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE)
    title = models.CharField(max_length=200)


class TaskSerializer(serializers.ModelSerializer):
    class Meta:
        model = Task
        fields = ["id", "title"]


class TaskViewSet(viewsets.ModelViewSet):
    serializer_class = TaskSerializer

    def get_queryset(self):
        qs = Task.objects.all()
        if not self.request.user.tenant_id:
            return qs.none()
        return qs.filter(tenant=self.request.user.tenant)
```

**Simple — wrong** — violates: "List/search/count/aggregate endpoints MUST scope the base queryset to the caller's tenant BEFORE any user-supplied filtering"
```python
from rest_framework import viewsets


class TaskViewSet(viewsets.ModelViewSet):
    queryset = Task.objects.all()
    serializer_class = TaskSerializer
```
Why it fails: an unscoped class-level `queryset` leaks every tenant's rows; list endpoints never call `has_object_permission()`, so the tenant gate simply never runs. Fix: move scoping into `get_queryset()` so the base queryset is filtered by the caller's tenant or falls to `.none()` when the discriminator is absent.

**Complex — right**
```python
from django.db.models import Count, OuterRef, Subquery
from rest_framework import serializers, viewsets


class Tenant(models.Model):
    name = models.CharField(max_length=200)


class Job(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="jobs")
    title = models.CharField(max_length=200)


class Candidate(models.Model):
    job = models.ForeignKey(Job, on_delete=models.CASCADE, related_name="candidates")
    name = models.CharField(max_length=200)


class JobSerializer(serializers.ModelSerializer):
    candidate_count = serializers.IntegerField(read_only=True)

    class Meta:
        model = Job
        fields = ["id", "title", "candidate_count"]


class JobViewSet(viewsets.ModelViewSet):
    serializer_class = JobSerializer

    def get_queryset(self):
        if not self.request.user.tenant_id:
            return Job.objects.none()
        tenant_jobs = Job.objects.filter(tenant=self.request.user.tenant)
        inner = Candidate.objects.filter(
            job=OuterRef("pk"),
            job__tenant=self.request.user.tenant,
        )
        return tenant_jobs.annotate(candidate_count=Subquery(
            inner.values("job").annotate(c=Count("id")).values("c")[:1]
        ))
```
The inner `Candidate` queryset here re-filters by `job__tenant`, because the outer `tenant_jobs` scope does not propagate into a `Subquery`.

**Complex — wrong**
```python
from django.db.models import Count, OuterRef, Subquery
from rest_framework import viewsets


class Tenant(models.Model):
    name = models.CharField(max_length=200)


class Job(models.Model):
    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="jobs")
    title = models.CharField(max_length=200)


class Candidate(models.Model):
    job = models.ForeignKey(Job, on_delete=models.CASCADE, related_name="candidates")
    name = models.CharField(max_length=200)


class JobViewSet(viewsets.ModelViewSet):
    serializer_class = JobSerializer

    def get_queryset(self):
        if not self.request.user.tenant_id:
            return Job.objects.none()
        tenant_jobs = Job.objects.filter(tenant=self.request.user.tenant)
        inner = Candidate.objects.filter(job=OuterRef("pk"))
        return tenant_jobs.annotate(candidate_count=Subquery(
            inner.values("job").annotate(c=Count("id")).values("c")[:1]
        ))
```
Why it fails: the outer `tenant_jobs` scope does not propagate into a `Subquery`, and the inner `Candidate` queryset carries no `job__tenant` re-filter, so the count aggregates candidates across every tenant's jobs for the same `job_id`. Fix: add `job__tenant=self.request.user.tenant` inside the inner queryset used by the annotation, mirroring the right block.

### §4 — Relational field scoping: every writable PrimaryKeyRelatedField

**Simple — right**
```python
from django.db import models
from rest_framework import serializers


class Tag(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    name = models.CharField(max_length=64)


class ScopedTagField(serializers.PrimaryKeyRelatedField):
    def get_queryset(self):
        user = self.context["request"].user
        return Tag.objects.filter(owner=user)


class PostSerializer(serializers.ModelSerializer):
    tags = ScopedTagField(many=True)

    class Meta:
        model = Post
        fields = ["id", "title", "tags"]
```
The field's `get_queryset()` derives the scoped set from `self.context["request"].user` at validation time, so it is evaluated per-request instead of once at import.

**Complex — right**
```python
from django.db import models
from rest_framework import serializers


class Tag(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    name = models.CharField(max_length=64)


class Post(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    tags = models.ManyToManyField(Tag, related_name="posts")


class ScopedPostTagField(serializers.PrimaryKeyRelatedField):
    def get_queryset(self):
        user = self.context["request"].user
        return Tag.objects.filter(owner=user)


class PostSerializer(serializers.ModelSerializer):
    label_tags = ScopedPostTagField(many=True, source="tags")

    class Meta:
        model = Post
        fields = ["id", "title", "label_tags"]
```

**Complex — wrong**
```python
from rest_framework import serializers


class Tag(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    name = models.CharField(max_length=64)


class Post(models.Model):
    owner = models.ForeignKey("auth.User", on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    tags = models.ManyToManyField(Tag, related_name="posts")
    # noqa: F821


class PostWriteSerializer(serializers.ModelSerializer):
    tags = serializers.PrimaryKeyRelatedField(many=True, queryset=Tag.objects.all())

    class Meta:
        model = Post
        fields = ["id", "title", "tags"]
```
Why it fails: `queryset=Tag.objects.all()` accepts any tag PK on write, so a user can link posts to another user's private tags, the IDOR the rule names. Fix: supply a scoped `queryset` (or `get_queryset()`) filtered to tags the request user may reference, e.g. `Tag.objects.filter(owner=self.context['request'].user)`.

### §5 — Serializer information leaks: never include is_staff

**Simple — right**
```python
from rest_framework import serializers


class StaffSerializer(serializers.ModelSerializer):
    class Meta:
        model = User  # noqa: F821
        fields = ["id", "username", "first_name", "last_name", "email"]
```
This lists only benign profile fields; `is_staff`, `password`, and other server-owned columns are omitted entirely from the user-facing serializer.

**Complex — right**
```python
from django.contrib.auth import authenticate
from rest_framework import serializers


class LoginSerializer(serializers.Serializer):
    username = serializers.CharField()
    password = serializers.CharField(write_only=True)

    def validate(self, attrs):
        user = authenticate(request=self.context.get("request"), **attrs)
        if user is None:
            return attrs
        return {"user": user}
```
Both branches return the same shape, so an attacker cannot distinguish a missing account from a wrong password — the identical-response requirement for enumeration.

**Complex — wrong**
```python
from django.contrib.auth import authenticate
from rest_framework import serializers


class LoginSerializer(serializers.Serializer):
    username = serializers.CharField()
    password = serializers.CharField(write_only=True)

    def validate(self, attrs):
        user = authenticate(request=self.context.get("request"), **attrs)
        if user is None:
            raise serializers.ValidationError(
                "No account exists for this username"
            )
        return {"user": user}
```
Why it fails: the distinct "No account exists for this username" message lets an attacker enumerate valid usernames; login, password-reset, and signup must return an identical response whether the account exists. Fix: return the same status and body for the not-found and wrong-password branches (and render a generic 404, not a 403, for object-not-found).

### §6 — Versioning security parity: apply security fixes across

**Simple — right**
```python
# both versioned serializers carry the same read-only field fix
from rest_framework import serializers


class MemberV1Serializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ["id", "username", "email"]
        read_only_fields = ["id", "email"]  # noqa: F821


class MemberV2Serializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ["id", "username", "email"]
        read_only_fields = ["id", "email"]
```

**Simple — wrong** — violates: "apply security fixes across ALL exposed API versions not just the latest"
```python
from rest_framework import serializers


class MemberV2Serializer(serializers.ModelSerializer):
    # latest version carries the read-only fix
    class Meta:
        model = Member
        fields = ["id", "username", "email"]
        read_only_fields = ["id", "email"]  # noqa: F821
```
Why it fails: the same fix is missing from the deprecated `/v1/` serializer that still routes live traffic, so the older endpoint stays exposed. Fix: audit every version's serializer/URLConf and apply the field or permission change to each.

**Complex — right**
```python
from django.db import models
from django.contrib.auth.models import AbstractUser
from rest_framework import serializers
from rest_framework.permissions import IsAuthenticated
from rest_framework.routers import DefaultRouter
from rest_framework.viewsets import ModelViewSet


class Member(AbstractUser):
    pass


class MemberV1Serializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ["id", "username", "email"]
        read_only_fields = ["id", "email"]


class MemberV2Serializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ["id", "username", "email"]
        read_only_fields = ["id", "email"]


class MemberV1ViewSet(ModelViewSet):
    serializer_class = MemberV1Serializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        return Member.objects.filter(pk=self.request.user.pk)


class MemberV2ViewSet(ModelViewSet):
    serializer_class = MemberV2Serializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        return Member.objects.filter(pk=self.request.user.pk)


router = DefaultRouter()
router.register("v1/members", MemberV1ViewSet, basename="members-v1")
router.register("v2/members", MemberV2ViewSet, basename="members-v2")
```

**Complex — wrong**
```python
from django.db import models
from django.contrib.auth.models import AbstractUser
from rest_framework import serializers
from rest_framework.permissions import IsAuthenticated
from rest_framework.routers import DefaultRouter
from rest_framework.viewsets import ModelViewSet


class Member(AbstractUser):
    pass


class MemberV1Serializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ["id", "username", "email"]
        read_only_fields = ["id", "email"]


class MemberV2Serializer(serializers.ModelSerializer):
    class Meta:
        model = Member
        fields = ["id", "username", "email"]
        read_only_fields = ["id", "email"]


class MemberV1ViewSet(ModelViewSet):
    serializer_class = MemberV1Serializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        return Member.objects.all()  # unscoped on the old version


class MemberV2ViewSet(ModelViewSet):
    serializer_class = MemberV2Serializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        return Member.objects.filter(pk=self.request.user.pk)


router = DefaultRouter()
router.register("v1/members", MemberV1ViewSet, basename="members-v1")
router.register("v2/members", MemberV2ViewSet, basename="members-v2")
```
Why it fails: only `v2` scopes the queryset to the caller, so the still-exposed `v1` route lets anyone read every member — a versioning scheme becomes an authorization bypass. Fix: make `permission_classes` and queryset scoping identical across every versioned view.
