import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';
import 'package:tentura/features/profile_view/ui/dialog/edit_capabilities_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

void main() {
  testWidgets(
    'saving a real profile writes only the viewer-visible capabilities',
    (tester) async {
      await tester.runAsync(() async {
        final sent = <WireSent>[];
        await withRemoteWire(
          {
            'CapabilitySetViewerVisible': {'capabilitySetViewerVisible': true},
            'PhantomCapabilityLabelsSet': {'phantomCapabilityLabelsSet': true},
          },
          sent,
          (remote) async {
            final sync = TestRealtimeSyncPort();
            final repository = CapabilityRepository(remote, sync);
            final getIt = GetIt.I..pushNewScope();
            getIt.registerSingleton<CapabilityRepositoryPort>(repository);
            const subjectId = 'Upeer00000001';
            const locale = Locale('en');
            final l10n = lookupL10n(locale);
            final saves = <({List<String> slugs, Set<String> automatic})>[];
            try {
              await tester.pumpWidget(
                MaterialApp(
                  builder: (_, child) => TenturaResponsiveScope(child: child!),
                  theme: TenturaTheme.light(),
                  locale: locale,
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  home: Scaffold(
                    body: Builder(
                      builder: (context) => TextButton(
                        onPressed: () => EditCapabilitiesDialog.show(
                          context,
                          subjectId: subjectId,
                          subjectName: 'Anna',
                          currentVisible: const [
                            CapabilityWithSource(
                              slug: 'storage',
                              hasManualLabel: false,
                            ),
                            CapabilityWithSource(
                              slug: 'tools',
                              hasManualLabel: true,
                            ),
                          ],
                          onSaved: (slugs, automatic) => saves.add((
                            slugs: slugs.toList(),
                            automatic: automatic.toSet(),
                          )),
                        ),
                        child: Text(l10n.profileEditLabels),
                      ),
                    ),
                  ),
                ),
              );
              await tester.tap(find.text(l10n.profileEditLabels));
              await tester.pumpAndSettle();
              final chip = find.byKey(
                TestIds.key(TestIds.capabilityChip('transport')),
              );
              expect(chip.hitTestable(), findsOneWidget);
              await tester.tap(chip);
              await tester.pumpAndSettle();
              await tester.tap(find.text(l10n.buttonSave));
              for (
                var i = 0;
                i < 80 &&
                    (saves.isEmpty ||
                        find
                            .byType(EditCapabilitiesDialog)
                            .evaluate()
                            .isNotEmpty);
                i++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 25));
                await tester.pump(const Duration(milliseconds: 25));
              }
              expect(saves, hasLength(1));
              expect(
                saves.single.slugs,
                unorderedEquals(['storage', 'tools', 'transport']),
              );
              expect(saves.single.automatic, {'storage'});
              expect(find.byType(EditCapabilitiesDialog), findsNothing);
              expect(tester.takeException(), isNull);
              expect(sent, hasLength(1));
              expect(sent.single.operationName, 'CapabilitySetViewerVisible');
              expect(
                sent.single.variables.keys,
                unorderedEquals(['subjectUserId', 'slugs']),
              );
              expect(sent.single.variables['subjectUserId'], subjectId);
              expect(
                sent.single.variables['slugs'],
                unorderedEquals(['storage', 'tools', 'transport']),
              );
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await getIt.popScope();
              await repository.dispose();
              await sync.dispose();
            }
          },
        );
      });
    },
  );
}
