local ids, cursor, errors = {}, 0, 0
local threads = {}
function setup(thread)
  table.insert(threads, thread)
  thread:set("offset", #threads * 17)
end
function init(args)
  bad = 0
  for i=1,tonumber(args[1]) do ids[i] = wrk.format("GET", "/projects/"..i) end
  cursor = offset
end
function request()
  cursor = cursor % #ids + 1
  return ids[cursor]
end
function response(status, headers, body)
  if status ~= 200 or body ~= "benchmark-title" then bad = bad + 1 end
end
function done(s, latency, requests)
  for _,t in ipairs(threads) do errors = errors + t:get("bad") end
  print(string.format("RESULT %d %d %d %d %d %d %d", s.requests, s.duration,
    latency:percentile(50), latency:percentile(95), latency:percentile(99), errors,
    s.errors.connect + s.errors.read + s.errors.write + s.errors.timeout))
end
