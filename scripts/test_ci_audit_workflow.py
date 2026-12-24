#!/usr/bin/env python3
"""Replay audit reporting locally; use --live after merge to verify a real run."""

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import unittest

import yaml


WORKFLOW = Path(__file__).resolve().parents[1] / '.github/workflows/ci-audit.yml'
TIMING_JOB = 'timing-sweep'
EVENT_SHA = 'e' * 40  # Deliberately different from the temporary main checkout.
GITHUB = {
    'GITHUB_SERVER_URL': 'https://github.example',
    'GITHUB_REPOSITORY': 'fixture/tentura',
    'GITHUB_RUN_ID': '123456789',
    'GITHUB_SHA': EVENT_SHA,
    'GITHUB_REF': 'refs/heads/not-main',
}
RUN_URL = f'{GITHUB["GITHUB_SERVER_URL"]}/{GITHUB["GITHUB_REPOSITORY"]}/actions/runs/{GITHUB["GITHUB_RUN_ID"]}'
EXPRESSION = re.compile(r'\$\{\{\s*(.*?)\s*\}\}')


def option(args, *flags, default=None):
    for i, arg in enumerate(args):
        name, sep, value = arg.partition('=')
        if name in flags:
            return value if sep else args[i + 1]
    return default


def fixture_gh(args):
    """Return the requested issue view and record queries and mutations."""
    def record(**fields):
        with Path(os.environ['FIXTURE_GH_CALLS']).open('a') as log:
            print(json.dumps({'args': args, **fields}), file=log)

    operation = args[:2]
    if operation == ['issue', 'list']:
        candidates = json.loads(os.environ['FIXTURE_ISSUES'])
        state = option(args, '--state', '-s', default='open')
        label = option(args, '--label', '-l')
        search = option(args, '--search', '-S', default='').replace('in:title', '').strip(' "')
        issues = [i for i in candidates
                  if (state == 'all' or state == i['state'].lower())
                  and (not label or any(tag['name'] == label for tag in i['labels']))
                  and (not search or search in i['title'])]
        record(issue_numbers=[i['number'] for i in issues])
        if query := option(args, '--jq', '-q'):
            subprocess.run(['jq', '-r', query], input=json.dumps(issues),
                           text=True, check=True, timeout=4)
        else:
            print(json.dumps(issues))
        return
    if operation not in (['issue', 'create'], ['issue', 'comment']):
        raise SystemExit(f'Unexpected gh invocation: {args!r}')
    body = option(args, '--body', '-b')
    if source := option(args, '--body-file', '-F'):
        body = sys.stdin.read() if source == '-' else Path(source).read_text()
    record(body=body)
    print('https://github.example/fixture/tentura/issues/42')


def expression(expr, context):
    # The replay needs only the GitHub expression forms used to pass fixture
    # values and gate reporting. Reject unknown syntax rather than guessing.
    expr = expr.strip().removeprefix('${{').removesuffix('}}').strip()
    tokens = re.findall(r"'[^']*'|\|\||&&|==|!=|[!(),]|[\w.*-]+|\S", expr)
    pos = 0

    def take(*options):
        nonlocal pos
        if pos < len(tokens) and (not options or tokens[pos] in options):
            value = tokens[pos]
            pos += 1
            return value
        return None

    def atom():
        if take('!'):
            return not atom()
        if take('('):
            value = logical_or()
            assert take(')'), expr
            return value
        key = take()
        if not key:
            raise AssertionError(f'Incomplete GitHub expression: {expr}')
        if key.startswith("'"):
            return key[1:-1]
        if take('('):
            if key == 'contains':
                items = logical_or()
                assert take(','), expr
                value = logical_or() in items
            else:
                value = context[f'{key}()']
            assert take(')'), expr
            return value
        return context[key]

    def comparison():
        lhs = atom()
        op = take('==', '!=')
        if op:
            rhs = atom()
            return lhs == rhs if op == '==' else lhs != rhs
        return lhs

    def logical_and():
        lhs = comparison()
        while take('&&'):
            rhs = comparison()
            lhs = rhs if lhs else lhs
        return lhs

    def logical_or():
        lhs = logical_and()
        while take('||'):
            rhs = logical_and()
            lhs = lhs or rhs
        return lhs

    value = logical_or()
    assert pos == len(tokens), f'Unsupported GitHub expression: {expr}'
    return value


def enabled(condition, context):
    condition = str(condition or 'success()')
    if not re.search(r'\b(?:always|success|failure|cancelled)\s*\(', condition):
        if not context['success()']:  # Actions' implicit status check
            return False
    return bool(expression(condition, context))


def render(value, context):
    return EXPRESSION.sub(lambda m: str(expression(m[1], context)), str(value))


class ReportingReplay:
    def __init__(self, workflow, tmp, issues):
        self.workflow = workflow
        self.tmp = tmp
        self.summary = tmp / 'summary'
        self.log = tmp / 'gh.jsonl'
        self.output = tmp / 'output'
        self.export = tmp / 'export'
        for path in (self.summary, self.log, self.output, self.export):
            path.touch()
        self.checkout = tmp / 'checkout'
        self.checkout.mkdir()
        self.git('init', '-q', '-b', 'main')
        self.git('-c', 'user.name=CI fixture', '-c', 'user.email=ci@fixture.invalid',
                 '-c', 'commit.gpgsign=false', 'commit', '-qm', 'Fixture main', '--allow-empty')
        self.sha = self.git('rev-parse', 'HEAD').strip()
        gh = tmp / 'gh'
        runner = shlex.join([sys.executable, str(Path(__file__).resolve()), '--fixture-gh'])
        gh.write_text(f'#!/bin/bash\nexec {runner} "$@"\n')
        gh.chmod(0o755)
        self.env = {
            **GITHUB, 'HOME': str(tmp), 'PATH': f'{tmp}:{os.environ["PATH"]}',
            'GITHUB_WORKSPACE': str(self.checkout), 'GITHUB_STEP_SUMMARY': str(self.summary),
            'GITHUB_OUTPUT': str(self.output), 'GITHUB_ENV': str(self.export),
            'FIXTURE_ISSUES': json.dumps(issues), 'FIXTURE_GH_CALLS': str(self.log),
        }
        self.context = {
            'github.sha': EVENT_SHA,
            'github.repository': GITHUB['GITHUB_REPOSITORY'],
            'github.server_url': GITHUB['GITHUB_SERVER_URL'],
            'github.run_id': GITHUB['GITHUB_RUN_ID'],
            'github.workspace': str(self.checkout),
            'github.ref': GITHUB['GITHUB_REF'],
            'github.token': 'not-a-token',
            'secrets.GITHUB_TOKEN': 'not-a-token',
            'always()': True, 'cancelled()': False, 'true': True, 'false': False,
        }

    def git(self, *args):
        return subprocess.check_output(['git', *args], cwd=self.checkout, text=True, timeout=5)

    def shell(self, job, step, context, exported):
        env = dict(self.env)
        for scope in (self.workflow, job, {'env': exported}, step):
            env.update({k: render(v, context) for k, v in scope.get('env', {}).items()})
            context.update({f'env.{k}': v for k, v in env.items()})
        directory = step.get('working-directory')
        if directory is None:
            directory = next((scope['defaults']['run']['working-directory']
                              for scope in (job, self.workflow)
                              if 'working-directory' in scope.get('defaults', {}).get('run', {})), '.')
        cwd = self.checkout / render(directory, context)
        cwd.mkdir(parents=True, exist_ok=True)
        for path in (self.output, self.export):
            path.write_text('')
        result = subprocess.run(['bash', '--noprofile', '--norc', '-eo', 'pipefail', '-c',
                                 render(step['run'], context)], cwd=cwd, env=env,
                                capture_output=True, text=True, timeout=10)
        if result.returncode:
            raise AssertionError(f'Shell step failed ({result.returncode}):\n{result.stdout}{result.stderr}')
        exported.update(read_env_file(self.export))
        if step_id := step.get('id'):
            context.update({f'steps.{step_id}.outputs.{k}': v
                            for k, v in read_env_file(self.output).items()})

    def run(self, target, results):
        """Pass real checkout-SHA outputs to the reporting step, if it uses any."""
        jobs = self.workflow['jobs']
        target_job, target_step = target
        for job_id in (*results, target_job):
            job = jobs[job_id]
            context = dict(self.context)
            dependencies = job.get('needs', [])
            if isinstance(dependencies, str):
                dependencies = [dependencies]
            outcomes = [results.get(d, 'success') for d in dependencies]
            context.update({
                'needs.*.result': outcomes,
                'success()': all(r == 'success' for r in outcomes),
                'failure()': 'failure' in outcomes,
            })
            if not enabled(job.get('if'), context):
                continue
            exported = {}
            for step in job.get('steps', []):
                script = step.get('run', '')
                if step.get('uses', '').startswith('actions/checkout@') and step.get('id'):
                    prefix = f'steps.{step["id"]}.outputs'
                    context[f'{prefix}.commit'] = self.sha
                    context[f'{prefix}.ref'] = 'main'
                if step is target_step:
                    if enabled(step.get('if'), context):
                        self.shell(job, step, context, exported)
                    return
                if re.search(r'\bgit\s+(?:rev-parse|log|show)\b', script) and (
                    'GITHUB_OUTPUT' in script or 'GITHUB_ENV' in script
                ) and enabled(step.get('if'), context):
                    self.shell(job, step, context, exported)
            for name, value in job.get('outputs', {}).items():
                self.context[f'needs.{job_id}.outputs.{name}'] = render(value, context)
            self.context[f'needs.{job_id}.result'] = results[job_id]

    def calls(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def mutations(self):
        return [call for call in self.calls() if call['args'][1] in ('create', 'comment')]


def read_env_file(path):
    values = {}
    lines = iter(path.read_text().splitlines())
    for line in lines:
        if not line:
            continue
        if '<<' in line and ('=' not in line or line.index('<<') < line.index('=')):
            name, marker = line.split('<<', 1)
            body = []
            for row in lines:
                if row == marker:
                    break
                body.append(row)
            values[name] = '\n'.join(body)
        else:
            name, value = line.split('=', 1)
            values[name] = value
    return values


class AuditReportingTest(unittest.TestCase):
    def setUp(self):
        self.assertTrue(WORKFLOW.is_file(), 'Missing workflow: ci-audit.yml')
        self.workflow = yaml.safe_load(WORKFLOW.read_text())
        self.today = datetime.now(timezone.utc).date().isoformat()

    def step(self, pattern):
        matches = [(job_id, step) for job_id, job in self.workflow['jobs'].items()
                   for step in job.get('steps', []) if re.search(pattern, step.get('run', ''))]
        self.assertEqual(len(matches), 1, f'Expected one workflow step matching {pattern}')
        return matches[0]

    def replay(self, step, server, client, issues=(), timing='success'):
        # The timing-sweep job runs both tools; the suite jobs run one each.
        def suite_job(tool):
            matches = [job_id for job_id, job in self.workflow['jobs'].items()
                       if job_id != TIMING_JOB
                       and any(re.search(rf'\b{tool}\s+test\b', step.get('run', ''))
                               for step in job.get('steps', []))]
            self.assertEqual(len(matches), 1, f'Expected one audit job for {tool} test')
            return matches[0]

        tmp = tempfile.TemporaryDirectory(prefix='ci-audit-reporting-')
        self.addCleanup(tmp.cleanup)
        replay = ReportingReplay(self.workflow, Path(tmp.name), issues)
        replay.run(step, {suite_job('dart'): server, suite_job('flutter'): client,
                          TIMING_JOB: timing})
        return replay

    def issue_step(self):
        return self.step(r'\bgh\s+issue\s+(?:create|comment)\b')

    def issue(self, number, *, day=None, label='ci-audit', state='OPEN'):
        return {'number': number, 'title': f'CI audit {day or self.today}',
                'labels': [{'name': label}], 'state': state}

    def assert_run_body(self, call, sha):
        self.assertIn(sha, call['body'] or '')
        self.assertIn(RUN_URL, call['body'] or '')

    def test_summary_always_records_checkout_sha_and_both_suite_results(self):
        step = self.step(r'\bGITHUB_STEP_SUMMARY\b')
        self.assertRegex(step[1].get('if', ''), r'\balways\(\)')
        for server, client in [('failure', 'success'), ('success', 'failure'),
                               ('success', 'success')]:
            with self.subTest(server=server, client=client):
                replay = self.replay(step, server, client)
                summary = replay.summary.read_text()
                self.assertRegex(summary, rf'\b{replay.sha}\b')
                for suite, other, result in [('server', 'client', server),
                                             ('client', 'server', client)]:
                    self.assertRegex(summary.lower(),
                                     rf'\b{suite}\b(?:(?!\b{other}\b)[^\n])*?\b{result}\b')

    def test_failure_creates_one_dated_issue_with_run_details_and_limited_permissions(self):
        permissions = self.workflow.get('permissions')
        self.assertIsInstance(permissions, dict)
        self.assertEqual(permissions.get('contents'), 'read')
        self.assertEqual(permissions.get('issues'), 'write')
        self.assertEqual({scope for scope, access in permissions.items() if access == 'write'},
                         {'issues'})
        for job in self.workflow['jobs'].values():
            override = job.get('permissions', {})
            self.assertNotEqual(override, 'write-all')
            if not isinstance(override, dict):
                continue
            for scope, access in override.items():
                if access == 'write':
                    self.assertEqual(scope, 'issues')
        step = self.issue_step()
        for server, client, issues in [
            ('failure', 'success', []),
            ('success', 'failure', [self.issue(43, day='2000-01-01'),
                                    self.issue(44, label='not-ci-audit')]),
        ]:
            with self.subTest(server=server, client=client):
                replay = self.replay(step, server, client, issues)
                calls = replay.mutations()
                self.assertEqual(len(calls), 1, calls)
                call = calls[0]
                self.assertEqual(call['args'][:2], ['issue', 'create'])
                trace = replay.calls()
                prior_queries = [query for query in trace[:trace.index(call)]
                                 if query['args'][:2] == ['issue', 'list']]
                self.assertTrue(prior_queries, f'Creation must follow an issue lookup: {trace}')
                if not issues:
                    self.assertTrue(all(not query['issue_numbers'] for query in prior_queries))
                self.assertEqual(option(call['args'], '--label', '-l'), 'ci-audit')
                self.assertIn(self.today, option(call['args'], '--title', '-t') or '')
                self.assert_run_body(call, replay.sha)

    def test_later_failure_comments_on_the_same_days_open_or_closed_issue(self):
        step = self.issue_step()
        for state, server, client, issue_number in [('OPEN', 'failure', 'success', 1729),
                                                    ('CLOSED', 'success', 'failure', 8036)]:
            with self.subTest(state=state):
                replay = self.replay(step, server, client, [
                    self.issue(43, day='2000-01-01'),
                    self.issue(44, label='not-ci-audit'),
                    self.issue(issue_number, state=state),
                ])
                mutations = replay.mutations()
                self.assertEqual(len(mutations), 1, mutations)
                comment = mutations[0]
                self.assertEqual(comment['args'][:3], ['issue', 'comment', str(issue_number)])
                calls = replay.calls()
                prior_queries = calls[:calls.index(comment)]
                self.assertTrue(any(query['args'][:2] == ['issue', 'list']
                                    and issue_number in query['issue_numbers']
                                    for query in prior_queries), calls)
                self.assert_run_body(comment, replay.sha)

    def test_no_issue_is_created_or_commented_on_when_both_suites_pass(self):
        step = self.issue_step()
        for issues in ([], [self.issue(42)]):
            with self.subTest(existing_issue=bool(issues)):
                replay = self.replay(step, 'success', 'success', issues)
                self.assertEqual(replay.mutations(), [])


    def test_timing_failure_alone_is_summarized_and_reported(self):
        summary = self.replay(self.step(r'\bGITHUB_STEP_SUMMARY\b'),
                              'success', 'success', timing='failure').summary.read_text()
        self.assertRegex(summary.lower(), r'\btiming\b[^\n]*\bfailure\b')
        replay = self.replay(self.issue_step(), 'success', 'success', timing='failure')
        calls = replay.mutations()
        self.assertEqual(len(calls), 1, calls)
        self.assertEqual(calls[0]['args'][:2], ['issue', 'create'])
        self.assertRegex(calls[0]['body'] or '', r'(?i)\btiming\b[^\n]*\bfailure\b')
        self.assert_run_body(calls[0], replay.sha)

def check_live_audit():
    """Opt-in post-merge check; requires authenticated gh and a browser."""
    def gh(*args):
        return subprocess.check_output(['gh', *args], text=True, timeout=60)

    dispatched = gh('workflow', 'run', 'ci-audit.yml', '--ref', 'main')
    run_url = re.search(r'https://[^\s]+/actions/runs/(\d+)', dispatched)
    if not run_url:
        raise SystemExit('Expected the dispatch run URL. Use a current gh CLI and do not '
                         'guess the run ID from the latest run.')
    run_id = run_url[1]
    print(f'Watching {run_url[0]}', flush=True)
    subprocess.run(['gh', 'run', 'watch', run_id], check=True, timeout=3600)
    info = json.loads(gh('run', 'view', run_id, '--json', 'event,headBranch,status'))
    if info != {'event': 'workflow_dispatch', 'headBranch': 'main', 'status': 'completed'}:
        raise SystemExit(f'Expected a completed manual run on main, got {info}')

    # An echoed command alone does not prove execution. Require nonzero
    # runner progress in the same job as each test command.
    log = gh('run', 'view', run_id, '--log')
    jobs = {}
    for line in log.splitlines():
        job, _, message = (line.split('\t', 2) + ['', ''])[:3]
        if message:
            jobs.setdefault(job, []).append(message)
    shas = set()
    for runner in ('dart', 'flutter'):
        executing = {name: lines for name, lines in jobs.items()
                     if any(re.search(rf'\b{runner}\s+test\b', line) for line in lines)
                     and any(re.search(r'\+\s*[1-9]\d*(?=\s|:)', line) for line in lines)}
        if not executing:
            raise SystemExit(f'No job log shows actual {runner} test progress: {run_url[0]}')
        for name, lines in executing.items():
            # actions/checkout logs the resolved HEAD (not the event SHA).
            checkout = {match[1] for prev, line in zip(lines, lines[1:])
                        if 'log -1 --format=%H' in prev
                        and (match := re.search(r'\b([0-9a-f]{40})\s*$', line))}
            if not checkout:
                raise SystemExit(f'Could not read the checked-out SHA for {name}: {run_url[0]}')
            shas.update(checkout)
            print(f'{name}: {runner} test made progress; checkout: {", ".join(checkout)}')
    if len(shas) != 1:
        raise SystemExit(f'Suite jobs did not report the same checkout: {sorted(shas)}')

    # The gh run API does not expose rendered job summaries. The operator
    # checks the authenticated run page and service evidence before passing.
    sha = next(iter(shas))
    print(f'Open {run_url[0]} and verify all of the following:\n'
          '  - Server suite logs show successful Postgres/MeritRank setup and a '
          '    database-backed MeritRank test actually ran (not skipped).\n'
          '  - Client suite logs show successful Postgres setup and a '
          '    database-backed client test actually ran (not skipped).\n'
          f'  - The rendered job summary shows this full checkout SHA: {sha}')
    if input('Type the SHA from the summary after verifying the suite logs: ').strip() != sha:
        raise SystemExit('Live audit verification was not confirmed')
    print(f'Live audit verified: {run_url[0]} ({sha})')


if __name__ == '__main__':
    if sys.argv[1:2] == ['--fixture-gh']:
        fixture_gh(sys.argv[2:])
    elif sys.argv[1:] == ['--live']:
        check_live_audit()
    else:
        unittest.main()
