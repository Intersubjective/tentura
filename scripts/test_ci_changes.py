from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys
import unittest

from ci_changes import ci_inputs, classify, pipeline_scripts

CI_SCRIPTS = {"scripts/check-custom-lints.sh"}


def plan_of(*paths):
    return dict(line.split("=", 1) for line in classify(list(paths), CI_SCRIPTS).lines())


EVERYTHING = {
    "server": "full",
    "client": "full",
    "web": "true",
    "server_image": "true",
    "deploy": "true",
    "native": "true",
}
NOTHING = {
    "server": "skip",
    "client": "skip",
    "web": "false",
    "server_image": "false",
    "deploy": "false",
    "native": "false",
}


class NativeSelectionTest(unittest.TestCase):
    # Exercise stdin and the actual pipeline script closure, not just classify
    # with a synthetic list of scripts. Compare the entire GitHub output.
    def assert_plan(self, paths, expected, *args):
        result = subprocess.run(
            [sys.executable, str(Path(__file__).with_name("ci_changes.py")), *args],
            input="".join(f"{path}\n" for path in paths),
            text=True, capture_output=True, check=True, timeout=15,
        )
        self.assertCountEqual(result.stdout.splitlines(),
                              [f"{key}={value}" for key, value in expected.items()])

    CHECKS_ONLY = {**NOTHING, "server": "repo-files", "client": "repo-files", "native": "true"}
    RELEASE = {**CHECKS_ONLY, "server_image": "true", "deploy": "true"}

    def test_inputs_of_the_shipped_library_rebuild_and_deploy_the_server_image(self):
        for path in (
            "native/statement_encoder/src/lib.rs",
            "native/statement_encoder/src/ffi.rs",
            "native/statement_encoder/build.rs",
            "native/statement_encoder/Cargo.toml",
            "native/statement_encoder/Cargo.lock",
            # build.rs compiles its versions, prompts and sizes into the library.
            "docs/plans/statement-search/model/manifest.json",
        ):
            with self.subTest(path=path):
                self.assert_plan([path], self.RELEASE)

    def test_server_files_at_the_native_boundary_also_select_native_checks(self):
        for path in (
            "packages/server/lib/data/service/native_query_encoder.dart",
            "packages/server/Dockerfile.runtime",
        ):
            with self.subTest(path=path):
                self.assert_plan([path], {**self.RELEASE, "server": "full"})

    def test_native_checks_and_reference_data_do_not_release_the_library(self):
        for path in (
            "scripts/statement_search/native_encoder.sh",
            "scripts/statement_search/native_linkage.sh",
            "scripts/statement_search/runtime_image.sh",
            "scripts/statement_search/model_manifest.py",
            "docs/plans/statement-search/model/reference.json",
            "docs/plans/statement-search/model/background.json",
        ):
            with self.subTest(path=path):
                self.assert_plan([path], self.CHECKS_ONLY)

    def test_the_runtime_gate_and_every_script_it_runs_select_native_checks(self):
        directory = Path(__file__).with_name("statement_search")
        released = subprocess.run(
            [sys.executable, str(Path(__file__).with_name("ci_changes.py")),
             "--native-library-inputs"],
            text=True, capture_output=True, check=True, timeout=15,
        ).stdout.splitlines()
        # Every script reached from the gate by name, however the path is spelled.
        names = {file.name for file in directory.iterdir() if file.is_file()}
        reached, pending = set(), ["runtime_ci.sh"]
        while pending:
            name = pending.pop()
            if name in reached:
                continue
            reached.add(name)
            if not (directory / name).is_file():
                continue  # Its plan is checked all the same.
            source = (directory / name).read_text(encoding="utf-8")
            pending += [other for other in names
                        if re.search(rf"(?<![\w.-]){re.escape(other)}(?![\w.-])", source)]
        paths = [f"scripts/statement_search/{name}" for name in sorted(reached)]
        # The script that builds the shipped library also releases it.
        plans = [self.RELEASE if path in released else self.CHECKS_ONLY for path in paths]
        # Each plan takes seconds, so ask for them side by side.
        with ThreadPoolExecutor(max_workers=4) as pool:
            checks = [pool.submit(self.assert_plan, [path], plan)
                      for path, plan in zip(paths, plans)]
        for path, check in zip(paths, checks):
            with self.subTest(path=path):
                check.result()

    def test_unrelated_changes_leave_native_off(self):
        both = {**NOTHING, "server": "repo-files", "client": "repo-files"}
        for paths, plan in (
            ([], NOTHING),
            (["AGENTS.md"], NOTHING),
            (["docs/contracts/updates-event-contract.json"], both),
            (["hasura/metadata.json"], {**both, "deploy": "true"}),
            (["packages/server/lib/a.dart"],
             {**both, "server": "full", "server_image": "true", "deploy": "true"}),
            (["packages/client/lib/a.dart"],
             {**both, "client": "full", "web": "true", "deploy": "true"}),
        ):
            with self.subTest(paths=paths):
                self.assert_plan(paths, plan)

    def test_global_build_inputs_and_all_include_native(self):
        for path in (".github/workflows/pipeline.yml", "Dockerfile.builder"):
            with self.subTest(path=path):
                self.assert_plan([path], EVERYTHING)
        self.assert_plan([], EVERYTHING, "--all")

    def test_native_and_client_changes_combine_in_either_order(self):
        paths = ["native/statement_encoder/src/lib.rs", "packages/client/lib/a.dart"]
        for order in (paths, paths[::-1]):
            with self.subTest(paths=order):
                self.assert_plan(order, {**EVERYTHING, "server": "repo-files"})


class CiChangesTest(unittest.TestCase):
    def test_agent_docs_run_nothing_but_lints(self):
        self.assertEqual(
            plan_of("AGENTS.md", ".cursor/rules/x.mdc", ".claude/skills/a/SKILL.md"),
            NOTHING,
        )

    def test_server_change_runs_server_and_client_repo_file_tests(self):
        self.assertEqual(
            plan_of("packages/server/lib/a.dart"),
            {**NOTHING, "server": "full", "client": "repo-files",
             "server_image": "true", "deploy": "true"},
        )

    def test_client_change_runs_client_and_server_repo_file_tests(self):
        self.assertEqual(
            plan_of("packages/client/lib/a.dart"),
            {**NOTHING, "client": "full", "server": "repo-files",
             "web": "true", "deploy": "true"},
        )

    def test_vendored_client_package_counts_as_client(self):
        self.assertEqual(plan_of("packages/web_socket_client/lib/a.dart")["client"], "full")

    def test_docs_reach_tests_that_read_them(self):
        # Tests read docs/contracts/*.json and docs/plans journals.
        self.assertEqual(
            plan_of("docs/contracts/updates-event-contract.json"),
            {**NOTHING, "server": "repo-files", "client": "repo-files"},
        )

    def test_full_beats_repo_files_whichever_comes_first(self):
        plan = plan_of("docs/a.md", "packages/server/lib/a.dart", "docs/b.md")
        self.assertEqual(plan["server"], "full")

    def test_build_inputs_and_ci_run_everything(self):
        for path in (
            "pubspec.lock",
            "pubspec.yaml",
            "pubspec_overrides.yaml",
            "analysis_options.yaml",
            "lib/consts.dart",
            ".github/workflows/pipeline.yml",
            ".github/actions/setup-ssh/action.yml",
            "Dockerfile.builder",
            "packages/tentura_lints/lib/src/rule.dart",
            "scripts/check-custom-lints.sh",
        ):
            with self.subTest(path=path):
                self.assertEqual(plan_of(path), EVERYTHING)

    def test_script_outside_the_pipeline_only_reaches_repo_file_tests(self):
        self.assertEqual(
            plan_of("scripts/seed_society/run.py"),
            {**NOTHING, "server": "repo-files", "client": "repo-files"},
        )

    def test_deploy_assets_deploy_without_rebuilding(self):
        for path in ("hasura/metadata.json", "deploy.sh", "compose.prod.yaml"):
            with self.subTest(path=path):
                plan = plan_of(path)
                self.assertEqual(plan["deploy"], "true")
                self.assertEqual(plan["web"], "false")
                self.assertEqual(plan["server_image"], "false")

    def test_landing_rebuilds_web_archive(self):
        plan = plan_of("packages/landing/main.js")
        self.assertEqual((plan["web"], plan["deploy"]), ("true", "true"))

    def test_unknown_path_is_treated_as_outside_both_packages(self):
        self.assertEqual(
            plan_of("brand-new-dir/thing.txt"),
            {**NOTHING, "server": "repo-files", "client": "repo-files"},
        )

    def test_empty_change_set_runs_nothing(self):
        self.assertEqual(plan_of(), NOTHING)

    def test_pipeline_scripts_are_read_from_the_workflow(self):
        scripts = pipeline_scripts()
        self.assertIn("scripts/ci_changes.py", scripts)
        # Reached only through check-analysis.sh, and the baselines they read.
        self.assertIn("scripts/check-custom-lints.sh", scripts)
        self.assertIn("scripts/check-analyze-baseline.sh", scripts)
        self.assertIn("scripts/custom-lint-baseline.txt", scripts)
        self.assertIn("scripts/analyze-baseline.txt", scripts)
        # Dev-only tooling stays out. (Spelled in two halves: this file is
        # CI-run, so naming it whole would pull it into the closure.)
        self.assertNotIn("scripts/migrate_terminology" + "_arb.py", scripts)

    def test_ci_inputs_cover_the_recipe(self):
        inputs = ci_inputs()
        for path in (
            ".github/workflows/pipeline.yml",
            "Dockerfile.builder",
            "scripts/resolve_deploy_web_config.sh",
            "scripts/check-custom-lints.sh",
            "scripts/lib",
        ):
            self.assertIn(path, inputs)


if __name__ == "__main__":
    unittest.main()
