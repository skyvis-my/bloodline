from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, PlainTextResponse
from pydantic import BaseModel, Field

app = FastAPI()

class Draft(BaseModel):
    quantity: int = Field(strict=True, ge=1, le=10)

@app.middleware('http')
async def policy(request: Request, call_next):
    if request.url.path == '/health':
        return await call_next(request)
    if request.headers.get('x-demo-role') != 'member':
        response = JSONResponse({'error': 'denied'}, 403)
    else:
        response = await call_next(request)
    response.headers['Cache-Control'] = 'no-store'
    response.headers['X-Content-Type-Options'] = 'nosniff'
    return response

@app.exception_handler(RequestValidationError)
async def invalid(request, exc):
    return JSONResponse({'error': 'invalid'}, 422)

@app.get('/health')
async def health():
    return PlainTextResponse('ready')

@app.get('/orders/{key}')
async def read(key: str):
    if key != '42':
        return JSONResponse({'error': 'missing'}, 404)
    return {'id': 42}

@app.post('/orders', status_code=201)
async def create(draft: Draft):
    return draft
