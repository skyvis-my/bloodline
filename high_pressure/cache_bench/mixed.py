"""Benchmark-only mutations. Applied to the disposable generated app."""
import csv, http.client, os, subprocess, time

def patch(app):
    def replace(file, old, new):
        p = app / "hp" / (file+".blood")
        s = p.read_text()
        assert old in s
        p.write_text(s.replace(old,new,1))
    replace("main", "pub fn application()", '''priv fn bump(req: http.Request, who: Member) -> Result<str, bloodline.Fault> {
    let key = prepare(req, who)?
    .Ok("!$key")
}

pub fn application()''')
    replace("main","    bloodline.locked(move feature)",'''    feature.service_route(.Post, "/{id}/bump", bump)
    bloodline.locked(move feature)''')
    replace("main","pub service ProjectStore {",'''pub service ProjectStore {
    fn bump(tenant: str, id: str) -> Result<str, ProjectFault>''')
    replace("main","priv layer ProjectFixture: ProjectStore {",'''priv layer ProjectFixture: ProjectStore {
    fn bump(tenant: str, id: str) -> Result<str, ProjectFault> { .Err(.Internal) }''')
    replace("main","        let lookup = std.json",'''        if key.starts_with("!") {
            let input = std.json.decode<Lookup>(key[1..key.len()]) ?? return .Err(.Internal)
            let value = ProjectStore.bump(input.tenant, input.id).ok() ?? return .Err(.Internal)
            return .Ok(http.Response.text(200, "W$value"))
        }
        let lookup = std.json''')
    replace("project_store","    fn title(",'''    fn bump(tenant: str, id: str) -> Result<str, ProjectFault> {
        let value: str = bf_transactions.transaction(|mut tx| {
            let t = bf_expressions.bind(tenant)
            let k = bf_expressions.bind(id)
            let stmt: bf_expressions.Expr = bf_expressions"SELECT hp.bump(${t}, ${k})"
            let q = bloodline_borm.routine(stmt)?
            tx.scope().scalar<str>(move q)?
        }) ?? return .Err(.Internal)
        .Ok(move value)
    }
    fn title(''')
    replace("project_cache","    fn title(",'''    fn bump(tenant: str, id: str) -> Result<str, ProjectFault> {
        let value = ProjectStore.bump(tenant, id)?
        let input = Lookup { tenant: tenant.clone(), id: id.clone() }
        let ok = std.sync.Mutex.with(cache, { mut c => (try project_title_key().invalidate(mut c, input)).is_ok() })
        if !ok { return .Err(.Unavailable) }
        .Ok(move value)
    }
    fn title(''')

    if os.getenv("MIX_DIAG") == "1":
        # Preserve the HTTP status while exposing the cache failure class to wrk.
        replace("main", "ProjectFault { Unavailable, Internal }", "ProjectFault { Unavailable, Internal, Superseded }")
        replace("main", "            .Err(.Unavailable) =>", """            .Err(.Superseded) => .Ok(http.Response.text(503, "superseded")),
            .Err(.Unavailable) =>""")
        replace("project_cache", "                    .Err(.Unavailable) =>", """                    .Err(.Superseded) => .Err(.Superseded),
                    .Err(.Unavailable) =>""")
        replace("project_cache", "            .Err(_) =>", """            .Err(.Superseded) => .Err(.Superseded),
            .Err(_) =>""")

schema = """
GRANT UPDATE(title) ON hp.projects TO reader;
CREATE FUNCTION hp.bump(t text, k text) RETURNS text LANGUAGE SQL AS $$
UPDATE hp.projects SET title=(title::bigint+1)::text WHERE tenant=t AND id=k RETURNING title
$$;
UPDATE hp.projects SET title='0';
"""

def measure(app, out, here, port, service, pg, password, rp, sql, evals):
    duration = int(os.getenv("MIX_SECONDS", "75"))
    with open(out/"mixed.csv","w") as f:
        table = csv.writer(f)
        table.writerow("write_pct mode good_rps seconds p50_us p95_us p99_us reads writes unavailable bad socket_errors evals probes stale probe_errors final_mismatches".split())
        for pct, modes in [(10,("pg","redis")), (30,("redis","pg"))]:
            for mode in modes:
                if os.getenv("MIX_DIAG") == "1" and mode == "pg":
                    continue
                name = f"{pct}-{mode}"
                http_port = port()
                env = dict(os.environ, HP_PORT=http_port, HP_HTTP_WORKERS="4", HP_POOL_SIZE="10",
                           HP_DATABASE_URL=f"postgresql://reader:{password}@127.0.0.1:{pg}/postgres?sslmode=disable")
                if mode == "redis":
                    env.update(HP_REDIS_URL=f"redis://127.0.0.1:{rp}/0", HP_CACHE_PREFIX=name)
                url = "http://127.0.0.1:" + http_port
                with service(name+".server", app/"server", env=env) as proc:
                    for _ in range(120):
                        if proc.poll() is not None: raise RuntimeError("server exited")
                        if subprocess.run(["curl","-sf",url+"/projects/1"], capture_output=True).stdout.isdigit(): break
                        time.sleep(.05)
                    else: raise RuntimeError("readiness failed")
                    def req(conn, key, write=False):
                        path = "/projects/"+str(key)
                        conn.request("POST" if write else "GET",path+("/bump" if write else ""),b"1" if write else None)
                        res = conn.getresponse()
                        data = res.read()
                        if res.status != 200: return None
                        if write: assert data.startswith(b"W")
                        return int(data[1:] if write else data)
                    clients = [http.client.HTTPConnection("127.0.0.1",int(http_port),timeout=5) for _ in range(5)]
                    assert req(clients[0],65,True) is not None
                    def load(seconds):
                        return ["wrk","-t4","-c128",f"-d{seconds}s","--latency","-s",here/"mixed.lua",url,"--",str(pct)]
                    subprocess.run(load(3),check=True,stdout=subprocess.DEVNULL)
                    start = evals()
                    probes = stale = errors = 0
                    with open(out/(name+".txt"),"w") as log, open(out/(name+"-probes.csv"),"w") as pf:
                        trace = csv.writer(pf)
                        trace.writerow(["version","connection","observed","elapsed_us"])
                        with subprocess.Popen(load(duration), stdout=log) as bench:
                            while bench.poll() is None:
                                version = req(clients[0],65,True)
                                then = time.monotonic_ns()
                                if version is None: errors += 1
                                else:
                                    for idx, conn in enumerate(clients[1:]):
                                        value = req(conn,65)
                                        trace.writerow([version,idx,value,(time.monotonic_ns()-then)//1000])
                                        if value is None: errors += 1
                                        else:
                                            probes += 1
                                            stale += value != version
                                time.sleep(.15)
                            assert bench.returncode == 0
                    delta = evals()-start
                    count,us,p50,p95,p99,reads,writes,unavail,bad,sock = map(int,(out/(name+".txt")).read_text().split("RESULT ")[1].split())
                    assert reads and writes and count == reads+writes+unavail+bad
                    time.sleep(.3)
                    truth = sql("SELECT id,title FROM hp.projects WHERE id::int <= 65 ORDER BY id::int")
                    wrong = sum(req(c,k)!=int(v) for k,v in (line.split("|") for line in truth.splitlines()) for c in clients[1:])
                    for c in clients: c.close()
                    row = [pct,mode,round((reads+writes)*1e6/us),us/1e6,p50,p95,p99,reads,writes,unavail,bad,sock,delta,probes,stale,errors,wrong]
                    print(row,flush=True)
                    table.writerow(row)
                    f.flush()
