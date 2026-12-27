import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/beacon/ui/widget/coordination_ui.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/show_more_text.dart';

import 'people_section_finders.dart';

class _FakePlatformRepository implements PlatformRepositoryPort {
  Uri? launchedUserLink;

  @override
  Future<String> getAppVersion() async => 'test';

  @override
  Future<String> getStringFromClipboard() async => '';

  @override
  Future<void> launchUri(Uri uri) async {}

  @override
  Future<void> launchUserLink(Uri uri) async {
    launchedUserLink = uri;
  }
}

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'me', displayName: 'Me'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('en'),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
        BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
      ],
      child: Scaffold(body: child),
    ),
  );
}

TimelineHelpOffer _helpOffer({
  required String userId,
  String? helpType,
  String? roleLabel,
  String message = '',
  bool isWithdrawn = false,
  CoordinationResponseType? coordinationResponse,
  int? roomAccess,
  HelpOfferAdmissionAction? admissionAction,
  String? lastDeclineReason,
  String? lastRemoveReason,
  int offerKind = 0,
}) {
  final t = DateTime.utc(2025);
  return TimelineHelpOffer(
    user: Profile(id: userId, displayName: 'Help Offerer'),
    message: message,
    createdAt: t,
    updatedAt: t,
    helpType: helpType,
    roleLabel: roleLabel,
    isWithdrawn: isWithdrawn,
    coordinationResponse: coordinationResponse,
    roomAccess: roomAccess,
    admissionAction: admissionAction,
    lastDeclineReason: lastDeclineReason,
    lastRemoveReason: lastRemoveReason,
    offerKind: offerKind,
  );
}

void main() {
  late _FakePlatformRepository platform;

  setUp(() async {
    await GetIt.I.reset();
    platform = _FakePlatformRepository();
    GetIt.I.registerSingleton<PlatformRepositoryPort>(platform);
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  test('helpOfferTypeSlugs parses JSON array or single slug', () {
    expect(helpOfferTypeSlugs('["money","time"]'), ['money', 'time']);
    expect(helpOfferTypeSlugs('money'), ['money']);
    expect(helpOfferTypeSlugs('  '), isEmpty);
    expect(helpOfferTypeSlugs(null), isEmpty);
  });

  testWidgets('known help_type renders read-only RawChip with l10n label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', helpType: 'money'),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(RawChip, 'Money'), findsOneWidget);
    final chip = tester.widget<RawChip>(
      find.widgetWithText(RawChip, 'Money'),
    );
    expect(chip.onPressed, isNull);
  });

  testWidgets('unknown help_type wire renders plain RawChip label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', helpType: 'legacy_unknown_key'),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FilterChip), findsNothing);
    expect(
      find.widgetWithText(RawChip, 'legacy_unknown_key'),
      findsOneWidget,
    );
  });

  testWidgets('JSON-encoded help_type array renders one chip per slug', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            helpType: '["money","time"]',
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(RawChip, 'Money'), findsOneWidget);
    expect(find.widgetWithText(RawChip, 'Time'), findsOneWidget);
    expect(find.byType(RawChip), findsNWidgets(2));
  });

  testWidgets('null help_type hides capability row', (tester) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1'),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FilterChip), findsNothing);
    expect(find.byType(RawChip), findsNothing);
    expect(find.text('Active'), findsNothing);
  });

  testWidgets('withdrawn help offer shows Withdrawn, not Active', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', isWithdrawn: true),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Withdrawn'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
  });

  testWidgets(
    'viewer help offer shows You in primary accent, no mine row',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          HelpOfferTile(
            helpOffer: _helpOffer(userId: 'me'),
            beaconId: 'B1',
            beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
            beaconAuthorId: 'auth',
            isMine: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('You'), findsOneWidget);
      expect(find.text('mine'), findsNothing);
      final theme = Theme.of(tester.element(find.text('You')));
      final text = tester.widget<Text>(find.text('You'));
      expect(text.style?.color, theme.colorScheme.primary);
      expect(text.style?.fontWeight, FontWeight.w600);
    },
  );

  testWidgets('author view pending review shows accept and decline actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1'),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isAuthorView: true,
          onAccept: () {},
          onDecline: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    expect(find.textContaining('Adds '), findsNothing);
    expect(find.text('Declines offer; no discussion access'), findsNothing);
    expect(find.text('Set coordination signal'), findsNothing);
  });

  testWidgets('committer sees declined reason without actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'me',
            admissionAction: HelpOfferAdmissionAction.decline,
            lastDeclineReason: 'Wrong fit',
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isMine: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Declined: Wrong fit'), findsOneWidget);
    final text = tester.widget<Text>(
      find.text('Declined: Wrong fit'),
    );
    expect(text.style?.color, TenturaTokens.light.danger);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Decline'), findsNothing);
  });

  // #362: the helper's own admitted card said "Can read this
  // discussion" twice; the first line is the admission, like the author's.
  testWidgets('admitted committer sees each admission line once', (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'me',
            roomAccess: RoomAccessBits.admitted,
            admissionAction: HelpOfferAdmissionAction.accept,
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isMine: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferAdmittedLabel), findsOneWidget);
    expect(find.text(l10n.helpOfferCanReadChat), findsOneWidget);
  });

  testWidgets('message link opens via launchUserLink', (tester) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            message: 'See https://example.com for details',
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final richTextFinder = find
        .descendant(
          of: find.byType(ShowMoreText),
          matching: find.byType(RichText),
        )
        .first;
    final richText = tester.widget<RichText>(richTextFinder);
    final renderParagraph =
        tester.element(richTextFinder).renderObject! as RenderParagraph;
    final text = richText.text.toPlainText();
    final linkStart = text.indexOf('https://');
    final boxes = renderParagraph.getBoxesForSelection(
      TextSelection(baseOffset: linkStart, extentOffset: linkStart + 1),
    );
    final point = renderParagraph.localToGlobal(boxes.first.toRect().center);

    await tester.tapAt(point);
    await tester.pumpAndSettle();

    expect(platform.launchedUserLink, Uri.parse('https://example.com'));
  });

  testWidgets('author view shows personal note without opening Chat (#160)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            message: 'I can sew the costume',
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isAuthorView: true,
          onAccept: () {},
          onDecline: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('I can sew the costume'), findsOneWidget);
    expect(find.byType(ShowMoreText), findsOneWidget);
  });

  testWidgets('role editor shown for self when onEditRole set', (tester) async {
    var edited = false;
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'me', roleLabel: 'driver'),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isMine: true,
          onEditRole: () => edited = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Role: driver'), findsOneWidget);
    expect(find.text('Edit role'), findsNothing);
    await openPersonCardMenu(tester);
    await tester.tap(find.text('Edit role'));
    await tester.pumpAndSettle();
    expect(edited, isTrue);
  });

  testWidgets('an author can set a role for an admitted helper', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            roleLabel: '',
            roomAccess: RoomAccessBits.admitted,
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isAuthorView: true,
          onEditRole: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Role'), findsNothing);
    expect(find.text('No role yet'), findsNothing);
    await openPersonCardMenu(tester);
    expect(find.text('Set a role'), findsOneWidget);
  });

  testWidgets("an admitted helper's card says one status; the details and "
      'actions stand in its menu', (tester) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            roleLabel: '',
            roomAccess: RoomAccessBits.admitted,
            admissionAction: HelpOfferAdmissionAction.accept,
          ),
          participant: BeaconParticipant(
            id: 'p1',
            beaconId: 'B1',
            userId: 'c1',
            role: BeaconParticipantRoleBits.helper,
            status: BeaconParticipantStatusBits.committed,
            roomAccess: RoomAccessBits.admitted,
            createdAt: DateTime.utc(2025),
            updatedAt: DateTime.utc(2025),
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isAuthorView: true,
          onEditRole: () {},
          onReleaseCommitment: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.beaconPeopleStatusHelping), findsOneWidget);
    final details = [
      l10n.helpOfferAdmittedLabel,
      l10n.helpOffererForwardPathTooltip,
      l10n.helpOfferRoleLabelSetAction,
      l10n.helpOfferReleaseCommitment,
    ];
    for (final entry in details) {
      expect(find.text(entry), findsNothing, reason: entry);
    }
    await openPersonCardMenu(tester);
    for (final entry in details) {
      expect(find.text(entry), findsOneWidget, reason: entry);
    }
  });

  testWidgets('role editor hidden for observer without onEditRole', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', roleLabel: 'nav'),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Role: nav'), findsOneWidget);
    await openPersonCardMenu(tester);
    expect(find.text('Edit role'), findsNothing);
    expect(find.text('Set a role'), findsNothing);
  });

  testWidgets('withdrawn offer shows role read-only', (tester) async {
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            roleLabel: 'was driver',
            isWithdrawn: true,
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isMine: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Role: was driver'), findsOneWidget);
    expect(find.byType(PersonMenuButton), findsNothing);
    expect(find.text('Edit role'), findsNothing);
  });

  testWidgets('primary offer shows no backup badge or hint', (tester) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', offerKind: 0),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferBackupBadge), findsNothing);
    expect(find.text(l10n.helpOfferBackupHint), findsNothing);
  });

  testWidgets('backup offer shows badge and non-admitted hint', (tester) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', offerKind: 1),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferBackupBadge), findsOneWidget);
    expect(find.text(l10n.helpOfferBackupHint), findsOneWidget);
    expect(find.text(l10n.helpOffersTabNoAuthorLabelYet), findsNothing);
  });

  testWidgets('backup isMine uses self hint and hides author-review footer', (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'me', offerKind: 1),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isMine: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferBackupHintMine), findsOneWidget);
    expect(find.text(l10n.helpOfferBackupHint), findsNothing);
    expect(find.text(l10n.helpOffersTabNoAuthorLabelYet), findsNothing);
  });

  testWidgets('admitted backup shows short hint and discussion access', (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            offerKind: 1,
            roomAccess: RoomAccessBits.admitted,
            admissionAction: HelpOfferAdmissionAction.accept,
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferBackupHintAdmitted), findsOneWidget);
    expect(find.text(l10n.helpOfferBackupHint), findsNothing);
    await openPersonCardMenu(tester);
    expect(find.text(l10n.helpOfferCanReadChat), findsOneWidget);
  });

  testWidgets('withdrawn backup hides badge and hint', (tester) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(
            userId: 'c1',
            offerKind: 1,
            isWithdrawn: true,
          ),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferBackupBadge), findsNothing);
    expect(find.text(l10n.helpOfferBackupHint), findsNothing);
  });

  testWidgets('author backup without Accept shows author note', (tester) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', offerKind: 1),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          isAuthorView: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferBackupAuthorNote), findsOneWidget);
  });

  testWidgets('showBackupHint false suppresses per-card hint', (tester) async {
    final l10n = lookupL10n(const Locale('en'));
    await tester.pumpWidget(
      _wrap(
        HelpOfferTile(
          helpOffer: _helpOffer(userId: 'c1', offerKind: 1),
          beaconId: 'B1',
          beaconAuthor: const Profile(id: 'auth', displayName: 'Author'),
          beaconAuthorId: 'auth',
          showBackupHint: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.helpOfferBackupBadge), findsOneWidget);
    expect(find.text(l10n.helpOfferBackupHint), findsNothing);
  });
}
