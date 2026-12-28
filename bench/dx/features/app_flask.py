from flask import Flask, request
from a2wsgi import WSGIMiddleware

server = Flask(__name__, static_folder=None)
headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

@server.before_request
def policy():
    if request.endpoint != 'health' and request.headers.get('x-demo-role') != 'member':
        return {'error': 'denied'}, 403, headers

@server.get('/health')
def health():
    return 'ready'

@server.get('/orders/<key>')
def read(key):
    if key != '42':
        return {'error': 'missing'}, 404, headers
    return {'id': 42}, 200, headers

@server.post('/orders')
def create():
    data = request.get_json(silent=True)
    qty = data.get('quantity') if isinstance(data, dict) else None
    if type(qty) is not int or not 1 <= qty <= 10:
        return {'error': 'invalid'}, 422, headers
    return {'quantity': qty}, 201, headers

app = WSGIMiddleware(server)
