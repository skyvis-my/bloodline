from flask import Flask, Request, Response, request
from a2wsgi import WSGIMiddleware

MAX_BYTES = 106_000_000
HEADROOM = 4_096
SET_COOKIE = 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/'


class CountingStream:
    """Sink for a multipart file part: totals the bytes written, keeps none of them."""

    def __init__(self) -> None:
        self.size = 0

    def write(self, data: bytes) -> int:
        self.size += len(data)
        return len(data)

    def writelines(self, lines) -> None:
        for line in lines:
            self.write(line)

    def read(self, size: int = -1) -> bytes:
        return b''

    def readline(self, size: int = -1) -> bytes:
        return b''

    def seek(self, offset: int = 0, whence: int = 0) -> int:
        return 0

    def tell(self) -> int:
        return self.size

    def flush(self) -> None:
        pass

    def close(self) -> None:
        pass


class UploadRequest(Request):
    def _get_file_stream(self, total_content_length, content_type, filename=None, content_length=None):
        return CountingStream()


def text(body, status=200, headers=None):
    return Response(body, status=status, mimetype='text/plain', headers=headers)


server = Flask(__name__, static_folder=None)
server.request_class = UploadRequest


@server.get('/health')
def health():
    return text('ready')


@server.get('/cookie')
def cookie():
    if request.cookies.get('theme') != 'dark':
        return text('denied', 403)
    return text('dark', headers={'Set-Cookie': SET_COOKIE})


@server.post('/upload')
def upload():
    declared = request.content_length or 0
    if declared > MAX_BYTES + HEADROOM:
        return text('too large', 413)
    file = request.files.get('file')
    if file is None:
        return text('missing', 422)
    size = file.stream.size
    if size > MAX_BYTES:
        return text('too large', 413)
    return text(str(size))


app = WSGIMiddleware(server)
