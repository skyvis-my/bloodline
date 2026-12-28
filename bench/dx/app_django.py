from secrets import token_hex
from django.conf import settings
from django.core.asgi import get_asgi_application
from django.http import JsonResponse
from django.urls import path

settings.configure(ROOT_URLCONF=__name__, ALLOWED_HOSTS=['127.0.0.1'], SECRET_KEY=token_hex())
headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

async def order(request, key):
    if request.method != 'GET':
        return JsonResponse({'error': 'method'}, status=405, headers=headers)
    if request.headers.get('x-demo-role') != 'member':
        return JsonResponse({'error': 'denied'}, status=403, headers=headers)
    if key != '42':
        return JsonResponse({'error': 'missing'}, status=404, headers=headers)
    return JsonResponse({'id': 42}, headers=headers)

urlpatterns = [path('orders/<str:key>', order)]
app = get_asgi_application()
