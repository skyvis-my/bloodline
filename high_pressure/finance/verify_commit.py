"""One-shot failure injection for the disposable, plaintext loopback test cluster."""
import asyncio
import os
import sys


async def drill(executable, phase):
    fired = False
    posts = 0
    probes = 0
    port = int(os.environ["PGPORT"])

    async def connect(client, downstream):
        nonlocal fired, posts, probes
        server, upstream = await asyncio.open_connection("127.0.0.1", port)

        async def relay(reader, writer, frontend):
            nonlocal fired, posts, probes
            startup = frontend
            while True:
                tag = b"" if startup else await reader.readexactly(1)
                startup = False
                size = await reader.readexactly(4)
                body = await reader.readexactly(int.from_bytes(size, "big") - 4)
                if frontend and tag in (b"Q", b"P"):
                    query = body.split(b"\0")[int(tag == b"P")].strip().rstrip(b";").upper()
                    if b"HP.POST_VERIFIED(" in query:
                        posts += 1
                    if b"HP.STATUS_VERIFIED(" in query:
                        probes += 1
                    cut = phase == "before" and query == b"COMMIT"
                else:
                    cut = phase == "after" and tag == b"C" and body == b"COMMIT\0"
                if cut and posts and not fired:
                    fired = True
                    return
                writer.write(tag + size + body)
                await writer.drain()

        tasks = [asyncio.create_task(relay(client, upstream, True)),
                 asyncio.create_task(relay(server, downstream, False))]
        try:
            await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        finally:
            for task in tasks:
                task.cancel()
            upstream.close()
            downstream.close()
            await asyncio.gather(*tasks, return_exceptions=True)

    async with await asyncio.start_server(connect, "127.0.0.1", 0) as listener:
        local = listener.sockets[0].getsockname()[1]
        url = os.environ["HP_TEST_URL"].replace(f":{port}/postgres?", f":{local}/cut_{phase}?")
        if f"@127.0.0.1:{local}/cut_{phase}?" not in url:
            raise RuntimeError("expected disposable loopback cluster")
        process = await asyncio.create_subprocess_exec(
            executable, env=dict(os.environ, HP_TEST_URL=url, HP_TEST_CUT=phase))
        try:
            code = await asyncio.wait_for(process.wait(), 20)
        except asyncio.TimeoutError:
            process.kill()
            await process.wait()
            raise
        if code or not fired or posts != 1 or probes != 2:
            raise RuntimeError(f"{phase} COMMIT: exit={code}, cut={fired}, posts={posts}, probes={probes}")


if __name__ == "__main__":
    asyncio.run(drill(sys.argv[1], sys.argv[2]))
