from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

async def order(request):
    if request.headers.get('x-demo-role') != 'member':
        return JSONResponse({'error': 'denied'}, 403, headers)
    if request.path_params['key'] != '42':
        return JSONResponse({'error': 'missing'}, 404, headers)
    return JSONResponse({'id': 42}, 200, headers)

app = Starlette(routes=[Route('/orders/{key}', order)])
