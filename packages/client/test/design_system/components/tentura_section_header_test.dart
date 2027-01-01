import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/alignment_expectations.dart';
import '../../support/min_interactive_hit.dart';
import '../../support/typography_expectations.dart';
import '../../support/count_badge_expectations.dart';
import '../support/surface_widget_harness.dart';

const _label = 'Участники';
final _theme = TenturaTheme.light();

TenturaSectionHeader _header({
  int? count,
  bool attention = false,
  String? subtitle,
}) {
  return TenturaSectionHeader(
    spacing: SectionSpacing.separated,
    label: _label,
    count: count,
    attentionCount: attention,
    subtitle: subtitle,
  );
}

const _trailing = 'Дополнительные действия';

Future<void> _pumpHeading(
  WidgetTester tester, {
  required TextDirection direction,
  required double width,
  bool? inset,
  bool showAction = true,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, 667);
  addTearDown(tester.view.reset);
  final trailing = showAction
      ? IconButton(
          tooltip: _trailing,
          onPressed: () {},
          icon: const Icon(Icons.info_outline),
        )
      : null;
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: Directionality(
              textDirection: direction,
              child: SizedBox(
                width: double.infinity,
                child: inset == null
                    ? TenturaSectionHeader(
                        spacing: SectionSpacing.separated,
                        label: _label,
                        trailing: trailing,
                      )
                    : TenturaSectionHeader(
                        spacing: SectionSpacing.separated,
                        label: _label,
                        inset: inset,
                        trailing: trailing,
                      ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final spacing in [SectionSpacing.flushTop, SectionSpacing.embedded]) {
    testWidgets('$spacing does not add a second top gap', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme,
          home: Scaffold(
            body: TenturaSectionHeader(spacing: spacing, label: _label),
          ),
        ),
      );
      final heading = tester.getRect(find.byType(TenturaSectionHeader));
      final label = tester.getRect(find.text(_label));
      expect(label.top, heading.top);
      expect(
        heading.bottom - label.bottom,
        spacing == SectionSpacing.embedded ? 0 : TenturaSpacing.headingGap,
      );
    });
  }

  for (final locale in const [Locale('en'), Locale('ru')]) {
    final ru = locale.languageCode == 'ru';
    final headingLabel = ru ? _label : 'Participants';
    testWidgets(
      'Populated sections keep 24/12 dp gaps and align counts with wrapped text in ${locale.languageCode}',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final offsets = <String>[];
        for (final width in [320, 375, 390, 768, 1440]) {
          tester.view.physicalSize = Size(width.toDouble(), 900);
          for (final wrapped in [false, true]) {
            final detail = wrapped
                ? (ru
                      ? 'Взаимопомощь и достопримечательности\nСписок участников'
                      : 'Neighbourhood support and landmarks\nList of participants')
                : (ru ? 'Контакты' : 'Contacts');
            await tester.pumpWidget(
              MaterialApp(
                theme: _theme,
                locale: locale,
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: TenturaResponsiveScope(
                  child: Scaffold(
                    body: MediaQuery(
                      data: MediaQueryData(
                        size: tester.view.physicalSize,
                        textScaler: const TextScaler.linear(1.3),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TenturaTechCard(child: Text(ru ? 'Алиса' : 'Alice')),
                          TenturaSectionHeader(
                            spacing: SectionSpacing.separated,
                            label: headingLabel,
                            count: 2,
                            subtitle: detail,
                            inset: true,
                          ),
                          TenturaTechCard(child: Text(ru ? 'Борис' : 'Boris')),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull);
            final cards = find.byType(TenturaTechCard);
            final title = find.text(headingLabel);
            final count = find.text('2');
            final subtitle = find.text(detail);
            expect(
              baselines(tester, subtitle).length,
              wrapped ? greaterThan(1) : equals(1),
            );
            final heading = tester
                .getRect(title)
                .expandToInclude(
                  tester.getRect(find.byType(TenturaCountBadge)),
                );
            expect(
              heading.top - tester.getRect(cards.first).bottom,
              closeTo(24, .01),
            );
            expect(
              tester.getRect(cards.last).top - tester.getRect(subtitle).bottom,
              closeTo(12, .01),
            );
            final offset =
                firstBaseline(tester, title) - firstBaseline(tester, count);
            if (offset.abs() > .5) {
              offsets.add(
                '$width dp, wrapped=$wrapped: count off by $offset dp',
              );
            }
          }
        }
        expect(offsets, isEmpty);
      },
    );
  }

  testWidgets('the populated section info action keeps a 48 dp hit dispatch', (
    tester,
  ) async {
    await _pumpHeading(
      tester,
      direction: TextDirection.ltr,
      width: 320,
    );
    final action = find.widgetWithIcon(IconButton, Icons.info_outline);
    expectMinInteractiveHitDispatch(tester, action);
  });

  for (final direction in TextDirection.values) {
    final rtl = direction == TextDirection.rtl;
    testWidgets(
      'a section action sits at the content end in ${direction.name}',
      (
        tester,
      ) async {
        final label = find.text(_label);
        final header = find.byType(TenturaSectionHeader);
        final action = find.widgetWithIcon(IconButton, Icons.info_outline);
        await _pumpHeading(
          tester,
          direction: direction,
          width: 375,
          showAction: false,
        );
        expect(label, findsOneWidget);
        expect(
          find.descendant(of: header, matching: find.byType(IconButton)),
          findsNothing,
        );

        for (final inset in <bool?>[null, false]) {
          await _pumpHeading(
            tester,
            direction: direction,
            width: 375,
            inset: inset,
          );
          expect(action, findsOneWidget);
          final title = tester.getRect(label);
          final button = tester.getRect(action);
          final bounds = tester.getRect(header);
          expect(
            rtl ? title.right : title.left,
            rtl ? bounds.right : bounds.left,
            reason:
                'the label is flush at the start with inset ${inset ?? 'omitted'}',
          );
          expect(
            rtl ? button.left : button.right,
            rtl ? bounds.left : bounds.right,
          );
          expect(
            rtl ? title.left : button.left,
            greaterThanOrEqualTo(rtl ? button.right : title.right),
          );
        }
      },
    );

    for (final (width, gutter) in [(390.0, 16.0), (1440.0, 32.0)]) {
      testWidgets(
        'the section inset follows the gutter at ${width.toInt()} px in ${direction.name}',
        (
          tester,
        ) async {
          final label = find.text(_label);
          final header = find.byType(TenturaSectionHeader);
          final action = find.widgetWithIcon(IconButton, Icons.info_outline);
          double startOffset() {
            final title = tester.getRect(label);
            final bounds = tester.getRect(header);
            return rtl ? bounds.right - title.right : title.left - bounds.left;
          }

          await _pumpHeading(
            tester,
            direction: direction,
            width: width,
            showAction: false,
          );
          expect(startOffset(), 0);

          await _pumpHeading(
            tester,
            direction: direction,
            width: width,
            inset: true,
          );
          expect(tester.element(header).tt.screenHPadding, gutter);
          expect(startOffset(), gutter);
          expect(action, findsOneWidget);
          final button = tester.getRect(action);
          final bounds = tester.getRect(header);
          expect(
            rtl ? button.left - bounds.left : bounds.right - button.right,
            gutter,
          );
        },
      );
    }
  }

  testWidgets('the section heading and its action have separate semantics', (
    tester,
  ) async {
    await _pumpHeading(tester, direction: TextDirection.ltr, width: 375);
    final heading = tester.getSemantics(find.text(_label));
    expect(
      heading.getSemanticsData().flagsCollection.isHeader,
      isTrue,
    );
    expect(heading.label, _label);
    final headers = <SemanticsNode>[];
    final buttons = <SemanticsNode>[];
    void collect(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.flagsCollection.isHeader) headers.add(node);
      if (data.flagsCollection.isButton &&
          (data.label == _trailing || data.tooltip == _trailing)) {
        buttons.add(node);
      }
      node.visitChildren((child) {
        collect(child);
        return true;
      });
    }

    final semanticsOwner =
        tester.binding.renderViews.single.owner!.semanticsOwner!;
    collect(semanticsOwner.rootSemanticsNode!);
    expect(headers, [heading]);
    expect(
      buttons,
      hasLength(1),
      reason: 'the action has a named button node',
    );
    expect(buttons.single.id, isNot(heading.id));
  });

  for (final (attention, appearance) in [
    (false, 'neutral by default'),
    (true, 'attention on opt-in'),
  ]) {
    testWidgets('a section count has a badge styled $appearance', (
      tester,
    ) async {
      await pumpSurfaceWidget(
        tester,
        _theme,
        _header(count: 4, attention: attention),
      );
      final header = find.byType(TenturaSectionHeader);
      final tt = tester.element(header).tt;
      final badge = find.descendant(
        of: header,
        matching: find.byType(TenturaCountBadge),
      );
      expectCountBadge(
        tester,
        badge: badge,
        count: '4',
        background: attention ? tt.attentionCounter : tt.neutralCounter,
        foreground: attention ? tt.onAttentionCounter : tt.onNeutralCounter,
      );
    });
  }

  testWidgets('an uncounted section shows its full subtitle in muted text', (
    tester,
  ) async {
    const subtitle = 'Только приглашённые';
    await pumpSurfaceWidget(tester, _theme, _header(subtitle: subtitle));

    final header = find.byType(TenturaSectionHeader);
    final text = find.descendant(of: header, matching: find.text(subtitle));
    expect(text, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(paragraph.text.style?.color, tester.element(header).tt.textMuted);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      find.descendant(of: header, matching: find.byType(TenturaCountBadge)),
      findsNothing,
    );
  });
}
