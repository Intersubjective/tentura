import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_attachment_preview_strip.dart';
import 'package:tentura/features/capability/ui/widget/capability_tag_chip.dart';
import 'package:tentura/features/capability/ui/widget/removable_capability_chips.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../support/phone_surface.dart';

Future<void> _pump(WidgetTester tester, Widget body) => tester.pumpWidget(
  MaterialApp(
    locale: const Locale('ru'),
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: TenturaResponsiveScope(child: Scaffold(body: body)),
  ),
);

void main() {
  group('Component styling', () {
    testWidgets('removable file and capability chips have 48 px targets', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final removed = <String>[];
      await _pump(
        tester,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RemovableCapabilityChips(
              slugs: const {'money'},
              onRemove: removed.add,
            ),
            PendingAttachmentPreview(
              upload: const RoomPendingUpload.saved(
                attachmentId: 'draft',
                fileName: 'Черновик.txt',
                mimeType: 'text/plain',
              ),
              onRemove: () => removed.add('composer file'),
            ),
            FactAttachmentPreviewStrip(
              existing: const [
                RoomMessageAttachment(
                  id: 'existing',
                  kind: BeaconRoomMessageAttachmentKind.file,
                  position: 0,
                  mime: 'text/plain',
                  sizeBytes: 2,
                  fileName: 'Факт.txt',
                ),
              ],
              pending: [
                (
                  bytes: Uint8List(2),
                  fileName: 'Новый.txt',
                  mimeType: 'text/plain',
                ),
              ],
              onRemoveExisting: (index) => removed.add('existing file $index'),
              onRemovePending: (index) => removed.add('pending file $index'),
            ),
          ],
        ),
      );

      final chips = find.byType(InputChip);
      final sizes = <Size>[];
      expect(chips, findsNWidgets(4));
      for (var index = 0; index < 4; index++) {
        final chip = chips.at(index);
        final deleteIcon = find.descendant(
          of: chip,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Icon &&
                (widget.icon == Icons.clear || widget.icon == Icons.close),
          ),
        );
        await tester.ensureVisible(deleteIcon);
        final region = tester.getRect(chip);
        sizes.add(region.size);
        await tester.tapAt(
          Offset(tester.getCenter(deleteIcon).dx, region.top + 1),
        );
        await tester.pump();
      }

      expect(removed, [
        'money',
        'composer file',
        'existing file 0',
        'pending file 0',
      ]);
      expect(
        sizes.map((size) => size.shortestSide),
        everyElement(greaterThanOrEqualTo(48)),
        reason:
            'Capability, composer file, existing fact file and pending fact file',
      );
    });

    testWidgets(
      'capability icon chips can be activated across a 48 px target',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        var activated = 0;
        await _pump(
          tester,
          Builder(
            builder: (context) => CapabilityTagIconChip(
              tag: CapabilityTag.transport,
              l10n: L10n.of(context)!,
              onTap: () => activated++,
            ),
          ),
        );

        final chip = find.descendant(
          of: find.byType(CapabilityTagIconChip),
          matching: find.byType(InkWell),
        );
        expect(chip, findsOneWidget);
        final region = tester.getRect(chip);
        await tester.tapAt(region.topCenter + const Offset(0, 1));
        expect(activated, 1);
        expect(region.size.shortestSide, greaterThanOrEqualTo(48));
      },
    );
  });
}
