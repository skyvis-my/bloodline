import django
from django.conf import settings
from django.http import HttpResponse
from django.urls import path

MAX_BYTES = 106_000_000
HEADROOM = 4_096

settings.configure(
    ALLOWED_HOSTS=['127.0.0.1', 'localhost'],
    DATABASES={},
    DEBUG=False,
    INSTALLED_APPS=[],
    MIDDLEWARE=[],
    ROOT_URLCONF=__name__,
    SECRET_KEY='bench-dx-uploads',
    USE_I18N=False,
)
django.setup()


def health(request):
    return HttpResponse('ready', content_type='text/plain')


def cookie(request):
    if request.COOKIES.get('theme') != 'dark':
        return HttpResponse('denied', status=403, content_type='text/plain')
    response = HttpResponse('dark', content_type='text/plain')
    response.set_cookie('theme', 'dark', httponly=True, secure=True, samesite='Lax', path='/')
    return response


def upload(request):
    try:
        declared = int(request.META.get('CONTENT_LENGTH') or 0)
    except ValueError:
        declared = 0
    if declared > MAX_BYTES + HEADROOM:
        return HttpResponse('too large', status=413, content_type='text/plain')
    file = request.FILES.get('file')
    if file is None:
        return HttpResponse('missing', status=422, content_type='text/plain')
    if file.size > MAX_BYTES:
        return HttpResponse('too large', status=413, content_type='text/plain')
    return HttpResponse(str(file.size), content_type='text/plain')


urlpatterns = [
    path('health', health),
    path('cookie', cookie),
    path('upload', upload),
]

from django.core.asgi import get_asgi_application  # noqa: E402

app = get_asgi_application()
