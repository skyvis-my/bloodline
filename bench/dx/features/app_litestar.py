from litestar import Litestar, Request, Response, get, post
from litestar.exceptions import ClientException
from pydantic import BaseModel, Field
from litestar.plugins.pydantic import PydanticPlugin

class Draft(BaseModel):
    quantity: int = Field(strict=True, ge=1, le=10)

headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

def policy(request: Request):
    if request.headers.get('x-demo-role') != 'member':
        return Response({'error': 'denied'}, status_code=403, headers=headers)

def invalid(request, exc):
    return Response({'error': 'invalid'}, status_code=422, headers=headers)

@get('/health')
async def health() -> str:
    return 'ready'

@get('/orders/{key:str}', before_request=policy)
async def read(key: str) -> Response:
    if key != '42':
        return Response({'error': 'missing'}, status_code=404, headers=headers)
    return Response({'id': 42}, headers=headers)

@post('/orders', before_request=policy, exception_handlers={ClientException: invalid})
async def create(data: Draft) -> Response:
    return Response(data, status_code=201, headers=headers)

app = Litestar([health, read, create], plugins=[PydanticPlugin(validate_strict=True)])
