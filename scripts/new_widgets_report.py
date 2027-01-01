#!/usr/bin/env python3
"""Report added and removed client Widget subclasses and existing reuse matches."""

import argparse
from dataclasses import dataclass
import os
from pathlib import Path, PurePosixPath
import re
import subprocess


CLIENT_LIB = "packages/client/lib"
# DSC-43 explicitly requires this one-for-two consolidation. Match complete
# declaration deltas, not widget names alone, so unrelated additions still fail.
SEARCH_FIELD_ADDITION = frozenset({
    (f"{CLIENT_LIB}/design_system/components/tentura_search_field.dart", "TenturaSearchField"),
})
SEARCH_FIELD_REMOVALS = frozenset({
    (f"{CLIENT_LIB}/features/capability/ui/widget/capability_search_field.dart", "CapabilitySearchField"),
    (f"{CLIENT_LIB}/features/updates/ui/widget/updates_feed_search_field.dart", "UpdatesFeedSearchField"),
})
# Request C1 requires an in-place header rename and consolidation. The old
# app-bar widgets and the parallel showcase blocks must all be retired.
REQUEST_WIDGETS = f"{CLIENT_LIB}/features/beacon_view/ui/widget"
REQUEST_HEADER = f"{REQUEST_WIDGETS}/beacon_view_app_bar_title.dart"
REQUEST_SHOWCASE = f"{REQUEST_WIDGETS}/beacon_showcase_surface.dart"
REQUEST_HEADER_ADDITION = frozenset({(REQUEST_HEADER, "BeaconDetailHeader")})
REQUEST_HEADER_REMOVALS = frozenset({
    (REQUEST_HEADER, "BeaconViewAppBarTitle"),
    (REQUEST_HEADER, "BeaconViewStatusBottom"),
    (REQUEST_SHOWCASE, "_AuthorAndStatus"),
    (REQUEST_SHOWCASE, "_ShowcaseFacts"),
    (REQUEST_SHOWCASE, "_FactRow"),
})
# The Posts redesign evolves the row and its footer in place, dropping the
# placeholder image widget instead of keeping a second card implementation.
POSTS_WIDGETS = f"{CLIENT_LIB}/features/inbox/ui/widget"
POST_ROW = f"{POSTS_WIDGETS}/post_conversation_row.dart"
POST_FEED_CARD = f"{POSTS_WIDGETS}/post_feed_card.dart"
POST_FEED_ADDITIONS = frozenset({
    (POST_FEED_CARD, "PostFeedCard"),
    (POST_FEED_CARD, "_PostCardFooter"),
})
POST_FEED_REMOVALS = frozenset({
    (POST_ROW, "PostConversationRow"),
    (POST_ROW, "_ParticipantsLine"),
    (POST_ROW, "_ConversationImage"),
})
# Both profiles share the hero that replaces the private avatar section.
# Accept only this complete replacement, not an additional profile widget.
PROFILE_HEADER_ADDITION = frozenset({
    (f"{CLIENT_LIB}/features/profile/ui/widget/profile_identity_header.dart", "ProfileIdentityHeader"),
})
PROFILE_HEADER_REMOVAL = frozenset({
    (f"{CLIENT_LIB}/features/profile_view/ui/widget/profile_view_body.dart", "_ProfileAvatarSection"),
})
# Profile explicitly extracts the existing automatic-tag row so both placements
# share it. No other widget additions are part of this extraction.
PROFILE_AUTO_TAG_ROW_ADDITION = frozenset({
    (f"{CLIENT_LIB}/features/people_tags/ui/widget/person_tags_block.dart", "PersonAutoTagsRow"),
})
# Field replaces its list view, not the graph. Review the nine-for-nine
# substitution as a unit: an extra widget or a surviving list row still fails.
FIELD_UI = f"{CLIENT_LIB}/features/constellation/ui"
FIELD_OVERVIEW_ADDITIONS = frozenset({
    (f"{FIELD_UI}/dashboard/calendar/calendar_agenda.dart", "CalendarAgenda"),
    (f"{FIELD_UI}/dashboard/calendar/calendar_days.dart", "CalendarDays"),
    (f"{FIELD_UI}/dashboard/calendar/dashboard_calendar.dart", "DashboardCalendar"),
    (f"{FIELD_UI}/dashboard/field_overview.dart", "FieldOverview"),
    (f"{FIELD_UI}/dashboard/network/dashboard_network.dart", "DashboardNetwork"),
    (f"{FIELD_UI}/dashboard/network/network_carousel.dart", "_NetworkCarousel"),
    (f"{FIELD_UI}/dashboard/news/dashboard_news.dart", "DashboardNews"),
    (f"{FIELD_UI}/dashboard/news/dashboard_news_row.dart", "DashboardNewsRow"),
    (f"{FIELD_UI}/screen/field_dashboard_screen.dart", "FieldDashboardScreen"),
})
FIELD_LIST_REMOVALS = frozenset({
    (f"{FIELD_UI}/widget/constellation_field_item_actions.dart", "ConstellationFieldItemOverflowMenu"),
    (f"{FIELD_UI}/widget/constellation_no_contacts.dart", "ConstellationNoContactsEmptyState"),
    *((f"{FIELD_UI}/widget/constellation_text_view.dart", name) for name in (
        "ConstellationTextView", "_ResultsOr", "_PersonRequestGroup", "_PersonRow",
        "_ConstellationFieldListBeaconTitleRow", "_PostTile", "_RequestTile",
    )),
})
WIDGET_BASES = {
    "Widget", "StatelessWidget", "StatefulWidget", "ProxyWidget",
    "InheritedWidget", "InheritedModel", "InheritedNotifier", "ParentDataWidget",
    "RenderObjectWidget", "LeafRenderObjectWidget", "SingleChildRenderObjectWidget",
    "MultiChildRenderObjectWidget", "PreferredSize", "Semantics", "Link",
}
COMMENTS_AND_STRINGS = re.compile(
    r"//[^\n]*|/\*[\s\S]*?\*/|'''[\s\S]*?'''|\"\"\"[\s\S]*?\"\"\""
    r"|'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\""
)
CLASS = re.compile(
    r"^[ \t]*(?:(?:abstract|base|final|interface|sealed|mixin)\s+)*"
    r"(?P<keyword>class)\s+(?P<name>\w+)(?:\s*<[^{};]*>)?\s+extends\s+"
    r"(?:\w+\s*\.\s*)?(?P<base>\w+)",
    re.MULTILINE,
)


@dataclass(frozen=True)
class Declaration:
    path: str
    name: str
    base: str
    line: int
    doc: str

    @property
    def role(self):
        name = self.name.strip("_")
        suffix = re.search(r"[A-Z][a-z0-9]*$|[a-z0-9]+$", name)
        return suffix[0] if suffix else name

    @property
    def scope(self):
        parts = PurePosixPath(self.path).parts[len(PurePosixPath(CLIENT_LIB).parts):]
        return parts[:2] if parts[0] == "features" else parts[:1]


def git(root, *args):
    return subprocess.run(
        ["git", *args], cwd=root, check=True, stdout=subprocess.PIPE,
    ).stdout.decode("utf-8", errors="replace")


def dart_paths(output):
    return {path for path in output.split("\0") if path.endswith(".dart")}


def declarations(path, source):
    # Mask comments and strings without shifting declaration locations.
    code = COMMENTS_AND_STRINGS.sub(lambda match: re.sub(r"[^\n]", " ", match[0]), source)
    lines = source.splitlines()
    for match in CLASS.finditer(code):
        index = code.count("\n", 0, match.start())
        start = index
        while start > 0 and lines[start - 1].lstrip().startswith("///"):
            start -= 1
        doc = lines[start].lstrip()[3:].strip() if start < index else ""
        line = code.count("\n", 0, match.start("keyword")) + 1
        yield Declaration(path, match["name"], match["base"], line, doc)


def widgets(files):
    classes = [item for items in files.values() for item in items]
    widget_types = set(WIDGET_BASES)
    while True:
        derived = {item.name for item in classes if item.base in widget_types}
        if derived <= widget_types:
            break
        widget_types.update(derived)
    return {(item.path, item.name): item for item in classes if item.base in widget_types}


def print_changes(label, changed, existing):
    print(f"{label} Widget subclasses:")
    if not changed:
        print("  (none)")
    for item in sorted(changed, key=lambda item: (item.path, item.line)):
        print(f"  {item.path}:{item.line} {item.name}")
        if item.doc:
            print(f"    {item.doc}")
        matches = sorted({
            other.name for other in existing
            if other.role == item.role
            and (
                other.scope in {("design_system",), ("ui",)}
                or (item.scope[:1] == ("features",) and other.scope == item.scope)
            )
        })
        if matches:
            print(f"    Same-role matches: {', '.join(matches)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    refs = parser.add_mutually_exclusive_group()
    refs.add_argument("base", nargs="?", help="Git base ref (report default: HEAD)")
    refs.add_argument("--base", dest="base_ref", metavar="REF", help="Git base ref")
    parser.add_argument("--forbid-additions", action="store_true",
                        help="Reject Widget additions since base (or ALLOY_GATE_BASE) except exact approved replacements")
    parser.add_argument("--feature", metavar="NAME",
                        help="Report changes only under client/lib/features/NAME")
    args = parser.parse_args()
    if args.feature is not None and not re.fullmatch(r"[a-z][a-z0-9_]*", args.feature):
        parser.error("--feature requires a feature directory name")
    base_ref = args.base_ref if args.base_ref is not None else args.base
    if args.forbid_additions and base_ref is None:
        base_ref = os.environ.get("ALLOY_GATE_BASE")
        if not base_ref:
            parser.error("--forbid-additions requires the task's starting Git ref as base or ALLOY_GATE_BASE")
    root = Path(git(None, "rev-parse", "--show-toplevel").rstrip("\n"))
    base = git(root, "rev-parse", "--verify", "--end-of-options", f"{base_ref or 'HEAD'}^{{tree}}").strip()
    changed = dart_paths(git(root, "diff", "--name-only", "--no-renames", "-z", base, "--", CLIENT_LIB))
    if not changed:
        print("No widget subclasses added or removed.")
        return

    tracked = dart_paths(git(root, "ls-files", "-z", "--", CLIENT_LIB))
    current_files = {
        path: list(declarations(path, (root / path).read_text(encoding="utf-8")))
        for path in tracked if (root / path).is_file() and not (root / path).is_symlink()
    }
    base_paths = dart_paths(git(root, "ls-tree", "-r", "--name-only", "-z", base, "--", CLIENT_LIB))
    base_files = {path: items for path, items in current_files.items() if path not in changed}
    for path in changed & base_paths:
        base_files[path] = list(declarations(path, git(root, "show", f"{base}:{path}")))

    before = widgets(base_files)
    after = widgets(current_files)
    existing = [after[key] for key in before.keys() & after.keys()]
    added = after.keys() - before.keys()
    removed = before.keys() - after.keys()
    if args.feature:
        prefix = f"{CLIENT_LIB}/features/{args.feature}/"
        added = {key for key in added if key[0].startswith(prefix)}
        removed = {key for key in removed if key[0].startswith(prefix)}
    print_changes("Added", [after[key] for key in added], existing)
    print_changes("Removed", [before[key] for key in removed], existing)
    if args.forbid_additions and added:
        if added == FIELD_OVERVIEW_ADDITIONS and removed == FIELD_LIST_REMOVALS:
            print("Strict gate: exact Field list replacement by Overview.")
            return 0
        if added == SEARCH_FIELD_ADDITION and removed == SEARCH_FIELD_REMOVALS:
            print("Strict gate: exact DSC-43 search field consolidation.")
            return 0
        if added == REQUEST_HEADER_ADDITION and removed == REQUEST_HEADER_REMOVALS:
            print("Strict gate: exact Request detail header replacement.")
            return 0
        if added == POST_FEED_ADDITIONS and removed == POST_FEED_REMOVALS:
            print("Strict gate: exact Posts feed card replacement.")
            return 0
        if added == PROFILE_HEADER_ADDITION and removed == PROFILE_HEADER_REMOVAL:
            print("Strict gate: exact shared profile hero replacement.")
            return 0
        if added == PROFILE_AUTO_TAG_ROW_ADDITION and not removed:
            print("Strict gate: exact profile automatic facts row extraction.")
            return 0
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
