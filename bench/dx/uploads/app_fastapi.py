from fastapi import FastAPI, File, Request, UploadFile
from fastapi.responses import PlainTextResponse

MAX_BYTES = 106_000_000
HEADROOM = 4_096
CHUNK = 1 << 20
SET_COOKIE = 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/'

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)


@app.get('/health')
async def health():
    return PlainTextResponse('ready')


@app.get('/cookie')
async def cookie(request: Request):
    if request.cookies.get('theme') != 'dark':
        return PlainTextResponse('denied', status_code=403)
    response = PlainTextResponse('dark')
    response.headers.append('set-cookie', SET_COOKIE)
    return response


@app.post('/upload', max_body_size=MAX_BYTES + HEADROOM)
async def upload(file: UploadFile | None = File(None)):
    if file is None:
        return PlainTextResponse('missing', status_code=422)
    size = 0
    while chunk := await file.read(CHUNK):
        size += len(chunk)
        if size > MAX_BYTES:
            return PlainTextResponse('too large', status_code=413)
    return PlainTextResponse(str(size))
