import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'room_body_harness.dart';

const collageBlurHash = 'LEHV6nWB2yk8pyo0adR*.7kCMdnj';
const collagePostAuthor = Profile(id: 'Uphotoauthor', displayName: 'Анна');
const collagePostRootId = 'Mphoto-root';
const collagePostBody = 'Фотографии с прогулки';
const collagePostPin = RoomPostRootPin(
  messageId: collagePostRootId,
  excerpt: collagePostBody,
  startedBy: 'Анна',
);
final collagePostDate = DateTime.utc(2026, 9, 3, 12);

List<RoomMessageAttachment> collageAttachments(int count) => [
  for (var index = 0; index < count; index++)
    RoomMessageAttachment(
      id: 'a-$index',
      kind: BeaconRoomMessageAttachmentKind.image,
      position: index,
      mime: 'image/jpeg',
      sizeBytes: 2400,
      imageId: 'photo-$index',
      imageAuthorId: collagePostAuthor.id,
      width: 400,
      height: 300,
    ),
];

RoomMessage collagePostMessage(int count, {String blurHash = ''}) =>
    RoomMessage(
      id: collagePostRootId,
      beaconId: 'Bphoto-post',
      authorId: collagePostAuthor.id,
      author: collagePostAuthor,
      body: collagePostBody,
      createdAt: collagePostDate,
      attachments: [
        for (final image in collageAttachments(count))
          image.copyWith(blurHash: blurHash),
      ],
    );

Finder photoCollageIn(Finder surface) => find.descendant(
  of: surface,
  matching: find.byType(TenturaPhotoCollage),
);

Finder photoCollageTiles(Finder collage) => find.descendant(
  of: collage,
  matching: find.byType(TenturaPhoto),
);

Future<void> pumpPostCollageRoot(
  WidgetTester tester,
  int count, {
  String blurHash = '',
}) => pumpCollageRootWithAttachments(
  tester,
  collagePostMessage(count, blurHash: blurHash).attachments,
);

Future<void> pumpCollageRootWithAttachments(
  WidgetTester tester,
  List<RoomMessageAttachment> attachments,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: const Locale('en'),
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 360,
              child: PostRootPinCard(
                pin: collagePostPin,
                collapsed: false,
                presentation: PostRootPresentation.page,
                rootMessage: collagePostMessage(
                  0,
                ).copyWith(attachments: attachments),
                now: collagePostDate,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> pumpCollageReply(
  WidgetTester tester,
  List<RoomMessageAttachment> attachments,
) async {
  const viewer = Profile(id: 'Ureplyviewer', displayName: 'Reader');
  final message = collagePostMessage(2).copyWith(
    id: 'Mphoto-reply',
    body: 'Here are my photos',
    replyToMessageId: collagePostRootId,
    attachments: attachments,
  );
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(
          value: RoomBodyHarnessProfileCubit(viewer),
        ),
        BlocProvider<PresenceCubit>.value(
          value: RoomBodyHarnessPresenceCubit(),
        ),
      ],
      child: MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: RoomMessageTile(
              message: message,
              myProfile: viewer,
              onToggleReaction: (_, _) async {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> pumpCollagePinnedFact(
  WidgetTester tester,
  List<RoomMessageAttachment> attachments,
) async {
  final fact = BeaconFactCard(
    id: 'Ftrail-conditions',
    beaconId: 'Btrail-post',
    factText: 'Trail conditions after the rain',
    visibility: BeaconFactCardVisibilityBits.public,
    pinnedBy: collagePostAuthor.id,
    createdAt: collagePostDate,
    status: BeaconFactCardStatusBits.active,
    attachments: attachments,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 360,
              child: Builder(
                builder: (context) => BeaconPinnedFactCard(
                  fact: fact,
                  l10n: L10n.of(context)!,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
