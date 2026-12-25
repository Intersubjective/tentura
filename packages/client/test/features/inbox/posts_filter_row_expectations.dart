import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import 'posts_tab_wire_test_support.dart';

const activeFilterFixturePost = 'Bring water';
const archivedFilterFixturePost = 'Last week’s meetup';

PostsTabWire oneDraftPostsWire() {
  final now = DateTime.now().toUtc();
  return PostsTabWire([
    myPostsWireRow(
      id: 'Bactive00001',
      excerpt: activeFilterFixturePost,
      lastActivityAt: now,
      expiresAt: now.add(const Duration(hours: 18)),
    ),
    myPostsWireRow(
      id: 'Barchive0001',
      excerpt: archivedFilterFixturePost,
      lastActivityAt: now.subtract(const Duration(days: 3)),
      expiresAt: now.subtract(const Duration(days: 1)),
    ),
    myPostsWireRow(
      id: 'Bdraft000001',
      excerpt: 'Garden tools',
      isAuthor: true,
      status: 3,
      lastActivityAt: now,
    ),
  ]);
}

/// Geometry and touch interaction on the real Posts screen, without jumping
/// the controller or asking the scrollable to reveal a chip for the test.
class PostsFilterRowProbe {
  PostsFilterRowProbe(this.tester, this.labels);

  final WidgetTester tester;
  final List<String> labels;
  final _fades = <({String at, bool before, bool after, int start, int end})>[];

  Finder chip(String label) => postsFilterChip(label);
  BuildContext get _context => tester.element(chip(labels.first));
  ScrollPosition? get horizontal =>
      Scrollable.maybeOf(_context, axis: Axis.horizontal)?.position;
  ScrollPosition get vertical =>
      Scrollable.of(_context, axis: Axis.vertical).position;

  Rect get visibleArea => tester
      .getRect(postsChipRow)
      .intersect(
        Offset.zero & MediaQuery.sizeOf(_context),
      );

  bool isFullyVisible(String label) {
    final bounds = tester.getRect(chip(label));
    return visibleArea.inflate(0.01).intersect(bounds) == bounds &&
        chip(label).hitTestable().evaluate().isNotEmpty;
  }

  void expectVisible(String label) {
    expect(isFullyVisible(label), isTrue, reason: 'entire $label is tappable');
  }

  Future<void> _drag(double dx) async {
    final before = vertical.pixels;
    await tester.timedDragFrom(
      visibleArea.center,
      Offset(dx, 0),
      const Duration(milliseconds: 450),
    );
    await settlePostsTab(tester);
    expect(vertical.pixels, before, reason: 'the Posts page must not move');
    expect(tester.takeException(), isNull, reason: 'no overflow after a drag');
  }

  Future<void> dragToEdge({required bool end}) async {
    final distance = end ? horizontal?.extentAfter : horizontal?.extentBefore;
    if (distance != null && distance > 0.01) {
      await _drag((visibleArea.width + distance) * (end ? -1 : 1));
    }
    expect(
      (end ? horizontal?.extentAfter : horizontal?.extentBefore) ?? 0,
      closeTo(0, 0.01),
      reason: end ? 'reached the trailing edge' : 'reached the leading edge',
    );
  }

  Future<void> dragToReveal(String label) async {
    final center = tester.getCenter(chip(label));
    final dx = visibleArea.center.dx - center.dx;
    // Start from whichever edge permits centering the chip, allowing for the
    // touch recognizer's initial slop without forcing the scroll controller.
    if (!isFullyVisible(label) && dx.abs() > kTouchSlop) {
      await _drag(dx + kTouchSlop * dx.sign);
    }
  }

  void recordFades(String at) {
    final wrapper = find.ancestor(
      of: postsChipRow,
      matching: find.byType(TenturaEdgeFadedRow),
    );
    int countAt(String suffix) => find
        .descendant(
          of: wrapper,
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.endsWith(suffix),
          ),
        )
        .evaluate()
        .length;

    _fades.add((
      at: at,
      before: (horizontal?.extentBefore ?? 0) > 0.5,
      after: (horizontal?.extentAfter ?? 0) > 0.5,
      start: countAt('.fade_start'),
      end: countAt('.fade_end'),
    ));
  }

  void expectRecordedFades() {
    // Compare the snapshots together, so a missing initial cue doesn't keep
    // the test from exercising the drag, reverse drag, or tap on baseline.
    expect(
      {for (final state in _fades) state.at: (state.start, state.end)},
      {
        for (final state in _fades)
          state.at: (state.before ? 1 : 0, state.after ? 1 : 0),
      },
      reason:
          'show a scroll-edge fade only on an edge hiding more chips '
          '(leading, trailing)',
    );
  }
}
