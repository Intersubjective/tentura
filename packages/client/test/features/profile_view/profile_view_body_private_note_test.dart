import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/person_sheet_test_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

void main() {
  group('private note on another person profile (#1533)', () {
    Future<void> pumpSubject(
      WidgetTester tester, {
      required Profile subject,
      required Profile viewer,
    }) async {
      await usePhoneSurface(tester);
      final viewCubit = _FakeProfileViewCubit(ProfileViewState(profile: subject));
      final screenCubit = ScreenCubit(FakeUiEffectPort());
      addTearDown(viewCubit.close);
      addTearDown(screenCubit.close);
      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: personSheetLocale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ProfileViewCubit>.value(value: viewCubit),
                BlocProvider<ProfileCubit>(
                  create: (_) => _ViewerCubit(viewer),
                ),
                BlocProvider<ScreenCubit>.value(value: screenCubit),
              ],
              child: const Scaffold(
                body: CustomScrollView(
                  slivers: [ProfileViewBody()],
                ),
              ),
            ),
          ),
        ),
      );
      await settlePersonSheet(tester);
    }

    testWidgets('non-connected profile shows note editor; save hits wire', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const stranger = Profile(id: 'U-stranger', displayName: 'Stranger');
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'PersonNote': {
            'personNote': [
              {
                '__typename': 'PersonNoteSection',
                'body': '',
                'subjectPhantomId': null,
                'phantomName': null,
              },
            ],
          },
          'PersonNoteUpsert': {'personNoteUpsert': true},
        },
        sent,
        (remote) async {
          GetIt.I.registerSingleton<PersonNoteRepositoryPort>(
            PersonNoteRepository(remote),
          );
          addTearDown(
            () => GetIt.I.unregister<PersonNoteRepositoryPort>(),
          );
          await pumpSubject(tester, subject: stranger, viewer: viewer);
          expect(find.byType(PersonNotesBlock), findsOneWidget);
          expect(
            tester.widget<PersonNotesBlock>(find.byType(PersonNotesBlock)).subject.id,
            stranger.id,
          );
          await tester.enterText(personNoteField, 'встречались на митапе');
          await tester.pump();
          await tester.tap(personNoteSave);
          await settlePersonSheet(tester);
          expect(
            sent.where((c) => c.operationName == 'PersonNoteUpsert'),
            isNotEmpty,
          );
          expect(
            sent.lastWhere((c) => c.operationName == 'PersonNoteUpsert').variables,
            containsPair('subjectUserId', stranger.id),
          );
        },
      );
    });

    testWidgets('connected profile shows note editor', (tester) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const friend = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        myVote: 1,
        subjectExplicitlyTrustsViewer: true,
      );
      GetIt.I.registerSingleton<PersonNoteRepositoryPort>(_NoopNotes());
      addTearDown(() => GetIt.I.unregister<PersonNoteRepositoryPort>());
      await pumpSubject(tester, subject: friend, viewer: viewer);
      expect(find.byType(PersonNotesBlock), findsOneWidget);
    });

    testWidgets('own profile has no note block', (tester) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      GetIt.I.registerSingleton<PersonNoteRepositoryPort>(_NoopNotes());
      addTearDown(() => GetIt.I.unregister<PersonNoteRepositoryPort>());
      await pumpSubject(tester, subject: viewer, viewer: viewer);
      expect(find.byType(PersonNotesBlock), findsNothing);
    });
  });
}

final class _FakeProfileViewCubit extends Cubit<ProfileViewState>
    implements ProfileViewCubit {
  _FakeProfileViewCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _ViewerCubit implements ProfileCubit {
  _ViewerCubit(Profile profile) : _state = ProfileState(profile: profile);

  final ProfileState _state;

  @override
  ProfileState get state => _state;

  @override
  Stream<ProfileState> get stream => Stream.value(_state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _NoopNotes implements PersonNoteRepositoryPort {
  @override
  Future<List<PersonNoteSection>> read(PersonNoteSubject subject) async => [
    (body: '', mergedFrom: null),
  ];

  @override
  Future<void> save(PersonNoteSubject subject, String body) async {}

  @override
  Future<List<PersonNoteSubject>> search(String query) async => const [];
}
