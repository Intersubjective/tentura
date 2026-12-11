import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_group.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/features/capability/ui/widget/capability_chip_set.dart';
import 'package:tentura/features/capability/ui/widget/capability_tag_chip.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

const _transport = CapabilityTag.transport;
final _logistics = CapabilityTag.values
    .where((tag) => tag.group == CapabilityGroup.logistics)
    .toList();

Finder _chip(CapabilityTag tag) =>
    find.byKey(TestIds.key(TestIds.capabilityChip(tag.slug)));

Finder _logisticsHeader() =>
    find.text(lookupL10n(const Locale('en')).capabilityGroupLogistics);

Finder _logisticsTile() =>
    find.ancestor(of: _logisticsHeader(), matching: find.byType(ExpansionTile));

void _expectSharedLogisticsSection() {
  // Match the mounted section without assuming its future constructor.
  expect(
    find.ancestor(
      of: _logisticsHeader(),
      matching: find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == 'CapabilityGroupSection',
        description: 'CapabilityGroupSection',
      ),
    ),
    findsOneWidget,
  );
}

Future<void> _pumpPicker(
  WidgetTester tester, {
  Set<String> selected = const {},
  Set<String> automatic = const {},
  int? maxSelection,
  ValueChanged<Set<String>>? onChanged,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 1200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: CapabilityChipSet(
            selectedSlugs: selected,
            automaticSlugs: automatic,
            maxSelection: maxSelection,
            onChanged: onChanged ?? (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an empty picker opens logistics and mounts only its chips', (
    tester,
  ) async {
    await _pumpPicker(tester);

    expect(
      tester.widget<ExpansionTile>(_logisticsTile()).initiallyExpanded,
      isTrue,
    );
    expect(find.byType(FilterChip), findsNWidgets(_logistics.length));
    for (final tag in CapabilityTag.values) {
      expect(
        _chip(tag),
        tag.group == CapabilityGroup.logistics ? findsOneWidget : findsNothing,
      );
    }
    // Include offstage elements to catch chips that are mounted but hidden.
    expect(
      tester.allWidgets.whereType<FilterChip>().map((chip) => chip.key),
      unorderedEquals(
        _logistics.map((tag) => TestIds.key(TestIds.capabilityChip(tag.slug))),
      ),
    );
    _expectSharedLogisticsSection();
  });

  testWidgets('a selected transport opens logistics with a plain count', (
    tester,
  ) async {
    await _pumpPicker(tester, selected: {_transport.slug});

    final tile = _logisticsTile();
    expect(tester.widget<ExpansionTile>(tile).initiallyExpanded, isTrue);
    expect(tester.widget<FilterChip>(_chip(_transport)).selected, isTrue);
    expect(find.descendant(of: tile, matching: find.text('1')), findsOneWidget);
    expect(
      find.descendant(of: tile, matching: find.textContaining('1/')),
      findsNothing,
    );
    _expectSharedLogisticsSection();
  });

  testWidgets('an automatic transport opens logistics with a starred count', (
    tester,
  ) async {
    await _pumpPicker(tester, automatic: {_transport.slug});

    final tile = _logisticsTile();
    expect(tester.widget<ExpansionTile>(tile).initiallyExpanded, isTrue);
    expect(
      find.descendant(of: tile, matching: find.text('★ 1')),
      findsOneWidget,
    );
    final tagChip = find.ancestor(
      of: _chip(_transport),
      matching: find.byType(CapabilityTagFilterChip),
    );
    expect(tester.widget<CapabilityTagFilterChip>(tagChip).isAutomatic, isTrue);
    _expectSharedLogisticsSection();
  });

  testWidgets('at the selection limit only the chosen chip can be toggled', (
    tester,
  ) async {
    final changes = <Set<String>>[];
    await _pumpPicker(
      tester,
      selected: {_transport.slug},
      maxSelection: 1,
      onChanged: changes.add,
    );

    for (final tag in _logistics.where((tag) => tag != _transport)) {
      expect(tester.widget<FilterChip>(_chip(tag)).onSelected, isNull);
    }
    final transport = _chip(_transport);
    expect(tester.widget<FilterChip>(transport).onSelected, isNotNull);
    await tester.tap(transport);
    await tester.pumpAndSettle();

    expect(changes, [<String>{}]);
    _expectSharedLogisticsSection();
  });

  testWidgets('tapping an unselected transport reports one selection', (
    tester,
  ) async {
    final changes = <Set<String>>[];
    await _pumpPicker(tester, onChanged: changes.add);

    final transport = _chip(_transport);
    expect(tester.widget<FilterChip>(transport).selected, isFalse);
    await tester.tap(transport);
    await tester.pumpAndSettle();

    expect(changes, [
      {_transport.slug},
    ]);
    _expectSharedLogisticsSection();
  });
}
