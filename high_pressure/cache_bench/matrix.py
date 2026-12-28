"""Benchmark-only layer wiring and worker timing snapshots."""
import json
import pathlib
import urllib.request

def patch(app):
    hp = app / "hp"
    path = hp / "package.blood"
    path.write_text(path.read_text().replace("deps: [", 'deps: [\n        Dep { name: "cache", source: .Blood, caps: [] }'))
    p = hp / "main.blood"
    s = p.read_text()
    worker = s[s.index("priv layer ProjectWorkers"):s.index("pub fn main()")]
    worker = worker.replace("ProjectWorkers(pool: bloodline_borm.Pool)", "LocalWorkers(pool: bloodline_borm.Pool, state: std.sync.Mutex<LocalTitles>)").replace("BormProjects, ProjectBackend", "BormProjects, LocalProjects(state), ProjectBackend")
    local = pathlib.Path(__file__).with_name("local.in").read_text()
    (hp/"local.blood").write_text(local+"\n"+worker)
    s=s.replace('        if std.sys.Env.var("HP_REDIS_URL")', '''        if (std.os.env("HP_CACHE_MODE") ?? "") == "local" {
            let hot = cache.Cache.new<str, str>(cache.Config { max_entries: 128, ttl_ns: 5000000000 }) catch { _ => fail sql.Error.Usage }
            let state = std.sync.Mutex.new(LocalTitles { hot: move hot })
            defer { let _ = std.sync.Mutex.into_inner(move state) }
            start_local(pool, state, runtime_port()?, runtime_workers()?)?
            return
        }
        if std.sys.Env.var("HP_REDIS_URL")''')
    p.write_text(s)
    p = hp/"project_cache.blood"
    s=p.read_text().replace("CachedProjects(cache: std.sync.Mutex<bloodline.RedisCache<str>>)", "CachedProjects(cache: std.sync.Mutex<bloodline.RedisCache<str>>, all: Vec<std.sync.Mutex<bloodline.RedisCache<str>>>)")
    s=s.replace("        if std.sync.Mutex.with(cache, { mut c => c.should_bypass", """        if id == "bench_stats" {
            let rows: Vec<bloodline.CacheProfile> = []
            for i in 0..all.len_linear() {
                rows.push(std.sync.Mutex.with(all[i], { mut c => c.profile() }))
            }
            return .Ok(.Some(std.json.encode(rows)))
        }
        if std.sync.Mutex.with(cache, { mut c => c.should_bypass""")
    s=s.replace("serve_cached(pool, stores[slot],","serve_cached(pool, stores, stores[slot],").replace("serve_cached(pool: bloodline_borm.Pool, cache:", "serve_cached(pool: bloodline_borm.Pool, all: Vec<std.sync.Mutex<bloodline.RedisCache<str>>>, cache:").replace("CachedProjects(cache),", "CachedProjects(cache, all),")
    p.write_text(s)

def snapshot(url, mode):
    if mode == "pg":
        return {}
    with urllib.request.urlopen(url+"/projects/bench_stats",timeout=5) as req:
        rows = json.load(req)
    if mode == "local":
        return dict(zip(("hits","misses","invalidations","lookup_ns","invalidate_ns"),rows))
    totals = {}
    for row in rows:
        for name, obj in row.items():
            for k,v in (obj.items() if isinstance(obj,dict) else [("",obj)]):
                key = (name+"_"+k).rstrip("_")
                totals[key] = totals.get(key,0)+v
    return totals
