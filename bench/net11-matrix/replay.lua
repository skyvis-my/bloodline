wrk.method = "POST"
wrk.headers["Content-Type"] = "application/json"
wrk.headers["X-Demo-Role"] = "member"
wrk.headers["If-Match"] = '"1"'
wrk.headers["Idempotency-Key"] = "seed"
wrk.body = '{"action":"approve","data":{"note":"ok"}}'
