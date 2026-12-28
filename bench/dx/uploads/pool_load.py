"""Concurrent fixed-length upload harness for one loopback listener. Stdlib only.

Starts a binary that serves the sample/stream_files.blood protocol on
127.0.0.1:18495 (fixed-length multipart POST /upload with one "file" part, one
request per connection, and the decimal byte count as the only response body),
then sends --clients simultaneous --mib uploads from threads that stream from a
single shared 64 KiB block, so client memory stays flat as the payload grows.
Server RSS is sampled in its own thread. Every upload must answer 200 with the
exact decimal length and no trailing bytes. Recovery is checked after an
interrupted request on an idle listener and while a wave is in flight.
"""
import argparse
from contextlib import contextmanager
import ctypes
import json
from pathlib import Path
import os
import platform
import shutil
import socket
import struct
import subprocess as sp
import sys
import threading
import time

try:
    import resource
except ImportError:
    resource = None

host = '127.0.0.1'
part_cap = 104857600
content_cap = 106000000
boundary = 'bloodline-concurrent-28'
prefix = (f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="bench.bin"\r\n'
          'Content-Type: application/octet-stream\r\n\r\n').encode()
suffix = f'\r\n--{boundary}--\r\n'.encode()
block = bytes(range(256)) * 256
abort_fraction = 0.5
park_s = 0.05
clock = time.perf_counter


def resident_backend():
    """Return (method, callable(pid) -> resident bytes or None) without third-party packages."""
    if sys.platform.startswith('linux'):
        page = os.sysconf('SC_PAGE_SIZE')

        def linux(pid):
            try:
                with open('/proc/' + str(pid) + '/statm', 'rb') as handle:
                    return int(handle.read().split()[1]) * page
            except (OSError, IndexError, ValueError):
                return None
        return '/proc', linux
    if sys.platform == 'darwin':
        try:
            libc = ctypes.CDLL(None)
            libc.proc_pidinfo.restype = ctypes.c_int
        except (OSError, AttributeError):
            libc = None

        def darwin(pid):
            if libc is None:
                return None
            buffer = ctypes.create_string_buffer(512)
            # struct proc_taskinfo keeps pti_resident_size at a fixed 8 byte offset.
            copied = libc.proc_pidinfo(ctypes.c_int(pid), ctypes.c_int(4), ctypes.c_uint64(0),
                                       buffer, ctypes.c_int(512))
            return int.from_bytes(buffer.raw[8:16], 'little') if copied >= 16 else None
        return 'proc_pidinfo', darwin

    def ps(pid):
        try:
            done = sp.run(['ps', '-o', 'rss=', '-p', str(pid)], capture_output=True,
                          text=True, timeout=5)
            return int(done.stdout) * 1024
        except (OSError, ValueError, sp.TimeoutExpired):
            return None
    return 'ps', ps


method, resident = resident_backend()


def client_peak_bytes():
    if resource is None:
        return None
    peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    return peak if sys.platform == 'darwin' else peak * 1024


@contextmanager
def sampling(pid, interval):
    """Sample one process's resident memory until the block exits, then report its window."""
    stats = {'rss_method': method, 'interval_ms': round(1000 * interval, 3)}
    values = []
    stop = threading.Event()

    def loop():
        while not stop.wait(interval):
            value = resident(pid)
            if value is None:
                stop.set()
                return
            values.append(value)

    lead = resident(pid)
    if lead is not None:
        values.append(lead)
    thread = threading.Thread(target=loop, daemon=True)
    thread.start()
    try:
        yield stats
    finally:
        stop.set()
        thread.join(timeout=5)
        tail = resident(pid)
        if tail is not None:
            values.append(tail)
        stats['samples'] = len(values)
        stats['rss_start'] = values[0] if values else None
        stats['rss_peak'] = max(values) if values else None
        stats['rss_end'] = values[-1] if values else None


class Reply(ValueError):
    pass


def read_reply(sock):
    """Return (status, body, trailing byte count) for one response, honouring Content-Length."""
    head = b''
    while b'\r\n\r\n' not in head:
        chunk = sock.recv(4096)
        if not chunk:
            raise Reply('connection closed before a complete head')
        head += chunk
        if len(head) > 65536:
            raise Reply('response head exceeded 64 KiB')
    head_text, rest = head.split(b'\r\n\r\n', 1)
    fields = {}
    for line in head_text.split(b'\r\n')[1:]:
        key, _, value = line.partition(b':')
        fields[key.strip().lower()] = value.strip()
    pieces = head_text.split(b' ', 2)
    if len(pieces) < 2 or not pieces[1].isdigit():
        raise Reply('malformed status line: ' + repr(head_text[:80]))
    status = int(pieces[1])
    if b'content-length' not in fields:
        while True:
            chunk = sock.recv(4096)
            if not chunk:
                break
            rest += chunk
        return status, rest, 0
    need = int(fields[b'content-length'])
    while len(rest) < need:
        chunk = sock.recv(4096)
        if not chunk:
            break
        rest += chunk
    return status, rest[:need], max(0, len(rest) - need)


def request_head(length):
    return (f'POST /upload HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n'
            f'Content-Type: multipart/form-data; boundary={boundary}\r\n'
            f'Content-Length: {length}\r\n\r\n').encode()


def open_socket(port, timeout, retries=3):
    start = clock()
    for attempt in range(retries + 1):
        try:
            sock = socket.create_connection((host, port), timeout=timeout)
            break
        except ConnectionRefusedError:
            if attempt == retries:
                raise
            time.sleep(0.02 * (attempt + 1))
    sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    return sock, 1000 * (clock() - start)


def drop(sock, mode, drain_s):
    """End like a client that gave up: a reset discards queued bytes, a half-close sends EOF."""
    if mode == 'reset':
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
        return 'reset'
    sock.shutdown(socket.SHUT_WR)
    sock.settimeout(drain_s)
    try:
        read_reply(sock)
    except (OSError, ValueError):
        pass
    return 'half-close'


def upload(port, payload, timeout, abort_at=None, mode='reset', pause_at=None, pause_s=None, trace=None):
    """Stream one fixed-length upload, optionally pausing mid-body or interrupting it early."""
    begin = clock()
    sock, connect_ms = open_socket(port, timeout)
    part = 0
    try:
        sock.sendall(request_head(len(prefix) + payload + len(suffix)) + prefix)
        cut = int(payload * abort_at) if abort_at is not None else None
        while part < payload:
            if cut is not None and part >= cut:
                dropped = drop(sock, mode, min(5, timeout))
                return {'dropped': dropped, 'part_bytes': part, 'connect_ms': connect_ms,
                        'ms': 1000 * (clock() - begin)}
            if pause_at is not None and trace is not None and 'parked' not in trace and part >= pause_at:
                trace['parked'] = clock()
                time.sleep(pause_s)
            amount = min(len(block), payload - part)
            sock.sendall(block[:amount])
            part += amount
        sock.sendall(suffix)
        status, body, trailing = read_reply(sock)
    finally:
        sock.close()
    return {'dropped': None, 'part_bytes': part, 'connect_ms': connect_ms, 'status': status,
            'body': body.decode(errors='replace'), 'trailing_bytes': trailing,
            'ms': 1000 * (clock() - begin)}


def health(port, timeout):
    sock, _ = open_socket(port, timeout)
    try:
        sock.sendall(f'GET /health HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n'.encode())
        status, body, trailing = read_reply(sock)
    finally:
        sock.close()
    return status, body.decode(errors='replace'), trailing


def wait_ready(port, timeout, proc=None):
    start = clock()
    while clock() - start < timeout:
        try:
            return health(port, 1)
        except (OSError, ValueError):
            if proc is not None and proc.poll() is not None:
                raise RuntimeError(f'binary exited with {proc.returncode} before serving health')
            time.sleep(0.005)
    raise RuntimeError(f'no health reply within {timeout}s')


def recover(budget):
    """Wait for a free listener, then complete one full upload of the wave size.

    A client that resets mid-body leaves the server reading a dead connection until its
    idle read timeout fires, so health only answers once the listener is free again.
    """
    start = clock()
    attempts = 0
    row = {}
    error = None
    while clock() - start < budget:
        attempts += 1
        try:
            status, body, _ = health(port, 1)
            if (status, body) != (200, 'ready'):
                raise Reply(f'health returned {status} {body!r}')
            row = upload(port, payload, args.timeout)
            if not _exact(row, payload):
                raise Reply(f"upload returned {row.get('status')} {row.get('body')!r}")
            error = None
            break
        except (OSError, ValueError) as fault:
            error = type(fault).__name__ + ': ' + str(fault)[:120]
            time.sleep(0.05)
    return dict(recover_ms=1000 * (clock() - start), attempts=attempts, error=error, **row)


def median(values):
    ordered = sorted(values)
    middle = len(ordered) // 2
    if len(ordered) % 2:
        return ordered[middle]
    return (ordered[middle - 1] + ordered[middle]) / 2


def _exact(result, payload):
    return (result.get('status') == 200 and result.get('body') == str(payload)
            and not result.get('trailing_bytes') and result.get('dropped') is None)


def in_flight(rows):
    events = []
    for row in rows:
        events.append((row['begin_ms'], 1))
        events.append((row['end_ms'], -1))
    peak = current = 0
    for _, direction in sorted(events):
        current += direction
        peak = max(peak, current)
    return peak


def overlap_probe():
    """Park one upload mid-body, then probe /health only inside that window.

    A one-at-a-time listener is blocked reading the parked upload and cannot answer until the
    client resumes, so an answer inside the window proves two requests were served at once.
    The 50 ms park stays far below the listener's 10s idle read timeout.
    """
    trace = {}
    holder = {}

    def sender():
        holder['start'] = clock()
        holder['row'] = upload(port, payload, args.timeout, pause_at=park_bytes, pause_s=park_s,
                               trace=trace)
        holder['end'] = clock()

    thread = threading.Thread(target=sender, daemon=True)
    thread.start()
    while 'parked' not in trace and thread.is_alive():
        time.sleep(0.001)
    answered = None
    error = None
    attempts = 0
    while 'parked' in trace and clock() < trace['parked'] + park_s:
        attempts += 1
        try:
            sock, _ = open_socket(port, max(0.005, trace['parked'] + park_s - clock()), retries=0)
            try:
                sock.sendall(f'GET /health HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n'.encode())
                status, body, _ = read_reply(sock)
            finally:
                sock.close()
            answered = [status, body.decode(errors='replace')]
            trace['replied'] = clock()
            break
        except ConnectionRefusedError:
            error = 'ConnectionRefusedError'
            time.sleep(0.002)
        except (OSError, ValueError) as fault:
            error = type(fault).__name__
            break
    thread.join(timeout=args.timeout + 30)
    row = holder.get('row', {})
    start = holder.get('start') or clock()
    return dict(park_bytes=park_bytes, park_ms=1000 * park_s, probe_attempts=attempts,
                answered=answered, error=error, upload_exact=_exact(row, payload),
                parked_ms=1000 * (trace['parked'] - start) if 'parked' in trace else None,
                reply_ms=1000 * (trace['replied'] - start) if 'replied' in trace else None,
                upload_ms=1000 * ((holder.get('end') or clock()) - start),
                served_during_park='replied' in trace and 'parked' in trace,
                passed=bool(answered == [200, 'ready'] and 'replied' in trace))


parser = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument('binary', type=Path, help='loopback server built like sample/stream_files.blood')
parser.add_argument('directory', type=Path, help='new output directory for jsonl records and the log')
parser.add_argument('--clients', type=int, default=16, help='simultaneous uploads per wave [16]')
parser.add_argument('--mib', type=int, default=100,
                    help=f'file part in MiB, at most 100 ({part_cap} bytes) [100]')
parser.add_argument('--trials', type=int, default=3, help='waves to run, for a median and range [3]')
parser.add_argument('--aborts', type=int, help='clients in the last wave that stop mid-body '
                      '(default: a quarter of --clients, at most 4)')
parser.add_argument('--port', type=int, default=18495, help='loopback port the binary listens on [18495]')
parser.add_argument('--interval', type=float, default=0.002, help='server RSS sample interval in s [0.002]')
parser.add_argument('--timeout', type=float, default=120, help='per-request socket timeout, '
                      'matching the 120s server read deadline [120]')
parser.add_argument('--recover-within', type=float, default=15, help='seconds allowed for the '
                      'listener to finish an interrupted upload before recovery is checked, '
                      'above the 10s idle read timeout [15]')
args = parser.parse_args()

if not 1 <= args.clients <= 64:
    parser.error('--clients must be between 1 and 64')
if not 1 <= args.mib <= 100:
    parser.error(f'--mib must be between 1 and 100; the sample decoder caps the part at {part_cap} bytes')
if args.trials < 1:
    parser.error('--trials must be at least 1')
if args.interval < 0.0005 or args.timeout <= 0 or args.recover_within <= 0:
    parser.error('--interval must be at least 0.0005 and --timeout and --recover-within positive')
aborts = args.aborts if args.aborts is not None else min(max(1, args.clients // 4), args.clients - 1)
if not 0 <= aborts < args.clients:
    parser.error('--aborts must be at least 0 and fewer than --clients')
payload = args.mib * 1048576
park_bytes = min(payload, 4 * len(block))
if len(prefix) + payload + len(suffix) > content_cap:
    parser.error(f'Content-Length would exceed the {content_cap} byte listener cap')
binary = args.binary.resolve()
if not binary.is_file() or not os.access(binary, os.X_OK):
    raise SystemExit('not an executable binary: ' + str(binary))
port = args.port
out = args.directory
if out.exists():
    raise SystemExit('output directory already exists: ' + str(out))
out.mkdir(parents=True)
interval = max(args.interval, 0.05) if method == 'ps' else args.interval
problems = []
notes = []
waves = []


def record(name, **data):
    with (out / name).open('a') as handle:
        print(json.dumps(data), file=handle)


def check(kind, **data):
    record('checks.jsonl', kind=kind, **data)
    if not data.get('ok', True):
        problems.append(kind if data.get('trial') is None else f"{kind} trial {data['trial']}")


record('env.jsonl', cmd='harness', output=json.dumps(
    dict(port=port, clients=args.clients, mib=args.mib, trials=args.trials, aborts=aborts,
         payload_bytes=payload, framing_bytes=len(prefix) + len(suffix), block_bytes=len(block),
         abort_fraction=abort_fraction, interval_ms=1000 * interval, timeout_s=args.timeout,
         recover_within_s=args.recover_within,
         rss_method=method, binary=os.path.relpath(binary), argv=[str(a) for a in sys.argv],
         python=sys.version, platform=platform.platform(), machine=platform.machine())))
for command in ['uname -sm', 'uptime', 'blood --version'] + (
        ['sysctl machdep.cpu.brand_string hw.memsize'] if sys.platform == 'darwin' else []):
    if shutil.which(command.split()[0]):
        done = sp.run(command.split(), capture_output=True, text=True, timeout=10)
        record('env.jsonl', cmd=command, output=(done.stdout + done.stderr).strip())

with (out / 'binary.log').open('w+b') as log:
    proc = None
    try:
        with socket.socket() as probe:
            if probe.connect_ex((host, port)) == 0:
                raise RuntimeError(f'port busy {port}')
        launched = clock()
        proc = sp.Popen([str(binary)], stdout=log, stderr=log)
        status, body, trailing = wait_ready(port, 15, proc)
        if (status, body) != (200, 'ready'):
            raise ValueError(f'health returned {status} {body!r}')
        check('startup', ms=1000 * (clock() - launched), status=status, body=body,
              trailing_bytes=trailing)
        warm = upload(port, 1024, args.timeout)
        check('warmup', payload_bytes=1024, ok=_exact(warm, 1024), **warm)
        declared = content_cap + 1048576
        try:
            sock, _ = open_socket(port, min(15, args.timeout))
            try:
                sock.sendall(request_head(declared))
                status, body, _ = read_reply(sock)
            finally:
                sock.close()
            check('oversized', declared_content_length=declared, status=status,
                  body=body.decode(errors='replace'), ok=status != 200,
                  note='declared a body larger than the listener cap and never sent it')
        except (OSError, ValueError) as fault:
            check('oversized', declared_content_length=declared, error=repr(fault), ok=False)
        wait_ready(port, args.recover_within, proc)
        with sampling(proc.pid, interval) as idle_rss:
            try:
                interrupted = upload(port, payload, args.timeout, abort_at=abort_fraction, mode='reset')
            except (OSError, ValueError) as fault:
                interrupted = {'error': type(fault).__name__ + ': ' + str(fault)[:120]}
            restored = recover(args.recover_within)
        check('interrupt', mode='reset', payload_bytes=payload, abort_fraction=abort_fraction,
              ok=bool(interrupted.get('part_bytes')),
              note='a reset can leave the listener reading a dead connection until its idle timeout',
              **interrupted)
        check('after-interrupt', mode='reset', payload_bytes=payload, **restored, **idle_rss,
              ok=_exact(restored, payload),
              rss_drift_bytes=(idle_rss['rss_end'] or 0) - (idle_rss['rss_start'] or 0))
        overlap = overlap_probe()
        check('overlap', ok=overlap['upload_exact'], **overlap)
        if not overlap['passed']:
            notes.append('the listener never answered /health while an upload was parked mid-body')
        probe_back = recover(args.recover_within)
        check('after-overlap-probe', **probe_back, ok=_exact(probe_back, payload))

        for trial in range(args.trials):
            cutting = aborts if trial == args.trials - 1 else 0
            results = [None] * args.clients
            gate = threading.Barrier(args.clients)
            wave_start = clock()

            def client(index, cut):
                begin = 1000 * (clock() - wave_start)
                try:
                    gate.wait(args.timeout + 30)
                    outcome = upload(port, payload, args.timeout,
                                     abort_at=abort_fraction if cut else None,
                                     mode='reset' if index % 2 else 'half-close')
                    outcome['ok'] = cut or _exact(outcome, payload)
                except Exception as fault:
                    outcome = {'ok': False, 'error': type(fault).__name__ + ': ' + str(fault)[:160]}
                results[index] = dict(outcome, index=index, cut=bool(cut),
                                      payload_bytes=payload, begin_ms=begin,
                                      end_ms=1000 * (clock() - wave_start))

            with sampling(proc.pid, interval) as rss:
                threads = [threading.Thread(target=client, args=(i, i < cutting), daemon=True)
                           for i in range(args.clients)]
                for thread in threads:
                    thread.start()
                for thread in threads:
                    thread.join(timeout=args.timeout + 30)
            rows = [row for row in results if row is not None]
            hung = [i for i, row in enumerate(results) if row is None]
            for row in rows:
                record('clients.jsonl', trial=trial, wave_aborts=cutting,
                       elapsed_ms=row['end_ms'] - row['begin_ms'], **row)
            completed = [row for row in rows if not row['cut']]
            exact = [row for row in completed if row['ok'] and _exact(row, payload)]
            stops = [row['end_ms'] for row in rows]
            begins = [row['begin_ms'] for row in rows]
            span = max(stops) - min(begins) if rows else 0
            times = [row['ms'] for row in exact]
            summary = dict(trial=trial, clients=args.clients, wave_aborts=cutting, mib=args.mib,
                           payload_bytes=payload, wave_mib=args.clients * payload / 1048576,
                           span_ms=span, max_sending=in_flight(rows) if rows else 0,
                           reported=len(rows), hung=hung, completed=len(completed), exact=len(exact),
                           median_ms=median(times) if times else None,
                           min_ms=min(times, default=None), max_ms=max(times, default=None),
                           throughput_mib_s=len(exact) * payload / 1048576 / (span / 1000)
                           if span and exact else None,
                           concurrency_factor=sum(times) / span if span and exact else None,
                           client_rss=resident(os.getpid()), client_peak_rss=client_peak_bytes(),
                           errors=[row.get('error', f"status {row.get('status')} "
                                   f"body {row.get('body')!r}") for row in rows if not row['ok']][:8])
            summary.update(rss)
            waves.append(summary)
            record('waves.jsonl', **summary)
            after = recover(args.recover_within)
            check('after-wave', trial=trial, payload_bytes=payload, **after,
                  ok=_exact(after, payload))
            if len(exact) + cutting < args.clients or hung:
                problems.append(f'wave trial {trial}')
            print(f"trial {trial}: {len(exact)}/{args.clients - cutting} exact uploads of "
                  f"{args.mib} MiB, {cutting} interrupted, span {span:.1f} ms, "
                  f"{summary['throughput_mib_s'] or 0:.0f} MiB/s, {summary['max_sending']} clients "
                  f"sending at once, sampled RSS {(summary['rss_peak'] or 0) / 1048576:.1f} MiB",
                  flush=True)
    except Exception:
        log.seek(0)
        sys.stderr.write(log.read()[-1300:].decode(errors='replace'))
        raise
    finally:
        if proc is not None and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except sp.TimeoutExpired:
                proc.kill()
                proc.wait()

print(f"\n{args.clients} simultaneous uploads of {args.mib} MiB over {args.trials} trials on "
      f"port {port}; server RSS sampled every {1000 * interval:.1f} ms by {method}")
print(f"client peak RSS {(client_peak_bytes() or 0) / 1048576:.1f} MiB while streaming "
      f"{args.clients * args.mib} MiB in {len(block) // 1024} KiB blocks")
reply = f"{overlap['reply_ms']:.1f}" if overlap['reply_ms'] is not None else 'never'
parked = f"{overlap['parked_ms']:.1f}" if overlap['parked_ms'] is not None else 'never'
print(f"health probe answered {overlap['answered']!r} at {reply} ms of a {overlap['upload_ms']:.1f} "
      f"ms upload parked from {parked} ms for {overlap['park_ms']:.0f} ms in "
      f"{overlap['probe_attempts']} attempt(s), so the listener "
      + ('serves more than one connection at a time' if overlap['passed']
         else 'never served the probe while an upload was parked mid-body') + '\n')
print(f"the reset upload sent {interrupted.get('part_bytes')} of {payload} file bytes; the listener "
      f"took a health answer and one exact {args.mib} MiB upload again after "
      f"{restored['recover_ms']:.0f} ms in {restored['attempts']} attempt(s), server RSS "
      f"{(idle_rss['rss_peak'] or 0) / 1048576:.1f} MiB peak over that window")
print('| Trial | Wave MiB | Exact | Span ms | MiB/s | Median ms | Range ms | Concurrency | Peak RSS MiB |')
print('|---|---:|---:|---:|---:|---:|---:|---:|---:|')
for row in waves:
    span = f"{row['min_ms']:.0f}–{row['max_ms']:.0f}" if row['min_ms'] is not None else '–'
    peak = f"{row['rss_peak'] / 1048576:.1f}" if row['rss_peak'] else '–'
    print(f"| {row['trial']} | {row['wave_mib']:.0f} | {row['exact']}/{row['completed']} "
          f"| {row['span_ms']:.1f} | {row['throughput_mib_s'] or 0:.0f} "
          f"| {(row['median_ms'] or 0):.1f} | {span} | {row['concurrency_factor'] or 0:.2f}x | {peak} |")
if waves:
    spans = [row['span_ms'] for row in waves]
    rates = [row['throughput_mib_s'] for row in waves if row['throughput_mib_s']]
    factors = [row['concurrency_factor'] for row in waves if row['concurrency_factor']]
    print(f"\nWave span median {median(spans):.1f} ms, range {min(spans):.1f}–{max(spans):.1f} ms.")
    if rates:
        print(f"Median throughput {median(rates):.0f} MiB/s at a median concurrency factor of "
              f"{median(factors):.2f}x, that is the summed client times divided by the wave span.")
    for note in notes:
        print('Note: ' + note + '.')
    print('Reported time includes this Python client and loopback work. RSS spikes shorter than the '
          'sample interval can be missed, and the sampled process excludes this client.')
    print('Records: ' + ', '.join(sorted(p.name for p in out.iterdir())))
if problems:
    raise SystemExit('failed checks: ' + ', '.join(problems) + f'; records in {out}')
