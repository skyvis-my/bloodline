"""Require overlapping service, not just overlapping client-side requests."""
import http.client
import sys
from files import boundary, frame, host, lane, uploads


def overlap(port):
    first = http.client.HTTPConnection(host, port, timeout=4)
    second = http.client.HTTPConnection(host, port, timeout=4)
    headers = {'Content-Type': 'multipart/form-data; boundary=' + boundary}
    try:
        # The first upload cannot complete until the second one succeeds.
        data = frame(b'a' * 65536)
        first.request('POST', '/upload', data[:-4096], {**headers, 'Content-Length': str(len(data))})
        second.request('POST', '/upload', frame(b'abc'), headers)
        res = second.getresponse()
        assert (res.status, res.read()) == (200, b'3')
        first.send(data[-4096:])
        res = first.getresponse()
        assert (res.status, res.read()) == (200, b'65536')
    finally:
        first.close()
        second.close()


if __name__ == '__main__':
    lane('concurrent', sys.argv[1], 18495, [overlap, uploads])
