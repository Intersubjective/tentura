import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/graph/domain/entity/graph_mode.dart';
import 'package:tentura/features/graph/ui/bloc/graph_cubit.dart';
import 'package:tentura/features/invite_genealogy/ui/screen/invite_genealogy_screen.dart';
import 'package:tentura/features/invite_genealogy/ui/widget/invite_genealogy_title.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/root_title_expectations.dart';
import '../../support/typography_expectations.dart';
import '../graph/scene_layout_test_support.dart';

class _ViewerCubit extends Cubit<ProfileState> implements ProfileCubit {
  _ViewerCubit() : super(const ProfileState(profile: _viewer));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _viewer = Profile(
  id: 'Uviewer',
  displayName: 'Viewer',
  score: 3,
  rScore: 3,
);

class _StubGraphCubit extends Cubit<GraphState> implements GraphCubit {
  _StubGraphCubit()
    : super(const GraphState(me: _viewer, focus: '', isAnimated: false));

  @override
  final bool genealogyMode = true;

  @override
  final String? forwardsGraphBeaconId = null;

  @override
  GraphMode get mode => GraphMode.genealogy;

  @override
  final graphController = testGraphController();

  @override
  Set<String> get forwardsRootIds => const {};

  @override
  bool get canPopFocus => false;

  int resets = 0;

  @override
  String get originNodeId => _viewer.id;

  @override
  List<String> get focusPath => [_viewer.id];

  @override
  void jumpToEgo({bool resetScale = false}) {}

  @override
  void popFocus() {}

  @override
  void resetToEgo() => resets++;

  @override
  void fitCurrentPath() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Finder _titleText(String text) => find.descendant(
  of: find.byType(InviteGenealogyTitle),
  matching: find.text(text),
);

void _expectFirstWordLettersOnOneLine(
  WidgetTester tester,
  String fullText,
) {
  final title = _titleText(fullText);
  final paragraph = tester.renderObject<RenderParagraph>(title);
  final firstWord = fullText.split(' ').first;
  final lineTops = <double>{};
  for (var i = 0; i < firstWord.length; i++) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    );
    expect(boxes, isNotEmpty, reason: 'letter ${firstWord[i]} of «$firstWord»');
    for (final box in boxes) {
      lineTops.add(box.top);
    }
  }
  expect(
    lineTops.length,
    1,
    reason: '«$firstWord» must stay on one line',
  );
}

void _expectTitle(
  WidgetTester tester,
  String fullText, {
  bool allowEllipsis = false,
}) {
  final title = _titleText(fullText);
  expect(title, findsOneWidget);
  expect(
    find.ancestor(of: title, matching: find.byType(FittedBox)),
    findsNothing,
  );
  final paragraph = tester.renderObject<RenderParagraph>(title);
  expect(paragraph.text.toPlainText(), fullText);
  final truncated = paragraph.didExceedMaxLines;
  if (allowEllipsis && truncated) {
    expect(
      paragraph.overflow,
      TextOverflow.ellipsis,
      reason: 'Truncated «$fullText» must end with an ellipsis, not a cut',
    );
    final marker = TextPainter(
      text: TextSpan(text: '…', style: paragraph.text.style),
      textDirection: paragraph.textDirection,
      textScaler: paragraph.textScaler,
      locale: paragraph.locale,
    )..layout();
    final markerWidth = marker.width;
    marker.dispose();
    expect(paragraph.size.width, greaterThanOrEqualTo(markerWidth));
  } else {
    expect(truncated, isFalse, reason: '«$fullText» must be shown in full');
  }
  final bar = tester.getRect(find.byType(TenturaTopBar));
  expect(titleFits(tester, title, bar), isTrue);
  final titleRect = tester.getRect(title);
  expect(titleRect.width, closeTo(paragraph.size.width, 0.01));
  expect(titleRect.height, closeTo(paragraph.size.height, 0.01));

  // Check visible letter boxes, including any prefix of the ellipsized word.
  // Looking up the entire word at once can miss letters at a truncation edge.
  final lineTops = <double>{};
  var offset = 0;
  for (final word in fullText.split(' ')) {
    final wordTops = <double>{};
    for (var i = 0; i < word.length; i++) {
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: offset + i, extentOffset: offset + i + 1),
      );
      if (!truncated) {
        expect(boxes, isNotEmpty, reason: 'No letter of «$word» may disappear');
      }
      for (final box in boxes) {
        wordTops.add(box.top);
        expect(box.left, greaterThanOrEqualTo(-0.5));
        expect(box.right, lessThanOrEqualTo(paragraph.size.width + 0.5));
        expect(box.top, greaterThanOrEqualTo(-0.5));
        expect(box.bottom, lessThanOrEqualTo(paragraph.size.height + 0.5));
      }
    }
    expect(
      wordTops.length,
      lessThanOrEqualTo(1),
      reason: '«$word» must not break in the middle between lines',
    );
    lineTops.addAll(wordTops);
    offset += word.length + 1;
  }
  if (!allowEllipsis) {
    expect(lineTops.length, lessThanOrEqualTo(2));
  }
  final context = tester.element(title);
  final expectedSize = TenturaText.titleLarge(
    Theme.of(context).colorScheme.onSurface,
  ).fontSize!;
  expect(paragraph.text.style?.fontSize, expectedSize);
  expect(
    paragraph.textScaler.scale(expectedSize),
    MediaQuery.textScalerOf(context).scale(expectedSize),
  );
}

/// Pumps the real screen, so its own title and toolbar height are under test.
Future<_StubGraphCubit> _pumpScreen(
  WidgetTester tester, {
  String? targetId,
  Size surface = kPhoneSurface,
  Locale locale = const Locale('ru'),
  double textScale = 1,
}) async {
  useTitleTestViewport(tester, surface, textScale);
  final cubit = _StubGraphCubit();
  addTearDown(cubit.close);
  final router = RootStackRouter.build(routes: []);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (_, child) => TenturaResponsiveScope(child: child!),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<GraphCubit>.value(value: cubit),
          BlocProvider<ProfileCubit>(create: (_) => _ViewerCubit()),
          BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
        ],
        child: RouterScope(
          controller: router,
          stateHash: 0,
          inheritableObserversBuilder: () => const [],
          child: StackRouterScope(
            controller: router,
            stateHash: 0,
            child: InviteGenealogyScreen(targetId: targetId),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return cubit;
}

const _overflowKey = Key('invite_genealogy.toolbar.overflow');

List<Finder> _primaryControls() => [
  find.byKey(TestIds.key(TestIds.graphBack)),
  find.byKey(TestIds.key(TestIds.graphFit)),
  find.byKey(_overflowKey),
];

void main() {
  setUpAll(loadBundledBodyFont);

  group('Invite genealogy toolbar', () {
    for (final (view, targetId, text) in [
      ('own tree', null, 'Дерево приглашений'),
      ('shared lineage', 'Uother', 'Общая линия приглашений'),
    ]) {
      testWidgets(
        'RU 320×568 $view title fits or ends with an ellipsis',
        (tester) async {
          await _pumpScreen(
            tester,
            targetId: targetId,
            surface: const Size(320, 568),
          );
          _expectTitle(tester, text, allowEllipsis: true);
          _expectFirstWordLettersOnOneLine(tester, text);

          final title = tester.getRect(_titleText(text));
          final leading = find.descendant(
            of: find.byType(TenturaTopBar),
            matching: find.byIcon(Icons.arrow_back),
          );
          expect(
            title.left,
            greaterThanOrEqualTo(tester.getRect(leading).right),
          );
          for (final control in _primaryControls()) {
            expect(control.hitTestable(), findsOneWidget);
            final controlRect = tester.getRect(control);
            expect(
              title.right,
              lessThanOrEqualTo(controlRect.left),
            );
            expect(controlRect.right, lessThanOrEqualTo(320));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final (view, targetId) in [('author', null), ('between', 'Uother')]) {
      testWidgets(
        'RU 375×667 $view view: full title beside the primary icons',
        (tester) async {
          final l10n = L10nRu();
          await _pumpScreen(tester, targetId: targetId);
          final text = targetId == null
              ? l10n.showInviteGenealogy
              : l10n.inviteGenealogyBetweenTitle;
          _expectTitle(tester, text);

          final title = tester.getRect(_titleText(text));
          for (final control in _primaryControls()) {
            expect(control.hitTestable(), findsOneWidget);
            final rect = tester.getRect(control);
            expect(rect.left, greaterThanOrEqualTo(title.right - 0.5));
            expect(rect.right, lessThanOrEqualTo(kPhoneSurface.width));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final (view, targetId) in [('author', null), ('between', 'Uother')]) {
      testWidgets('RU 375×667 $view title still fits at text scale 1.3', (
        tester,
      ) async {
        final l10n = L10nRu();
        await _pumpScreen(tester, targetId: targetId, textScale: 1.3);
        _expectTitle(
          tester,
          targetId == null
              ? l10n.showInviteGenealogy
              : l10n.inviteGenealogyBetweenTitle,
        );
        // One primary icon here; back moves into the overflow.
        expect(
          find.byKey(TestIds.key(TestIds.graphFit)).hitTestable(),
          findsOneWidget,
        );
        expect(find.byKey(TestIds.key(TestIds.graphBack)), findsNothing);
        await tester.tap(find.byKey(_overflowKey));
        await tester.pumpAndSettle();
        expect(find.text(l10n.graphBack), findsOneWidget);
      });
    }

    testWidgets('overflow holds the remaining actions and runs them', (
      tester,
    ) async {
      final l10n = L10nRu();
      final cubit = await _pumpScreen(tester);
      expect(find.byKey(TestIds.key(TestIds.graphResetToEgo)), findsNothing);
      expect(find.byIcon(Icons.legend_toggle), findsNothing);

      await tester.tap(find.byKey(_overflowKey));
      await tester.pumpAndSettle();
      expect(find.text(l10n.graphBack), findsNothing);
      expect(find.text(l10n.graphFitPath), findsNothing);
      expect(find.text(l10n.graphLegendOpen), findsOneWidget);
      await tester.tap(find.text(l10n.graphResetGenealogyOrigin));
      await tester.pumpAndSettle();
      expect(cubit.resets, 1);

      await tester.tap(find.byKey(_overflowKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.graphLegendOpen));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_overflowKey));
      await tester.pumpAndSettle();
      expect(find.text(l10n.graphLegendClose), findsOneWidget);
    });

    testWidgets('wide layout keeps inline navigation icons', (tester) async {
      await _pumpScreen(
        tester,
        surface: const Size(1280, 800),
        locale: const Locale('en'),
      );
      expect(find.byKey(_overflowKey), findsNothing);
      expect(find.byKey(TestIds.key(TestIds.graphBack)), findsOneWidget);
      expect(find.byKey(TestIds.key(TestIds.graphFit)), findsOneWidget);
      expect(find.byKey(TestIds.key(TestIds.graphResetToEgo)), findsOneWidget);
      expect(find.byIcon(Icons.legend_toggle), findsOneWidget);
    });
  });
}
