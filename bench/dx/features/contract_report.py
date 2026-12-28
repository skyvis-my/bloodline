"""Verify the current HTTP matrix against the declared scenarios."""
import json
from pathlib import Path
import sys

from contracts import scenarios

APPS = ('bloodline', 'elysia', 'express', 'fastify', 'hono', 'koa',
        'django', 'fastapi', 'flask', 'litestar', 'starlette')


def validate(rows):
    cases = {}

    def register(title, path, status, body, *, method='GET', compare=False, **kwargs):
        if title in cases:
            raise ValueError(f'Duplicate scenario: {title}')
        cases[title] = status, method, compare

    scenarios(register)
    if len(cases) != 37 or sum(spec[2] for spec in cases.values()) != 4:
        raise ValueError('Review the shared and comparison scenario counts')
    results = {}
    for row in rows:
        app, title = row['name'], row['case']
        key = app, title
        if app not in APPS or title not in cases or key in results:
            raise ValueError(f'Unexpected or duplicate record: {key}')
        status, method, compare = cases[title]
        required = app == 'bloodline' or not compare
        allow = {m.strip() for m in row['allow'].split(',')}
        correct_allow = ('GET' in allow and method not in allow) if status == 405 else not row['allow']
        passed = (row['status'] == status and row['json_matches'] is True
                  and row['protected'] is True and row['media'] == 'application/json'
                  and correct_allow)
        if (row['expected'] != status or row['required'] is not required
                or row['matches'] is not passed or (required and not passed)):
            raise ValueError(f'Failed or inconsistent record: {key}')
        results[key] = row['status']
    missing = [(app, title) for app in APPS for title in cases if (app, title) not in results]
    if missing:
        raise ValueError(f'Missing {len(missing)} records, first: {missing[0]}')
    return {app: [results[app, title] for title, spec in cases.items() if spec[2]]
            for app in APPS}


if __name__ == '__main__':
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[3] / 'security/peers'
    with (folder / 'contracts.jsonl').open() as source:
        report = validate(json.loads(line) for line in source)
    print('| Fixture | text/plain | No Content-Type | DELETE on GET path | Unknown path |')
    print('|---|---:|---:|---:|---:|')
    for app, statuses in report.items():
        print('| ' + app + ' | ' + ' | '.join(map(str, statuses)) + ' |')
