import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/people_tags/ui/widget/people_tag_person_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/person_list_row_expectations.dart';

Future<void> _pumpRow(WidgetTester tester, TenturaListRow row) =>
    tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Scaffold(body: row),
      ),
    );

void main() {
  for (final width in [320.0, 375.0]) {
    testWidgets('person name and two actions at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pumpRow(
        tester,
        TenturaListRow.person(
          leading: const SizedBox.square(dimension: 40),
          title: const Text(longRussianPersonName, maxLines: 2),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
              IconButton(onPressed: () {}, icon: const Icon(Icons.more_vert)),
            ],
          ),
        ),
      );
      final name = find.text(longRussianPersonName);
      final element = tester.element(name);
      final tt = element.tt;
      expect(
        DefaultTextStyle.of(element).style.fontSize,
        TenturaText.titleSmall(tt.text).fontSize,
      );
      final rect = tester.getRect(name);
      expect(rect.left, tt.screenHPadding + tt.avatarSize + tt.avatarTextGap);
      expect(rect.width, greaterThanOrEqualTo(width - 180));
      expect(
        rect.right,
        lessThanOrEqualTo(
          tester
              .getTopLeft(
                find.byType(IconButton).first,
              )
              .dx,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('selecting a row keeps the focus and state inside it', (
    tester,
  ) async {
    Future<void> pumpSelection(bool selected) => _pumpRow(
      tester,
      TenturaListRow(
        title: const Text('Ivan'),
        selected: selected,
        onTap: () {},
        trailing: Checkbox(value: selected, onChanged: (_) {}),
      ),
    );
    await pumpSelection(false);
    final checkbox = tester.state(find.byType(Checkbox));
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(Checkbox),
          matching: find.byType(CustomPaint),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus;

    await pumpSelection(true);
    expect(tester.state(find.byType(Checkbox)), same(checkbox));
    expect(FocusManager.instance.primaryFocus, same(focused));
  });

  testWidgets(
    'person list row paints and announces selection only when selected',
    (
      tester,
    ) async {
      Future<void> pumpSelection(bool selected) => _pumpRow(
        tester,
        TenturaListRow(title: const Text('Ivan'), selected: selected),
      );
      final row = find.byType(TenturaListRow);

      await pumpSelection(true);
      final fill = tester.element(row).tt.selection;
      expect(row, paints..rrect(color: fill, style: PaintingStyle.fill));
      expect(
        tester.getSemantics(row).flagsCollection.isSelected,
        Tristate.isTrue,
      );

      await pumpSelection(false);
      expect(row, isNot(paints..rrect(color: fill, style: PaintingStyle.fill)));
      expect(
        tester.getSemantics(row).flagsCollection.isSelected,
        isNot(Tristate.isTrue),
      );
    },
  );

  testWidgets('person list row speaks the explicit label exactly', (
    tester,
  ) async {
    await _pumpRow(
      tester,
      const TenturaListRow(
        leading: Text('I'),
        title: Text('Ivan'),
        subtitle: Text('Via an invite'),
        semanticsLabel: 'Ivan, blocked',
      ),
    );

    expect(
      tester.getSemantics(find.byType(TenturaListRow)).label,
      'Ivan, blocked',
    );
  });

  testWidgets(
    'person list row with only a title uses its inset and has no tap target',
    (
      tester,
    ) async {
      const name = 'Ivan';
      await _pumpRow(tester, const TenturaListRow(title: Text(name)));

      final row = find.byType(TenturaListRow);
      final title = find.text(name);
      expect(tester.getSemantics(row).label, contains(name));
      expect(
        tester.getTopLeft(title).dx - tester.getTopLeft(row).dx,
        tester.element(row).tt.screenHPadding,
      );
      expect(
        tester.getSize(row).height,
        greaterThanOrEqualTo(
          TenturaSpacing.interactiveMinConstraints.minHeight,
        ),
      );
      expect(
        find.descendant(of: row, matching: find.byType(InkWell)),
        findsNothing,
      );
    },
  );

  testWidgets(
    'person list row puts the secondary slots below the title and between the side slots',
    (
      tester,
    ) async {
      const leadingKey = Key('leading');
      const trailingKey = Key('trailing');
      await _pumpRow(
        tester,
        const TenturaListRow(
          leading: SizedBox(key: leadingKey, width: 24, height: 24),
          title: Text('Ivan'),
          subtitle: Text('Blocked'),
          supporting: Text('Via an invite'),
          trailing: SizedBox(key: trailingKey, width: 24, height: 24),
        ),
      );

      final title = tester.getRect(find.text('Ivan'));
      final subtitle = tester.getRect(find.text('Blocked'));
      final supporting = tester.getRect(find.text('Via an invite'));
      final leading = tester.getRect(find.byKey(leadingKey));
      final trailing = tester.getRect(find.byKey(trailingKey));
      expect(
        title.left - leading.right,
        tester.element(find.byType(TenturaListRow)).tt.avatarTextGap,
      );
      expect(subtitle.top, greaterThanOrEqualTo(title.bottom));
      expect(supporting.top, greaterThanOrEqualTo(subtitle.bottom));
      expect(trailing.left, greaterThan(title.right));
    },
  );

  testWidgets('person list row invokes its tap callback once', (tester) async {
    var taps = 0;
    await _pumpRow(
      tester,
      TenturaListRow(title: const Text('Ivan'), onTap: () => taps++),
    );

    final row = find.byType(TenturaListRow);
    expect(
      find.descendant(of: row, matching: find.byType(InkWell)),
      findsOneWidget,
    );
    expect(taps, 0);
    await tester.tap(find.text('Ivan'));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('person list row announces a plain title without a tap target', (
    tester,
  ) async {
    const name = 'Ivan';
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(
          body: PeopleTagPersonRow(
            id: 'Uivan',
            profile: Profile(id: 'Uivan', displayName: name),
          ),
        ),
      ),
    );

    final keyedRow = find.byKey(const Key('people-tag-person-Uivan'));
    expect(find.text(name), findsOneWidget);
    final sharedRow = sharedPersonRow(keyedRow);
    expect(sharedRow, findsExactly(1));
    expect(tester.getSemantics(sharedRow).label, contains(name));
    expect(
      tester.getSize(sharedRow).height,
      greaterThanOrEqualTo(TenturaSpacing.interactiveMinConstraints.minHeight),
    );
    expect(
      find.descendant(of: sharedRow, matching: find.byType(InkWell)),
      findsNothing,
    );
  });
}
