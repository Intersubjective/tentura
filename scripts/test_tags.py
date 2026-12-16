#!/usr/bin/env python3
"""Declaration-aware test tag reader and exclusion rewriter.

The one parser scripts/run_tests.sh, scripts/run_with_test_cleanup.sh and the
CI audit use to decide which Dart test files carry a tag. It reads code, not
text: comments are blanked first (so `@Tags(['pg']) // not timing` is a `pg`
suite), string literals are kept, `@Tags(<String>[...])` / `const [...]` and
several file-level annotations in any order or indentation are understood,
and `part` files are read with their library.

Usage (paths relative to the package directory, or absolute):
  test_tags.py library  TAG PACKAGE_DIR [FILE...]   files whose library-level
                                                    @Tags carry TAG
  test_tags.py declares TAG PACKAGE_DIR [FILE...]   files that declare TAG at
                                                    library, group or test level
  test_tags.py browser  PACKAGE_DIR [FILE...]       files whose file-level
                                                    @TestOn names only browsers
  test_tags.py selector PART...                     one boolean selector that
                                                    ORs the parts (commas split)
  test_tags.py exclude  TAG -- COMMAND...           COMMAND (`dart test` /
                                                    `flutter test`) with every
                                                    exclusion merged into one
                                                    selector that also excludes
                                                    TAG; NUL-separated output
Without FILE arguments the file list is read from stdin, one per line. Files
are printed as given, in input order.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

_STRING = re.compile(
    r"""r?(?:'''[\s\S]*?'''|\"\"\"[\s\S]*?\"\"\"|'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*")"""
)


def strip_comments(source: str) -> str:
    """Blank `//` and (nested) `/* */` comments; keep strings and offsets."""
    out: list[str] = []
    i, n = 0, len(source)
    while i < n:
        # `r` starts a raw string only when it is not part of an identifier.
        raw = (source[i] == "r" and source[i + 1:i + 2] in ("'", '"')
               and not (i and (source[i - 1].isalnum() or source[i - 1] in "_$")))
        if source[i] in "'\"" or raw:
            string = _STRING.match(source, i)
            if string:
                out.append(string.group(0))
                i = string.end()
                continue
        if source.startswith("//", i):
            end = source.find("\n", i)
            end = n if end == -1 else end
            out.append(" " * (end - i))
            i = end
            continue
        if source.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if source.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif source.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            out.append(re.sub(r"[^\n]", " ", source[i:j]))
            i = j
            continue
        out.append(source[i])
        i += 1
    return "".join(out)


def _balanced(text: str, start: int, open_: str, close: str) -> int:
    """Index just past the bracket that closes text[start] (an `open_`)."""
    depth, i = 0, start
    while i < len(text):
        string = _STRING.match(text, i) if text[i] in "'\"" else None
        if string:
            i = string.end()
            continue
        if text[i] == open_:
            depth += 1
        elif text[i] == close:
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return len(text)


def _literals(text: str) -> set[str]:
    return {
        m.group(0).lstrip("r")[1:-1] if not m.group(0).lstrip("r").startswith(("'''", '"""'))
        else m.group(0).lstrip("r")[3:-3]
        for m in _STRING.finditer(text)
    }


_ANNOTATION = re.compile(r"\s*@\s*([A-Za-z_][\w.]*)\s*")


def library_annotation(code: str, name: str) -> set[str]:
    """String literals of the file-level `@<name>(...)` annotations (the
    annotations before the first directive, in any order)."""
    literals: set[str] = set()
    i = 0
    while True:
        m = _ANNOTATION.match(code, i)
        if not m:
            return literals
        i = m.end()
        if i < len(code) and code[i] == "(":
            end = _balanced(code, i, "(", ")")
            if m.group(1).split(".")[-1] == name:
                literals |= _literals(code[i:end])
            i = end


def library_tags(code: str) -> set[str]:
    """Tags of the file-level `@Tags(...)`."""
    return library_annotation(code, "Tags")


def evaluate(selector: str, names: set[str]) -> bool:
    """A package:test boolean selector (||, &&, !, parentheses) over [names]."""
    tokens = re.findall(r"\|\||&&|[()!]|[\w-]+", selector)
    position = 0

    def take() -> str:
        nonlocal position
        position += 1
        return tokens[position - 1] if position <= len(tokens) else ""

    def peek() -> str:
        return tokens[position] if position < len(tokens) else ""

    def alternative() -> bool:
        value = conjunction()
        while peek() == "||":
            take()
            value = conjunction() or value
        return value

    def conjunction() -> bool:
        value = unary()
        while peek() == "&&":
            take()
            value = unary() and value
        return value

    def unary() -> bool:
        token = take()
        if token == "!":
            return not unary()
        if token == "(":
            value = alternative()
            take()
            return value
        return token in names

    return alternative() if tokens else True


_VM = {"vm", "linux", "posix", "dart-vm"}
_CHROME = {"chrome", "browser", "js", "blink"}


def browser_only(code: str) -> bool:
    """A file-level `@TestOn` that selects Chrome and not the VM."""
    platforms = library_annotation(code, "TestOn")
    if not platforms:
        return False
    selector = " && ".join(f"({p})" for p in platforms)
    return evaluate(selector, _CHROME) and not evaluate(selector, _VM)


_NAMED_TAGS = re.compile(r"\btags\s*:\s*")
_TYPED_LIST = re.compile(r"(?:const\s+)?(?:<[^>]*>\s*)?\[")


def mask_strings(code: str) -> str:
    """[code] with every string literal's contents blanked (same offsets), so
    text inside a string is never read as code."""
    out, i = [], 0
    while True:
        j = min((k for k in (code.find("'", i), code.find('"', i)) if k != -1), default=-1)
        if j == -1:
            out.append(code[i:])
            return "".join(out)
        string = _STRING.match(code, j)
        end = string.end() if string else j + 1
        out.append(code[i:j])
        out.append(code[j] + "_" * max(0, end - j - 2) + code[end - 1] if end - j >= 2 else code[j])
        i = end


def argument_tags(code: str) -> set[str]:
    """Tags of every `tags:` argument (a list literal or a single string)."""
    tags: set[str] = set()
    for m in _NAMED_TAGS.finditer(mask_strings(code)):
        i = m.end()
        lst = _TYPED_LIST.match(code, i)
        if lst:
            start = lst.end() - 1
            tags |= _literals(code[start:_balanced(code, start, "[", "]")])
            continue
        string = _STRING.match(code, i)
        if string:
            tags |= _literals(string.group(0))
    return tags


_PART = re.compile(r"""\bpart\s+(r?'[^']*'|r?"[^"]*")\s*;""")


def _code(path: Path, head: bool = False) -> str:
    """Comment-free source; with [head], only the part that can still hold
    file-level annotations (they precede every directive)."""
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""
    if head:
        directive = re.search(r"(?m)^\s*(?:library|import|export|part)\b", text)
        # A directive inside a leading comment only cuts the scan short by
        # the comment's length; keep a margin for that.
        text = text[: (directive.end() if directive else len(text)) + 4096]
    return strip_comments(text)


def declared_tags(path: Path) -> set[str]:
    code = _code(path)
    tags = library_tags(code) | argument_tags(code)
    for m in _PART.finditer(code):
        part = path.parent / m.group(1).lstrip("r")[1:-1]
        tags |= argument_tags(_code(part))
    return tags


def selector(parts: list[str]) -> str:
    """One selector excluding any of [parts]; a comma separates alternatives
    as it does in `--exclude-tags a,b`. Duplicates are dropped."""
    alternatives: list[str] = []
    for part in parts:
        for piece in part.split(","):
            piece = piece.strip()
            if not piece:
                continue
            if not re.fullmatch(r"[\w-]+", piece):
                piece = f"({piece})"
            if piece not in alternatives:
                alternatives.append(piece)
    return " || ".join(alternatives)


_EXCLUDE_LONG = ("--exclude-tags", "--exclude-tag")


def _top_level_alternatives(expression: str) -> list[str]:
    parts, depth, current = [], 0, ""
    i = 0
    while i < len(expression):
        c = expression[i]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        if depth == 0 and expression.startswith("||", i):
            parts.append(current.strip())
            current, i = "", i + 2
            continue
        current += c
        i += 1
    parts.append(current.strip())
    return parts


# Global dart/flutter options that take a separate value (before the command).
_GLOBAL_VALUE_FLAGS = ("-d", "--device-id", "--local-engine", "--local-engine-host",
                       "--local-engine-src-path", "--local-web-sdk")
_ENV_VALUE_FLAGS = ("-u", "--unset", "-C", "--chdir")
# `dart run` / `pub run` options that take a separate value (before the
# executable); every other option there (`--enable-asserts`, `-DX=1`,
# `--enable-vm-service=0`, `--observe`, ...) is a single word.
_RUN_VALUE_FLAGS = ("-D", "--define", "--packages", "--verbosity")


def _runner_head(command: list[str]) -> int:
    """Length of the head of [command] that starts a test runner, 0 when it
    runs something else.

    Best effort, for the common and accidental spellings: dart/flutter by
    basename (any path), global options before the command
    (`flutter --no-version-check test`), `test`, `run test`, `run test:test`,
    `pub run test`, VM options after `run` (`dart run --enable-asserts
    test`), all optionally after `env` with its options and
    assignments (`env PATH=... dart test`). A deliberately crafted command
    line (`env -S`, an alias, a copied binary) is out of scope."""
    i = 0
    if command and Path(command[0]).name == "env":
        i = 1
        while i < len(command):
            arg = command[i]
            if arg == "--":
                i += 1
                break
            if arg in _ENV_VALUE_FLAGS:
                i += 2
            elif arg.startswith("-") or ("=" in arg and not arg.startswith("=")):
                i += 1
            else:
                break
    if i >= len(command) or Path(command[i]).name not in ("dart", "flutter"):
        return 0
    i += 1
    while i < len(command) and command[i].startswith("-"):
        i += 2 if command[i] in _GLOBAL_VALUE_FLAGS else 1
    if command[i:i + 1] == ["test"]:
        return i + 1
    for prefix in (["run"], ["pub", "run"]):
        if command[i:i + len(prefix)] == prefix:
            i += len(prefix)
            while i < len(command) and command[i].startswith("-"):
                i += 2 if command[i] in _RUN_VALUE_FLAGS else 1
            return i + 1 if command[i:i + 1] in (["test"], ["test:test"]) else 0
    return 0


def exclude(tag: str, command: list[str]) -> list[str]:
    """[command] with one `--exclude-tags` that also excludes [tag].

    Only test-runner commands change (see [_runner_head]). Flutter keeps
    only the last `--exclude-tags`, so every exclusion is merged into one
    selector placed right after the head. A command whose single exclusion
    already ORs [tag] at the top level is returned unchanged. Raises
    ValueError when the command selects [tag] (`--tags`, `--tag`, `-t`, with
    a separate, `=` or attached value)."""
    head = _runner_head(command)
    if not head:
        return command
    exclusions: list[str] = []
    rest: list[str] = []
    args = command[head:]
    i = 0
    while i < len(args):
        arg = args[i]
        if arg == "--":
            rest.extend(args[i:])
            break
        selection = None
        if arg in ("-t", "--tags", "--tag") and i + 1 < len(args):
            selection = args[i + 1]
        elif arg.startswith(("--tags=", "--tag=", "-t=")):
            selection = arg.split("=", 1)[1]
        elif arg.startswith("-t") and len(arg) > 2 and not arg.startswith("--"):
            selection = arg[2:]
        if selection is not None and re.search(rf"(^|[^\w-]){re.escape(tag)}($|[^\w-])", selection):
            raise ValueError(f"the command selects the `{tag}` tag")
        if arg in ("-x", *_EXCLUDE_LONG) and i + 1 < len(args):
            exclusions.append(args[i + 1])
            i += 2
            continue
        if arg.startswith(tuple(f"{flag}=" for flag in (*_EXCLUDE_LONG, "-x"))):
            exclusions.append(arg.split("=", 1)[1])
        elif arg.startswith("-x") and len(arg) > 2:
            exclusions.append(arg[2:])
        else:
            rest.append(arg)
        i += 1
    if len(exclusions) == 1 and tag in _top_level_alternatives(exclusions[0]):
        return command
    return [*command[:head], "--exclude-tags", selector([*exclusions, tag]), *rest]


def _files(arguments: list[str]) -> list[str]:
    if arguments:
        return arguments
    return [line.strip() for line in sys.stdin if line.strip()]


def main(argv: list[str]) -> int:
    if len(argv) >= 2 and argv[0] == "browser":
        root = Path(argv[1])
        for name in _files(argv[2:]):
            path = Path(name) if Path(name).is_absolute() else root / name
            if browser_only(_code(path, head=True)):
                print(name)
        return 0
    if len(argv) >= 3 and argv[0] in ("library", "declares"):
        mode, tag, root = argv[0], argv[1], Path(argv[2])
        for name in _files(argv[3:]):
            path = Path(name) if Path(name).is_absolute() else root / name
            if mode == "library":
                found = tag in library_tags(_code(path, head=True))
            else:
                found = tag in declared_tags(path)
            if found:
                print(name)
        return 0
    if argv[:1] == ["selector"]:
        print(selector(argv[1:]))
        return 0
    if len(argv) >= 3 and argv[0] == "exclude" and argv[2] == "--":
        try:
            rewritten = exclude(argv[1], argv[3:])
        except ValueError as error:
            print(error, file=sys.stderr)
            return 3
        sys.stdout.write("\0".join(rewritten) + "\0")
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
