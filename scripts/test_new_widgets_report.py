"""Exercise the widget report CLI against commits in a scratch Git repository."""

import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().with_name("new_widgets_report.py")
CLIENT_LIB = "packages/client/lib"
FOO_HEADER = f"{CLIENT_LIB}/features/foo/ui/widget/foo_section.dart"
BAR_BADGE = f"{CLIENT_LIB}/features/bar/ui/widget/bar_badge.dart"
BAR_NOTICE = f"{CLIENT_LIB}/features/bar/ui/widget/bar_notice.dart"
FOO_AVATAR = f"{CLIENT_LIB}/features/foo/ui/widget/foo_avatar.dart"
FOO_DAY_HEADER = f"{CLIENT_LIB}/features/foo/ui/widget/day_header.dart"


class NewWidgetsReportTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.repo = Path(scratch.name)
        self.git("init", "--quiet")
        self.write("README.md", "Fixture repository\n")
        self.write(
            f"{CLIENT_LIB}/design_system/tentura_section_header.dart",
            "class TenturaSectionHeader extends StatelessWidget {}\n",
        )
        self.write(
            f"{CLIENT_LIB}/design_system/tentura_empty_state.dart",
            "class TenturaEmptyState extends StatelessWidget {}\n",
        )
        self.write(
            FOO_DAY_HEADER,
            "class _FooDaySectionHeader extends StatelessWidget {}\n",
        )
        self.write(
            f"{CLIENT_LIB}/features/baz/ui/widget/baz_header.dart",
            "class _BazSectionHeader extends StatelessWidget {}\n",
        )
        self.write(
            BAR_BADGE,
            "import 'package:flutter/widgets.dart';\n\n"
            "/// Bar count.\n"
            "class BarCountBadge extends StatelessWidget {}\n",
        )
        self.write(
            BAR_NOTICE,
            "/// Bar notice.\n"
            "class BarNotice extends StatelessWidget {}\n",
        )
        self.commit("Baseline widgets")
        self.base = self.git("rev-parse", "HEAD").strip()

    def git(self, *args):
        return subprocess.run(
            [
                "git", "-c", "user.name=Widget Report Test",
                "-c", "user.email=widget-report@example.invalid",
                "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
                *args,
            ],
            cwd=self.repo,
            check=True,
            capture_output=True,
            text=True,
            timeout=10,
        ).stdout

    def write(self, name, contents):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents, encoding="utf-8")

    def commit(self, message):
        self.git("add", "--all")
        self.git("commit", "--quiet", "-m", message)

    def add_foo_header(self):
        self.write(
            FOO_HEADER,
            "import 'package:flutter/widgets.dart';\n\n"
            "/// Foo header.\n"
            "class _FooSectionHeader extends StatelessWidget {}\n",
        )

    def report(self):
        result = subprocess.run(
            [sys.executable, str(SCRIPT), self.base],
            cwd=self.repo,
            capture_output=True,
            text=True,
            timeout=10,
        )
        self.assertEqual(
            result.returncode, 0,
            f"Widget report CLI should succeed.\n{result.stdout}{result.stderr}",
        )
        return result.stdout

    def section(self, output, label):
        headings = list(re.finditer(r"(?im)^[ #*=–—-]*(added|removed)\b.*$", output))
        for index, heading in enumerate(headings):
            if heading[1].lower() == label:
                end = headings[index + 1].start() if index + 1 < len(headings) else len(output)
                return output[heading.start():end]
        self.fail(f"Expected a {label} section in the widget report:\n{output}")

    def entries(self, section, *widgets):
        lines = section.splitlines()
        starts = []
        for name, path, number in widgets:
            entry_lines = [
                index for index, line in enumerate(lines)
                if re.search(rf"\b{re.escape(name)}\b", line)
                and re.search(rf"{re.escape(path)}:{number}\b", line)
            ]
            self.assertEqual(
                len(entry_lines), 1, f"Expected {name} at {path}:{number}:\n{section}",
            )
            starts.append((entry_lines[0], name))
        starts.sort()
        ends = [start for start, _ in starts[1:]] + [len(lines)]
        return {name: "\n".join(lines[start:end]) for (start, name), end in zip(starts, ends)}

    def assert_same_role_match(self, entry, match):
        lines = entry.splitlines()
        label = re.compile(r"\bsame[- ]role\b", re.IGNORECASE)
        name = re.compile(rf"\b{re.escape(match)}\b")
        match_lines = set()
        for index, line in enumerate(lines):
            heading = label.search(line)
            if not heading:
                continue
            if name.search(line[heading.end():]):
                match_lines.add(index)
            indent = len(line) - len(line.lstrip())
            for number, continuation in enumerate(lines[index + 1:], start=index + 1):
                if not continuation.strip():
                    continue
                if len(continuation) - len(continuation.lstrip()) <= indent:
                    break
                if name.search(continuation):
                    match_lines.add(number)
        self.assertTrue(match_lines, f"Expected {match} under a same-role label:\n{entry}")
        for index, line in enumerate(lines):
            if index not in match_lines:
                self.assertNotRegex(line, name, f"{match} must only be listed as a match")

    def test_added_private_section_header_matches_design_system(self):
        self.add_foo_header()
        self.commit("Add a feature section header")

        added = self.section(self.report(), "added")

        entries = self.entries(added, ("_FooSectionHeader", FOO_HEADER, 4))
        header = entries["_FooSectionHeader"]
        self.assertIn("Foo header.", header)
        self.assert_same_role_match(header, "TenturaSectionHeader")

    def test_removed_widget_is_listed(self):
        (self.repo / BAR_BADGE).unlink()
        self.add_foo_header()
        self.commit("Replace a badge with a section header")

        output = self.report()
        removed = self.section(output, "removed")

        self.entries(removed, ("BarCountBadge", BAR_BADGE, 4))
        self.assertNotIn("BarCountBadge", self.section(output, "added"))

    def test_lists_every_added_and_removed_widget_with_its_own_documentation(self):
        self.add_foo_header()
        self.write(
            FOO_AVATAR,
            "/// Foo avatar.\n"
            "class FooAvatar extends StatefulWidget {}\n",
        )
        (self.repo / BAR_BADGE).unlink()
        (self.repo / BAR_NOTICE).unlink()
        self.commit("Add two feature widgets and remove two others")

        output = self.report()
        added = self.section(output, "added")
        removed = self.section(output, "removed")
        for section, other, widgets in (
            (added, removed, (
                ("_FooSectionHeader", FOO_HEADER, 4, "Foo header."),
                ("FooAvatar", FOO_AVATAR, 2, "Foo avatar."),
            )),
            (removed, added, (
                ("BarCountBadge", BAR_BADGE, 4, "Bar count."),
                ("BarNotice", BAR_NOTICE, 2, "Bar notice."),
            )),
        ):
            entries = self.entries(section, *(widget[:3] for widget in widgets))
            for name, _, _, doc in widgets:
                with self.subTest(widget=name):
                    self.assertIn(doc, entries[name])
                    self.assertNotIn(name, other)

    def test_same_role_matches_scope(self):
        self.add_foo_header()
        self.commit("Add a header alongside existing feature widgets")

        output = self.report()

        added = self.section(output, "added")
        header = self.entries(added, ("_FooSectionHeader", FOO_HEADER, 4))["_FooSectionHeader"]
        self.assert_same_role_match(header, "_FooDaySectionHeader")
        self.assertEqual(len(re.findall(r"\b_FooDaySectionHeader\b", added)), 1)
        self.assertNotIn("_BazSectionHeader", output)
        self.assertNotIn("TenturaEmptyState", output)

    def assert_no_widget_changes(self, output):
        no_changes = re.compile(
            r"(?im)^\s*no (?:widget(?: subclass)?(?:es|s)? changes|"
            r"added or removed widgets?|widgets?(?: subclasses)? (?:were )?added or removed)\.?\s*$"
        )
        if not no_changes.search(output):
            for label in ("added", "removed"):
                heading, *body = self.section(output, label).splitlines()
                self.assertNotRegex(heading, r"\b[1-9]\d*\b")
                for line in body:
                    if line.strip():
                        self.assertRegex(line.strip(), r"(?i)^[-* ]*\(?(?:none|no widgets?|0)\)?\.?$")
        for name in (
            "TenturaSectionHeader", "TenturaEmptyState", "_FooDaySectionHeader",
            "_BazSectionHeader", "BarCountBadge", "BarNotice",
        ):
            self.assertNotIn(name, output)
        self.assertNotRegex(output, r"\.dart:\d+\b")

    def test_non_widget_class_not_reported(self):
        self.write(FOO_HEADER, "class FooSectionHeaderModel {}\n")
        self.commit("Add a model with a similar name")

        output = self.report()

        self.assertNotIn("FooSectionHeaderModel", output)
        self.assert_no_widget_changes(output)

    def test_forbid_additions_checks_the_task_not_prior_lane_commits(self):
        self.add_foo_header()
        self.commit("Land a widget in the lane before this task")
        task_base = self.git("rev-parse", "HEAD").strip()
        self.write(f"{CLIENT_LIB}/model.dart", "class ParticipantModel {}\n")
        self.commit("Make a widget-neutral task change")

        def gate(base):
            return subprocess.run(
                [sys.executable, str(SCRIPT), "--forbid-additions", base],
                cwd=self.repo, capture_output=True, text=True, timeout=10,
            )

        result = gate(task_base)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_no_widget_changes(result.stdout)

        result = gate(self.base)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.entries(self.section(result.stdout, "added"),
                     ("_FooSectionHeader", FOO_HEADER, 4))

        self.write(FOO_AVATAR, "class FooAvatar extends StatefulWidget {}\n")
        self.git("add", FOO_AVATAR)
        result = gate(task_base)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.entries(self.section(result.stdout, "added"),
                     ("FooAvatar", FOO_AVATAR, 1))
        self.assertNotIn("_FooSectionHeader", self.section(result.stdout, "added"))

    def test_strict_gate_accepts_only_the_complete_search_field_consolidation(self):
        capability = f"{CLIENT_LIB}/features/capability/ui/widget/capability_search_field.dart"
        updates = f"{CLIENT_LIB}/features/updates/ui/widget/updates_feed_search_field.dart"
        shared = f"{CLIENT_LIB}/design_system/components/tentura_search_field.dart"
        self.write(capability, "class CapabilitySearchField extends StatefulWidget {}\n")
        self.write(updates, "class UpdatesFeedSearchField extends StatelessWidget {}\n")
        self.commit("Baseline feature search fields")
        base = self.git("rev-parse", "HEAD").strip()

        self.write(shared, "class TenturaSearchField extends StatefulWidget {}\n")
        self.git("add", shared)
        (self.repo / capability).unlink()
        incomplete = self.run_reuse_gate(base, base)
        self.assertEqual(incomplete.returncode, 1, incomplete.stdout + incomplete.stderr)

        (self.repo / updates).unlink()
        complete = self.run_reuse_gate(base, base)
        self.assertEqual(complete.returncode, 0, complete.stdout + complete.stderr)
        self.entries(self.section(complete.stdout, "added"),
                     ("TenturaSearchField", shared, 1))
        self.entries(self.section(complete.stdout, "removed"),
                     ("CapabilitySearchField", capability, 1),
                     ("UpdatesFeedSearchField", updates, 1))
        self.assertEqual(self.run_reuse_gate(self.base, self.base).returncode, 1)

        self.add_foo_header()
        self.git("add", FOO_HEADER)
        extra = self.run_reuse_gate(base, base)
        self.assertEqual(extra.returncode, 1, extra.stdout + extra.stderr)

    def test_strict_gate_accepts_only_the_complete_request_header_replacement(self):
        widgets = f"{CLIENT_LIB}/features/beacon_view/ui/widget"
        header = f"{widgets}/beacon_view_app_bar_title.dart"
        showcase = f"{widgets}/beacon_showcase_surface.dart"
        screen = "class BeaconShowcaseSurface extends StatelessWidget {}\n"
        self.write(header, "class BeaconViewAppBarTitle extends StatelessWidget {}\n"
                   "class BeaconViewStatusBottom extends StatelessWidget {}\n")
        self.write(showcase, screen + "class _AuthorAndStatus extends StatelessWidget {}\n"
                   "class _ShowcaseFacts extends StatelessWidget {}\n"
                   "class _FactRow extends StatelessWidget {}\n")
        self.commit("Baseline Request title and showcase widgets")
        base = self.git("rev-parse", "HEAD").strip()

        self.write(header, "class BeaconDetailHeader extends StatelessWidget {}\n")
        incomplete = self.run_reuse_gate(base, base)
        self.assertEqual(incomplete.returncode, 1, incomplete.stdout + incomplete.stderr)

        self.write(showcase, screen)
        complete = self.run_reuse_gate(base, base)
        self.assertEqual(complete.returncode, 0, complete.stdout + complete.stderr)
        self.entries(self.section(complete.stdout, "added"),
                     ("BeaconDetailHeader", header, 1))

        self.add_foo_header()
        self.git("add", FOO_HEADER)
        extra = self.run_reuse_gate(base, base)
        self.assertEqual(extra.returncode, 1, extra.stdout + extra.stderr)

    def start_lane_task(self):
        self.git("switch", "--quiet", "-C", "lane-client")
        self.git("branch", "--force", "main", self.base)
        self.add_foo_header()
        self.commit("Land a widget before the task starts")
        return self.git("rev-parse", "HEAD").strip()

    def run_reuse_gate(self, task_base, *args):
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--forbid-additions", *args],
            cwd=self.repo,
            env={**os.environ, "ALLOY_GATE_BASE": task_base},
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_feature_gate_rejects_local_additions_but_not_sibling_features(self):
        self.add_foo_header()
        self.commit("Add a widget in foo")
        self.assertEqual(self.run_reuse_gate(self.base, "--feature", "foo").returncode, 1)
        self.assertEqual(self.run_reuse_gate(self.base, "--feature", "foobar").returncode, 0)
        self.assertEqual(self.run_reuse_gate(self.base).returncode, 1)

    def test_reuse_gate_ignores_widgets_already_committed_at_task_start(self):
        task_base = self.start_lane_task()
        self.write(f"{CLIENT_LIB}/model.dart", "class ParticipantModel {}\n")
        self.commit("Make a widget-neutral task change")

        # Reproduce the false positive using the old comparison point.
        stale = self.run_reuse_gate(task_base, "main")
        self.assertEqual(stale.returncode, 1, stale.stdout + stale.stderr)
        self.entries(self.section(stale.stdout, "added"),
                     ("_FooSectionHeader", FOO_HEADER, 4))

        result = self.run_reuse_gate(task_base)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_no_widget_changes(result.stdout)

    def test_reuse_gate_reports_new_widgets_even_after_task_changes_are_committed(self):
        task_base = self.start_lane_task()
        self.write(FOO_AVATAR, "class FooAvatar extends StatefulWidget {}\n")
        self.commit("Add a widget as part of the task")

        result = self.run_reuse_gate(task_base)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        added = self.section(result.stdout, "added")
        self.entries(added, ("FooAvatar", FOO_AVATAR, 1))
        self.assertNotIn("_FooSectionHeader", added)

    def test_empty_diff_exits_zero(self):
        self.assert_no_widget_changes(self.report())

    def test_diff_without_dart_classes_exits_zero(self):
        self.write(FOO_HEADER, "// Feature header will be declared here.\n")
        self.commit("Add a Dart file containing only a comment")

        self.assert_no_widget_changes(self.report())


if __name__ == "__main__":
    unittest.main()
