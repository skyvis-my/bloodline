import json, os, shutil, subprocess as sp, time
from pathlib import Path

b = Path(os.environ['B']).resolve()
d = os.environ['D']
out = b/'builds.jsonl'
with out.open('x') as log:
    for name in ['blood', 'jit', 'aot']:
        root = b/('build-'+name)
        root.mkdir()
        if name == 'blood':
            archive = sp.check_output(['git','archive','842b244d92d763271e2c8b209a661bb34dd1515a'],cwd='../..')
            sp.run(['tar','-xf','-','-C',root],input=archive,check=True)
            sp.run(['blood','pkg','fetch'],cwd=root,check=True)
            cmd=['blood','build','--release','sample.comparison.main','-o','app']
            src=root/'sample/comparison.blood'
        else:
            for f in ['Public.csproj','Program.cs']:
                shutil.copy('public/'+f, root)
            opts=['-p:NuGetAudit=false']
            if name=='aot':
                opts+=['-r','osx-arm64','-p:PublishAot=true']
            sp.run([d,'restore',*opts],cwd=root,check=True)
            cmd=[d,'publish','-c','Release','--no-restore','-o','out',*opts]
            src=root/'Program.cs'
        original=src.read_text()
        for phase in ['clean','edit','restore-source']:
            if phase!='clean':
                src.write_text(original.replace('Ada','Eve') if phase=='edit' else original)
            start=time.perf_counter()
            sp.run(cmd,cwd=root,check=True)
            elapsed=time.perf_counter()-start
            files=[root/'app'] if name=='blood' else [f for f in (root/'out').iterdir() if f.is_file() and f.suffix!='.pdb']
            row=dict(name=name,phase=phase,seconds=elapsed,bytes=sum(f.stat().st_size for f in files),
                     files=[f.name for f in files],lines=sum(bool(l.strip()) for l in original.splitlines()),source_bytes=len(original.encode()))
            print(json.dumps(row),file=log,flush=True)
            print(row,flush=True)
