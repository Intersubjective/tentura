#!/usr/bin/env python3
"""Verify dev CI gives the VPS the same SHA it uses to tag the server image."""

import fnmatch
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile

import yaml


ROOT = Path(__file__).resolve().parents[1]
IMAGE = 'ghcr.io/intersubjective/tentura'
SHA = '0123456789abcdef0123456789abcdef01234567'
GITHUB = {
    'github.sha': SHA,
    'env.IMAGE_NAME': IMAGE,
    'env.VPS_HOST': 'fixture.invalid',
    'steps.setup-ssh.outputs.vps-host': 'fixture.invalid',
    'needs.changes.outputs.server_key': 'fixture-server-inputs',
    'steps.archive-name.outputs.archive_name': 'web-dev.tar.gz',
    'steps.archive-name.outputs.landing_archive_name': 'landing-dev.tar.gz',
}


def expand(text, values):
    # Render the GitHub values visible to this job and composite action; the
    # resulting shell is run unchanged apart from those substitutions.
    return re.sub(r'\$\{\{\s*(.*?)\s*\}\}', lambda m: values[m[1]], text)


def step_named(steps, name):
    return next(step for step in steps if step.get('name') == name)


def run_step(step, values, bindir, inherited=None):
    env = dict(os.environ, GITHUB_SHA=SHA, PATH=f'{bindir}:{os.environ["PATH"]}')
    env.update(inherited or {})
    env.update({key: expand(value, values) for key, value in step.get('env', {}).items()})
    subprocess.run(['bash', '-c', expand(step['run'], values)], env=env, cwd=ROOT,
                   check=True, timeout=10, stdin=subprocess.DEVNULL)


def fixture_ssh(vps, argv):
    """Run the remote command locally against a capture-only deploy.sh."""
    remote_env = {'PATH': f'{vps}:/usr/bin:/bin', 'HOME': str(vps), 'TMPDIR': str(vps / 'tmp')}
    args = iter(argv)
    for arg in args:
        if arg == '-o' or arg.startswith('-o'):
            option = next(args) if arg == '-o' else arg[2:]
            key, _, value = option.partition('=')
            if key.lower() == 'sendenv':
                for pattern in value.split():
                    for name in fnmatch.filter(os.environ, pattern):
                        remote_env[name] = os.environ[name]
            if key.lower() == 'setenv':
                for assignment in shlex.split(value):
                    name, _, val = assignment.partition('=')
                    remote_env[name] = val
        elif arg in ('-i', '-p', '-F', '-l'):
            next(args)
        elif not arg.startswith('-'):
            break  # Host argument; everything after it is the remote command.

    def map_vps_paths(text):
        return re.sub(r'/opt/tentura(?=/|[\s\'"]|$)|/tmp(?=/|[\s\'"]|$)',
                      lambda m: shlex.quote(str(vps if m[0] == '/opt/tentura' else vps / 'tmp')),
                      text)

    return subprocess.run(
        ['/bin/bash', '-c', map_vps_paths(' '.join(args))],
        cwd=vps, env=remote_env, input=map_vps_paths(sys.stdin.read()), text=True, timeout=5,
    ).returncode


def record_deploy(argv):
    # Only the actual invocation can prove an exported or forwarded value
    # crossed the SSH boundary. A SHA in a comment or unused shell variable
    # must not count.
    path, *argv = argv
    with Path(path).open('a') as log:
        print(json.dumps({'args': argv, 'env': dict(os.environ)}), file=log)


def main():
    workflow = yaml.safe_load((ROOT / '.github/workflows/pipeline.yml').read_text())
    steps = workflow['jobs']['deploy-dev']['steps']
    promote = step_named(steps, 'Promote the server image')
    call_action = next(step for step in steps if step.get('uses') == './.github/actions/deploy-web-archive')
    action_path = ROOT / call_action['uses'] / 'action.yml'
    action_text = action_path.read_text()
    action = yaml.safe_load(action_text)
    deploy = step_named(action['runs']['steps'], 'Deploy to VPS')
    values = dict(GITHUB)
    for name, metadata in action['inputs'].items():
        value = call_action['with'].get(name, metadata.get('default', ''))
        values[f'inputs.{name}'] = expand(value, GITHUB)

    action_env = {key: expand(value, GITHUB) for key, value in call_action.get('env', {}).items()}
    values.update({f'env.{key}': value for key, value in action_env.items()})

    with tempfile.TemporaryDirectory(prefix='tentura-deploy-ci-') as tmp:
        bindir = Path(tmp)
        vps = bindir / 'vps'
        (vps / 'tmp').mkdir(parents=True)
        runner = shlex.join([sys.executable, str(Path(__file__).resolve())])
        # Put the recorder on the mock VPS, never at the real deploy path.
        recorder = vps / 'deploy.sh'
        calls = bindir / 'deploy-calls.jsonl'
        calls.touch()
        for path, body in {
            bindir / 'docker': f'printf "%s\\0" "$@" >> {shlex.quote(str(bindir / "docker.args"))}',
            bindir / 'ssh': f'exec {runner} --fixture-ssh {shlex.quote(str(vps))} "$@"',
            recorder: f'exec {runner} --record-deploy {shlex.quote(str(calls))} "$@"',
        }.items():
            path.write_text(f'#!/bin/bash\n{body}\n')
            path.chmod(0o755)
        run_step(promote, GITHUB, bindir)
        run_step(deploy, values, bindir, inherited=action_env)
        docker = (bindir / 'docker.args').read_text().split('\0')[:-1]
        invocations = [json.loads(line) for line in calls.read_text().splitlines()]

    tags = [right for left, right in zip(docker, docker[1:]) if left in ('-t', '--tag')]
    tags += [arg.partition('=')[2] for arg in docker if arg.startswith('--tag=')]
    problems = []
    if not any(tag.startswith(f'{IMAGE}:') and SHA in tag for tag in tags):
        problems.append(f'Image promotion did not publish a tag with github.sha; observed {tags!r}')
    mutable = {IMAGE, f'{IMAGE}:latest'}
    if any(arg in mutable or arg.partition('=')[2] in mutable for arg in docker):
        problems.append('Image promotion still references the mutable server image (as source or tag)')
    if not invocations or not all(
        SHA in call['env'].values() or any(arg == SHA or arg.endswith(f'={SHA}') for arg in call['args'])
        for call in invocations
    ):
        problems.append(f'Remote deploy.sh did not receive github.sha in argv or environment '
                        f'({len(invocations)} invocation(s) observed)')
    if 'tentura:latest' in action_text:
        problems.append('Deploy action still names the mutable tentura:latest reference')
    if problems:
        raise SystemExit('\n'.join(f'FAIL: {problem}' for problem in problems))
    print('OK: dev promotion and remote deploy use the same validated SHA')


if __name__ == '__main__':
    if sys.argv[1:2] == ['--fixture-ssh']:
        sys.exit(fixture_ssh(Path(sys.argv[2]), sys.argv[3:]))
    if sys.argv[1:2] == ['--record-deploy']:
        record_deploy(sys.argv[2:])
    else:
        main()
