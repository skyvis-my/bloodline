# Comparing the email-code flows

The two fixtures exercise existing accounts and revocable sessions. The [Better Auth peer](peer/README.md) pins Better Auth 1.7.32. The [Bloodline test](../../tests/auth/auth_http.blood) runs the application router in process with a real PostgreSQL store. Its delivery adapter captures a code in memory. The peer listens on loopback and writes to a local sink. Timing one against the other in this configuration would measure different work.

## Functional comparison

| Operation | Bloodline candidate | Better Auth fixture |
| --- | --- | --- |
| Request code | POST /auth/email/request, generic 202 | POST /api/auth/email-otp/send-verification-otp |
| Verify | POST /auth/email/verify, minimal login body and cookie | POST /api/auth/sign-in/email-otp, peer session response and cookie |
| Read | GET /auth/session with a live store lookup | GET /session wraps get-session for consistent denial |
| Revoke | POST /auth/sign-out, origin and CSRF token | POST /api/auth/sign-out with the peer origin policy |
| Directory | Existing account mapped by canonical identifier | Existing application user table |
| Verification only | LoginPreset.VerifyOnly has no routes or migrations | A separate minimal installation remains to be measured |

Run the Bloodline checks with `sh tests/auth/auth_pg.sh` and `sh tests/auth/auth_http.sh`. Follow the [peer setup](peer/README.md#run-it) to run its contract checks. The peer documents pinned behavior and differences. These results cover the specific adapters tested. They do not establish a general advantage for either library.

## Anonymous session read on loopback

On an Apple M4 Pro running macOS 27.3.1, four five-second trials per server yielded the following medians. The [raw wrk output](anonymous-results.txt) includes all trials in execution order. Every response was a 401 with an error body. The driver used wrk 4.2.0, one thread, eight keep-alive connections and ABBA ordering twice. Other work ran on the machine. Bloodline throughput ranged from 162,085 to 236,190 requests per second, so treat the figures as exploratory.

| Fixture | Requests per second | Median of trial p50 | Median of trial p99 |
| --- | ---: | ---: | ---: |
| Blood 0.0.25 release | 200,769 | 24.5 µs | 194 µs |
| Better Auth 1.7.32 on Node 22.23.4 | 29,902 | 217.5 µs | 878 µs |

This measures the cost of rejecting an absent cookie, including the HTTP stack and JSON response. Bloodline ran its cookie verifier with an offline store. The peer used its getSession wrapper. The bodies differed by six bytes. Neither path needed to load a valid session. These numbers tell us nothing about sign-in, authenticated reads or database throughput.

To reproduce, run the peer setup and start commands above, start `sh bench/auth/serve-anonymous.sh` in a second terminal and run `sh bench/auth/anonymous.sh` in a third. Check that every trial reports zero unexpected responses and no socket errors. Stop both servers and the peer cluster afterward.

## Reproduce the workload plan

From the project root, choose a new output directory.

```sh
blood run bench/auth/schedule.blood -- bench/local/auth-smoke --smoke
blood run bench/auth/report.blood -- --sample
```

The first command writes the schedule and command templates. The second exercises the report with synthetic records. Keep those records out of benchmark results. The scheduler warns about missing workload scripts. The templates require a live Bloodline benchmark server, independent cookie jars and one-time fixtures. They are not a load runner.

The scheduler generates the same plan for the same flags and requires a new
output directory. A driver reads `entries.jsonl` in order and writes the raw
records beside it.

## Report input

Run `blood run bench/auth/report.blood -- OUTPUT` to summarize the paired
records in `OUTPUT/runs.jsonl`. Use `--sample-runs` in place of `OUTPUT`
to print synthetic records in the same format.

Write one JSON object per line, with one row per workload, concurrency, round
and engine. Each round pairs the same workload and concurrency across
`bloodline` and `better-auth`. Assign `order` 1 to the engine that starts
first and `order` 2 to the other. Alternate which engine starts first across
rounds.

```json
{"workload":"session-read","concurrency":16,"round":3,"engine":"bloodline","order":2,"rps":24360.2,"p50_ms":0.60,"p95_ms":1.31,"p99_ms":2.66,"cpu_ms_per_success":0.037,"peak_rss_kib":52350,"requests":1461612,"errors":0,"correct":true,"secure":true}
```

Measure `rps` and `requests` over the timed window using responses that
match the workload's expected outcome. Put transport failures and unexpected
statuses in `errors`. For denial workloads, record expected 401, 403 and 429
responses in `denials` and count the 429s in `throttled`. Both fields default
to zero. Set `correct` from the pre-timing checks on responses, cookies and
persisted state. Set `secure` from the comparison of expiry, refresh,
rate-limit, origin and revocation behavior. The report requires zero errors
and both checks to pass. Use the optional `mismatches` string array to
record sanitized configuration differences.

Keep raw histograms, warm-up and cold-start data, database counts and
environment probes in the output directory. You can add an optional
`meta.json` with sanitized string arrays under `environment`, `commits`,
`commands` and `configs`.

The report divides Bloodline's measurements by Better Auth's within each
pair. Higher throughput and lower latency, CPU time and memory usage favor
Bloodline. Absolute medians can come from different pairs. The report flags
workload and concurrency combinations with fewer than five pairs.

## Before publishing numbers

Use identical database versions, connection management, TLS, expiry, refresh, throttling and mail acceptance boundaries. The current Bloodline store opens a connection per query and the peer pools connections. Match those first. Confirm protected reads check current account status, repeat verification fails and a revoked cookie cannot resolve. Record any remaining mismatch and omit unmatched workloads from speed comparisons. Keep a separate run for each cold start. Only real paired measurements with correctness and policy checks belong in the report's runs.jsonl.
