"""Exercise repository tag discovery through its command-line interface."""

from pathlib import Path
import re
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/check_repo_files_tags.py"
FIRST_SEEN = (
    "packages/server/test/data/repository/"
    "constellation_field_first_seen_owner_scope_pg_test.dart"
)


def run_cli(script, cwd, *args):
    return subprocess.run(
        [sys.executable, str(script), *args],
        cwd=cwd, capture_output=True, text=True, timeout=15,
    )


def test_tag_listing_and_external_reader_validation_work_from_another_directory(tmp_path):
    fixture = tmp_path / "fixture"
    fixture_script = fixture / "scripts" / SCRIPT.name
    fixture_script.parent.mkdir(parents=True)
    shutil.copyfile(SCRIPT, fixture_script)
    reader = "packages/client/test/external_reader_test.dart"
    reader_file = fixture / reader
    reader_file.parent.mkdir(parents=True)
    reads_docs = "final docPath = 'docs/README.md';\n"
    (fixture / "docs").mkdir()
    (fixture / "docs/README.md").write_text("Fixture documentation\n", encoding="utf-8")
    reader_file.write_text(reads_docs, encoding="utf-8")
    (reader_file.parent / "local_test.dart").write_text(
        "final dataPath = 'test/fixtures/example.txt';\n", encoding="utf-8",
    )

    listed = run_cli(fixture_script, tmp_path, "--list")
    assert listed.returncode == 0, listed.stderr
    assert listed.stdout.splitlines() == [reader]

    untagged = run_cli(fixture_script, tmp_path)
    assert untagged.returncode != 0
    assert reader in untagged.stderr
    assert "repo-files" in untagged.stderr

    reader_file.write_text("@Tags(['repo-files'])\nlibrary;\n" + reads_docs, encoding="utf-8")
    tagged = run_cli(fixture_script, tmp_path)
    assert tagged.returncode == 0, tagged.stderr

    for tag in ("mr", "pg"):
        result = run_cli(SCRIPT, tmp_path, "--list-tag", tag)
        assert result.returncode == 0, result.stderr
        paths = result.stdout.splitlines()
        assert FIRST_SEEN in paths
        assert len(paths) == len(set(paths)), paths

        expected = set()
        for package in ("server", "client"):
            for suite in (ROOT / "packages" / package / "test").rglob("*_test.dart"):
                annotation = re.search(
                    r"(?m)^\s*@Tags\s*\(\s*(?:<String>\s*)?\[([^\]]*)\]",
                    suite.read_text(encoding="utf-8"),
                )
                if annotation and tag in re.findall(r"['\"]([^'\"]+)['\"]", annotation[1]):
                    expected.add(suite.relative_to(ROOT).as_posix())
        assert set(paths) == expected

    conflicting = run_cli(SCRIPT, tmp_path, "--list", "--list-tag", "mr")
    assert conflicting.returncode != 0
    assert "usage:" in conflicting.stderr.lower()

    unknown = run_cli(SCRIPT, tmp_path, "--list-tag", "no-such-tag")
    assert unknown.returncode == 0, unknown.stderr
    assert unknown.stdout == ""
