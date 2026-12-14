#!/usr/bin/env python3
"""Test double for Docker CLI at the deploy boundary.

Track server containers by Compose service identity or explicit Docker name.
Read the actual server image from the Compose files (including overrides and simple Compose env interpolation), so
`compose pull`/`up` cannot hide a mutable image behind a service name.
"""

import json
import os
from pathlib import Path
import re
import shlex
import sys

import yaml

from deploy_http_stub import curl, response


ENV = os.environ
IMAGE = 'ghcr.io/intersubjective/tentura'
DIGEST = ENV['TEST_IMAGE_DIGEST']
OLD_IMAGE = ENV['TEST_OLD_IMAGE']
STATE = Path(ENV['DEPLOY_STATE'])
TRACE = Path(ENV['DEPLOY_TRACE'])


def record(message):
    with TRACE.open('a') as log:
        print(message, file=log)


def env_file(path):
    if not path.is_file():
        return {}
    return {key: value.strip().strip('\'"') for key, sep, value in
            (line.partition('=') for line in path.read_text().splitlines()) if sep and key}


def compose(args, stacks):
    files = []
    variables = env_file(Path('.env'))
    project = ENV.get('COMPOSE_PROJECT_NAME')
    args = iter(args)
    for arg in args:
        flag, equals, value = arg.partition('=')
        if flag in ('-f', '--file', '-p', '--project-name', '--env-file', '--project-directory', '--profile'):
            value = value if equals else next(args)
            if flag in ('-f', '--file'):
                files.append(value)
            elif flag in ('-p', '--project-name'):
                project = value
            elif flag == '--env-file':
                variables.update(env_file(Path(value)))
        elif not flag.startswith('-'):
            command = flag
            break
    else:
        sys.exit('Missing Docker Compose command')
    tail = list(args)
    variables.update(ENV)

    def interpolate(match):
        key = match[1] or match[2]
        value = variables.get(key, '')
        op, default = match[3], match[4]
        if value or (key in variables and op == '-'):
            return value
        if op in ('-', ':-'):
            return default
        return ''

    configs = [yaml.safe_load(Path(file).read_text()) or {} for file in
               (files or variables.get('COMPOSE_FILE', 'compose.prod.yaml').split(':'))]
    project = project or variables.get('COMPOSE_PROJECT_NAME') or next((cfg['name'] for cfg in reversed(configs) if 'name' in cfg), Path.cwd().name)
    services = {}
    for config in configs:
        for name, service in config.get('services', {}).items():
            services.setdefault(name, {}).update(service)
    images = {
        name: re.sub(r'\$(\w+)|\$\{(\w+)(:?[-?])?([^}]*)\}', interpolate, service['image'])
        for name, service in services.items() if 'image' in service
    }
    selected = set(tail) & services.keys()
    targets = {
        f'{project}/{service}': (service, image)
        for service, image in images.items()
        if is_server(image) and (not selected or service in selected)
    }
    if command == 'pull':
        for key, (_, image) in targets.items():
            record(f'pull {key} {image}')
        return int(ENV['TEST_MODE'] == 'pull-failure')
    elif command == 'up':
        for key, (service, image) in targets.items():
            start_server(stacks, key, container(project, service, services[service], image))
    elif command in ('down', 'stop', 'rm', 'start'):
        record(f'{command} {project}')
        for key, item in list(stacks.items()):
            if item['project'] == project and (not selected or item['service'] in selected):
                change_state(stacks, key, command)
    elif command == 'ps':
        matches = [item for item in stacks.values() if item['project'] == project]
        service = next((name for name in tail if name in services), None)
        if service == 'postgres':
            print('fixture-postgres')
        elif matches:
            item = next((item for item in matches if service is None or item['service'] == service), None)
            if item:
                print(item['name'])
            elif service:
                print(services[service].get('container_name', f'{project}-{service}-1'))
    elif command == 'config':
        if '--images' in tail:
            print('\n'.join(images.values()))
        elif '--services' in tail:
            print('\n'.join(services))
        else:
            for name, image_ref in images.items():
                services[name]['image'] = image_ref
            config = {'name': project, 'services': services}
            print(json.dumps(config) if 'json' in tail else yaml.safe_dump(config))
    elif command in ('exec', 'run'):
        return container_call(tail)
    else:
        sys.exit(f'Unexpected Compose command in deploy fixture: {command}')
    return 0


def is_server(image):
    return image == IMAGE or image.startswith((IMAGE + ':', IMAGE + '@'))


def container(project, service, config, image):
    return {
        'project': project,
        'service': service,
        'name': config.get('container_name', f'{project}-{service}-1'),
        'image': image,
        'status': 'running',
    }


def retire_old(item, key):
    if item['image'] == OLD_IMAGE and item['status'] == 'running':
        record(f'retired-old {key}')


def start_server(stacks, key, item):
    # Replacing a running service in place is retirement, even without an
    # explicit down. Starting a different service in the same project isn't.
    current = stacks.get(key)
    if current and current['image'] != item['image']:
        retire_old(current, key)
    expected = Path(ENV['EXPECTED_WEB'])
    payload = [(file.relative_to(expected), file.read_bytes())
               for file in expected.rglob('*') if file.is_file()]
    for root in (Path.cwd(), Path(ENV['TMPDIR'])):
        for index in root.rglob('index.html'):
            if all((index.parent / path).is_file() and (index.parent / path).read_bytes() == contents
                   for path, contents in payload):
                record(f'staged {key} {index.parent}')
                break
        else:
            continue
        break
    record(f'up {key} {item["image"]}')
    stacks[key] = item


def change_state(stacks, key, command):
    item = stacks[key]
    if command != 'start':
        retire_old(item, key)
    if command in ('down', 'rm'):
        del stacks[key]
    else:
        item['status'] = 'running' if command == 'start' else 'stopped'


def container_call(args):
    if any('/apply.sh' in arg or '/hasura_apply_metadata.sh' in arg for arg in args):
        code, _ = response('metadata', ENV)
        record(f'metadata {code} Hasura apply/consistency')
        if code != 200:
            print('metadata API reported failure: fixture rejection', file=sys.stderr)
            return 1
    else:
        for arg in args:
            words = shlex.split(arg)
            if 'curl' in words and arg != 'curl':
                return curl(words[words.index('curl') + 1:])
        if 'curl' in args:
            return curl(args[args.index('curl') + 1:])
    return 0


def inspect(args, stacks):
    fmt = next((args[i + 1] for i, arg in enumerate(args[:-1]) if arg in ('--format', '-f')), '')
    if 'RepoDigests' in fmt:
        ref = f'{IMAGE}@{DIGEST}'
        print(ref if 'index' in fmt else json.dumps([ref]) if 'json' in fmt else f'[{ref}]')
    elif 'NetworkSettings' in fmt:
        print('fixture_backend')
    elif 'Config.Image' in fmt:
        item = next((item for item in stacks.values() if item['name'] in args), None)
        print(item['image'] if item else OLD_IMAGE)
    elif 'State' in fmt:
        print('healthy' if 'Health' in fmt else 'true')
    else:
        print(json.dumps([{'RepoDigests': [f'{IMAGE}@{DIGEST}']}]))
    return 0


def main(args):
    stacks = json.loads(STATE.read_text())
    record('docker ' + shlex.join(args))
    if args[0] == 'compose':
        status = compose(args[1:], stacks)
    elif args[0] in ('run', 'exec'):
        image = next((arg for arg in args[1:] if is_server(arg)), None)
        if args[0] == 'run' and image and ('--detach' in args or '-d' in args):
            name = next((arg.partition('=')[2] for arg in args if arg.startswith('--name=')), None)
            if not name and '--name' in args:
                name = args[args.index('--name') + 1]
            name = name or 'fixture-container'
            start_server(stacks, name, container(None, None, {'container_name': name}, image))
            print(name)
            status = 0
        else:
            status = container_call(args[1:])
    elif args[0] == 'inspect' or args[:2] == ['image', 'inspect']:
        status = inspect(args, stacks)
    elif args[0] == 'pull':
        record(f'pull - {args[-1]}')
        status = int(ENV['TEST_MODE'] == 'pull-failure')
    elif args[0] == 'network':
        path = STATE.with_name('networks.json')
        networks = json.loads(path.read_text()) if path.exists() else {}
        name = args[-2] if args[1] == 'connect' else args[-1]
        if args[1] == 'inspect':
            if name not in networks:
                return 1
            print('\n'.join(networks[name]))
        elif args[1] == 'create':
            networks[name] = []
        elif args[1] == 'connect':
            networks[name].append(args[-1])
        else:
            sys.exit(f'Unexpected network command in deploy fixture: {args[1]}')
        path.write_text(json.dumps(networks))
        status = 0
    elif args[:2] == ['image', 'prune']:
        status = 0
    elif args[0] in ('stop', 'rm', 'start'):
        record(f'{args[0]} ' + shlex.join(args[1:]))
        for key, item in list(stacks.items()):
            if item['name'] in args[1:]:
                change_state(stacks, key, args[0])
        status = 0
    else:
        sys.exit(f'Unexpected Docker command in deploy fixture: {shlex.join(args)}')
    STATE.write_text(json.dumps(stacks))
    return status


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
