"""Hold only the subscriber's inbound traffic while the command connection works."""
import asyncio
from pathlib import Path
import subprocess
import sys


async def main():
    worker, port, folder = sys.argv[1:]
    folder = Path(folder)
    count = 0
    resume = asyncio.Event()

    async def relay(reader, writer):
        nonlocal count
        count += 1
        subscriber = count == 2
        remote, upstream = await asyncio.open_connection("127.0.0.1", int(port))

        async def copy(src, dst, hold=False):
            try:
                while data := await src.read(65536):
                    if hold and (folder / "hold").exists():
                        await resume.wait()
                    dst.write(data)
                    await dst.drain()
            finally:
                dst.close()

        await asyncio.gather(copy(reader, upstream), copy(remote, writer, subscriber))

    async with await asyncio.start_server(relay, "127.0.0.1", 0) as proxy:
        url = f"redis://127.0.0.1:{proxy.sockets[0].getsockname()[1]}/0"
        process = await asyncio.create_subprocess_exec(worker, url, "silence", folder,
                                                       stderr=asyncio.subprocess.PIPE)
        try:
            assert await asyncio.wait_for(process.stderr.readline(), 5) == b"ready\n"
            assert count == 2
            (folder / "hold").touch()
            removed = subprocess.check_output(["redis-cli", "-p", port, "del", "bl:4:test:d:silent"])
            assert removed.strip() == b"1"
            delivered = subprocess.check_output([
                "redis-cli", "-p", port, "publish", "bl:0:bl:4:test:events",
                "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbbksilent",
            ])
            assert delivered.strip() == b"1"
            (folder / "deleted").touch()
            assert await asyncio.wait_for(process.stderr.readline(), 5) == b"validated\n"
            assert count == 2
            resume.set()
            assert await asyncio.wait_for(process.wait(), 5) == 0
        finally:
            if process.returncode is None:
                process.kill()
                await process.wait()
            if process.returncode:
                print((await process.stderr.read()).decode(), file=sys.stderr)


asyncio.run(main())
