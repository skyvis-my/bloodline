from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

@app.get('/orders/{key}')
async def order(key: str, request: Request):
    if request.headers.get('x-demo-role') != 'member':
        return JSONResponse({'error': 'denied'}, 403, headers)
    if key != '42':
        return JSONResponse({'error': 'missing'}, 404, headers)
    return JSONResponse({'id': 42}, 200, headers)
