#!/usr/bin/env python3
"""Exercise the shipped Caddy site on loopback, including a failed callback."""

import http.client
import http.server
import json
import os
import pathlib
import socket
import subprocess
import threading
import time


class Assistant(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header('Cache-Control', 'public')
        self.send_header('Set-Cookie', 'from=bot')
        self.send_header('X-Got-Cookie', self.headers.get('Cookie', ''))
        self.end_headers()
        self.wfile.write(self.path.encode())

    def log_message(self, *args):
        pass


def adapt(host=None):
    env = dict(os.environ, SERVER_NAME='app.example.org', ACME_EMAIL='internal')
    env.pop('ASSISTANT_HOST', None)
    if host:
        env['ASSISTANT_HOST'] = host
    return subprocess.check_output(['caddy', 'adapt', '--config', 'Caddyfile'], env=env)


def same_host(config):
    with http.server.HTTPServer(('127.0.0.1', 0), Assistant) as bot:
        threading.Thread(target=bot.serve_forever, daemon=True).start()
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            port = sock.getsockname()[1]
        cfg = json.loads(config.replace(b'assistant:8081', f'127.0.0.1:{bot.server_port}'.encode()))
        http_app = cfg['apps']['http']
        server, = (s for s in http_app['servers'].values() if ':443' in s['listen'])
        server.update(listen=[f'127.0.0.1:{port}'], automatic_https={'disable': True})
        server.pop('tls_connection_policies', None)
        http_app['servers'] = {'test': server}
        cfg['apps'].pop('tls', None)
        proc = subprocess.Popen(['caddy', 'run', '--config', '-'], stdin=subprocess.PIPE,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            proc.stdin.write(json.dumps(cfg).encode())
            proc.stdin.close()
            for _ in range(100):
                try:
                    socket.create_connection(('127.0.0.1', port), timeout=1).close()
                    break
                except OSError:
                    time.sleep(.05)
            for path in ['/oauth/client.json', '/oauth/callback?code=c&state=s']:
                conn = http.client.HTTPConnection('127.0.0.1', port, timeout=3)
                conn.request('GET', path, headers={'Host': 'app.example.org', 'Cookie': 'session=secret'})
                response = conn.getresponse()
                assert response.status == 200, (path, response.status)
                assert response.read().decode() == path
                assert response.getheader('Cache-Control') == 'no-store'
                assert not response.getheader('X-Got-Cookie')
                assert not response.getheader('Set-Cookie')
                assert response.getheader('Content-Security-Policy').endswith('sandbox')
        finally:
            proc.terminate()
            proc.wait()
        bot.shutdown()


def main():
    os.chdir(pathlib.Path(__file__).resolve().parents[1])
    # Without a second hostname only the main site's two OAuth paths reach the
    # bot, and Tentura's cookies do not.
    same_host(adapt())
    host = 'bot.example.org'
    config = adapt(host)
    assert b'assistant:8081' in config
    with http.server.HTTPServer(('127.0.0.1', 0), Assistant) as bot:
        threading.Thread(target=bot.serve_forever, daemon=True).start()
        # Keep the actual host matchers and handlers, but use HTTP on one
        # ephemeral loopback port instead of ACME, :443 and the health port.
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            port = sock.getsockname()[1]
        cfg = json.loads(config.replace(b'assistant:8081', f'127.0.0.1:{bot.server_port}'.encode()))
        http_app = cfg['apps']['http']
        server, = (s for s in http_app['servers'].values() if ':443' in s['listen'])
        server.update(listen=[f'127.0.0.1:{port}'], automatic_https={'disable': True})
        server.pop('tls_connection_policies', None)
        http_app['servers'] = {'test': server}
        cfg['apps'].pop('tls', None)
        proc = subprocess.Popen(['caddy', 'run', '--config', '-'], stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        try:
            proc.stdin.write(json.dumps(cfg).encode())
            proc.stdin.close()
            for _ in range(100):
                try:
                    socket.create_connection(('127.0.0.1', port), timeout=1).close()
                    break
                except OSError:
                    if proc.poll() is not None:
                        raise RuntimeError(proc.stdout.read())
                    time.sleep(.05)
            callback = '/oauth/callback?code=private-code&state=private-state'
            for path, status in [('/healthz', 200), ('/oauth/client.json', 200),
                                 (callback, 200), (callback, 502)]:
                if status == 502:
                    bot.shutdown()
                    bot.server_close()
                conn = http.client.HTTPConnection('127.0.0.1', port, timeout=3)
                conn.request('GET', path, headers={'Host': host})
                response = conn.getresponse()
                assert response.status == status, response.status
                if status == 200:
                    assert response.read().decode() == path
                if path == callback:
                    assert response.getheader('Cache-Control') == 'no-store', (status, response.getheaders())
                conn.close()
        finally:
            proc.terminate()
            proc.wait(timeout=5)
            logs = proc.stdout.read()
        assert b'private-code' not in logs and b'private-state' not in logs
    print('Assistant site disabled/enabled, upstream, callback cache and logs: OK')


if __name__ == '__main__':
    main()
