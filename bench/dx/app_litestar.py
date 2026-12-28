from litestar import Litestar, Request, Response, get

headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

@get('/orders/{key:str}')
async def order(key: str, request: Request) -> Response:
    if request.headers.get('x-demo-role') != 'member':
        return Response({'error': 'denied'}, status_code=403, headers=headers)
    if key != '42':
        return Response({'error': 'missing'}, status_code=404, headers=headers)
    return Response({'id': 42}, headers=headers)

app = Litestar([order], openapi_config=None)
