"""Time automated project creation only. The starter contents differ."""
import json
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile
import time

b = Path(os.environ['B']).resolve()
d = os.environ['D']
with (Path(sys.argv[1])/'scaffold.jsonl').open('x') as f:
    for rnd in range(4):
        for name in (['blood','dotnet'] if rnd%2 else ['dotnet','blood']):
            with tempfile.TemporaryDirectory() as tmp:
                dest = Path(tmp)/'Demo'
                cmd = ([b/'src/bloodline-cli','new',dest] if name=='blood' else
                       [d,'new','web','--no-restore','-o',dest])
                start = time.perf_counter()
                sp.run(cmd,check=True,stdout=sp.DEVNULL)
                elapsed = time.perf_counter()-start
                expected = dest/('api/main.blood' if name=='blood' else 'Program.cs')
                if not expected.is_file():
                    raise ValueError(expected)
                print(json.dumps(dict(name=name,round=rnd,seconds=elapsed,
                                      files=sum(p.is_file() for p in dest.rglob('*')))),file=f)
