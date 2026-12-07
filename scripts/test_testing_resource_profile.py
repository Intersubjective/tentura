"""Verify the documented evidence for running two test lanes together."""

from pathlib import Path
import re
import unittest


DOC = Path(__file__).resolve().parent.parent / "docs/testing-resource-profile.md"
SHARED_LANE = r"shared[- ]instance|postgres.{0,8}meritrank"
CPU_LANE = r"\bCPU\b"
REQUIRED_AUDIT = {
    "/tmp": r"(?:system )?/tmp(?: contents)?",
    "TMPDIR": r"(?:per-lane )?tmpdir(?: contents)?",
    "dart_test kernels": r"dart(?:_test)? kernels|dart_test\.kernel\.\*",
    "Flutter tool files": r"flutter tool (?:files|directories)|flutter_tools\.\*",
    "test temp files": r"test temp(?:orary)? (?:files|directories)",
    "tentura-test-cleanup state": r"(?:tentura-test-cleanup|test cleanup) state(?: directory)?",
    "leftover sweep": r"(?:leftover|tmpfs|kernel) sweep",
    "orphan kill": r"orphan(?:ed)? process(?:es)? (?:kill|cleanup|reaping)|orphan kill",
    "fixed TCP ports": r"(?:fixed|shared) tcp ports",
    "Unix sockets": r"(?:fixed |shared )?unix sockets",
    "test server endpoints": r"(?:tentura |test )?server",
    "Hasura endpoints": r"hasura",
    "MeritRank endpoints": r"meritrank",
    "MinIO endpoints": r"minio",
    "Chrome/WebDriver endpoints": r"chrome(?:\s*/\s*webdriver)?|webdriver",
    "postgres-test container": r"postgres-test container",
    "disposable database names": r"disposable (?:pg )?(?:database|db) (?:names|naming|name collisions)",
    "database connection limits": r"(?:postgres|database|pg) connection limits",
    "database lock limits": r"(?:postgres|database|pg) lock limits",
    "migration advisory lock": r"(?:postgres |pg )?migration advisory lock",
    "MeritRank container": r"(?:shared )?meritrank container",
    ".dart_tool": r"\.dart_tool(?: cache)?",
    "build_runner output": r"build_runner outputs?",
    "pub cache locks": r"pub(?: package)? cache locks",
    "Flutter lockfile": r"flutter (?:sdk )?lock(?:file| file)",
    "generated l10n": r"generated l10n(?: (?:files|output))?|l10n generation",
    "generated Freezed output": r"generated freezed(?: (?:files|output))?|freezed generation",
    "git working-tree files": r"git working[- ]tree files(?: rewritten by tests)?",
    "XDG_RUNTIME_DIR capacity": r"(?:ram-backed )?xdg_runtime_dir (?:space|capacity)",
}
ENDPOINT = r"(?:endpoints|(?:fixed )?(?:TCP )?ports(?: and (?:Unix )?sockets)?|(?:Unix )?sockets)"


def audit_rows(markdown):
    """Yield resource, owner/isolation and evidence from audit table rows."""
    columns = None
    for line in markdown.splitlines():
        if not line.strip().startswith("|"):
            columns = None
            continue
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if columns is None:
            indices = [
                next((i for i, cell in enumerate(cells) if re.search(label, cell, re.I)), None)
                for label in (r"\bresources?\b", r"owner|isolation|lane", r"test|evidence|reason|verification")
            ]
            if None not in indices and len(set(indices)) == len(indices):
                columns = indices
            continue
        if len(cells) <= max(columns) or all(re.fullmatch(r"[:\s-]+", cell) for cell in cells):
            continue
        yield tuple(cells[index] for index in columns)


def documented_times(markdown):
    elapsed = re.compile(
        r"\b\d+(?:\.\d+)?\s*(?:milliseconds?|ms|seconds?|secs?|s|minutes?|mins?|m)\b",
        re.I,
    )
    modes = ("serial", "combined")
    timings = set()
    labels = {}
    for line in markdown.splitlines():
        if not line.strip().startswith("|"):
            labels.clear()
        else:
            cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
            if not labels:
                labels = {
                    mode: index for index, cell in enumerate(cells) for mode in modes
                    if re.search(rf"\b{mode}\b", cell, re.I)
                }
                continue
            for mode, index in labels.items():
                if index < len(cells) and elapsed.search(cells[index]):
                    timings.add(mode)
        if elapsed.search(line):
            timings.update(mode for mode in modes if re.search(rf"\b{mode}\b", line, re.I))
    return timings


class TestingResourceProfileTest(unittest.TestCase):
    def audit_gaps(self, markdown):
        rows = list(audit_rows(markdown))
        problems = []
        used = set()
        for resource, pattern in REQUIRED_AUDIT.items():
            if resource.endswith(" endpoints"):
                pattern = rf"(?:{pattern}) {ENDPOINT}"
            candidates = [
                (index, owner, evidence) for index, (cell, owner, evidence) in enumerate(rows)
                if re.fullmatch(
                    pattern, cell.replace("`", "").removeprefix("**").removesuffix("**").strip(), re.I,
                )
            ]
            if len(candidates) != 1:
                problems.append(f"{resource} needs one explicit row (found {len(candidates)})")
                continue
            index, owner, evidence = candidates[0]
            if index in used:
                problems.append(f"{resource} needs its own row")
            used.add(index)
            if not self.has_detail(owner) or not self.has_detail(evidence):
                problems.append(f"{resource} needs a non-placeholder owner or isolation and evidence")
        return problems

    def test_interference_audit_assigns_and_justifies_every_shared_resource(self):
        header = "| Resource | Owner / isolation | Test or reason |\n|---|---|---|\n"
        rationale = "CPU lane uses a separate root | The other lane never opens this root"
        rows = [f"| {label} | {rationale} |" for label in REQUIRED_AUDIT]
        self.assertEqual(self.audit_gaps(header + "\n".join(rows)), [])
        collapsed = header + f"| Server, Hasura and MeritRank TCP endpoints | {rationale} |"
        for label in ("test server endpoints", "Hasura endpoints", "MeritRank endpoints"):
            self.assertIn(f"{label} needs one explicit row (found 0)", self.audit_gaps(collapsed))
        incomplete = header + "\n".join(rows + ["| `TMPDIR` | TBD | Test pending |"])
        self.assertIn("TMPDIR needs one explicit row (found 2)", self.audit_gaps(incomplete))
        placeholder = header + "| TMPDIR | TBD | Test pending |"
        self.assertIn("TMPDIR needs a non-placeholder owner or isolation and evidence",
                      self.audit_gaps(placeholder))
        gaps = self.audit_gaps(DOC.read_text())
        self.assertFalse(gaps, f"Audit problems in {DOC.name}: {', '.join(gaps)}")

    @staticmethod
    def has_detail(cell):
        clean = cell.strip(" `*_.")
        return bool(re.search(r"[a-z0-9]", clean, re.I)) and not re.fullmatch(
            r"(?:(?:test|reason|evidence|owner|isolation)\s+)?"
            r"(?:n/?a|none|unknown|pending|todo|tbd|test|reason|isolated)", clean, re.I,
        )

    def test_resource_policy_names_both_locks_and_measures_serial_and_combined_wall_time(self):
        markdown = DOC.read_text()
        lines = markdown.splitlines()
        gaps = []
        lock_paths = []
        for lane, profiles in (
            (SHARED_LANE, ("server-pg", "server-mr", "multi-connection", "perf", "load", "rss-isolated")),
            (CPU_LANE, ("client-all", "client-files", "server-unit")),
        ):
            matching_lines = [line for line in lines if re.search(lane, line, re.I)]
            paths = {
                path for line in matching_lines
                for path in re.findall(r"[\w.~/${}-]+/[\w./-]+\.lock\b", line)
            }
            if not paths:
                gaps.append(f"lock path for {lane}")
            lock_paths.extend(paths)
            for profile in profiles:
                if not any(re.search(rf"(?<![\w-]){re.escape(profile)}(?![\w-])", line)
                           for line in matching_lines):
                    gaps.append(f"{profile} lane assignment")
        if len(set(lock_paths)) < 2:
            gaps.append("two distinct lock paths")
        if not re.search(r"allow[- ]matrix|overlap permissions", markdown, re.I):
            gaps.append("overlap allow-matrix")
        if not re.search(r"(?:server-mr|pg-serial)[^\n]*client-all|client-all[^\n]*(?:server-mr|pg-serial)", markdown):
            gaps.append("allowed Postgres/MeritRank and client pair")
        if not re.search(r"\bdefault\b[^\n]*\b(?:serial|sequential|no overlap)\b|\bunlisted\b[^\n]*\b(?:serial|sequential)\b", markdown, re.I):
            gaps.append("serial default for unlisted pairs")
        durations = documented_times(markdown)
        for mode in ("serial", "combined"):
            if mode not in durations:
                gaps.append(f"measured {mode} wall time")
        self.assertEqual(gaps, [], f"Missing from {DOC.name}")


if __name__ == "__main__":
    unittest.main()
