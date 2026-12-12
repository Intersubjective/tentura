import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../support/surface_widget_harness.dart';

const _pillKey = Key('lifetime pill');
const _barKey = Key('lifetime bar');
final _theme = TenturaTheme.light();
final _tt = _theme.extension<TenturaTokens>()!;

Finder _inside(Finder root, Finder matching) =>
    find.descendant(of: root, matching: matching);

Finder get _hourglass => _inside(
  find.byKey(_pillKey),
  find.byWidgetPredicate(
    (widget) =>
        widget is Icon &&
        const [
          Icons.hourglass_bottom,
          Icons.hourglass_empty,
          Icons.hourglass_full,
          Icons.hourglass_top,
        ].contains(widget.icon),
    description: 'hourglass',
  ),
);

void _useClock(DateTime Function() now) {
  final original = RelativeTimestampTicker.debugClock;
  RelativeTimestampTicker.debugClock = now;
  addTearDown(() => RelativeTimestampTicker.debugClock = original);
}

Widget _indicators(PostLifetimeState state) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    KeyedSubtree(
      key: _pillKey,
      child: TenturaLifetimePill(state: state),
    ),
    SizedBox(
      key: _barKey,
      width: 240,
      child: TenturaLifetimeBar(state: state),
    ),
  ],
);

Widget _ticking(DateTime expiry) => PostLifetimeTicker.state(
  expiresAt: expiry,
  archived: false,
  builder: (_, state) => _indicators(state),
);

Color? _indicatorColor(WidgetTester tester, Finder root, {bool track = false}) {
  final finder = _inside(root, find.byType(LinearProgressIndicator));
  if (finder.evaluate().isEmpty) return null;
  final indicator = tester.widget<LinearProgressIndicator>(finder);
  final theme = ProgressIndicatorTheme.of(tester.element(finder));
  return track
      ? indicator.backgroundColor ?? theme.linearTrackColor
      : indicator.valueColor?.value ?? indicator.color ?? theme.color;
}

bool _hasPaintedFill(Finder root, Color expected) => _inside(
  root,
  find.byWidgetPredicate(
    (widget) => switch (widget) {
      ColoredBox(:final Color? color) ||
      DecoratedBox(decoration: BoxDecoration(:final Color? color)) ||
      Material(:final Color? color) => color == expected,
      _ => false,
    },
  ),
).evaluate().isNotEmpty;

({Color? text, Color? icon, bool fill}) _colors(
  WidgetTester tester,
  Color expected,
) {
  final bar = find.byKey(_barKey);
  final pill = find.byKey(_pillKey);
  final label = _inside(pill, find.byType(Text));
  return (
    text: label.evaluate().isEmpty
        ? null
        : tester.renderObject<RenderParagraph>(label).text.style?.color,
    icon: _hourglass.evaluate().isEmpty
        ? null
        : tester.widget<Icon>(_hourglass).color ??
              IconTheme.of(tester.element(_hourglass)).color,
    fill:
        _indicatorColor(tester, bar) == expected ||
        _hasPaintedFill(bar, expected),
  );
}

({Color? text, Color? icon, bool fill}) _expected(Color color) =>
    (text: color, icon: color, fill: true);

void main() {
  testWidgets(
    'lifetime shows the ticker label, hourglass, and inset track',
    (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 7, 12);
      final expiry = now.add(const Duration(days: 2));
      _useClock(() => now);
      String? tickerLabel;
      await pumpSurfaceWidget(
        tester,
        _theme,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ticking(expiry),
            PostLifetimeTicker(
              expiresAt: expiry,
              archived: false,
              builder: (_, metadata) {
                tickerLabel = metadata.label;
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      );

      final expectedLabel = tickerLabel!.replaceFirst('⏳ ', '');
      expect(expectedLabel, isNotEmpty);
      final pill = find.byKey(_pillKey);
      final bar = find.byKey(_barKey);
      expect(_inside(pill, find.text(expectedLabel)), findsOneWidget);
      expect(_hourglass, findsOneWidget);
      expect(tester.getSize(bar).height, 4);
      expect(
        _indicatorColor(tester, bar, track: true) == _tt.inset ||
            _hasPaintedFill(bar, _tt.inset),
        isTrue,
        reason: 'The lifetime track is painted with the inset colour',
      );
    },
  );

  testWidgets('the warning starts below three hours', (tester) async {
    final now = DateTime.utc(2026, 12, 7, 12);
    _useClock(() => now);
    final actual = <({Color? text, Color? icon, bool fill})>[];
    final expected = <({Color? text, Color? icon, bool fill})>[];
    for (final (remaining, color) in [
      (const Duration(hours: 2, minutes: 59, seconds: 59), _tt.warn),
      (const Duration(hours: 3), _tt.textMuted),
      (const Duration(hours: 3, minutes: 1), _tt.textMuted),
    ]) {
      await pumpSurfaceWidget(
        tester,
        _theme,
        _ticking(now.add(remaining)),
      );
      actual.add(_colors(tester, color));
      expected.add(_expected(color));
    }
    expect(actual, expected);
  });

  testWidgets(
    'a ticker update changes both colours without a parent build',
    (
      tester,
    ) async {
      var now = DateTime.utc(2026, 12, 7, 12);
      final expiry = now.add(const Duration(hours: 3, minutes: 1));
      _useClock(() => now);
      var builds = 0;
      await pumpSurfaceWidget(
        tester,
        _theme,
        Builder(
          builder: (_) {
            builds++;
            return _ticking(expiry);
          },
        ),
      );
      final before = _colors(tester, _tt.textMuted);
      final initialBuilds = builds;
      const advance = Duration(minutes: 2);
      now = now.add(advance);
      await tester.pump(advance);

      expect(builds, initialBuilds);
      expect(
        (before, _colors(tester, _tt.warn)),
        (_expected(_tt.textMuted), _expected(_tt.warn)),
      );
    },
  );

  testWidgets('both indicators follow warning state at a fixed duration', (
    tester,
  ) async {
    const remaining = Duration(hours: 4);
    const label = 'осталось 4 ч';
    await pumpSurfaceWidget(
      tester,
      _theme,
      _indicators(
        const PostLifetimeState(
          remaining: remaining,
          label: label,
          warn: false,
        ),
      ),
    );
    final neutral = _colors(tester, _tt.textMuted);
    await pumpSurfaceWidget(
      tester,
      _theme,
      _indicators(
        const PostLifetimeState(remaining: remaining, label: label, warn: true),
      ),
    );

    expect(
      (neutral, _colors(tester, _tt.warn)),
      (_expected(_tt.textMuted), _expected(_tt.warn)),
    );
  });
}
