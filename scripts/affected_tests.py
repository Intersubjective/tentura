#!/usr/bin/env python3
"""Tests a change can reach: transitive import-graph test selection.

A test file is selected when it imports a changed Dart file directly or
through any chain of `import` / `export` / `part` directives (conditional
imports included), across the workspace packages; every Dart file of a
package (lib/, test/, hook/, tool/, bin/, ...) is in the graph. Dart only
compiles what a test imports, so the graph finds every test that compiles a
changed Dart file. It cannot see a test that reads files at runtime, nor
non-Dart inputs (ARB, GraphQL documents, fixtures, web files, pubspec, test
config); these rules cover those:

  * source readers: every Dart file under test/architecture/ and every Dart
    file under test/ that reads the package's sources through dart:io (it
    calls `File(` / `Directory(` and has a string naming lib/, test/, hook/,
    bin/, tool/ or integration_test/), with what imports them, are selected
    when a Dart file of the package or a file under its lib/ changes under a
    path the reader names. Only package-relative strings name one: a string
    that starts with lib/, test/, hook/, bin/, tool/ or integration_test/,
    or with an interpolation of the package root (`${packageRoot}`,
    `$root/`, `${_clientRoot.path}/`: its expression says root or package)
    followed by one of them, cut at the next interpolation (`'lib/features'`
    -> `lib/features`). Another package's path or a temp dir's does not
    name one; a reader left with no such string takes every change;

  * an ARB file (l10n/*.arb) selects the files that name a key whose text or
    metadata changed (the generated L10n getter has the key's name), the
    test files that read ARB files at runtime (they name `.arb` or `l10n/app_`)
    and the classes that implement or extend L10n, and what imports them.
    An ARB file that is added, removed, not valid JSON or changes
    `@@locale` selects the whole package;
  * the GraphQL schema (lib/**/schema.graphql) selects the files that name
    it, plus the Ferry operation groups and hand-written files that use what
    changed in it, definition by definition (see _schema_changes and
    _schema_seeds for what Ferry generates and how each change is matched);
    the graph is then followed without passing through the two Ferry files
    that list every type (schema.schema.gql.dart, serializers.gql.dart). A
    change no definition owns (a `schema {}` or directive definition, text
    that does not parse, the file added or removed) counts as a change to
    every Ferry file generated in the package instead. Without generated
    files the whole package is selected, either way;
  * a GraphQL document (lib/**/x.graphql) counts as a change to the Ferry
    files generated from it (lib/**/_g/x.*.gql.dart). From those files the
    graph is followed without passing through `_g/serializers.gql.dart`: it
    imports every generated file and is imported by all of them, but it only
    registers serializers, so it does not carry one document's change to
    code that uses other documents. (A Dart change, such as a custom
    serializer, does go through it.) Without generated files the whole
    package is selected;
  * a test fixture (non-Dart file under test/) counts as a change to every
    Dart file under test/ that names it (its basename), when one does;
    otherwise the whole package;
  * a file under the package's assets/ that a lib/ Dart file of the package
    declares it reads (`// affected-tests-input: <path>`, a file or a
    directory under that assets/) counts as a change to the declaring files
    (their importers and the tests reading their source), to every Dart file
    of the package naming the declared entry or the asset by its last path
    component, and to every file naming the package's bin/ (it runs the
    program). It is all or nothing across the changed assets: the whole
    package is kept when an asset is not declared, when any asset
    declaration of the package is unusable (missing, not canonical, a link
    on it or in it, not under the package's assets/, outside lib/, or stale:
    the declaring file's code no longer names the entry's last component),
    when any `affected-tests-input` marker of the package does not parse
    (empty value, trailing text, not a whole-line comment), or when another
    file has a string naming assets/ as a path component without spelling
    the declared entry or a sibling in full (`assets`, `assets/`,
    `$root/assets/$dir`, `./` segments ignored), against every declaration
    involved: it may read the declared assets unnamed. Accepted limit: a
    path whose `assets` component is split across literals (`'as' 'sets'`,
    `'ass' + 'ets'`) is not seen. The narrowing only serves the Alloy bead
    gates (run_tests.sh *-affected); CI keeps its own package-level
    selection (scripts/ci_changes.py), so such a reader still runs in CI;
  * any other non-Dart file under the package's lib/, integration_test/,
    assets/, fonts/ or images/ selects the whole package;
  * any other non-Dart file of the package (web/, android/, README, ...)
    counts as a change to every Dart file of the package that names its
    basename outside a whole-line comment; a file under web/ that no Dart
    file names selects the whole package, any other selects nothing;
  * env/*.env, test/flutter_test_config.dart, dart_test.yaml, build.yaml,
    l10n.yaml or analysis_options.yaml of the package select the whole
    package;
  * pubspec.yaml of the package or of the workspace root selects the whole
    package unless only its `version:` line changed; pubspec.lock selects
    every package;
  * server: a migration (lib/data/database/migration/**) adds the pg-tagged
    tests that name, or reach code that names, a SQL object it creates,
    changes or writes (Drift spellings included), or a routine / view whose
    body in any migration uses one, plus the tests naming the migration.
    Its SQL is every triple-quoted string plus every one-line string that
    starts with a SQL keyword. Triggers are not followed back to their
    tables, so a migration that (re)defines a trigger function (RETURNS
    trigger), or a routine a trigger function calls (to a fixed point), adds
    every pg-tagged test, as does a statement it cannot attribute (a DO
    block, ...) or a migration list change alone. A migration list change also adds the tests
    importing the list itself (its order guard);
  * anything changed outside the package adds the package's tests tagged
    `repo-files` (they read other packages, docs, scripts; CI does the same,
    scripts/ci_changes.py);
  * a test file can list what it reads at runtime instead, one
    `// affected-tests-input: <path>` line per input (repo-relative; a
    trailing `/` names a directory). It is then no source reader and its
    `repo-files` tag is not used here: it is selected when a change reaches
    a listed Dart file through imports (as if it imported it), touches a
    listed path or a path under a listed directory, reaches the test itself,
    or selects the whole package. A listed directory also matches its own
    path. A marker line that does not parse (empty value, trailing text)
    makes the test selected by every change; a listed path that does not exist, is not spelled canonically
    (no `./`, `//`, `..`, absolute path or `/` after a file), or has a
    symbolic link on it or inside it voids the list (the guesses above
    apply, with a note on stderr), so a rename or a link cannot silently
    narrow the selection. The one exception: links inside a git-ignored
    `.venv/` or `node_modules/` tree of a listed directory, when every hop
    of the link stays inside that tree or outside the repository.

Usage (from anywhere):
  scripts/affected_tests.py <package-dir> [--base REV | --range-base SHA | --since TREE]
      Changed files = working tree + untracked vs REV (default HEAD), or vs a
      tree from --snapshot. --range-base adds the committed changes from
      SHA..HEAD to the default selection of changed files.
      Prints the selected `*_test.dart` paths relative
      to the package, one per line; the reason for a whole-package fallback
      goes to stderr.
  scripts/affected_tests.py --snapshot
      Prints a git tree of the working tree, untracked files included.
      run_tests.sh stores it after a green `*-affected` run; the next run on
      the same HEAD selects only what changed since (`--since`): the tests
      outside that selection were green on the snapshot and nothing they
      reach changed.
  scripts/affected_tests.py --replay [N] [--repo PATH]
      Runs the selector over the last N (default 300) non-merge commits with
      today's graph and prints, per package, the p25 / p50 / p75 / mean share
      of the package's test files selected over the commits that touch the
      package or a shared input (whole-package fallbacks counted as 100%),
      and how many commits fell back and why.
"""

from __future__ import annotations

import argparse
import collections
import difflib
import functools
import hashlib
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

REPO = Path(__file__).resolve().parent.parent

# Package name -> directory (relative to the repo root). `tentura_root` is the
# workspace root package; both apps import it.
PACKAGES = {
    "tentura_root": ".",
    "tentura": "packages/client",
    "tentura_server": "packages/server",
    "force_directed_graphview": "packages/force_directed_graphview",
    "image_cropper_for_web": "packages/image_cropper_for_web",
    "web_socket_client": "packages/web_socket_client",
    "ferry_generator": "packages/ferry_generator",
    "tentura_lints": "packages/tentura_lints",
}
SELECTABLE = ("packages/client", "packages/server")

DIRECTIVE = re.compile(r"""^\s*(?:import|export|part)\s+['"]([^'"]+)['"]""", re.M)
CONDITIONAL = re.compile(r"""\bif\s*\([^)]*\)\s*['"]([^'"]+)['"]""")
PG_TAG = re.compile(r"""['"]pg['"]""")
REPO_FILES_TAG = re.compile(r"""['"]repo-files['"]""")
IDENTIFIER = re.compile(r"[A-Za-z_$][A-Za-z0-9_$]*")
# What a test declares it reads (see the module docstring).
DECLARED_INPUT = re.compile(r"^[ \t]*//[ \t]*affected-tests-input:[ \t]*(\S+)[ \t]*$", re.M)
# Any line carrying the marker; one that DECLARED_INPUT does not parse whole
# (empty value, trailing text, not a whole-line comment) is malformed.
DECLARED_MARKER = re.compile(r"^.*affected-tests-input.*$", re.M)
# `assets` as a path component inside a string literal (start, `/`, `}` or
# `$name` before it; end or `/` after it).
# A string naming a Dart file under a bin/ directory (`bin/tentura.dart`,
# `../bin/tentura.dart`, `$root/bin/utils/x.dart`): it runs the program.
BIN_PATH = re.compile(r"(?:^|[/}])bin/[^'\"]+\.dart$")
# `bin/$entrypoint` names a program without a literal `.dart` suffix.
BIN_INTERP = re.compile(r"(?:^|[/}])bin/(?:\\)?\$\w+")
# p.join(root, 'bin', 'tentura.dart') or p.join('$root/bin', 'tentura.dart').
BIN_JOIN_DIR = re.compile(r"(?:^|[/}'\"])\$?[\w.{}]*/bin$")
# bash -c 'dart run bin/tentura.dart' and similar one-liners.
DART_RUN_BIN = re.compile(r"\bdart\s+run\s+\S*bin/\S+\.dart\b")
ASSETS_COMPONENT = re.compile(r"(?:^|[/}]|\$\w+/?)(assets(?:/|$))")
ARB_READER = re.compile(r"\.arb\b|l10n/app_")
L10N_SUBTYPE = re.compile(r"\b(?:implements|extends)\s+L10n\b")
SKIP_DIRS = {"node_modules"}
# Directories skipped at a package's top level only (hook/build/ is source).
SKIP_TOP_DIRS = {"build", "packages"}
# A source reader: a dart:io File / Directory and a string naming a source dir.
IO_CALL = re.compile(r"\b(?:File|Directory)\s*\(")
STRING = re.compile(r"""['"]([^'"\n]*)['"]""")
# A package-relative source path in a string: at its start, or after an
# interpolation of the package root (its expression says root or package).
SOURCE_DIR = re.compile(
    r"^(?:(?:\$\{(?P<expr>[^}]*)\}|\$(?P<name>\w+))/?)?"
    r"(?P<path>(?:lib|test|hook|bin|tool|integration_test)(?:/.*)?)$"
)
ROOT_EXPRESSION = re.compile(r"root|package", re.I)
SOURCE_PATH = re.compile(
    r"""['"](?!package:|dart:)(?:[^'"\n]*[/}])?"""
    r"""(?:lib|test|hook|bin|tool|integration_test)(?:/|['"])"""
)

WHOLE_PACKAGE_CONFIG = {
    "dart_test.yaml",
    "build.yaml",
    "l10n.yaml",
    "analysis_options.yaml",
    "test/flutter_test_config.dart",
}
MIGRATIONS = "lib/data/database/migration/"
MIGRATION_REGISTRY = MIGRATIONS + "_migrations.dart"
# Table definitions, the database class and the migrations: every repository
# imports them, so a migration is followed from the code that names its SQL
# objects instead.
DATABASE_DIR = "lib/data/database/"
GENERATED_L10N = "lib/ui/l10n/"
# The SQL of a migration: its Dart triple-quoted strings, plus one-line
# '...' / "..." strings that start with a SQL keyword (some migrations mix
# both styles; m0267, m0271, m0276).
SQL_STRING = re.compile(r"r?('''|\"\"\")(.*?)\1", re.S)
SQL_LINE_STRING = re.compile(r"""r?(['"])((?:(?!\1)[^\\\n]|\\.)*)\1""")
SQL_LEADING_KEYWORD = re.compile(
    r"^\s*(?:CREATE|ALTER|DROP|INSERT|UPDATE|DELETE|TRUNCATE|GRANT|REVOKE|"
    r"COMMENT|WITH|SELECT|DO|REFRESH|REINDEX|CLUSTER|LOCK|SET|RESET)\b",
    re.I,
)
_SQL_NAME = r'((?:"?\w+"?\.)?"?\w+"?)'
SQL_DEFINE = re.compile(
    r"\b(?:CREATE|ALTER|DROP)\s+(?:OR\s+REPLACE\s+)?(?:UNIQUE\s+)?(?:MATERIALIZED\s+)?"
    r"(?:TABLE|FUNCTION|PROCEDURE|VIEW|INDEX|TRIGGER|TYPE|SEQUENCE|POLICY|DOMAIN|AGGREGATE|RULE)\s+"
    r"(?:CONCURRENTLY\s+)?(?:IF\s+(?:NOT\s+)?EXISTS\s+)?(?:ONLY\s+)?" + _SQL_NAME,
    re.I,
)
SQL_ON = re.compile(r"\bON\s+(?:TABLE\s+)?(?:ONLY\s+)?" + _SQL_NAME, re.I)
SQL_DML = re.compile(
    r"\b(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM|TRUNCATE(?:\s+TABLE)?|REFERENCES)\s+(?:ONLY\s+)?"
    + _SQL_NAME,
    re.I,
)
# A statement that only defines a routine: its body is not a schema change.
SQL_ROUTINE = re.compile(r"^\s*CREATE\s+(?:OR\s+REPLACE\s+)?(?:FUNCTION|PROCEDURE)\b", re.I)
# Routines and views: what calls or reads them depends on what their body
# names. (Triggers are not followed: a trigger on a hub table such as beacon
# would select every pg test; CI's full server-pg run covers that path.)
SQL_TRIGGER_FUNCTION = re.compile(r"\bRETURNS\s+trigger\b", re.IGNORECASE)
SQL_DEPENDENT = re.compile(
    r"^\s*CREATE\s+(?:OR\s+REPLACE\s+)?(?:MATERIALIZED\s+)?(?:FUNCTION|PROCEDURE|VIEW)\b",
    re.I,
)
# Words the name patterns above can catch that name no object.
SQL_WORDS = {
    "conflict", "of", "only", "table", "each", "row", "statement", "column",
    "schema", "public", "set", "delete", "update", "insert", "truncate",
    "function", "procedure", "new", "old", "if", "exists", "not", "do",
    "nothing", "commit", "database", "constraint", "cascade", "restrict",
}
SERIALIZERS_HUB = "/_g/serializers.gql.dart"
SCHEMA_HUB = "/_g/schema.schema.gql.dart"
# Ferry's generated files and the two that list every type (with their
# built_value parts).
FERRY_FILE = re.compile(r"/_g/([^/.]+)\.[^/]*gql(?:\.g)?\.dart$")
FERRY_HUBS = ("/_g/serializers.gql", "/_g/schema.schema.gql")
NAME_NODE = re.compile(r"NameNode\(\s*value:\s*'([^']*)'")
# A type reference in an .ast file (a variable's type, a fragment's type
# condition); a bare NameNode there may be a field or argument name.
NAMED_TYPE = re.compile(
    r"NamedTypeNode\(\s*name:\s*(?:_i\d+\.)?NameNode\(\s*value:\s*'([^']*)'"
)

# SDL top-level definitions; `schema` and `directive` cannot be attributed.
SDL_DEFINITION = re.compile(
    r"^(extend[ \t]+)?(type|input|enum|scalar|interface|union|schema|directive)\b[ \t]*@?(\w*)",
    re.M,
)
SDL_MEMBER = re.compile(r"^\s*([A-Za-z_]\w*)")

# (path) -> the file's text before / after the change; None when absent.
Version = Callable[[str], "str | None"]


def _resolve(src: str, uri: str) -> str | None:
    if uri.startswith("dart:"):
        return None
    if uri.startswith("package:"):
        name, _, rest = uri[len("package:"):].partition("/")
        pkg = PACKAGES.get(name)
        return os.path.normpath(f"{pkg}/lib/{rest}") if pkg is not None else None
    if ":" in uri:
        return None
    return os.path.normpath(os.path.join(os.path.dirname(src), uri))


class Graph:
    """Reverse Dart import graph of the workspace (imported -> importers)."""

    def __init__(self, root: Path):
        self.root = root
        self.importers: dict[str, set[str]] = collections.defaultdict(set)
        self.files: set[str] = set()
        for pkg in PACKAGES.values():
            base = root / pkg
            test_dir = base / "test"
            for d, dirs, fs in os.walk(base):
                directory = Path(d)
                dirs[:] = [
                    x for x in dirs
                    if not x.startswith(".") and x not in SKIP_DIRS
                    and not (directory == base and x in SKIP_TOP_DIRS)
                    # Generated CI entry points aggregate the original tests.
                    and not (directory == test_dir and x == "_bundle")
                ]
                for f in fs:
                    if f.endswith(".dart"):
                        self.files.add(os.path.relpath(os.path.join(d, f), root))
        self._text_cache: dict[str, str] = {}
        self._identifier_cache: dict[str, frozenset[str]] = {}
        # Test -> the inputs it declares (valid lists only); test -> the
        # listed paths that do not exist (the list is then ignored).
        self.declared_inputs: dict[str, tuple[str, ...]] = {}
        self.invalid_declarations: dict[str, list[str]] = {}
        # Lib file -> the assets it declares it reads; package -> its unusable
        # asset declarations (any one keeps every asset change whole-package).
        self.asset_inputs: dict[str, list[str]] = {}
        self.invalid_asset_declarations: dict[str, list[str]] = {}
        # Tests with a marker that does not parse: always selected.
        self.malformed_tests: set[str] = set()
        for f in self.files:
            text = self.text(f)
            for uri in DIRECTIVE.findall(text) + CONDITIONAL.findall(text):
                target = _resolve(f, uri)
                if target:
                    self.importers[target].add(f)
            inputs, malformed = _declarations(text)
            if f.endswith("_test.dart") and malformed:
                # What it reads is unknown: it is selected by every change.
                self.malformed_tests.add(f)
            if f.endswith("_test.dart") and (inputs or malformed):
                entries, unusable = [], [f"{m!r} (malformed)" for m in malformed]
                for i in inputs:
                    entry, why = self._declared_entry(root, i)
                    if why:
                        unusable.append(i if why == "missing" else f"{i} ({why})")
                    else:
                        entries.append(entry)
                if unusable:
                    self.invalid_declarations[f] = unusable
                else:
                    self.declared_inputs[f] = tuple(entries)
            elif inputs or malformed:
                owner = _owner(f)
                bad = self.invalid_asset_declarations.setdefault(owner, [])
                bad += [f"{f}: {m!r} (malformed)" for m in malformed]
                if not f.startswith(f"{owner}/lib/") or owner == ".":
                    bad += [f"{f}: {i} (not in a package's lib/)" for i in inputs]
                    continue
                for i in inputs:
                    entry, why = self._declared_entry(root, i)
                    if not why and not entry.startswith(f"{owner}/assets/"):
                        why = "not under the package's assets/"
                    if not why and _leaf(entry) not in self.code(f):
                        # A stale declaration: the reader no longer spells the
                        # place it claims to read.
                        why = f"the file's code does not name {_leaf(entry)!r}"
                    if why:
                        bad.append(f"{f}: {i}" + ("" if why == "missing" else f" ({why})"))
                    else:
                        self.asset_inputs.setdefault(f, []).append(entry)
                if not bad:
                    del self.invalid_asset_declarations[owner]

    def asset_readers(self, pkg: str, paths: list[str]) -> set[str] | None:
        """Dart files of [pkg] a change to the assets [paths] counts as a
        change to, or None (the whole package). Narrowing needs every path
        declared by a lib file of [pkg] and nothing in [pkg] that could read
        the assets around the declaration (see _asset_blockers). The
        declaring files count, plus every Dart file of [pkg] naming a
        declared entry or a changed asset by its last path component, plus
        every file naming the package's bin/ (it runs the program, which
        reads the assets at runtime)."""
        if self.invalid_asset_declarations.get(pkg):
            return None
        declared: set[tuple[str, str]] = set()
        for path in paths:
            hits = {
                (f, entry) for f, entries in self.asset_inputs.items()
                if f.startswith(f"{pkg}/") for entry in entries
                if (path.startswith(entry) if entry.endswith("/") else path == entry)
            }
            if not hits:
                return None
            declared |= hits
        entries = {entry for _, entry in declared}
        declarers = {f for f, _ in declared}
        if self._asset_blockers(pkg, entries, declarers):
            return None
        names = {os.path.basename(p) for p in paths} | {_leaf(e) for e in entries}
        programs = {
            os.path.basename(f) for f in self.files if f.startswith(f"{pkg}/bin/")
        }
        out = set(declarers)
        for f in self.files:
            if not f.startswith(f"{pkg}/"):
                continue
            text = self.text(f)
            literals = [_normalise(lit) for lit in STRING.findall(self.code(f))]
            runs_program = _runs_package_program(literals, programs)
            if runs_program or any(n in text for n in names):
                out.add(f)
        return out

    def _asset_blockers(self, pkg: str, entries: set[str], declarers: set[str]) -> list[str]:
        """Files of [pkg] (other than [declarers]) with a string that names
        the package's assets/ as a path component without spelling one of
        [entries] or a sibling of it in full: `assets`, `assets/`,
        `$root/assets/$dir`, `assets/agent_` ... Such a file may read the
        declared assets without naming them, so it keeps the whole package."""
        rels = [e[len(pkg) + 1:].rstrip("/").split("/") for e in entries]
        out = []
        for f in self.files:
            if not f.startswith(f"{pkg}/") or f in declarers:
                continue
            for lit in STRING.findall(self.code(f)):
                for m in ASSETS_COMPONENT.finditer(lit):
                    tail = _normalise(lit[m.start(1):])
                    if all(_spells_or_leaves(tail, r) for r in rels):
                        continue
                    out.append(f"{f}: {lit!r}")
        return out

    @staticmethod
    def _declared_entry(root: Path, raw: str) -> tuple[str, str]:
        """(canonical entry, '') for a usable declared path -- a directory
        as `dir/` -- or ('', why not). Matching compares repo-relative
        strings, so only the canonical spelling of an existing path counts,
        and no link may sit on it or inside a listed directory: changes
        behind a link would not be matched (conservative: the list is void)."""
        path = raw[:-1] if raw.endswith("/") else raw
        if not path or path.startswith("/") or os.path.normpath(path) != path or path == ".":
            return "", "not a canonical repo-relative path"
        if _wildcard_component(path):
            return "", "wildcard path"
        target = root / path
        if not target.exists() and not target.is_symlink():
            return "", "missing"
        parts = Path(path).parts
        for n in range(1, len(parts) + 1):
            if (root.joinpath(*parts[:n])).is_symlink():
                return "", "symbolic link"
        if target.is_dir():
            links = [
                Path(d, x) for d, dirs, files in os.walk(target)
                for x in dirs + files if Path(d, x).is_symlink()
            ]
            if not Graph._harmless_links(root, links):
                return "", "directory holds a symbolic link"
            return path + "/", ""
        if raw.endswith("/"):
            return "", "not a directory"
        return path, ""

    # Git-ignored trees whose links a declared directory may hold.
    LINK_TREES = (".venv", "node_modules")

    @staticmethod
    def _harmless_links(root: Path, links: list[Path]) -> bool:
        """True when no change can hide behind [links] (found inside a listed
        directory). Each one must sit in a `.venv/` or `node_modules/` tree
        that git ignores (so it is never a changed path), and every hop of
        its chain, read literally and resolved, must stay inside that tree or
        outside the repository. Outside a git checkout nothing is ignored."""
        if not links:
            return True
        repo = os.path.realpath(root)

        def within(path: str, base: str) -> bool:
            return os.path.commonpath([base, path]) == base

        trees: dict[Path, str] = {}
        for link in links:
            parts = Path(os.path.relpath(link, root)).parts
            cut = next((n for n, p in enumerate(parts[:-1]) if p in Graph.LINK_TREES), None)
            if cut is None:
                return False
            trees[link] = os.path.join(*parts[: cut + 1])
        rels = sorted({os.path.relpath(x, root) for x in links} | set(trees.values()))
        result = subprocess.run(
            ["git", "check-ignore", "-z", "--stdin"],
            cwd=root, input="\0".join(rels) + "\0", capture_output=True, text=True,
        )
        if result.returncode not in (0, 1) or set(rels) - set(result.stdout.split("\0")):
            return False
        tracked = subprocess.run(
            ["git", "ls-files", "-z", "--", *rels], cwd=root, capture_output=True, text=True
        )
        if tracked.returncode != 0 or tracked.stdout:
            return False
        for link, tree_rel in trees.items():
            tree = os.path.join(repo, tree_rel)
            if os.path.realpath(tree) != tree:
                return False
            # Resolve the chain one component at a time, as the kernel does
            # (a `..` applies to the resolved directory, never lexically), and
            # check every path visited on the way, intermediate directory
            # links included.
            cur = os.path.join(repo, os.path.relpath(os.path.dirname(link), root))
            tree_parts = Path(tree).parts
            todo, seen = [link.name], 0
            while todo:
                part = todo.pop(0)
                if part == os.sep:
                    cur = os.sep
                    continue
                if part in ("", "."):
                    continue
                cur = os.path.dirname(cur) if part == ".." else os.path.join(cur, part)
                if within(cur, repo) and not within(cur, tree):
                    return False
                if os.path.islink(cur):
                    seen += 1
                    if seen > 40:
                        return False
                    destination = Path(os.readlink(cur)).parts
                    if destination[:len(tree_parts)] == tree_parts:
                        # This absolute prefix is already known to be canonical.
                        # Walk the suffix so a later hop cannot escape the tree.
                        cur = tree
                        todo[:0] = destination[len(tree_parts):]
                    else:
                        cur = os.path.dirname(cur)
                        todo[:0] = destination
        return True

    def declared_by(self, changed: list[str], compiled: set[str]) -> set[str]:
        """Tests that declare a changed path, a directory holding one, or a
        Dart file in [compiled] (what the change reaches through imports).
        A listed suite selected only as a source reader does not count: the
        declaring test runs it on staged copies, not on the files it reads."""
        def hit(path: str, entry: str) -> bool:
            if entry.endswith("/"):
                return path.startswith(entry) or path == entry[:-1]
            return path == entry
        return {
            t for t, inputs in self.declared_inputs.items()
            if any(i in compiled for i in inputs if i.endswith(".dart"))
            or any(hit(p, i) for p in changed for i in inputs)
        }

    def text(self, f: str) -> str:
        if f not in self._text_cache:
            self._text_cache[f] = (self.root / f).read_text(encoding="utf-8", errors="ignore")
        return self._text_cache[f]

    @functools.cache
    def code(self, f: str) -> str:
        """[f] without its whole-line comments."""
        return "\n".join(
            line for line in self.text(f).splitlines() if not line.lstrip().startswith("//")
        )

    @functools.cache
    def strings(self, f: str) -> frozenset[str]:
        """Contents of the one-line string literals of [f]."""
        return frozenset(STRING.findall(self.text(f)))

    def identifiers(self, f: str) -> frozenset[str]:
        if f not in self._identifier_cache:
            self._identifier_cache[f] = frozenset(IDENTIFIER.findall(self.text(f)))
        return self._identifier_cache[f]

    def tests(self, pkg: str) -> set[str]:
        prefix = f"{pkg}/test/"
        return {f for f in self.files if f.startswith(prefix) and f.endswith("_test.dart")}

    def tagged(self, pkg: str, tag: re.Pattern[str]) -> set[str]:
        return {t for t in self.tests(pkg) if tag.search(self.text(t))}

    @functools.cache
    def package_files(self, pkg: str) -> frozenset[str]:
        return frozenset(f for f in self.files if _owner(f) == pkg)

    @functools.cache
    def reader_prefixes(self, pkg: str) -> dict[str, tuple[str, ...]]:
        """Source readers of [pkg] -> the package-relative path prefixes they
        name; an empty tuple means every path."""
        out = {}
        for f in self.source_readers(pkg):
            prefixes = set()
            for line in self.text(f).splitlines():
                if DIRECTIVE.match(line):
                    continue
                for literal in STRING.findall(line):
                    m = SOURCE_DIR.match(literal)
                    if not m:
                        continue
                    root = m.group("expr") or m.group("name")
                    if root is not None and not ROOT_EXPRESSION.search(root):
                        continue  # a temp dir or another tree, not the package
                    # From the dir to the next interpolation.
                    prefixes.add(m.group("path").split("$", 1)[0].rstrip("/"))
            out[f] = tuple(sorted(prefixes))
        return out

    def readers_of(self, pkg: str, rels: set[str]) -> set[str]:
        """Source readers of [pkg] that name a prefix of one of [rels]."""
        return {
            f for f, prefixes in self.reader_prefixes(pkg).items()
            if not prefixes or any(r.startswith(x) for r in rels for x in prefixes)
        }

    @functools.cache
    def source_readers(self, pkg: str) -> frozenset[str]:
        """Dart files under [pkg]/test/ that read the package's sources at
        runtime (see the module docstring)."""
        out = set()
        for f in self.files:
            if not f.startswith(f"{pkg}/test/") or f in self.declared_inputs:
                continue
            if f.startswith(f"{pkg}/test/architecture/"):
                out.add(f)
                continue
            text = self.text(f)
            if IO_CALL.search(text) and any(
                SOURCE_PATH.search(line)
                for line in text.splitlines()
                if not DIRECTIVE.match(line)
            ):
                out.add(f)
        return frozenset(out)

    def reach(self, changed: set[str], skip: Callable[[str], bool] = lambda _: False) -> set[str]:
        """[changed] plus every file that imports one of them, transitively,
        never passing through a file for which [skip] is true."""
        seen, stack = set(changed), list(changed)
        while stack:
            for importer in self.importers.get(stack.pop(), ()):
                if importer not in seen and not skip(importer):
                    seen.add(importer)
                    stack.append(importer)
        return seen


@dataclass
class Selection:
    tests: set[str] = field(default_factory=set)
    # Why the whole package was selected; empty when the graph decided.
    fallbacks: list[str] = field(default_factory=list)
    # Why a narrower rule fell back to a wider set (stderr, not a fallback).
    notes: list[str] = field(default_factory=list)


def _declarations(text: str) -> tuple[list[str], list[str]]:
    """(declared values, malformed marker lines) of a Dart file."""
    values, malformed = [], []
    for line in DECLARED_MARKER.findall(text):
        m = DECLARED_INPUT.fullmatch(line)
        (values.append(m.group(1)) if m else malformed.append(line.strip()))
    return values, malformed


def _normalise(literal: str) -> str:
    """[literal] without `./` path segments (`./assets/./x` -> `assets/x`)."""
    parts = [p for p in literal.split("/") if p != "."]
    return "/".join(parts) if parts else literal


def _wildcard_component(path: str) -> bool:
    """Whether [path] names a glob (git ls-files `assets/**/*.md`, ...)."""
    return any("*" in part or "?" in part or "[" in part for part in path.split("/"))


def _runs_package_program(literals: list[str], programs: set[str]) -> bool:
    """Whether string literals of a file launch a Dart program under bin/."""
    if any(BIN_PATH.search(lit) for lit in literals):
        return True
    if any(BIN_INTERP.search(lit) for lit in literals):
        return True
    if any(DART_RUN_BIN.search(lit) for lit in literals):
        return True
    if any(BIN_JOIN_DIR.search(lit) for lit in literals) and not programs.isdisjoint(literals):
        return True
    return "bin" in literals and not programs.isdisjoint(literals)


def _leaf(entry: str) -> str:
    """The last path component of a declared entry (`agent_guide`)."""
    return os.path.basename(entry.rstrip("/"))


def _spells_or_leaves(tail: str, rel: list[str]) -> bool:
    """Whether the path [tail] (from `assets` on) spells the declared
    [rel] components in full, or leaves them at a literal component (a
    sibling asset). A shorter path, or an interpolation before the paths
    part, may reach the declared entry."""
    parts = tail.split("/")
    for n, want in enumerate(rel):
        if n >= len(parts) or parts[n] == "":
            return False
        got = parts[n]
        if "$" in got or "*" in got or "?" in got or "[" in got:
            return False
        if got != want:
            # Diverges at a literal component: a sibling, unless the
            # component is cut short of the declared one (`agent_`).
            return n == len(parts) - 1 and not want.startswith(got) or n < len(parts) - 1
    return True


def _owner(path: str) -> str:
    """The package directory [path] belongs to (deepest match), or `.`."""
    best = None
    for pkg in PACKAGES.values():
        if pkg != "." and path.startswith(pkg + "/"):
            best = pkg
    return best or "."


def _pubspec_only_version(before: str | None, after: str | None) -> bool:
    """Whether a pubspec change touches only its `version:` line."""
    if before is None or after is None:
        return False
    changed = [
        line[1:]
        for line in difflib.unified_diff(before.splitlines(), after.splitlines(), lineterm="")
        if line[:1] in "+-" and not line.startswith(("+++", "---"))
    ]
    return bool(changed) and all(
        line.strip() == "" or line.startswith("version:") for line in changed
    )


def _arb_changed_keys(before: str | None, after: str | None) -> set[str] | None:
    """L10n getter names whose ARB text or metadata changed; None when the
    change is not a key-level edit of an existing locale file."""
    try:
        old = json.loads(before) if before is not None else None
        new = json.loads(after) if after is not None else None
    except ValueError:
        return None
    if not isinstance(old, dict) or not isinstance(new, dict):
        return None
    if old.get("@@locale") != new.get("@@locale"):
        return None
    return {
        key.lstrip("@")
        for key in old.keys() | new.keys()
        if not key.startswith("@@") and old.get(key) != new.get(key)
    }


def _graphql_outputs(graph: Graph, path: str) -> set[str]:
    stem = os.path.basename(path)[: -len(".graphql")]
    prefix = os.path.join(os.path.dirname(path), "_g", stem + ".")
    return {f for f in graph.files if f.startswith(prefix) and f.endswith(".gql.dart")}


def _ferry_hub(f: str) -> bool:
    """The Ferry files that list every type (and their built_value parts):
    following them would select every GraphQL user for any one change."""
    return any(hub in f for hub in FERRY_HUBS)


def _sdl_strip(sdl: str) -> str:
    '''[sdl] without comments and descriptions. A description is a string
    (`"..."` or `"""..."""`) that starts its line; any other string (a
    default value, a directive argument) is kept as written.'''
    out: list[str] = []
    i, n, line_blank = 0, len(sdl), True
    while i < n:
        if sdl.startswith('"""', i):
            end = sdl.find('"""', i + 3)
            end = n if end < 0 else end + 3
        elif sdl[i] == '"':
            end = i + 1
            while end < n and sdl[end] not in '"\n':
                end += 2 if sdl[end] == "\\" else 1
            end = min(end + 1, n)
        elif sdl[i] == "#":
            end = sdl.find("\n", i)
            i = n if end < 0 else end
            continue
        else:
            out.append(sdl[i])
            if sdl[i] == "\n":
                line_blank = True
            elif not sdl[i].isspace():
                line_blank = False
            i += 1
            continue
        if not line_blank:
            out.append(sdl[i:end])
        i = end
    return "".join(out)


def _sdl_definitions(sdl: str) -> dict[tuple[str, str], str] | None:
    """(kind, name) -> text of every top-level definition (an `extend` form
    is its own kind); None when text outside a definition is left after
    removing comments and descriptions."""
    sdl = _sdl_strip(sdl)
    found = list(SDL_DEFINITION.finditer(sdl))
    if sdl[: found[0].start() if found else len(sdl)].strip():
        return None
    out: dict[tuple[str, str], str] = {}
    for i, m in enumerate(found):
        end = found[i + 1].start() if i + 1 < len(found) else len(sdl)
        key = (("extend " if m.group(1) else "") + m.group(2), m.group(3))
        out[key] = out.get(key, "") + sdl[m.start():end]
    return out


def _normal(text: str) -> str:
    return " ".join(text.split())


def _sdl_header(definition: str) -> str:
    """A definition up to its body: name, `implements`, directives."""
    return _normal(definition.split("{", 1)[0])


def _sdl_members(definition: str) -> dict[str, str] | None:
    """Field (or value) name -> normalised text of a definition's body, one
    member per line as the schema is written (arguments may span lines);
    None when a line cannot be assigned to one member."""
    open_at, close_at = definition.find("{"), definition.rfind("}")
    if open_at < 0 or close_at < open_at:
        return None
    members: dict[str, str] = {}
    current, depth = None, 0
    for line in definition[open_at + 1 : close_at].splitlines():
        if not line.strip():
            continue
        if depth == 0:
            m = SDL_MEMBER.match(line)
            if not m:
                return None
            # A repeated member (the schema has had one) shares the entry.
            current = m.group(1)
            members.setdefault(current, "")
        members[current] += " " + " ".join(line.split())
        depth += line.count("(") - line.count(")")
        if depth < 0:
            return None
    return members


@dataclass(frozen=True)
class SchemaChange:
    kind: str  # type / interface / input / enum / scalar / union (no `extend`)
    name: str
    # Changed members of an object type or interface; None: the whole type.
    fields: frozenset[str] | None = None


INPUT_KINDS = ("input", "enum", "scalar")


def _schema_changes(before: str | None, after: str | None) -> list[SchemaChange] | None:
    """What a schema.graphql change touches, definition by definition; None
    when some of it belongs to no named type (see the module docstring).

    An object type or interface changes by field, unless it is added,
    removed, or its header (`implements`, directives) changed: then it
    changes as a whole. A changed input, enum or scalar also changes every
    input whose fields use it, transitively: their generated classes nest
    its serializer."""
    if before is None or after is None:
        return None
    old, new = _sdl_definitions(before), _sdl_definitions(after)
    if old is None or new is None:
        return None
    changes: dict[tuple[str, str], SchemaChange] = {}
    for key in sorted(old.keys() | new.keys()):
        a, b = old.get(key), new.get(key)
        if a is not None and b is not None and _normal(a) == _normal(b):
            continue
        kind, name = key[0].removeprefix("extend "), key[1]
        if kind in ("schema", "directive") or not name:
            return None
        fields = None
        if kind in ("type", "interface") and a is not None and b is not None:
            ma, mb = _sdl_members(a), _sdl_members(b)
            if ma is not None and mb is not None and _sdl_header(a) == _sdl_header(b):
                fields = frozenset(f for f in ma.keys() | mb.keys() if ma.get(f) != mb.get(f))
        changes[(kind, name)] = SchemaChange(kind, name, fields)
    # Inputs that nest a changed input / enum / scalar, transitively.
    nesting: dict[str, set[str]] = collections.defaultdict(set)
    for defs in (old, new):
        for (kind, name), text in defs.items():
            if kind.removeprefix("extend ") == "input":
                for used in set(IDENTIFIER.findall(text.split("{", 1)[-1])):
                    nesting[used].add(name)
    stack = [c.name for c in changes.values() if c.kind in INPUT_KINDS]
    while stack:
        for outer in nesting.get(stack.pop(), ()):
            if ("input", outer) not in changes:
                changes[("input", outer)] = SchemaChange("input", outer)
                stack.append(outer)
    return list(changes.values())


def _type_overrides(graph: Graph, pkg: str) -> dict[str, str]:
    """GraphQL type -> Dart type of the Ferry `type_overrides` in the
    package's build.yaml (an overridden input or scalar has no `G` class:
    `input v2_Upload` is `TenturaV2Upload` in the .var files)."""
    try:
        text = (graph.root / pkg / "build.yaml").read_text(encoding="utf-8")
    except OSError:
        return {}
    out: dict[str, str] = {}
    block_indent = None
    current = None
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        if line.strip() == "type_overrides:":
            block_indent, current = indent, None
            continue
        if block_indent is None:
            continue
        if indent <= block_indent:
            block_indent = None
            continue
        key, _, value = line.strip().partition(":")
        if not value.strip():
            current = key.strip()
        elif current and key.strip() == "name":
            out[current] = value.strip().strip("'\"")
    return out


@dataclass(frozen=True)
class FerryGroup:
    """All Ferry files generated from one document (.ast / .data / .var /
    .req and their .g.dart parts)."""
    files: frozenset[str]
    strings: frozenset[str]
    identifiers: frozenset[str]
    # Types the .ast file references (NamedTypeNode).
    type_names: frozenset[str]


def _ferry_groups(graph: Graph, pkg: str) -> list[FerryGroup]:
    groups: dict[str, set[str]] = collections.defaultdict(set)
    for f in graph.package_files(pkg):
        m = FERRY_FILE.search(f)
        if m and not _ferry_hub(f):
            groups[f[: m.start()] + "/_g/" + m.group(1)].add(f)
    return [
        FerryGroup(
            frozenset(files),
            frozenset().union(*(graph.strings(f) for f in files)),
            # An .ast file is Dart syntax around the document: only its
            # NameNode values name anything (`name:` is an argument there).
            frozenset().union(*(
                NAME_NODE.findall(graph.text(f)) if ".ast.gql" in f else graph.identifiers(f)
                for f in files
            )),
            frozenset().union(*(
                NAMED_TYPE.findall(graph.text(f)) for f in files if ".ast.gql" in f
            )),
        )
        for files in groups.values()
    ]


def _schema_seeds(graph: Graph, pkg: str, changes: list[SchemaChange]) -> set[str]:
    """Dart files of [pkg] that use something [changes] touched, in the forms
    Ferry generates (checked against packages/client/lib/**/_g/):

      * input / enum / scalar N -> class `GN` (inputs also `GNBuilder`) in
        schema.schema.gql.dart, used as `_i4.GN` by the .var / .data files
        of an operation whose variables or results have that type; a
        variable's type is also `NamedTypeNode(name: NameNode(value: 'N'))`
        in its .ast file (a bare NameNode there is a field or argument name:
        `order_by:` is an argument, `order_by` an enum).
        With a build.yaml type_override there is no `GN`: the files use the
        override's Dart type (`TenturaV2Upload` for `v2_Upload`, `DateTime`
        for `timestamptz`, ...). An input or enum used only inline in a
        document (Hasura `where: {...}`, `order_by: {...}`) is in no
        generated file but the hubs: the .ast file is built from the
        document alone (it names fields and enum values, never the input
        type) and no .var file has a variable of that type. So no Dart test
        can observe such a change except the ones reading schema.graphql,
        which always run;
      * object type / interface T -> no class of its own: each selection on
        T is a data class named after the operation whose builder sets
        `G__typename = 'T'`; a selected field F is its getter, or an alias
        of it (`pending: invitation(...)` -> getter `pending`) while the
        .ast file keeps `NameNode(value: 'invitation')` but not 'T'. So an
        operation group matches when one of its files has the string 'T'
        and one of them names F; a whole-type change (added, removed,
        header changed) matches on 'T' alone. An added field is selected by
        no existing document: one that starts using it changes in the same
        commit and is followed by its own rule;
      * union U -> `'U'` (its data classes, fragment type conditions);
      * _g/schema.ast.gql.dart (the AST of the whole schema) changes with any
        definition, so it is always seeded (nothing imports it today).
    A matching group is seeded as a whole. Hand-written files match the same
    way on their own text (`'T'` with F in fixtures, `GN` / `GNBuilder`)."""
    overrides = _type_overrides(graph, pkg)

    def hit(
        strings: frozenset[str], ids: frozenset[str], type_names: frozenset[str] | None
    ) -> bool:
        for c in changes:
            if c.kind in INPUT_KINDS:
                if f"G{c.name}" in ids or f"G{c.name}Builder" in ids:
                    return True
                if type_names is not None and (
                    c.name in type_names or overrides.get(c.name) in ids
                ):
                    return True
            elif c.kind == "union" or c.fields is None:
                if c.name in strings:
                    return True
            elif c.name in strings and not c.fields.isdisjoint(ids):
                return True
        return False

    seeds = set()
    for group in _ferry_groups(graph, pkg):
        if hit(group.strings, group.identifiers, group.type_names):
            seeds |= group.files
    for f in graph.package_files(pkg):
        if "/_g/" not in f and hit(graph.strings(f), graph.identifiers(f), None):
            seeds.add(f)
    # The AST of the whole schema is regenerated by any change to it.
    seeds |= {f for f in graph.package_files(pkg) if f.endswith("/_g/schema.ast.gql.dart")}
    return seeds


def _generated_gql(graph: Graph, pkg: str) -> set[str]:
    return {
        f for f in graph.package_files(pkg)
        if f.startswith(f"{pkg}/lib/") and "/_g/" in f and f.endswith(".gql.dart")
    }


def _naming(graph: Graph, pkg: str, name: str) -> set[str]:
    """Dart files of [pkg] whose code names the basename [name] (a line that
    is only a `//` or `///` comment does not read anything)."""
    return {
        f for f in graph.package_files(pkg)
        if name in graph.text(f) and name in graph.code(f)
    }


def _sql_statements(text: str | None) -> list[str]:
    text = text or ""
    out = [m.group(2).strip() for m in SQL_STRING.finditer(text)]
    rest = SQL_STRING.sub(" ", text)
    out += [
        m.group(2).strip() for m in SQL_LINE_STRING.finditer(rest)
        if SQL_LEADING_KEYWORD.match(m.group(2))
    ]
    return [s for s in out if s]


def _sql_bare(name: str) -> str:
    return name.replace('"', "").split(".")[-1].lower()


def _sql_names(statement: str) -> set[str]:
    """The tables, routines, views, triggers, ... that [statement] creates,
    changes or writes. A routine definition names only the routine."""
    if SQL_ROUTINE.match(statement):
        found = SQL_DEFINE.findall(statement)[:1]
    else:
        found = (
            SQL_DEFINE.findall(statement)
            + SQL_ON.findall(statement)
            + SQL_DML.findall(statement)
        )
    return {_sql_bare(n) for n in found} - SQL_WORDS


def _sql_dependents(
    graph: Graph, pkg: str
) -> list[tuple[set[str], set[str], bool]]:
    """(defined objects, names its body uses, is a trigger function) for every
    function, procedure and view any migration of [pkg] defines."""
    out = []
    for f in sorted(graph.package_files(pkg)):
        if not f.startswith(f"{pkg}/{MIGRATIONS}"):
            continue
        for statement in _sql_statements(graph.text(f)):
            if not SQL_DEPENDENT.match(statement):
                continue
            defined = _sql_names(statement)
            body = {w.lower() for w in IDENTIFIER.findall(statement)} - defined
            if defined:
                out.append(
                    (defined, body, bool(SQL_TRIGGER_FUNCTION.search(statement)))
                )
    return out


def _dart_spellings(sql_name: str) -> set[str]:
    """How Dart code names a SQL object: as is (raw SQL), and Drift's table
    class / row class / accessor spellings."""
    parts = [p for p in sql_name.split("_") if p]
    if not parts:
        return set()
    pascal = "".join(p[:1].upper() + p[1:] for p in parts)
    camel = pascal[:1].lower() + pascal[1:]
    return {sql_name, pascal, camel, pascal + "s", camel + "s"}


def _migration_selection(
    graph: Graph,
    pkg: str,
    changed: list[str],
    before: Version,
    after: Version,
    sel: Selection,
) -> str:
    """Selects for changed migrations: the pg tests that name, or reach code
    that names, a SQL object the migrations create, change or write (or a
    routine / view whose body in any migration uses one, to a fixed point),
    plus the tests naming the migration. Returns why every pg test is needed
    instead, or ''."""
    names: set[str] = set()
    stems: set[str] = set()
    for path in changed:
        rel = path[len(pkg) + 1:]
        if rel == MIGRATION_REGISTRY:
            continue
        stems.add(os.path.basename(path).removesuffix(".dart"))
        old, new = _sql_statements(before(path)), _sql_statements(after(path))
        if not old and not new:
            return f"{rel} has no SQL string to read"
        for statement in set(old) ^ set(new):
            if SQL_TRIGGER_FUNCTION.search(statement):
                # Triggers aren't followed back to their tables, and no Dart
                # code names a trigger function: only every pg test is safe.
                first = statement.split("\n", 1)[0][:60]
                return f"{rel}: «{first}» is a trigger function"
            found = _sql_names(statement)
            if not found:
                first = statement.split("\n", 1)[0][:60]
                return f"{rel}: «{first}» names no table or routine"
            names |= found
    if not names:
        return "the migration list changed without a migration"
    dependents = _sql_dependents(graph, pkg)
    grew = True
    while grew:
        grew = False
        for defined, body, trigger in dependents:
            if not defined <= names and body & names:
                if trigger:
                    # A changed routine is called from a trigger function:
                    # triggers aren't followed back to their tables.
                    return (
                        f"trigger function {min(defined)} calls "
                        f"{', '.join(sorted(body & names))}"
                    )
                names |= defined
                grew = True
    spellings: set[str] = set()
    for n in names:
        spellings |= _dart_spellings(n)
    database = f"{pkg}/{DATABASE_DIR}"
    lib_seeds = {
        f for f in graph.package_files(pkg)
        if f.endswith(".dart") and f.startswith(f"{pkg}/lib/")
        and not f.startswith(database) and graph.identifiers(f) & spellings
    }
    # Only a test that runs against Postgres can see a schema change.
    pg = graph.tagged(pkg, PG_TAG)
    reached = graph.reach(lib_seeds) & pg
    for t in graph.tests(pkg):
        ids = graph.identifiers(t)
        if ids & stems or (t in pg and ids & spellings):
            reached.add(t)
    sel.tests |= reached
    return ""


def select(
    graph: Graph,
    pkg: str,
    changed: list[str],
    before: Version,
    after: Version,
) -> Selection:
    """Tests of [pkg] (paths relative to the repo) that [changed] can reach."""
    sel = Selection()
    all_tests = graph.tests(pkg)
    seeds: set[str] = set()
    gql_seeds: set[str] = set()
    arb_keys: set[str] = set()
    arb_changed = False
    outside = False
    sources_changed: set[str] = set()
    migrations_changed: list[str] = []
    schema_changed = False
    schema_seeds: set[str] = set()
    assets_changed: list[str] = []

    def whole(reason: str) -> None:
        sel.fallbacks.append(reason)

    for path in changed:
        owner = _owner(path)
        rel = path[len(pkg) + 1:] if owner == pkg else None
        name = os.path.basename(path)

        # Shared inputs of every package.
        if path == "pubspec.lock":
            whole("pubspec.lock")
            continue
        if path == "pubspec.yaml":
            if not _pubspec_only_version(before(path), after(path)):
                whole("root pubspec.yaml")
            continue

        if path.endswith(".dart"):
            if rel is None:
                seeds.add(path)
                outside = True
                continue
            sources_changed.add(rel)
            if pkg == "packages/server" and rel.startswith(MIGRATIONS):
                # Every pg test imports the migration list: the migration is
                # followed from the code that names its SQL objects (below).
                migrations_changed.append(path)
                if rel == MIGRATION_REGISTRY:
                    # Tests importing the list itself (its order guard) aren't
                    # pg tests and name no SQL object: add them directly.
                    sel.tests |= {
                        t for t in all_tests
                        if "_migrations.dart'" in graph.text(t)
                    }
                continue
            seeds.add(path)
            if rel == "test/flutter_test_config.dart":
                whole(rel)
            continue

        if rel is None:
            # A non-Dart file of another package or of the repo (docs,
            # scripts, ARB of the client for the server, ...).
            outside = True
            continue
        if rel.startswith("lib/"):
            sources_changed.add(rel)

        if rel == "pubspec.yaml":
            if not _pubspec_only_version(before(path), after(path)):
                whole("pubspec.yaml")
        elif rel in WHOLE_PACKAGE_CONFIG or rel.startswith("env/"):
            whole(rel)
        elif rel.startswith("l10n/") and rel.endswith(".arb"):
            keys = _arb_changed_keys(before(path), after(path))
            if keys is None:
                whole(f"{rel} (locale added, removed or not valid JSON)")
            else:
                arb_changed = True
                arb_keys |= keys
        elif rel.startswith("lib/") and name == "schema.graphql":
            seeds |= _naming(graph, pkg, name)
            changes = _schema_changes(before(path), after(path))
            if not _generated_gql(graph, pkg):
                whole(f"{rel} (GraphQL schema, no generated Ferry files)")
            elif changes is not None:
                schema_seeds |= _schema_seeds(graph, pkg, changes)
            else:
                schema_changed = True
        elif rel.startswith("lib/") and rel.endswith(".graphql"):
            seeds |= _naming(graph, pkg, name)
            outputs = _graphql_outputs(graph, path)
            if outputs:
                gql_seeds |= outputs
            else:
                whole(f"{rel} (no generated Ferry files)")
        elif rel.startswith("test/"):
            naming = {
                f for f in graph.files
                if f.startswith(f"{pkg}/test/") and name in graph.text(f)
            }
            if naming:
                seeds |= naming
            else:
                whole(f"{rel} (fixture named by no test file)")
        elif rel.startswith("assets/"):
            assets_changed.append(path)
        elif rel.startswith(("lib/", "integration_test/", "assets/", "fonts/", "images/")):
            whole(rel)
        else:
            # web/, android/, README, ...: what names the file reads it.
            naming = _naming(graph, pkg, name)
            seeds |= naming
            if not naming and rel.startswith("web/"):
                whole(f"{rel} (web file named by no Dart file)")

    if assets_changed:
        readers = graph.asset_readers(pkg, assets_changed)
        if readers is None:
            for path in assets_changed:
                whole(path[len(pkg) + 1:])
        else:
            # As if each reader had changed: its importers and the tests
            # reading its source.
            seeds |= readers
            sources_changed |= {
                f[len(pkg) + 1:] for f in readers if f.startswith(f"{pkg}/lib/")
            }
    if sel.fallbacks:
        sel.tests = set(all_tests)
        return sel
    if arb_changed:
        generated = f"{pkg}/{GENERATED_L10N}"
        for f in graph.files:
            if not f.startswith(f"{pkg}/") or f.startswith(generated):
                continue
            text = graph.text(f)
            if (
                (f.startswith(f"{pkg}/test/") and ARB_READER.search(text))
                or L10N_SUBTYPE.search(text)
                or not arb_keys.isdisjoint(graph.identifiers(f))
            ):
                seeds.add(f)
    if migrations_changed:
        why = _migration_selection(graph, pkg, migrations_changed, before, after, sel)
        if why:
            # The schema changed under every pg test, imported or not.
            sel.notes.append(f"every pg test: {why}")
            sel.tests |= graph.tagged(pkg, PG_TAG)
    if schema_changed:
        seeds |= _generated_gql(graph, pkg)
    # What the change reaches through imports, without the source readers
    # (declared inputs follow only this; see Graph.declared_by).
    compiled = graph.reach(seeds)
    compiled |= graph.reach(gql_seeds | schema_seeds, skip=_ferry_hub)
    reached = compiled
    if sources_changed:
        reached = compiled | graph.reach(graph.readers_of(pkg, sources_changed))
    sel.tests |= reached & all_tests
    if outside:
        sel.tests |= graph.tagged(pkg, REPO_FILES_TAG) - graph.declared_inputs.keys()
    sel.tests |= graph.declared_by(changed, compiled) & all_tests
    sel.tests |= graph.malformed_tests & all_tests
    for test, missing in sorted(graph.invalid_declarations.items()):
        if test in all_tests:
            sel.notes.append(
                f"{test}: affected-tests-input not usable ({', '.join(missing)}); its list is ignored"
            )
    return sel


def _git(
    *args: str, cwd: Path, check: bool = True, env: dict[str, str] | None = None
) -> str:
    result = subprocess.run(
        ["git", *args], cwd=cwd, capture_output=True, text=True, check=check, env=env
    )
    return result.stdout if result.returncode == 0 else ""


def _show(
    root: Path, rev: str, path: str, env: dict[str, str] | None = None
) -> str | None:
    """[path] at [rev], or None when it does not exist there."""
    result = subprocess.run(
        ["git", "show", f"{rev}:{path}"], cwd=root, capture_output=True, text=True, env=env
    )
    return result.stdout if result.returncode == 0 else None


def _working_tree_changes(root: Path, base: str) -> list[str]:
    tracked = _git("diff", "--name-only", "--no-renames", base, cwd=root).splitlines()
    untracked = _git("ls-files", "--others", "--exclude-standard", cwd=root).splitlines()
    return sorted({p for p in tracked + untracked if p})


def _snapshot_env(root: Path) -> dict[str, str] | None:
    object_path = _git(
        "rev-parse", "--path-format=absolute", "--git-path", "objects", cwd=root, check=False
    ).rstrip("\n")
    if not object_path:
        return None

    objects = Path(object_path)
    cache_home = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache").resolve()
    key = hashlib.sha256(os.fsencode(objects)).hexdigest()
    cached_objects = cache_home / "tentura" / "affected-objects" / key
    env = os.environ.copy()
    if os.access(objects, os.W_OK):
        # A previous invocation may have made its snapshot under a read-only mount.
        if not cached_objects.is_dir():
            return None
        alternate = cached_objects
    else:
        # Keep Git's immutable objects available to later --since invocations.
        cached_objects.mkdir(mode=0o700, parents=True, exist_ok=True)
        env["GIT_OBJECT_DIRECTORY"] = str(cached_objects)
        alternate = objects

    # Git accepts C-style quoting for alternate paths containing a path separator.
    quoted = str(alternate).replace("\\", "\\\\").replace('"', '\\"')
    alternates = [f'"{quoted}"']
    if inherited := env.get("GIT_ALTERNATE_OBJECT_DIRECTORIES"):
        alternates.append(inherited)
    env["GIT_ALTERNATE_OBJECT_DIRECTORIES"] = os.pathsep.join(alternates)
    return env


def _snapshot_tree(root: Path, env: dict[str, str] | None) -> str:
    """A git tree of the working tree as it is, untracked files included
    (ignored ones not), written through a copy of the index so the real
    index and the stash stay untouched. '' when git cannot make one."""
    index = Path(_git("rev-parse", "--git-path", "index", cwd=root, check=False).strip() or ".")
    if not index.is_absolute():
        index = root / index
    if not index.is_file():
        return ""
    # Keep index writes outside Git metadata, which may be mounted read-only.
    with tempfile.TemporaryDirectory(prefix="affected-snapshot-") as directory:
        tmp = Path(directory) / "index"
        index_env = {**(os.environ if env is None else env), "GIT_INDEX_FILE": str(tmp)}
        # Keep the index's mtime: Git re-reads an entry whose file changed in
        # the same second the index was written (racily clean) only when the
        # index looks as old as it is. A fresh mtime made such an edit vanish
        # from the snapshot when it kept the file's size. Bytes and mtime come
        # from one open, so a concurrent index rewrite cannot mix them.
        with open(index, "rb") as source:
            data = source.read()
            stat = os.fstat(source.fileno())
        tmp.write_bytes(data)
        os.utime(tmp, ns=(stat.st_atime_ns, stat.st_mtime_ns))
        added = subprocess.run(["git", "add", "-A"], cwd=root, env=index_env, capture_output=True)
        if added.returncode:
            return ""
        return _git("write-tree", cwd=root, check=False, env=index_env).strip()


def _tree_changes(
    root: Path, since: str, now: str, env: dict[str, str] | None
) -> list[str]:
    return sorted(_git(
        "diff", "--name-only", "--no-renames", since, now, cwd=root, env=env
    ).splitlines())


def _read(root: Path, path: str) -> str | None:
    try:
        return (root / path).read_text(encoding="utf-8")
    except OSError:
        return None


def _quantile(sorted_shares: list[float], p: float) -> float:
    return sorted_shares[int(p * (len(sorted_shares) - 1))]


def _replay(root: Path, n: int) -> None:
    graph = Graph(root)
    log = _git(
        "log", "--no-merges", "-n", str(n), "--name-only", "--format=@@%H", cwd=root
    )
    commits: list[tuple[str, list[str]]] = []
    for line in log.splitlines():
        if line.startswith("@@"):
            commits.append((line[2:], []))
        elif line.strip() and commits:
            commits[-1][1].append(line.strip())
    print(f"replay: {len(commits)} non-merge commits, today's graph")
    for pkg in SELECTABLE:
        total = len(graph.tests(pkg))
        shares: list[float] = []
        reasons: collections.Counter[str] = collections.Counter()
        fell_back = 0
        for sha, changed in commits:
            if not any(
                p.startswith(pkg + "/") or p in ("pubspec.yaml", "pubspec.lock")
                or p.startswith("lib/")
                for p in changed
            ):
                continue
            sel = select(
                graph, pkg, changed,
                lambda path, sha=sha: _show(root, f"{sha}^", path),
                lambda path, sha=sha: _show(root, sha, path),
            )
            shares.append(len(sel.tests) / total)
            if sel.fallbacks:
                fell_back += 1
                for reason in sel.fallbacks:
                    reasons[_reason_key(reason)] += 1
        if not shares:
            print(f"{pkg}: no commits touch it")
            continue
        shares.sort()
        print(
            f"{pkg}: {total} test files, {len(shares)} commits touching it — "
            f"selected p25 {_quantile(shares, .25):.0%} "
            f"p50 {_quantile(shares, .5):.0%} p75 {_quantile(shares, .75):.0%} "
            f"mean {statistics.mean(shares):.0%}; whole-package fallback in "
            f"{fell_back} commits"
            + (": " + ", ".join(f"{k} ×{v}" for k, v in reasons.most_common()) if reasons else "")
        )


def _reason_key(reason: str) -> str:
    """Groups fallback reasons for the replay summary."""
    base = reason.split(" (")[0]
    if base in WHOLE_PACKAGE_CONFIG or "pubspec" in base:
        return base
    if base.startswith("env/"):
        return "env/*.env"
    if base.startswith("l10n/"):
        return "ARB locale added / removed / invalid"
    if base.startswith("test/"):
        return "unnamed test fixture"
    if base.startswith("web/"):
        return "unnamed web/ file"
    if base.startswith(("lib/", "assets/", "integration_test/", "fonts/", "images/")):
        if base.endswith("schema.graphql"):
            return "GraphQL schema"
        return "non-Dart file under " + base.split("/")[0] + "/"
    return base


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("package", nargs="?", help="packages/client or packages/server")
    comparison = ap.add_mutually_exclusive_group()
    comparison.add_argument("--base", default="HEAD")
    comparison.add_argument("--range-base", metavar="SHA")
    comparison.add_argument("--since", metavar="TREE")
    ap.add_argument("--snapshot", action="store_true")
    ap.add_argument("--replay", nargs="?", type=int, const=300)
    ap.add_argument("--repo", default=str(REPO))
    args = ap.parse_args()
    root = Path(args.repo).resolve()
    if args.snapshot:
        print(_snapshot_tree(root, _snapshot_env(root)))
        return 0
    if args.replay is not None:
        _replay(root, args.replay)
        return 0
    pkg = (args.package or "").rstrip("/")
    if pkg not in SELECTABLE:
        ap.error(f"package must be one of {', '.join(SELECTABLE)}")
    base = args.since or args.range_base or args.base
    snapshot_env = _snapshot_env(root) if args.since else None
    changed = (
        _tree_changes(root, args.since, _snapshot_tree(root, snapshot_env), snapshot_env)
        if args.since
        else _working_tree_changes(root, args.base)
    )
    if args.range_base:
        committed = _tree_changes(root, args.range_base, "HEAD", None)
        changed = sorted(set(changed).union(committed))
    graph = Graph(root)
    sel = select(
        graph, pkg, changed,
        lambda path: _show(root, base, path, snapshot_env),
        lambda path: _read(root, path),
    )
    for reason in sel.fallbacks:
        print(f"affected_tests: whole {pkg}: {reason} changed", file=sys.stderr)
    for note in sel.notes:
        print(f"affected_tests: {pkg}: {note}", file=sys.stderr)
    for t in sorted(sel.tests):
        print(t[len(pkg) + 1:])
    return 0


if __name__ == "__main__":
    sys.exit(main())
