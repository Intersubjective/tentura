import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart';
import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';
import 'package:tentura/ui/l10n/l10n.dart';

class _SnapshotPostsCubit extends Mock implements PostsCubit {
  _SnapshotPostsCubit(this.state);

  @override
  final PostsState state;

  @override
  Stream<PostsState> get stream => const Stream.empty();
}

/// The real feed builds the card from a fixed list snapshot. The list cannot
/// emit while the clock advances, so countdown tests exercise the card ticker.
Widget postCardHost(
  PostSummary post, {
  required DateTime now,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  double textScale = 1,
  VoidCallback? onOpen,
}) => _postListHost(
  postCardList(post, now: now, onOpen: onOpen),
  locale: locale,
  brightness: brightness,
  textScale: textScale,
);

Widget _postListHost(
  Widget list, {
  required Locale locale,
  required Brightness brightness,
  required double textScale,
}) => MaterialApp(
  theme: brightness == Brightness.light
      ? TenturaTheme.light()
      : TenturaTheme.dark(),
  locale: locale,
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: TenturaResponsiveScope(
    child: Scaffold(
      body: list,
    ),
  ),
);

Widget postCardList(
  PostSummary post, {
  required DateTime now,
  VoidCallback? onOpen,
}) {
  final archived = post.isArchivedAt(now);
  return BlocProvider<PostsCubit>.value(
    value: _SnapshotPostsCubit(
      PostsState(
        loaded: true,
        now: now,
        filter: post.isDraft
            ? PostsFilter.drafts
            : archived
            ? PostsFilter.archived
            : PostsFilter.active,
        active: archived || post.isDraft ? [] : [post],
        archive: archived && !post.isDraft ? [post] : [],
        drafts: post.isDraft ? [post] : [],
      ),
    ),
    child: PostsTabView(
      canCreatePost: false,
      onOpenPost: (id) {
        expect(id, post.id);
        onOpen?.call();
      },
    ),
  );
}

/// Looks at actual laid-out size, not a component's configured minimum size.
void expectVisibleOnSurface(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  final bounds = tester.getRect(finder);
  final surface = Offset.zero & MediaQuery.sizeOf(tester.element(finder));
  expect(bounds.isEmpty, isFalse);
  expect(bounds.left, greaterThanOrEqualTo(surface.left));
  expect(bounds.top, greaterThanOrEqualTo(surface.top));
  expect(bounds.right, lessThanOrEqualTo(surface.right));
  expect(bounds.bottom, lessThanOrEqualTo(surface.bottom));
}

/// Rendered paragraph text in order, regardless of how many Text widgets
/// or inline spans make up a card's metadata.
String cardCopy(Finder card) => find
    .descendant(
      of: card,
      matching: find.byType(RichText),
    )
    .evaluate()
    .map((element) => (element.widget as RichText).text.toPlainText())
    .join(' ')
    .replaceAll(RegExp(r'\s+'), ' ');
