"""Check 1024 pre-established connections separately from wrk burst behavior."""
import asyncio
import json
from runner import command, engines, host, out, request, server

port = 18090
path = '/users/42'
expected = b'{"id":42,"name":"Ada"}'


def probe():
    if request(port,path)[:2] != (200,expected):
        raise ValueError('unexpected response')


async def get(stream):
    reader,writer = stream
    writer.write(b'GET /users/42 HTTP/1.1\r\nHost: 127.0.0.1:18090\r\n\r\n')
    await writer.drain()
    headers = (await reader.readuntil(b'\r\n\r\n')).lower().split(b'\r\n')
    if not headers[0].startswith(b'http/1.1 200 '):
        raise ValueError(headers[0])
    if b'content-length: 22' in headers:
        body = await reader.readexactly(22)
    elif b'transfer-encoding: chunked' in headers:
        body = b''
        while True:
            n = int((await reader.readline()).strip(),16)
            body += await reader.readexactly(n)
            if await reader.readexactly(2)!=b'\r\n':
                raise ValueError('chunk framing')
            if n==0:
                break
    else:
        raise ValueError(headers)
    if body != expected:
        raise ValueError(body)


async def test():
    streams = []
    try:
        for _ in range(32):
            batch = await asyncio.gather(*(asyncio.open_connection(host,port) for _ in range(32)))
            streams.extend(batch)
            await asyncio.gather(*(get(s) for s in batch))
            await asyncio.sleep(.025)
        for _ in range(10):
            await asyncio.gather(*(get(s) for s in streams))
        return dict(connections=len(streams),responses=len(streams)*11)
    finally:
        for _, writer in streams:
            writer.close()
        await asyncio.gather(*(w.wait_closed() for _,w in streams),return_exceptions=True)


for engine in engines:
    target = out/f'ramp-{engine}.txt'
    if not target.exists():
        with server(command(engine,'public'),port,probe):
            result = asyncio.run(asyncio.wait_for(test(),30))
            probe()
        target.write_text(json.dumps(result)+'\n')
        print(engine,result)
