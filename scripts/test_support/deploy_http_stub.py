#!/usr/bin/env python3
"""Synthetic HTTP peer for the deploy shell tests (never opens a socket)."""

import hashlib
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit


PROBE_HOSTS = {'bucket.fixture.invalid': 'bucket', 'cdn.fixture.invalid': 'cdn'}
PROBE_PATH = '/private/cutover-object.jpg'


def landing_snapshot(root):
    """Detect publication at request time, even if it is undone later."""
    root = Path(root)
    return {
        str(path.relative_to(root)): [
            path.stat().st_ino, path.stat().st_mtime_ns,
            hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None,
        ]
        for path in [root, *root.rglob('*')]
    }


def response(kind, env):
    mode = env['TEST_MODE']
    if kind == 'health':
        return (503, b'unavailable\n') if mode == 'health-failure' else (200, b'OK\n')
    if kind == 'route':
        if mode == 'route-misrouted':
            return 404, b'{"error":"resource does not exist","path":"$","code":"not-found"}\n'
        return 200, b'{"data":{"__typename":"Query"}}\n'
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
    probe = PROBE_HOSTS.get(target.hostname) if target.path == PROBE_PATH else None
    if probe:
        kind = probe
    elif target.path == '/health':
        kind = 'health'
    elif target.path == '/v1/metadata':
        kind = 'metadata'
    elif target.path == '/api/v2/graphql':
        kind = 'route'
    elif target.path in ('', '/', '/app', '/app/', '/index.html', '/app/index.html'):
        kind = 'smoke'
    else:
        sys.exit(f'Unexpected HTTP endpoint in deploy fixture: {url!r}')
    if not url:
        sys.exit('No HTTP endpoint in deploy fixture')

    transport = 0
    if probe:
        result = os.environ[f'TEST_{probe.upper()}_RESULT']
        if result == 'unset':
            # Record unexpected use of the fixture URL even when not configured.
            transport, code, body = 3, 0, b''
        elif result.startswith('curl-'):
            transport = int(result.removeprefix('curl-'))
            code, body = 0, b''
        else:
            code = int(result)
            body = b'old object bytes\0\n' if code == 200 else b'No object bytes\n'
    else:
        code, body = response(kind, os.environ)
    method = 'GET'
    output = None
    writeout = ''
    fail = False
    include = False
    follow_redirects = False
    argv = args
    args = iter(argv)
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
        elif arg.startswith('--request=') or (arg.startswith('-X') and len(arg) > 2):
            method = arg.split('=', 1)[1] if arg.startswith('--') else arg[2:]
        elif arg.partition('=')[0] in ('-d', '--data', '--data-raw', '--data-binary',
                                       '--json', '--data-ascii', '--data-urlencode', '-F', '--form'):
            if '=' not in arg:
                next(args)
            method = 'POST' if method == 'GET' else method
        elif arg in ('-T', '--upload-file'):
            next(args)
            method = 'PUT'
        elif arg == '--head':
            method = 'HEAD'
        elif arg in ('--fail', '--fail-with-body'):
            fail = True
        elif arg in ('--location', '--location-trusted'):
            follow_redirects = True
        elif arg == '--include':
            include = True
        elif arg.startswith('-') and not arg.startswith('--'):
            flags, option, value = arg[1:], '', ''
            if match := re.fullmatch(r'([fsSLkiI]*)([ow])(.+)?', flags):
                flags, option, value = match.groups()
                value = value if value is not None else next(args)
            if set(flags) <= set('fsSLkiI'):
                follow_redirects |= 'L' in flags
                fail |= 'f' in flags
                include |= 'i' in flags or 'I' in flags
                if 'I' in flags:
                    method = 'HEAD'
                if option == 'o':
                    output = value
                elif option == 'w':
                    writeout = value
    if kind not in ('metadata', 'route') and method != 'GET':
        code, body = 405, b'Method Not Allowed\n'
    initial_status = code
    effective_url = url
    redirect_url = ''
    headers = b''
    # Model a redirect from the configured endpoint to a separately blocked
    # object. Curl's write-out reports the last response, not the first.
    if probe and initial_status == 302:
        redirect_url = url + '.blocked'
        headers = f'HTTP/1.1 302 Found\r\nLocation: {redirect_url}\r\n\r\n'.encode()
        if follow_redirects:
            effective_url, redirect_url = redirect_url, ''
            code, body = 403, b'No object bytes\n'
    if 'DEPLOY_TRACE' in os.environ:
        with open(os.environ['DEPLOY_TRACE'], 'a') as trace:
            if probe:
                before = json.loads(Path(os.environ['TEST_LANDING_BEFORE']).read_text())
                current = landing_snapshot(os.environ['DEPLOY_LANDING_ROOT'])
                record = dict(url=url, method=method, argv=argv, landing_unchanged=current == before,
                              initial_status=initial_status, final_status=code, effective_url=effective_url)
                print(f'probe {kind} {result} ' + json.dumps(record), file=trace)
            else:
                print(f'{kind} {code} {url}', file=trace)
    def write_status():
        fields = {'http_code': f'{code:03}', 'response_code': f'{code:03}',
                  'url_effective': effective_url, 'redirect_url': redirect_url,
                  'num_redirects': str(int(effective_url != url))}
        formatted = writeout
        for key, value in fields.items():
            formatted = formatted.replace('%{' + key + '}', value)
        sys.stdout.buffer.write(formatted.replace(r'\n', '\n').encode())

    if transport:
        print(f'curl: injected transport failure ({transport}) from {url}', file=sys.stderr)
        write_status()
        return transport
    if fail and code >= 400:
        print(f'curl: HTTP {code} from {effective_url}', file=sys.stderr)
        if probe:
            write_status()
        return 22
    if include:
        if not headers or effective_url != url:
            headers += f'HTTP/1.1 {code}\r\n\r\n'.encode()
        body = headers + body
    if output and output != '-':
        Path(output).write_bytes(body)
    else:
        sys.stdout.buffer.write(body)
    write_status()
    return 0


if __name__ == '__main__':
    sys.exit(curl(sys.argv[1:]))
