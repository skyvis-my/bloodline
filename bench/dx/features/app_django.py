import json
from secrets import token_hex
from django.conf import settings
from django.core.asgi import get_asgi_application
from django.http import JsonResponse, HttpResponse
from django.urls import path
from django.views.decorators.http import require_GET, require_POST

settings.configure(ROOT_URLCONF=__name__, ALLOWED_HOSTS=['127.0.0.1'], SECRET_KEY=token_hex())
headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

def guarded(view):
    async def run(request, **kwargs):
        if request.headers.get('x-demo-role') != 'member':
            return JsonResponse({'error': 'denied'}, status=403, headers=headers)
        return await view(request, **kwargs)
    return run

@require_GET
async def health(request):
    return HttpResponse('ready')

@require_GET
@guarded
async def read(request, key):
    if key != '42':
        return JsonResponse({'error': 'missing'}, status=404, headers=headers)
    return JsonResponse({'id': 42}, headers=headers)

@require_POST
@guarded
async def create(request):
    try:
        data = json.loads(request.body)
    except ValueError:
        data = None
    qty = data.get('quantity') if isinstance(data, dict) else None
    if type(qty) is not int or not 1 <= qty <= 10:
        return JsonResponse({'error': 'invalid'}, status=422, headers=headers)
    return JsonResponse({'quantity': qty}, status=201, headers=headers)

urlpatterns = [
    path('health', health), path('orders/<str:key>', read), path('orders', create),
]
app = get_asgi_application()
