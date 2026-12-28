from litestar import Litestar, Request, Response, get, post
from litestar.datastructures import UploadFile
from litestar.enums import MediaType

MAX_BYTES = 106_000_000
HEADROOM = 4_096
CHUNK = 1 << 20
SET_COOKIE = 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/'


def text(content: str, status_code: int = 200, **kwargs) -> Response:
    return Response(content, media_type=MediaType.TEXT, status_code=status_code, **kwargs)


@get('/health')
async def health() -> Response:
    return text('ready')


@get('/cookie')
async def cookie(request: Request) -> Response:
    if request.cookies.get('theme') != 'dark':
        return text('denied', 403)
    return text('dark', headers={'set-cookie': SET_COOKIE})


@post('/upload')
async def upload(request: Request) -> Response:
    form = await request.form()
    file = form.get('file')
    if isinstance(file, list):
        file = file[-1]
    if not isinstance(file, UploadFile):
        return text('missing', 422)
    size = 0
    while chunk := await file.read(CHUNK):
        size += len(chunk)
        if size > MAX_BYTES:
            return text('too large', 413)
    return text(str(size))


app = Litestar(
    route_handlers=[health, cookie, upload],
    request_max_body_size=MAX_BYTES + HEADROOM,
)
