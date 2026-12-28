"""Untimed regression cases. Use a single client so request state can change in sequence."""
from contextlib import closing
import http.client
import json


def scenarios(case):
    item = '/orders/42'
    create = '/orders'
    valid = '{"quantity":2}'
    denied = {'error': 'denied'}
    invalid = {'error': 'invalid'}
    found = {'id': 42}
    created = {'quantity': 2}
    case('member', item, 200, found)
    case('logout', item, 403, denied, role=None)
    case('login again', item, 200, found)
    case('query ignored', item+'?id=43&id=44', 200, found)
    case('query cannot replace path', '/orders/43?id=42', 404, {'error':'missing'})
    case('query cannot grant role', item+'?role=member', 403, denied, role=None)
    case('denied malformed body', create, 403, denied, method='POST', role=None, raw='{')
    case('valid following denial', create, 201, created, method='POST', raw=valid)
    for title,raw in [('null field','{"quantity":null}'),('array field','{"quantity":[2]}'),
                      ('nested field','{"quantity":{"quantity":2}}'),('wrong key','{"Quantity":2}')]:
        case(title, create, 422, invalid, method='POST', raw=raw)
    case('charset', create, 201, created, method='POST', raw=valid,
         media='application/json; charset=utf-8')
    case('project write fields', create, 201, created, method='POST',
         raw='{"note":"sample","quantity":2}')
    case('text key', '/orders/current', 404, {'error':'missing'})
    case('read after miss', item, 200, found)
    case('body determines quantity', create+'?quantity=3', 201, created, method='POST', raw=valid)
    case('body still required', create+'?quantity=2', 422, invalid, method='POST', raw='{}')
    case('guest read', item, 403, denied, role='guest')
    case('guest write', create, 403, denied, role='guest', method='POST', raw=valid)
    case('member write restored', create, 201, created, method='POST', raw=valid)
    case('anonymous after write', create, 403, denied, role=None, method='POST', raw=valid)
    case('empty text field', create, 422, invalid, method='POST', raw='{"quantity":""}')
    case('formatted body', create, 201, created, method='POST', raw=json.dumps(created, indent=2))
    case('charset on invalid field', create, 422, invalid, method='POST',
         raw='{"quantity":null}', media='application/json; charset=utf-8')
    case('missing declared field', create, 422, invalid, method='POST', raw='{"note":"sample"}')
    case('nested metadata omitted', create, 201, created, method='POST',
         raw='{"quantity":2,"metadata":{"label":"sample"}}')
    case('wrong media', create, 422, invalid, method='POST', raw=valid, media='text/plain', compare=True)
    case('missing media', create, 422, invalid, method='POST', raw=valid, media=None, compare=True)
    case('wrong method', item, 405, {'error':'method'}, method='DELETE', compare=True)
    case('unknown route', '/absent', 404, {'error':'missing'}, compare=True)


def exercise(name, host, port, record):
    failures = []
    with closing(http.client.HTTPConnection(host, port, timeout=4)) as client:
        def case(title, path, status, body, *, method='GET', role='member',
                 raw=None, media='application/json', compare=False):
            headers = {'X-Demo-Role': role} if role else {}
            if raw is not None and media:
                headers['Content-Type'] = media
            try:
                client.request(method, path, raw, headers)
                response = client.getresponse()
                data = response.read()
            except OSError as exc:
                raise RuntimeError(f'{name} {title}: {exc}') from exc
            content = response.getheader('Content-Type', '').split(';')[0].strip().lower()
            try:
                actual = json.loads(data)
            except (ValueError, UnicodeError):
                actual = None
            # Comparing serialized values distinguishes Python True from 1.
            matches = (json.dumps(actual, sort_keys=True) == json.dumps(body, sort_keys=True))
            protected = (response.headers.get_all('Cache-Control') == ['no-store']
                         and response.headers.get_all('X-Content-Type-Options') == ['nosniff'])
            allow = response.getheader('Allow', '')
            allowed = {m.strip() for m in allow.split(',')}
            correct_allow = ('GET' in allowed and method not in allowed) if status == 405 else not allow
            passed = (response.status == status and matches and protected
                      and content == 'application/json' and correct_allow)
            required = name == 'bloodline' or not compare
            record('contracts.jsonl', dict(name=name, case=title, required=required,
                   status=response.status, expected=status, json_matches=matches,
                   protected=protected, media=content, allow=allow, matches=passed))
            if required and not passed:
                failures.append(title)

        scenarios(case)
    if failures:
        raise RuntimeError(f'{name} contract failures: {failures}')
