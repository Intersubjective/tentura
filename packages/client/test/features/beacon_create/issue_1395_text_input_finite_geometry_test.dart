// Refs #1395: focusing beacon-create text fields must not produce a non-finite
// render size or transform (web text-input channel JSON encoding).

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _desktop = Size(1280, 800);
const _locales = [Locale('en'), Locale('ru')];
const _sizes = <String, Size>{'375x667': kPhoneSurface, 'desktop': _desktop};

void assertEditableGeometryFinite(WidgetTester tester, Finder field) {
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  expect(editable, findsOneWidget);
  final box = tester.renderObject<RenderBox>(editable);
  expect(box.hasSize, isTrue);
  final size = box.size;
  expect(size.width.isFinite, isTrue);
  expect(size.height.isFinite, isTrue);
  expect(size.width, greaterThan(0));
  expect(size.height, greaterThan(0));
  final transform = box.getTransformTo(null);
  for (var row = 0; row < 4; row++) {
    for (var col = 0; col < 4; col++) {
      final v = transform.storage[row * 4 + col];
      expect(v.isFinite, isTrue, reason: 'transform[$row,$col]=$v');
    }
  }
}

const _requirementsRowKey = Key('BeaconCreate.RequirementsRow');

Finder _sheet() => find.byType(DraggableScrollableSheet);

void main() {
  late BeaconCreateCubit cubit;

  setUp(() {
    GetIt.I.registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'));
    cubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
  });

  tearDown(() async {
    await cubit.close();
    await GetIt.I.reset();
  });

  Future<void> pumpInfoTab(
    WidgetTester tester, {
    required Locale locale,
    required Size size,
  }) async {
    if (size == kPhoneSurface) {
      await usePhoneSurface(tester);
    } else {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => TenturaResponsiveScope(child: child!),
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: BlocProvider<BeaconCreateCubit>.value(
            value: cubit,
            child: const Form(child: InfoTab()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final locale in _locales) {
    for (final entry in _sizes.entries) {
      testWidgets(
        'info tab title and description keep finite geometry (${entry.key}, ${locale.languageCode})',
        (tester) async {
          await pumpInfoTab(tester, locale: locale, size: entry.value);

          final title = find.byKey(TestIds.key(TestIds.requestTitle));
          final description = find.byKey(
            TestIds.key(TestIds.requestDescription),
          );
          expect(title, findsOneWidget);
          expect(description, findsOneWidget);
          final descriptionEditable = tester.widget<EditableText>(
            find.descendant(
              of: description,
              matching: find.byType(EditableText),
            ),
          );
          expect(
            descriptionEditable.maxLines,
            isNotNull,
            reason:
                'description in a ListView must not use unbounded maxLines:null '
                'on web (text-input size/transform channel #1395)',
          );
          expect(descriptionEditable.maxLines!, greaterThanOrEqualTo(4));

          await tester.tap(title);
          await tester.pump();
          assertEditableGeometryFinite(tester, title);

          await tester.enterText(title, 'Нужна помощь с переездом');
          cubit.revealValidationHints();
          await tester.pump();
          assertEditableGeometryFinite(tester, title);

          await tester.tap(description);
          await tester.pump();
          assertEditableGeometryFinite(tester, description);

          await tester.enterText(
            description,
            'Коробки уже упакованы.\nНужна машина на воскресенье.',
          );
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            assertEditableGeometryFinite(tester, description);
          }
        },
      );

      testWidgets(
        'requirements search field keeps finite geometry (${entry.key}, ${locale.languageCode})',
        (tester) async {
          await pumpInfoTab(tester, locale: locale, size: entry.value);
          await tester.tap(find.byKey(_requirementsRowKey));
          await tester.pumpAndSettle();
          expect(_sheet(), findsOneWidget);

          final search = find.descendant(
            of: _sheet(),
            matching: find.descendant(
              of: find.byType(TenturaSearchField),
              matching: find.byType(TextField),
            ),
          );
          await tester.scrollUntilVisible(
            search,
            64,
            scrollable: find
                .descendant(
                  of: _sheet(),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          await tester.tap(search);
          await tester.pump();
          assertEditableGeometryFinite(tester, search);
          await tester.enterText(search, 'перевод');
          await tester.pump();
          assertEditableGeometryFinite(tester, search);
        },
      );
    }
  }
}
