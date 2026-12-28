"""Adapt the pinned Blust harness in a disposable, already-built checkout."""
from pathlib import Path
import hashlib
import sys

bench = Path(sys.argv[1]) / 'bench'
source = (bench/'run.py').read_bytes()
if hashlib.sha256(source).hexdigest() != '4423bcad3d2ed596cb663ff10681be127bbcdd9ba802d5b0046c1eb446b492e0':
    raise SystemExit('Expected the pinned upstream harness')
s = source.decode()
needle = '# Measured too'
s = s.replace(needle, '''SERVERS = [("Bloodline", "Blood", [f"{BIN}/bloodline"], {}, B, N)] + [
    s for s in SERVERS if s[0] in {"Blust", "Axum", "Gin", "Fastify", "Hono", "Express", "FastAPI"}
]
''' + needle)
s = s.replace(
    '        finally:', '''            print(rnd + 1, name, flush=True)
        finally:''')
s = s.replace('one core per server, {ROUNDS}', 'single server process per fixture, {ROUNDS}')
(bench/'compare.py').write_text(s)
