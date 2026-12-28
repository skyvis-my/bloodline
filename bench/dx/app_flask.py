from flask import Flask, request
from a2wsgi import WSGIMiddleware

server = Flask(__name__, static_folder=None)
headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'}

@server.get('/orders/<key>')
def order(key):
    if request.headers.get('x-demo-role') != 'member':
        return {'error': 'denied'}, 403, headers
    if key != '42':
        return {'error': 'missing'}, 404, headers
    return {'id': 42}, 200, headers

app = WSGIMiddleware(server)
