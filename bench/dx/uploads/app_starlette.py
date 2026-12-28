from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import PlainTextResponse
from starlette.routing import Route

MAX_BYTES = 106_000_000
HEADROOM = 4_096
CHUNK = 1 << 20
SET_COOKIE = 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/'



async def health(request: Request) -> PlainTextResponse:
    return PlainTextResponse('ready')


async def cookie(request: Request) -> PlainTextResponse:
    if request.cookies.get('theme') != 'dark':
        return PlainTextResponse('denied', status_code=403)
    response = PlainTextResponse('dark')
    response.headers.append('set-cookie', SET_COOKIE)
    return response


async def upload(request: Request) -> PlainTextResponse:
    length = request.headers.get('content-length')
    if length is not None and length.isdigit() and int(length) > MAX_BYTES + HEADROOM:
        return PlainTextResponse('too large', status_code=413)
    try:
        form = await request.form(max_files=1, max_fields=1, max_part_size=MAX_BYTES + HEADROOM)
    except Exception:
        return PlainTextResponse('too large', status_code=413)
    file = form.get('file')
    if isinstance(file, list):
        file = file[-1]
    if file is None or isinstance(file, str):
        return PlainTextResponse('missing', status_code=422)
    size = 0
    while chunk := await file.read(CHUNK):
        size += len(chunk)
        if size > MAX_BYTES:
            return PlainTextResponse('too large', status_code=413)
    return PlainTextResponse(str(size))


app = Starlette(routes=[Route('/health', health), Route('/cookie', cookie),
                        Route('/upload', upload, methods=['POST'])])
