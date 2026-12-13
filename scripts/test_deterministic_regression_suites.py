"""Guard the coverage and timing policy of regression suites run under load."""

from collections import Counter
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
READABLE_IDS = 'packages/server/test/data/repository/beacon_readable_ids_parity_pg_test.dart'
POST_PUBLISH = 'packages/server/test/domain/use_case/post_publish_concurrency_pg_test.dart'
FRIENDSHIP_LOOKUP = 'packages/server/test/data/repository/vote_user_friendship_lookup_test.dart'
REQUEST_CLOSURE = 'packages/client/test/features/beacon_view/request_closure_live_sync_test.dart'

# Named hang guards and the short pg_locks poll interval are allowed. Match
# across whitespace so wrapping a call cannot conceal a fixed-duration wait.
WALL_CLOCK_CHECK = re.compile(
    r'Stopwatch|elapsed|executionMs|Execution Time|inMilliseconds|inMicroseconds|faster'
    r'|\.timeout\(\s*const Duration\(\s*(?:milliseconds|seconds):\s*'
)
SPEED_RATIO = re.compile(r'greaterThanOrEqualTo\(\s*5\s*\)')
LONG_DELAY = re.compile(
    r'Future<void>\.delayed\(\s*const Duration\(\s*milliseconds:\s*[2-9][0-9]{2}\s*\)\s*\)'
)
# This witness is intentionally limited to recognizable work assertions. It
# rejects parity-only changes; reviewing the chosen counter/plan is still
# necessary to establish that it sees work inside the SQL function.
WORK_ASSERTION = re.compile(
    r"\bexpect\s*\(\s*(?=[^,;]*(?:plan|scan|loops|rows|buffers|"
    r"calls|statements|roundTrips|Violations))[^,;]+,\s*"
    r"(?:\d+\b|is(?:Not)?Empty\b|(?:lessThan(?:OrEqualTo)?|equals|"
    r"contains(?:All)?|isNot|hasLength|matches)\s*\()",
    re.IGNORECASE,
)
TEST_OPTIONS = re.compile(r'@Tags\s*\([^)]*\)|\b(?:tags|skip)\s*:\s*\w*')

# Existing infrastructure skips and file tags are grandfathered, not a way
# to quarantine a flaky case. The readable-ID speed case may be deleted.
EXISTING_OPTIONS = {
    READABLE_IDS: Counter({"@Tags(['pg','mr'])": 1, 'skip:skipReason': 4}),
    POST_PUBLISH: Counter({"@Tags(['pg','repo-files'])": 1, 'skip:skipHasura': 3}),
    FRIENDSHIP_LOOKUP: Counter({'skip:skipReason': 4}),
    REQUEST_CLOSURE: Counter(),
}


def compact(source):
    return re.sub(r'\s+', '', source)


def without_line_comments(source):
    return re.sub(r'^\s*//[^\n]*', '', source, flags=re.MULTILINE)


def coverage_violations(path, source, *anchors):
    # These are preservation checks on existing test cases, not substitutes
    # for running them. Ignore formatting and Dart's optional trailing commas.
    normalized = compact(without_line_comments(source))
    normalized = re.sub(r',([)\]])', r'\1', normalized)
    return [
        f'{path}: lost coverage anchor: {anchor}'
        for anchor in anchors
        if re.sub(r',([)\]])', r'\1', compact(anchor)) not in normalized
    ]


def added_options(path, source):
    options = Counter(compact(match[0]) for match in TEST_OPTIONS.finditer(source))
    return [
        f'{path}: new tag or skip: {option}'
        for option in (options - EXISTING_OPTIONS[path]).elements()
    ]


def timing_violations(path, source, *patterns):
    violations = []
    for pattern in patterns:
        for match in pattern.finditer(source):
            line = source.count('\n', 0, match.start()) + 1
            violations.append(f'{path}:{line}: {match.group().strip()}')
    return violations


class DeterministicRegressionSuitesTest(unittest.TestCase):
    def test_database_regressions_keep_coverage_without_wall_clock_speed(self):
        readable = (ROOT / READABLE_IDS).read_text(encoding='utf-8')
        post = (ROOT / POST_PUBLISH).read_text(encoding='utf-8')
        friendship = (ROOT / FRIENDSHIP_LOOKUP).read_text(encoding='utf-8')
        violations = (
            timing_violations(READABLE_IDS, readable, WALL_CLOCK_CHECK, LONG_DELAY, SPEED_RATIO)
            + timing_violations(POST_PUBLISH, post, WALL_CLOCK_CHECK, LONG_DELAY)
            + timing_violations(FRIENDSHIP_LOOKUP, friendship, WALL_CLOCK_CHECK, LONG_DELAY)
        )
        for path, source in (
            (READABLE_IDS, readable),
            (POST_PUBLISH, post),
            (FRIENDSHIP_LOOKUP, friendship),
        ):
            violations += added_options(path, source)

        violations += coverage_violations(
            READABLE_IDS, readable,
            'perRowReadable(viewer, ids)',
            'setReadable(viewer, ids)',
            "expect(actual, expected, reason: 'viewer $viewer')",
            'expect(readablePairs, greaterThan(0))',
            'expect(readablePairs, lessThan(pairs))',
            'expect(set, perRow)',
            'expect(set.contains(id), entry.value,',
        )
        for case in re.split(r'(?m)^  test\s*\(', readable)[1:]:
            if not re.search(r'\b1000\b', case):
                continue
            # Keep both the parity and work assertions in the large case itself.
            violations += coverage_violations(
                READABLE_IDS, case,
                'Random(1000)',
                'perRowReadable(viewer, ids)', 'setReadable(viewer, ids)',
                'expect(actual, expected)',
            )
            if not WORK_ASSERTION.search(without_line_comments(case)):
                violations.append(
                    f'{READABLE_IDS}: the 1000-beacon case lacks an assertion '
                    'on database work (for example call count or plan shape)'
                )

        violations += coverage_violations(
            POST_PUBLISH, post,
            "expect(others[i - 1].error, isNull,",
            "expect(await _locks(writer, pid, _pauseKey), "
            "contains((granted: false, mode: 'ExclusiveLock')),",
            'expect(budSucceededBeforeRelease, isFalse,',
            "expect(outcome.error, isA<ServerException>().having((e) => e.code, "
            "'SQLSTATE', '55P03'),",
            "expect(sameBud.error, isNot(isA<ServerException>().having("
            "(e) => e.code, 'SQLSTATE', '40P01')),",
            'expect(published.error, isNull)',
            "await _expectPublishedPost(writer, 'race', 0, published.value!)",
            'expect(hierarchyLocks, isEmpty,',
            'expect(visibleState, [0, null, 0, 0, 0],',
            'expect(await _deliveryState(writer, post), [0, null, 0, 0, 0], '
            "reason: 'delivery failure must not roll the status back to draft'",
            "expect(failed.error, isA<ServerException>().having((e) => e.code, 'SQLSTATE', '23514')",
            'expect(receipts.single.single, 0,',
        )
        violations += coverage_violations(
            FRIENDSHIP_LOOKUP, friendship,
            'expect(directional.viewerTrusts, {peerA})',
            'expect(directional.trustsViewer, {peerB})',
            'expect(reciprocal, {peerA})',
            'expect(await lookup.isSubscribedTo(viewerId: viewerId, peerId: peerA), isTrue)',
            'expect(await lookup.isSubscribedTo(viewerId: viewerId, peerId: peerB), isFalse)',
            'expect(await lookup.isReciprocalSubscribe(viewerId: viewerId, peerId: peerA), isTrue)',
            'expect(await lookup.isReciprocalSubscribe(viewerId: viewerId, peerId: peerB), isFalse)',
            "viewerId: '',",
            'expect(directional.viewerTrusts, isEmpty)',
            'expect(directional.trustsViewer, isEmpty)',
        )
        self.assertFalse(violations, '\n'.join(('', *violations)))

    def test_request_closure_keeps_invalidation_coverage_without_fixed_waits(self):
        source = (ROOT / REQUEST_CLOSURE).read_text(encoding='utf-8')
        violations = timing_violations(REQUEST_CLOSURE, source, WALL_CLOCK_CHECK, LONG_DELAY)
        violations += added_options(REQUEST_CLOSURE, source)
        violations += coverage_violations(
            REQUEST_CLOSURE, source,
            "aggregateId: 'Botherrequest'",
            'expect(beaconRepo.fetchByIdCalls, viewFetches,',
            'expect(deskReads(), greaterThan(readsBeforeClose))',
            'aggregateId: _beaconId',
            'expect(deskRepo.fetchInitCallCount, greaterThan(deskFetches))',
            'expect(beaconRepo.fetchByIdCalls, greaterThan(viewFetches),',
        )
        self.assertFalse(violations, '\n'.join(('', *violations)))


if __name__ == '__main__':
    unittest.main()
