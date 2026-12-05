import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura_root/domain/enums.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _anna = Profile(id: 'u-anna', displayName: 'Anna Keller');
const _boris = Profile(id: 'u-boris', displayName: 'Boris Volkov');

class _FakeProfileCubit implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'viewer', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => Stream.value(state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePresenceCubit implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => Stream.value(state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FriendsCubitStub extends Fake implements FriendsCubit {
  _FriendsCubitStub(this._state);

  FriendsState _state;

  @override
  FriendsState get state => _state;

  @override
  Stream<FriendsState> get stream => Stream.value(_state);

  @override
  Future<void> fetch({bool showLoading = true, bool showError = true}) async {}
}

class _PeopleSearchHarness extends StatefulWidget {
  const _PeopleSearchHarness({
    required this.friendsCubit,
    required this.locale,
    required this.width,
  });

  final _FriendsCubitStub friendsCubit;
  final Locale locale;
  final double width;

  @override
  State<_PeopleSearchHarness> createState() => _PeopleSearchHarnessState();
}

class _PeopleSearchHarnessState extends State<_PeopleSearchHarness> {
  var _searchOpen = true;
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => ScreenCubit.local(FakeUiEffectPort())),
        BlocProvider<ProfileCubit>.value(value: _FakeProfileCubit()),
        BlocProvider<PresenceCubit>.value(value: _FakePresenceCubit()),
      ],
      child: MaterialApp(
        theme: TenturaTheme.light(),
        locale: widget.locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(size: Size(widget.width, 800)),
          child: TenturaResponsiveScope(
            child: Scaffold(
              floatingActionButton: FloatingActionButton(
                key: const Key('harness.rebuild'),
                onPressed: () => setState(() {}),
                child: const Icon(Icons.refresh),
              ),
              body: FriendsListBody(
                friendsCubit: widget.friendsCubit,
                peopleSearchOpen: _searchOpen,
                peopleSearchController: _controller,
                onClosePeopleSearch: () => setState(() => _searchOpen = false),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _pumpHarness(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  double width = 375,
}) async {
  final cubit = _FriendsCubitStub(
    FriendsState(
      friends: {'u-anna': _anna, 'u-boris': _boris},
      firstLoadDone: true,
    ),
  );
  if (width == kPhoneSurface.width) {
    await usePhoneSurface(tester);
  } else {
    await tester.binding.setSurfaceSize(Size(width, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  await tester.pumpWidget(
    _PeopleSearchHarness(friendsCubit: cubit, locale: locale, width: width),
  );
  await tester.pumpAndSettle();
}

Finder get _searchField => find.byKey(const Key('friends.people_search.field'));

void main() {
  group('Friends people search', () {
    testWidgets('typing filters the list by display name', (tester) async {
      await _pumpHarness(tester);
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsOneWidget);

      await tester.enterText(_searchField, 'bor');
      await tester.pump();

      expect(find.text('Anna Keller'), findsNothing);
      expect(find.text('Boris Volkov'), findsOneWidget);
    });

    testWidgets('clear button empties the field and list', (tester) async {
      await _pumpHarness(tester);
      await tester.enterText(_searchField, 'anna');
      await tester.pump();
      expect(find.text('Boris Volkov'), findsNothing);

      await tester.tap(find.byKey(const Key('friends.people_search.clear')));
      await tester.pump();
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsOneWidget);
    });

    testWidgets('typed text survives a parent rebuild', (tester) async {
      await _pumpHarness(tester);
      await tester.enterText(_searchField, 'keller');
      await tester.pump();
      expect(find.text('Boris Volkov'), findsNothing);

      await tester.tap(find.byKey(const Key('harness.rebuild')));
      await tester.pump();

      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'keller',
      );
      expect(find.text('Anna Keller'), findsOneWidget);
      expect(find.text('Boris Volkov'), findsNothing);
    });

    testWidgets('system back closes the search field', (tester) async {
      await _pumpHarness(tester);
      expect(_searchField, findsOneWidget);

      final handled = await tester.binding.handlePopRoute();
      await tester.pump();
      expect(handled, isTrue);
      expect(_searchField, findsNothing);
    });

    testWidgets('no match copy at 375×667 ru', (tester) async {
      final ru = lookupL10n(const Locale('ru'));
      await _pumpHarness(tester, locale: const Locale('ru'));
      await tester.enterText(_searchField, 'zzz');
      await tester.pump();

      expect(find.text(ru.friendsPeopleSearchNoMatch), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('filters at desktop width', (tester) async {
      await _pumpHarness(tester, width: 1024);
      await tester.enterText(_searchField, 'anna');
      await tester.pump();
      expect(find.text('Boris Volkov'), findsNothing);
      expect(find.text('Anna Keller'), findsOneWidget);
    });
  });
}
