from starlette.applications import Starlette
from starlette.responses import JSONResponse, PlainTextResponse
from starlette.routing import Route
from starlette.middleware import Middleware
from starlette.middleware.base import BaseHTTPMiddleware

headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

async def policy(request, call_next):
    if request.url.path != '/health' and request.headers.get('x-demo-role') != 'member':
        return JSONResponse({'error': 'denied'}, 403, headers)
    return await call_next(request)

async def health(request):
    return PlainTextResponse('ready')

async def read(request):
    if request.path_params['key'] != '42':
        return JSONResponse({'error': 'missing'}, 404, headers)
    return JSONResponse({'id': 42}, 200, headers)

async def create(request):
    try:
        data = await request.json()
    except ValueError:
        data = None
    qty = data.get('quantity') if isinstance(data, dict) else None
    if type(qty) is not int or not 1 <= qty <= 10:
        return JSONResponse({'error': 'invalid'}, 422, headers)
    return JSONResponse({'quantity': qty}, 201, headers)

app = Starlette(routes=[
    Route('/health', health),
    Route('/orders/{key}', read),
    Route('/orders', create, methods=['POST']),
], middleware=[Middleware(BaseHTTPMiddleware, dispatch=policy)])
