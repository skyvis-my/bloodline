"""Replay generated cases against the local, synthetic orders fixture only."""
from contextlib import closing
import http.client
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'tools'))
from contract_cases import build_cases


def exercise(document, record):
    vectors = build_cases(document)
    if not all(vectors['counts']['by_category'].values()):
        raise RuntimeError(vectors['counts'])
    for case in vectors['cases']:
        req, expected = case['request'], case['expect']
        headers = {h['name']: h['value'] for h in req['headers']}
        if req['credentials'] == 'credentialed':
            headers['X-Demo-Role'] = 'member'
        with closing(http.client.HTTPConnection('127.0.0.1', 18487, timeout=3)) as conn:
            conn.request(req['method'], req['path'], req['body'], headers)
            reply = conn.getresponse()
            actual = json.loads(reply.read())
            status = expected['status']
            matches = 200 <= reply.status < 300 if status == '2xx' else reply.status == status
            if not matches or (expected['body'] is not None and expected['body'] != actual):
                raise RuntimeError((case['kind'], status, reply.status, actual))
            for item in expected['headers']:
                value = reply.getheader(item['name'], '')
                ok = value.startswith(item['value']) if item['match'] == 'prefix' else value == item['value']
                if not ok:
                    raise RuntimeError((case['kind'], item, value))
            record('generated.jsonl', dict(id=case['id'], kind=case['kind'], status=reply.status))
    print('Verified', len(vectors['cases']), 'generated contract cases')
