"""The prod web build uses the same immutable builder recipe as dev."""

import re
from pathlib import Path
import shlex
import unittest

import yaml


WORKFLOWS = Path(__file__).resolve().parents[1] / '.github' / 'workflows'
RECIPE = "hashFiles('Dockerfile.builder', '.dockerignore', 'scripts/flutter_patches/**')"
TAG = '${{ env.BUILDER_IMAGE }}:${{ ' + RECIPE + ' }}'
LATEST = '${{ env.BUILDER_IMAGE }}:latest'


def named_step(workflow, name):
    return next(step for job in workflow['jobs'].values()
                for step in job.get('steps', []) if step.get('name') == name)


def docker_run_image(run, image):
    """Read the first positional operand to docker run without running shell."""
    values = {'env.BUILDER_IMAGE': image, RECIPE: 'fixture-recipe-hash'}
    rendered = re.sub(r'\$\{\{\s*(.*?)\s*\}\}',
                      lambda match: values.get(match[1], 'fixture-value'), run)
    rendered = rendered.replace('\\\n', '')
    invocation = re.search(r'^ *docker[ \t]+run[ \t]+', rendered, re.MULTILINE)
    if not invocation:
        raise AssertionError('No docker run invocation in web build step')
    words = shlex.shlex(rendered[invocation.end():], posix=True)
    words.whitespace_split = True
    options_with_value = {'-v', '--volume', '-w', '--workdir', '-e', '--env',
                          '--env-file', '--mount', '--user', '-u', '--entrypoint',
                          '--platform', '--network', '--name'}
    for word in words:
        if word == '--':
            return next(words)
        if word in options_with_value:
            next(words)
        elif not word.startswith('-'):
            return word
    raise AssertionError('No image operand in docker run invocation')


class ProdBuilderRecipeTest(unittest.TestCase):
    def test_prod_web_runs_the_published_recipe_used_by_dev(self):
        builder, dev, prod = [yaml.safe_load((WORKFLOWS / name).read_text()) for name in
                              ('builder-image.yml', 'pipeline.yml', 'pipeline-prod.yml')]
        publish = named_step(builder, 'Build and push builder image')
        self.assertIn(TAG, publish['with']['tags'].splitlines())
        image = builder['env']['BUILDER_IMAGE']
        recipe_ref = image + ':fixture-recipe-hash'
        self.assertEqual(dev['env']['BUILDER_IMAGE'], image)
        self.assertEqual(prod['env']['BUILDER_IMAGE'], image)
        dev_run = named_step(dev, 'Build dev web in builder container')['run']
        prod_run = named_step(prod, 'Build prod web in builder container')['run']
        for name, run in [('dev', dev_run), ('prod', prod_run)]:
            with self.subTest(workflow=name):
                self.assertEqual(docker_run_image(run, image), recipe_ref)
                self.assertNotIn(LATEST, run)


class ServerSuiteSelectionTest(unittest.TestCase):
    def test_no_server_run_selects_suites_that_need_local_assets(self):
        # `toolchain` includes the native encoder suite, which needs a
        # git-ignored model bundle that no CI container mounts.
        for name in ('pipeline.yml', 'pipeline-prod.yml'):
            text = (WORKFLOWS / name).read_text()
            selectors = re.findall(r'dart test --exclude-tags (pg\S*)', text)
            self.assertTrue(selectors, name)
            for selector in selectors:
                with self.subTest(workflow=name, selector=selector):
                    self.assertIn('toolchain', selector.split(','))
