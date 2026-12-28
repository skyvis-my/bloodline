local gets, posts, threads = {}, {}, {}
local writes
function setup(thread)
  table.insert(threads, thread)
  thread:set("seed", #threads * 139)
end
function init(args)
  superseded = 0
  bad, reads, updates, unavailable = 0,0,0,0
  math.randomseed(seed)
  writes = tonumber(args[1])
  for i=1,64 do
    gets[i] = wrk.format("GET","/projects/"..i)
    posts[i] = wrk.format("POST","/projects/"..i.."/bump", {}, "1")
  end
end
function request()
  local key = math.random(64)
  if math.random(100) <= writes then return posts[key] end
  return gets[key]
end
function response(status, headers, body)
  if status == 503 then
    unavailable = unavailable+1
    if body == "superseded" then superseded = superseded+1 end
  elseif status ~= 200 then bad = bad+1
  elseif body:match("^W%d+$") then updates = updates+1
  elseif body:match("^%d+$") then reads = reads+1
  else bad = bad+1 end
end
function done(s, latency, requests)
  local function total(key)
    local n = 0
    for _,t in ipairs(threads) do n = n + t:get(key) end
    return n
  end
  print("Superseded: "..total("superseded"))
  print(string.format("RESULT %d %d %d %d %d %d %d %d %d %d", s.requests, s.duration,
    latency:percentile(50),latency:percentile(95),latency:percentile(99),
    total("reads"),total("updates"),total("unavailable"),total("bad"),
    s.errors.connect+s.errors.read+s.errors.write+s.errors.timeout))
end
