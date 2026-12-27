#!/usr/bin/env python3
"""Docker and curl doubles for deploys that provision a model bundle.

Usage: provisioning_commands_stub.py docker|curl <arguments of that command>

Nothing here reaches a network or a Docker daemon. `docker compose config` is
answered by the real Compose, which only reads files; every other Docker
command works on a JSON record of containers. The configuration of a started
container is the one real Compose resolves at that moment. curl serves files
from a directory, and only for hosts ending in `.invalid`.

Environment:
  PROVISIONING_ROOT         disposable directory holding the sentinel file
                            .tentura-provisioning-test; DEPLOY_DIR and every
                            state file are inside it
  PROVISIONING_REAL_DOCKER  absolute path of the Docker CLI
  PROVISIONING_FETCH        ok (default); offline: every download fails;
                            block: the download of PROVISIONING_BLOCK_PATH
                            stops half way, creates <root>/fetch-blocked and
                            goes on when <root>/fetch-release exists
  PROVISIONING_HEALTH       ok (default) or fail: the answer of /health

State in PROVISIONING_ROOT:
  source/<URL path>  files that curl serves
  containers.json    {"<project>/<service>": {"image", "status", "config"}}
  trace.jsonl        one JSON object per event, in order: fetch, refused,
                     up, stop, rm, down, start, health

Exit codes of the double itself: 96 a refused host, 97 a command or option it
does not know, 98 not a disposable root.
"""

import json
import os
from pathlib import Path
import subprocess
import sys
import time
from urllib.parse import unquote, urlsplit

SENTINEL = '.tentura-provisioning-test'
LIVE = Path('/opt/tentura')
IMAGE = 'ghcr.io/intersubjective/tentura'
DIGEST = 'sha256:' + 'a' * 64
SUBNETS = {'blue': '172.23.0', 'green': '172.24.0'}


def die(code, message):
    print(f'provisioning double: {message}', file=sys.stderr)
    sys.exit(code)


def disposable_root():
    root = Path(os.environ.get('PROVISIONING_ROOT') or die(98, 'PROVISIONING_ROOT is unset')).resolve()
    deploy = Path(os.environ.get('DEPLOY_DIR') or root).resolve()
    if not (root / SENTINEL).is_file():
        die(98, f'{root} has no {SENTINEL}')
    if root.is_relative_to(LIVE) or not deploy.is_relative_to(root):
        die(98, f'{deploy} is not a disposable deployment')
    return root


def record(root, event, **fields):
    line = json.dumps({'event': event, **fields}) + '\n'
    with (root / 'trace.jsonl').open('a') as trace:
        trace.write(line)


# --- curl ------------------------------------------------------------------

FLAGS = {
    '--compressed', '--create-dirs', '--disable', '--disallow-username-in-url', '--fail',
    '--fail-early', '--fail-with-body', '--globoff', '--http1.1', '--http2', '--ipv4', '--ipv6',
    '--location', '--no-progress-meter', '--parallel', '--progress-bar', '--remove-on-error',
    '--retry-all-errors', '--retry-connrefused', '--show-error', '--silent', '--tlsv1.2',
    '--tlsv1.3',
}
VALUED = {
    '--connect-timeout', '--continue-at', '--limit-rate', '--max-filesize', '--max-redirs',
    '--max-time', '--noproxy', '--output', '--output-dir', '--proto', '--proto-redir', '--retry',
    '--retry-delay', '--retry-max-time', '--speed-limit', '--speed-time', '--url', '--user-agent',
    '--write-out',
}
SHORT = {
    'f': '--fail', 's': '--silent', 'S': '--show-error', 'L': '--location', 'g': '--globoff',
    'q': '--disable', 'Z': '--parallel', '#': '--progress-bar', '4': '--ipv4', '6': '--ipv6',
    'O': '--remote-name', 'o': '--output', 'w': '--write-out', 'm': '--max-time',
    'C': '--continue-at', 'A': '--user-agent', 'y': '--speed-time', 'Y': '--speed-limit',
}


def curl_options(args):
    """Yield (long option or None for a URL, value)."""
    args = iter(args)
    for arg in args:
        if arg.startswith('--'):
            name, equals, value = arg.partition('=')
            if name in VALUED:
                yield name, value if equals else next(args)
            elif name in FLAGS or name == '--remote-name':
                yield name, None
            else:
                die(97, f'unknown curl option {name}')
        elif arg.startswith('-') and arg != '-':
            letters = arg[1:]
            while letters:
                name = SHORT.get(letters[0]) or die(97, f'unknown curl option -{letters[0]}')
                letters = letters[1:]
                if name in VALUED:
                    yield name, letters or next(args)
                    break
                yield name, None
        else:
            yield None, arg


def curl(args):
    root = disposable_root()
    urls, outputs, options = [], [], {}
    for name, value in curl_options(args):
        if name in (None, '--url'):
            urls.append(value)
        elif name in ('--output', '--remote-name'):
            outputs.append(value)
        else:
            options[name] = value
    if not urls:
        die(97, 'curl without a URL')
    status = 0
    for i, url in enumerate(urls):
        output = outputs[i] if i < len(outputs) else '-'
        if output is None:
            output = os.path.basename(urlsplit(url).path)
        if output != '-' and '--output-dir' in options:
            output = os.path.join(options['--output-dir'], output)
        status = fetch(root, url, output, options) or status
    return status


def fetch(root, url, output, options):
    target = urlsplit(url)
    if target.scheme not in ('http', 'https') or not (target.hostname or '').endswith('.invalid'):
        record(root, 'refused', url=url)
        die(96, f'refusing a host outside .invalid: {url}')
    mode = os.environ.get('PROVISIONING_FETCH', 'ok')
    path = unquote(target.path).lstrip('/')
    record(root, 'fetch', url=url, mode=mode)
    if mode == 'offline':
        print(f'curl: (7) Failed to connect to {target.hostname}', file=sys.stderr)
        return 7
    source = (root / 'source' / path).resolve()
    found = source.is_relative_to(root / 'source') and source.is_file()
    code, body = (200, source.read_bytes()) if found else (404, b'Not Found\n')
    if not found and options.keys() & {'--fail', '--fail-with-body'}:
        print('curl: (22) The requested URL returned error: 404', file=sys.stderr)
        return 22
    if '--max-filesize' in options and len(body) > int(options['--max-filesize']):
        print('curl: (63) Maximum file size exceeded', file=sys.stderr)
        return 63
    if output == '-':
        sys.stdout.buffer.write(body)
    else:
        if '--create-dirs' in options:
            Path(output).parent.mkdir(parents=True, exist_ok=True)
        try:
            with open(output, 'wb') as file:
                if mode == 'block' and path.endswith(os.environ['PROVISIONING_BLOCK_PATH']):
                    file.write(body[:len(body) // 2])
                    file.flush()
                    wait_for_release(root)
                    file.seek(0)
                file.write(body)
        except OSError as error:
            print(f'curl: (23) {error}', file=sys.stderr)
            return 23
    report = options.get('--write-out') or ''
    for name in ('http_code', 'response_code'):
        report = report.replace('%{' + name + '}', str(code))
    sys.stdout.write(report.replace('\\n', '\n'))
    return 0


def wait_for_release(root):
    (root / 'fetch-blocked').touch()
    for _ in range(600):
        if (root / 'fetch-release').exists():
            return
        time.sleep(0.05)
    sys.exit(28)


# --- docker ----------------------------------------------------------------


def docker(args):
    root = disposable_root()
    path = root / 'containers.json'
    containers = json.loads(path.read_text()) if path.exists() else {}
    if args[0] == 'compose':
        status = compose(root, args[1:], containers)
    else:
        status = engine(root, args, containers)
    path.write_text(json.dumps(containers, indent=1))
    return status


def real_compose(args, **kwargs):
    # Reading a configuration needs no daemon: make sure none is reachable.
    environment = {**os.environ, 'DOCKER_HOST': 'unix:///nonexistent/provisioning-test.sock'}
    return subprocess.run([os.environ['PROVISIONING_REAL_DOCKER'], 'compose', *args],
                          env=environment, check=False, **kwargs)


def compose(root, args, containers):
    at, project = 0, None
    while args[at].startswith('-'):
        flag, equals, value = args[at].partition('=')
        if flag not in ('-f', '--file', '-p', '--project-name', '--env-file',
                        '--project-directory', '--profile'):
            die(97, f'unknown Compose option {flag}')
        value = value if equals else args[at + 1]
        at += 1 if equals else 2
        if flag in ('-p', '--project-name'):
            project = value
    selection, command, tail = args[:at], args[at], args[at + 1:]
    if command in ('config', 'version'):
        return real_compose(args).returncode
    resolved = real_compose([*selection, 'config', '--format', 'json'],
                            stdout=subprocess.PIPE, text=True)
    if resolved.returncode:
        return resolved.returncode
    config = json.loads(resolved.stdout)
    project = project or config['name']
    named = [arg for arg in tail if arg in config['services']]
    selected = named or list(config['services'])

    def keys():
        return [f'{project}/{name}' for name in selected if f'{project}/{name}' in containers]

    if command in ('pull', 'create'):
        pass
    elif command == 'up':
        for name in selected:
            service = config['services'][name]
            key = f'{project}/{name}'
            if key in containers and '--no-recreate' in tail:
                continue
            containers[key] = {'name': service.get('container_name', key.replace('/', '-')),
                               'image': service['image'], 'status': 'running', 'config': service}
            record(root, 'up', project=project, service=name, config=service)
    elif command == 'run':
        name = tail[tail.index('--name') + 1]
        mounts = [tail[i + 1] for i, arg in enumerate(tail) if arg in ('-v', '--volume')]
        containers[f'run/{name}'] = {'name': name, 'image': 'preview', 'status': 'running',
                                     'project': project, 'mounts': mounts}
        print(name)
    elif command in ('stop', 'rm', 'down', 'start'):
        affected = keys() if command != 'down' else [
            key for key, item in containers.items()
            if key.startswith(project + '/') or item.get('project') == project]
        record(root, command, project=project, containers=affected)
        for key in affected:
            if command in ('rm', 'down'):
                del containers[key]
            else:
                containers[key]['status'] = 'running' if command == 'start' else 'stopped'
    elif command == 'ps':
        stopped = any(arg in ('-a', '--all') for arg in tail)
        for key in keys():
            if stopped or containers[key]['status'] == 'running':
                print(containers[key]['name'])
    else:
        die(97, f'unknown Compose command {command}')
    return 0


def value_of(args, *names):
    for i, arg in enumerate(args):
        flag, equals, value = arg.partition('=')
        if flag in names:
            return value if equals else args[i + 1]
    return ''


def engine(root, args, containers):
    template = value_of(args, '--format', '-f')
    if args[0] == 'pull' or args[:2] == ['image', 'prune']:
        return 0
    if args[:2] == ['image', 'inspect'] and 'RepoDigests' in template:
        print(f'{IMAGE}@{DIGEST}')
        return 0
    if args[0] == 'network':
        return network(root, args, template)
    if args[0] == 'rm':
        for key in [key for key, item in containers.items() if item['name'] in args]:
            record(root, 'rm', project=None, containers=[key])
            del containers[key]
        return 0
    if args[0] == 'inspect':
        item = next((item for item in containers.values() if item['name'] in args), None)
        if item is None:
            return 1
        if template == '{{.Name}}':
            print('/' + item['name'])
            return 0
        if 'IPAddress' in template:
            print(SUBNETS[item['project'].rpartition('-')[2]] + '.5')
            return 0
    if args[0] == 'run' and any('/apply.sh' in arg for arg in args):
        return 0
    if args[0] == 'run' and 'curl' in args:
        return candidate_http(root, args[args.index('curl') + 1:], containers)
    die(97, f'unknown Docker command {args}')


def network(root, args, template):
    path = root / 'networks.json'
    networks = json.loads(path.read_text()) if path.exists() else {}
    if args[1] == 'create':
        networks[args[-1]] = []
    elif args[1] == 'connect':
        networks[args[-2]].append(args[-1])
    elif args[1] == 'inspect' and args[-1].endswith('_frontend') and 'IPAM' in template:
        slot = args[-1].removesuffix('_frontend').rpartition('-')[2]
        print(json.dumps([{'Subnet': SUBNETS[slot] + '.0/16'}]))
    elif args[1] == 'inspect':
        if args[-1] not in networks:
            return 1
        print('\n'.join(networks[args[-1]]))
    else:
        die(97, f'unknown Docker network command {args[1]}')
    path.write_text(json.dumps(networks))
    return 0


def candidate_http(root, args, containers):
    """The checks deploy.sh makes from inside the private network."""
    target = urlsplit(next(arg for arg in args if arg.startswith('http://')))
    running = {item['name']: item for item in containers.values() if item['status'] == 'running'}
    code, body = 503, ''
    if target.path == '/health':
        if target.hostname in running and os.environ.get('PROVISIONING_HEALTH', 'ok') == 'ok':
            code = 200
        record(root, 'health', host=target.hostname, code=code)
    elif target.path == '/api/v2/graphql':
        code, body = 200, '{"data":{"__typename":"Query"}}'
    elif target.path == '/index.html' and target.hostname in running:
        web = next(mount.split(':')[0] for mount in running[target.hostname]['mounts']
                   if ':/srv/web' in mount)
        code, body = 200, Path(web, 'index.html').read_text()
    if value_of(args, '-o', '--output') == '-':
        sys.stdout.write(body)
    sys.stdout.write(str(code))
    return 0


if __name__ == '__main__':
    commands = {'docker': docker, 'curl': curl}
    if len(sys.argv) < 3 or sys.argv[1] not in commands:
        die(97, 'usage: provisioning_commands_stub.py docker|curl <arguments>')
    sys.exit(commands[sys.argv[1]](sys.argv[2:]))
