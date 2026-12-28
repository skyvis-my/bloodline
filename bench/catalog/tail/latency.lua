-- Each process owns one route. wrk associates timing with each connection,
-- so responses completing out of order still have the right start times.
local threads = {}
function setup(thread)
    threads[#threads + 1] = thread
end

function init()
    bad = 0
    expected = tonumber(os.getenv("EXPECTED"))
    if os.getenv("METHOD") == "POST" then
        wrk.method = "POST"
        wrk.headers["Content-Type"] = "application/json"
        wrk.body = '{"name":"Ada"}'
    end
end

function response(status)
    if status ~= expected then bad = bad + 1 end
end

function done(summary, latency)
    local unexpected = 0
    for _,thread in ipairs(threads) do
        unexpected = unexpected + thread:get("bad")
    end
    local e = summary.errors
    local transport = e.connect + e.read + e.write + e.timeout
    local completed = summary.requests
    local output = assert(io.open(os.getenv("RESULT"), "w"))
    output:write(string.format("%s,%d,%.2f,%d,%d,%d,%d,%d\n",
        os.getenv("LABEL"), completed, completed*1e6/summary.duration,
        latency:percentile(50), latency:percentile(99), latency:percentile(99.9),
        unexpected, transport))
    output:close()
end
