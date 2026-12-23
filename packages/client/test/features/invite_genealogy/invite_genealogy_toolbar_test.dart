import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/graph/domain/entity/graph_mode.dart';
import 'package:tentura/features/graph/ui/bloc/graph_cubit.dart';
import 'package:tentura/features/invite_genealogy/ui/widget/invite_genealogy_title.dart';
import 'package:tentura/features/graph/ui/widget/graph_app_bar_actions.dart';
import 'package:tentura/features/graph/ui/widget/graph_scaffold.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../graph/scene_layout_test_support.dart';

class _ViewerCubit extends Cubit<ProfileState> implements ProfileCubit {
  _ViewerCubit() : super(const ProfileState(profile: _viewer));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _viewer = Profile(
  id: 'Uviewer',
  displayName: 'Viewer',
  score: 3,
  rScore: 3,
);

class _StubGraphCubit extends Cubit<GraphState> implements GraphCubit {
  _StubGraphCubit()
    : super(const GraphState(me: _viewer, focus: '', isAnimated: false));

  @override
  final bool genealogyMode = true;

  @override
  final String? forwardsGraphBeaconId = null;

  @override
  GraphMode get mode => GraphMode.genealogy;

  @override
  final graphController = testGraphController();

  @override
  Set<String> get forwardsRootIds => const {};

  @override
  bool get canPopFocus => false;

  @override
  String get originNodeId => _viewer.id;

  @override
  List<String> get focusPath => [_viewer.id];

  @override
  void jumpToEgo({bool resetScale = false}) {}

  @override
  void popFocus() {}

  @override
  void resetToEgo() {}

  @override
  void fitCurrentPath() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Future<void> _pumpGenealogyBar(
  WidgetTester tester, {
  required String titleText,
  Size surface = kPhoneSurface,
  Locale locale = const Locale('ru'),
}) async {
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final cubit = _StubGraphCubit();
  addTearDown(cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: surface),
        child: MultiBlocProvider(
          providers: [
            BlocProvider<GraphCubit>.value(value: cubit),
            BlocProvider<ProfileCubit>(create: (_) => _ViewerCubit()),
            BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
          ],
          child: GraphScaffold(
            title: InviteGenealogyTitle(text: titleText),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Invite genealogy toolbar', () {
    testWidgets(
      'RU 375×667 shows the full author tree title without ellipsis',
      (
        tester,
      ) async {
        final l10n = L10nRu();
        await _pumpGenealogyBar(tester, titleText: l10n.showInviteGenealogy);
        final title = find.text(l10n.showInviteGenealogy);
        expect(title, findsOneWidget);
        expect(find.textContaining('…'), findsNothing);
        final paragraph = tester.renderObject<RenderParagraph>(title);
        expect(paragraph.text.toPlainText(), l10n.showInviteGenealogy);
        final intrinsic = paragraph.getBoxesForSelection(
          TextSelection(
            baseOffset: paragraph.text.toPlainText().length - 1,
            extentOffset: paragraph.text.toPlainText().length,
          ),
        );
        expect(intrinsic, isNotEmpty);
      },
    );

    testWidgets('RU 375×667 shows the between-view title in full', (
      tester,
    ) async {
      final l10n = L10nRu();
      await _pumpGenealogyBar(
        tester,
        titleText: l10n.inviteGenealogyBetweenTitle,
      );
      expect(find.text(l10n.inviteGenealogyBetweenTitle), findsOneWidget);
      expect(find.textContaining('…'), findsNothing);
    });

    testWidgets(
      'compact toolbar exposes overflow with localized graph actions',
      (
        tester,
      ) async {
        final l10n = L10nRu();
        await _pumpGenealogyBar(tester, titleText: l10n.showInviteGenealogy);
        final actionsContext = tester.element(find.byType(GraphAppBarActions));
        expect(MediaQuery.sizeOf(actionsContext).width, kPhoneSurface.width);
        expect(
          actionsContext.read<GraphCubit>().mode,
          GraphMode.genealogy,
        );
        expect(find.byKey(TestIds.key(TestIds.graphBack)), findsNothing);
        expect(find.byKey(TestIds.key(TestIds.graphFit)), findsOneWidget);
        expect(find.byIcon(Icons.legend_toggle), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('invite_genealogy.toolbar.overflow')),
        );
        await tester.pumpAndSettle();
        expect(find.text(l10n.graphBack), findsOneWidget);
        expect(find.text(l10n.graphResetGenealogyOrigin), findsOneWidget);
      },
    );

    testWidgets('wide layout keeps inline navigation icons', (tester) async {
      final l10n = L10nEn();
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final cubit = _StubGraphCubit();
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MultiBlocProvider(
            providers: [
              BlocProvider<GraphCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>(create: (_) => _ViewerCubit()),
              BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
            ],
            child: GraphScaffold(
              title: InviteGenealogyTitle(text: l10n.showInviteGenealogy),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('invite_genealogy.toolbar.overflow')),
        findsNothing,
      );
      expect(find.byKey(TestIds.key(TestIds.graphBack)), findsOneWidget);
      expect(find.byKey(TestIds.key(TestIds.graphFit)), findsOneWidget);
      expect(find.byKey(TestIds.key(TestIds.graphResetToEgo)), findsOneWidget);
      expect(find.byIcon(Icons.legend_toggle), findsOneWidget);
    });
  });
}
