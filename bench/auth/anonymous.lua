local workers = {}
function setup(thread)
  table.insert(workers, thread)
end
function init(args)
  unexpected = 0
  checked = 0
end
function response(status, headers, body)
  checked = checked + 1
  if status ~= 401 or not string.find(body, '"error"') then
    unexpected = unexpected + 1
  end
end
function done(summary, latency, requests)
  local total, bad = 0, 0
  for _, thread in ipairs(workers) do
    total = total + thread:get("checked")
    bad = bad + thread:get("unexpected")
  end
  print(string.format("checked=%d unexpected=%d p50_us=%d p99_us=%d", total, bad, latency:percentile(50), latency:percentile(99)))
end
