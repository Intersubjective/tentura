"""Check the Flutter font declaration, payload, and reproducible subset."""

import ast
import re
import shlex
import struct
import subprocess
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "packages" / "client"
PUBSPEC = CLIENT / "pubspec.yaml"
# The checkout immediately before the text font replacement. Resolve its
# manifest and asset blob sizes even when the checkout has later commits.
PRE_REPLACEMENT = "2acd6e80f6fdb87582630ff3d8529e72c3079462"
SUBSET_BLOCKS = {
    "Latin": (0x0000, 0x007F),
    "Latin-1": (0x0080, 0x00FF),
    "Latin Extended-A": (0x0100, 0x017F),
    "Cyrillic": (0x0400, 0x04FF),
}
REQUIRED_CODEPOINTS = (
    set(range(0x0410, 0x0450))
    | set(range(0x0030, 0x003A))
    | {ord(char) for char in "Ёё«»—№Ł"}
)


def font_paths(manifest, family):
    return {
        face["asset"]
        for entry in manifest["flutter"].get("fonts", [])
        if entry["family"] == family
        for face in entry["fonts"]
    }


def opentype_tables(path):
    # https://learn.microsoft.com/en-us/typography/opentype/spec/otff
    data = memoryview(path.read_bytes())
    signature, count = struct.unpack_from(">4sH", data)
    if signature not in {b"\x00\x01\x00\x00", b"OTTO"}:
        raise ValueError(f"{path} is not a standalone OpenType font")
    tables = {}
    for tag, offset, length in struct.iter_unpack(
        ">4s4xII", data[12 : 12 + count * 16]
    ):
        table = data[offset : offset + length]
        if len(table) != length:
            raise ValueError(f"Truncated {tag!r} table in {path}")
        tables[tag] = table
    return tables


def variation_axes(table):
    # https://learn.microsoft.com/en-us/typography/opentype/spec/fvar
    version, start, count, size = struct.unpack_from(">IH2xHH", table)
    if version != 0x00010000 or size < 20:
        raise ValueError("Invalid fvar axis records")
    return {
        struct.unpack_from(">4s16x", table, start + index * size)[0]
        for index in range(count)
    }


def mapped_codepoints(cmap, codepoints):
    # https://learn.microsoft.com/en-us/typography/opentype/spec/cmap
    _, count = struct.unpack_from(">HH", cmap)
    offsets = {
        (platform, encoding): offset
        for platform, encoding, offset in struct.iter_unpack(
            ">HHI", cmap[4 : 4 + count * 8]
        )
    }
    for encoding in [(3, 10), (0, 4), (3, 1), (0, 3)]:
        if encoding in offsets:
            subtable = cmap[offsets[encoding] :]
            break
    else:
        raise ValueError("Missing Unicode cmap subtable")

    (format_number,) = struct.unpack_from(">H", subtable)
    if format_number == 12:
        _, _, length, _, groups = struct.unpack_from(">HHIII", subtable)
        if length != 16 + 12 * groups or len(subtable) < length:
            raise ValueError("Invalid format 12 cmap length")
        return {
            codepoint
            for start, end, first_glyph in struct.iter_unpack(
                ">III", subtable[16:length]
            )
            for codepoint in codepoints
            if start <= codepoint <= end and first_glyph + codepoint - start != 0
        }
    if format_number != 4:
        raise ValueError(f"Unsupported Unicode cmap format {format_number}")

    _, length, _, segment_bytes = struct.unpack_from(">4H", subtable)
    subtable = subtable[:length]
    segments = f">{segment_bytes // 2}H"
    ends = struct.unpack_from(segments, subtable, 14)
    starts = struct.unpack_from(segments, subtable, 16 + segment_bytes)
    deltas = struct.unpack_from(segments, subtable, 16 + 2 * segment_bytes)
    range_start = 16 + 3 * segment_bytes
    ranges = struct.unpack_from(segments, subtable, range_start)
    mapped = set()
    for index, (start, end, delta, offset) in enumerate(
        zip(starts, ends, deltas, ranges, strict=True)
    ):
        for codepoint in codepoints:
            if not start <= codepoint <= end:
                continue
            glyph = codepoint
            if offset:
                position = range_start + 2 * index + offset + 2 * (codepoint - start)
                (glyph,) = struct.unpack_from(">H", subtable, position)
                if glyph == 0:
                    continue
            if (glyph + delta) & 0xFFFF:
                mapped.add(codepoint)
    return mapped


def git(*arguments):
    return subprocess.run(
        ["git", *arguments],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
        timeout=10,
    ).stdout


def shell_subset_commands(source):
    variables = {}
    for line in source.replace("\\\n", " ").splitlines():
        try:
            words = shlex.split(line, comments=True)
        except ValueError:
            continue
        if not words:
            continue
        assignment = re.fullmatch(r"(\w+)=(.*)", words[-1])
        if assignment and (len(words) == 1 or words[0] in {"export", "readonly"}):
            variables[assignment[1]] = assignment[2]
        if words[0] == "command":
            words = words[1:]
        if words and Path(words[0]).name == "pyftsubset":
            yield [
                re.sub(
                    r"\$\{(\w+)\}|\$(\w+)",
                    lambda match: variables.get(match[1] or match[2], match[0]),
                    argument,
                )
                for argument in words[1:]
            ]


def python_subset_commands(source):
    for call in ast.walk(ast.parse(source)):
        if not isinstance(call, ast.Call) or not call.args:
            continue
        if isinstance(call.func, ast.Attribute):
            runner = call.func.attr
        elif isinstance(call.func, ast.Name):
            runner = call.func.id
        else:
            continue
        command = call.args[0]
        if runner not in {
            "run",
            "check_call",
            "check_output",
            "Popen",
        } or not isinstance(command, (ast.List, ast.Tuple)):
            continue
        arguments = [
            element.value
            if isinstance(element, ast.Constant) and isinstance(element.value, str)
            else ""
            for element in command.elts
        ]
        if arguments and Path(arguments[0]).name == "pyftsubset":
            yield arguments[1:]


def missing_subset_blocks(arguments):
    ranges = []
    for index, option in enumerate(arguments):
        if option.startswith("--unicodes="):
            value = option.removeprefix("--unicodes=")
        elif option == "--unicodes" and index + 1 < len(arguments):
            value = arguments[index + 1]
        else:
            continue
        for span in value.split(","):
            match = re.fullmatch(
                r"U\+([0-9A-F]{1,6}\?*)(?:-(?:U\+)?([0-9A-F]{1,6}))?",
                span.strip(),
                re.IGNORECASE,
            )
            if match:
                first, last = match.groups()
                ranges.append(
                    (
                        int(first.replace("?", "0"), 16),
                        int(last or first.replace("?", "F"), 16),
                    )
                )
    return [
        name
        for name, (first, last) in SUBSET_BLOCKS.items()
        if any(
            not any(start <= codepoint <= end for start, end in ranges)
            for codepoint in range(first, last + 1)
        )
    ]


class RobotoFlexFontAssetsTest(unittest.TestCase):
    def setUp(self):
        self.manifest = yaml.safe_load(PUBSPEC.read_text(encoding="utf-8"))

    def test_flutter_manifest_has_no_retired_font_declarations(self):
        families = self.manifest["flutter"].get("fonts", [])
        self.assertNotIn("Inter", {entry["family"] for entry in families})
        self.assertFalse(
            [
                face["asset"]
                for entry in families
                for face in entry["fonts"]
                if Path(face["asset"]).name.lower().startswith("inter-")
            ],
            "The Flutter manifest still ships retired font files",
        )

    def test_payload_fits_the_budget_from_the_retired_git_assets(self):
        historical_manifest = yaml.safe_load(
            git("show", f"{PRE_REPLACEMENT}:{PUBSPEC.relative_to(ROOT).as_posix()}")
        )
        retired_paths = font_paths(historical_manifest, "Inter")
        self.assertTrue(
            retired_paths, "The pre-replacement manifest must declare Inter"
        )
        retired_bytes = sum(
            int(git("cat-file", "-s", f"{PRE_REPLACEMENT}:packages/client/{path}"))
            for path in retired_paths
        )
        paths = font_paths(self.manifest, "Roboto Flex")
        bundled_bytes = sum((CLIENT / path).stat().st_size for path in paths)
        print(
            f"Retired Inter: {retired_bytes} bytes. Bundled Roboto Flex: {bundled_bytes} bytes."
        )
        self.assertGreater(retired_bytes, 0)
        self.assertGreater(bundled_bytes, 0, "No Roboto Flex payload is declared")
        self.assertLessEqual(bundled_bytes * 10, retired_bytes * 13)

    def test_bundled_font_keeps_variable_axes_and_localized_glyphs(self):
        faces = font_paths(self.manifest, "Roboto Flex")
        self.assertTrue(
            faces, "Roboto Flex is missing from the Flutter font declaration"
        )

        for asset in sorted(faces):
            face = CLIENT / asset
            with self.subTest(font=asset):
                license_file = face.with_name("OFL.txt")
                self.assertTrue(
                    license_file.is_file(), f"Missing license: {license_file}"
                )
                tables = opentype_tables(face)
                self.assertIn(b"fvar", tables)
                self.assertGreaterEqual(
                    variation_axes(tables[b"fvar"]), {b"wght", b"wdth"}
                )
                missing = REQUIRED_CODEPOINTS - mapped_codepoints(
                    tables[b"cmap"], REQUIRED_CODEPOINTS
                )
                self.assertFalse(
                    missing,
                    f"Missing glyphs: {', '.join(f'U+{code:04X}' for code in sorted(missing))}",
                )

    def test_versioned_pyftsubset_command_covers_the_four_unicode_blocks(self):
        tracked = git("ls-files", "-z", "--", "scripts", "tool", "packages/client/tool")
        candidates = {}
        for file in filter(None, tracked.split("\0")):
            path = ROOT / file
            if path.name.startswith("test_") or path.stem.endswith("_test"):
                continue
            if not path.is_file() or path.suffix not in {"", ".sh", ".py"}:
                continue
            source = path.read_text(encoding="utf-8", errors="replace")
            if "pyftsubset" not in source:
                continue
            commands = (
                python_subset_commands(source)
                if path.suffix == ".py"
                else shell_subset_commands(source)
            )
            for arguments in commands:
                missing = missing_subset_blocks(arguments)
                if not missing:
                    return
                candidates.setdefault(file, []).append(missing)
        self.fail(
            "Expected a version-controlled pyftsubset command covering "
            f"{', '.join(SUBSET_BLOCKS)}. Commands with missing blocks: {candidates}"
        )


if __name__ == "__main__":
    unittest.main()
