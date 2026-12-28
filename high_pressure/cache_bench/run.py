"""Run from the checkout with a new output directory as the only argument."""
import csv, os, pathlib, secrets, socket, subprocess as sp, sys, tempfile, time
from contextlib import contextmanager, ExitStack

here = pathlib.Path(__file__).resolve().parent
out = pathlib.Path(sys.argv[1]).resolve()
out.mkdir()
os.chdir(here.parents[1])
os.environ["PATH"] = os.getenv("PG_BIN", "/opt/homebrew/opt/postgresql@18/bin") + ":" + os.environ["PATH"]
os.environ.pop("HP_REDIS_URL", None)

def run(*args, **kw):
    return sp.check_output(args, text=True, **kw).strip()

def port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return str(s.getsockname()[1])

@contextmanager
def service(log, *args, **kw):
    with open(out / log, "w") as f:
        p = sp.Popen(args, stdout=f, stderr=f, **kw)
        try:
            yield p
        finally:
            p.terminate()
            try:
                p.wait(5)
            except sp.TimeoutExpired:
                p.kill()
                p.wait()

with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
    app = pathlib.Path(tmp) / "app"
    run("./bloodline-cli", "new", app, "--profile", "high-pressure", "--db", "postgres")
    main = app / "hp/main.blood"
    src = main.read_text()
    assert "HP_REDIS_URL" in src
    main.write_text(src.replace('verify(req: http.Request) -> Result<Member, bloodline.Fault> { .Err(.Denied) }',
                                'verify(req: http.Request) -> Result<Member, bloodline.Fault> { project_member(req) }'))
    matrix_mode = "--matrix" in sys.argv
    mixed_mode = "--mixed" in sys.argv or matrix_mode
    if mixed_mode:
        import mixed
        mixed.patch(app)
        if matrix_mode:
            import matrix
            matrix.patch(app)
    run("blood", "pkg", "fetch", cwd=app)
    run("blood", "build", "hp.main", "--release", "-o", "server", cwd=app)
    db = pathlib.Path(tmp) / "pg"
    password = secrets.token_hex(20)
    pw = pathlib.Path(tmp) / "pw"
    pw.write_text(password)
    run("initdb", "-D", db, "-U", "bench", "-A", "scram-sha-256", "--pwfile", pw, "--locale=C", "-E", "UTF8")
    pg = port()
    run("pg_ctl", "-D", db, "-l", db/"log", "-o", f"-p {pg} -h 127.0.0.1 -k {tmp}", "-w", "start")
    stack.callback(run, "pg_ctl", "-D", db, "-m", "fast", "-w", "stop")
    def sql(query):
        return run("psql", "-XAt", "-v", "ON_ERROR_STOP=1", "-h", "127.0.0.1", "-p", pg, "-U", "bench", "postgres", "-c", query, env=dict(os.environ, PGPASSWORD=password))
    sql((app/"sql/01_projects.sql").read_text() + """
    INSERT INTO hp.projects SELECT 'harbour', i::text, 'benchmark-title' FROM generate_series(1,1024) i;
    CREATE ROLE reader LOGIN PASSWORD '%s';
    GRANT USAGE ON SCHEMA hp TO reader;
    GRANT SELECT ON hp.projects TO reader;
    ANALYZE hp.projects;""" % password)
    rp = port()
    stack.enter_context(service("redis.log", "redis-server", "--bind", "127.0.0.1", "--port", rp, "--dir", tmp, "--save", "", "--appendonly", "no"))
    time.sleep(.3)
    def redis(*args):
        return run("redis-cli", "-p", rp, *args)
    def evals():
        for line in redis("info", "commandstats").splitlines():
            if line.startswith("cmdstat_evalsha:"):
                return int(line.split("=")[1].split(",")[0])
        return 0
    if mixed_mode:
        sql(mixed.schema)
        mixed.measure(app, out, here, port, service, pg, password, rp, sql, evals, matrix_mode)
        sys.exit(0)
    results = stack.enter_context(open(out/"results.csv", "w"))
    table = csv.writer(results)
    table.writerow("keys round mode rps p50_us p95_us p99_us bad socket_errors evals requests".split())
    for keys in (64, 1024):
        for n in range(1,4):
            for mode in (["pg", "redis"] if (n + keys//1024)%2 else ["redis","pg"]):
                name = f"{keys}-{n}-{mode}"
                http = port()
                env = dict(os.environ, HP_PORT=http, HP_HTTP_WORKERS="4", HP_POOL_SIZE="10",
                           HP_DATABASE_URL=f"postgresql://reader:{password}@127.0.0.1:{pg}/postgres?sslmode=disable")
                if mode == "redis":
                    env.update(HP_REDIS_URL=f"redis://127.0.0.1:{rp}/0", HP_CACHE_PREFIX=name)
                url = "http://127.0.0.1:" + http
                with service(name+".server", app/"server", env=env) as proc:
                    for _ in range(100):
                        if proc.poll() is not None: raise RuntimeError(name+" server exited")
                        if sp.run(["curl","-sf",url+"/projects/1"],capture_output=True).stdout == b"benchmark-title": break
                        time.sleep(.05)
                    else: raise RuntimeError("failed readiness check")
                    def load(duration):
                        return run("wrk","-t4","-c128","-d"+duration,"--latency","-s",here/"load.lua",url,"--",str(keys))
                    load("2s")
                    start = evals()
                    log = load("6s")
                    delta = evals()-start
                    (out/(name+".txt")).write_text(log+"\n")
                    count,us,*stats = map(int,log.split("RESULT ")[1].split())
                    row = [keys,n,mode,round(count*1e6/us),*stats,delta,count]
                    print(row,flush=True)
                    table.writerow(row)
                    results.flush()
                    assert count and not any(stats[-2:]) and (mode=="redis" or delta==0)
