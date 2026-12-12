#!/usr/bin/env python3
"""Synthetic HTTP peer for the deploy shell tests (never opens a socket)."""

import os
from pathlib import Path
import sys
from urllib.parse import urlsplit


def response(kind, env):
    mode = env['TEST_MODE']
    if kind == 'health':
        return (503, b'unavailable\n') if mode == 'health-failure' else (200, b'OK\n')
    if kind == 'metadata':
        if mode == 'metadata-failure':
            return 400, b'{"error":"metadata API reported failure: fixture rejection"}\n'
        return 200, b'{"is_consistent":true}\n'
    if mode == 'smoke-wrong-version':
        return 200, (Path(env['OLD_WEB']) / 'index.html').read_bytes()
    status = {'smoke-non200': 503, 'smoke-created': 201}.get(mode, 200)
    return status, (Path(env['EXPECTED_WEB']) / 'index.html').read_bytes()


def curl(args):
    url = next((arg for arg in args if arg.startswith(('http://', 'https://'))), '')
    target = urlsplit(url)
    if target.path == '/health':
        kind = 'health'
    elif target.path == '/v1/metadata':
        kind = 'metadata'
    elif target.path in ('', '/', '/app', '/app/', '/index.html', '/app/index.html'):
        kind = 'smoke'
    else:
        sys.exit(f'Unexpected HTTP endpoint in deploy fixture: {url!r}')
    if not url:
        sys.exit('No HTTP endpoint in deploy fixture')

    code, body = response(kind, os.environ)
    method = 'GET'
    output = None
    writeout = ''
    fail = False
    include = False
    args = iter(args)
    for arg in args:
        if arg in ('-o', '--output'):
            output = next(args)
        elif arg.startswith('--output='):
            output = arg.partition('=')[2]
        elif arg in ('-w', '--write-out'):
            writeout = next(args)
        elif arg.startswith('--write-out='):
            writeout = arg.partition('=')[2]
        elif arg in ('-X', '--request'):
            method = next(args)
        elif arg in ('-d', '--data', '--data-raw', '--data-binary', '--json'):
            next(args)
            method = 'POST' if method == 'GET' else method
        elif arg == '--head':
            method = 'HEAD'
        elif arg in ('--fail', '--fail-with-body'):
            fail = True
        elif arg == '--include':
            include = True
        elif arg.startswith('-') and not arg.startswith('--') and set(arg[1:]) <= set('fsSLkiI'):
            fail |= 'f' in arg
            include |= 'i' in arg or 'I' in arg
            if 'I' in arg:
                method = 'HEAD'
    if kind != 'metadata' and method != 'GET':
        code, body = 405, b'Method Not Allowed\n'
    if 'DEPLOY_TRACE' in os.environ:
        with open(os.environ['DEPLOY_TRACE'], 'a') as trace:
            print(f'{kind} {code} {url}', file=trace)
    if fail and code >= 400:
        print(f'curl: HTTP {code} from {url}', file=sys.stderr)
        return 22
    if include:
        body = f'HTTP/1.1 {code}\r\n\r\n'.encode() + body
    if output and output != '-':
        Path(output).write_bytes(body)
    else:
        sys.stdout.buffer.write(body)
    sys.stdout.buffer.write(writeout.replace('%{http_code}', str(code)).replace(r'\n', '\n').encode())
    return 0


if __name__ == '__main__':
    sys.exit(curl(sys.argv[1:]))
