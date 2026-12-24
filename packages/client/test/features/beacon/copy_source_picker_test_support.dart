import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/copy_source_picker_sheet.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/data/repository/posts_repository.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/remote_wire_harness.dart';
import '../inbox/posts_tab_wire_test_support.dart' show myPostsWireRow;

const pickerViewer = 'Uviewer000001';
const enNothingFound = 'Nothing found';
const ruNothingFound = 'Ничего не найдено';
const enHeaders = ['My active', 'Drafts', 'From others', 'Archive'];
const ruHeaders = ['Мои активные', 'Черновики', 'От других', 'Архив'];
const _at = '2026-10-30T12:00:00Z';

Map<String, dynamic> requestSource(
  String id,
  String title, {
  BeaconStatus status = BeaconStatus.open,
  bool authored = true,
  bool readable = true,
  BeaconKind kind = BeaconKind.request,
}) => {
  '__typename': 'beacon',
  'id': id,
  'title': title,
  'description': 'Full description, not the visible title',
  'needs': '',
  'tags': '',
  'status': status.smallintValue,
  'kind': kind.value,
  'forward_policy': 0,
  'cover_source': 0,
  'is_discoverable': true,
  'can_read_content': readable,
  'can_read_involvement': true,
  'can_read_admitted_helpers': true,
  'created_at': _at,
  'updated_at': _at,
  'status_changed_at': _at,
  'last_activity_at': _at,
  'beacon_images': <Object>[],
  'post_draft_attachments': <Object>[],
  'decision_admitted_helpers': <Object>[],
  'help_offers': <Object>[],
  'active_help_offers': <Object>[],
  'participant_help_offers': <Object>[],
  'admitted_helpers': <Object>[],
  'forward_edges': <Object>[],
  'my_forward_edges': <Object>[],
  for (final (key, table) in [
    ('help_offers_aggregate', 'beacon_help_offer'),
    ('unanswered_help_offers', 'beacon_help_offer'),
    ('admitted_helpers_aggregate', 'beacon_admitted_helper'),
  ])
    key: {'__typename': '${table}_aggregate', 'aggregate': null},
  'author': {
    '__typename': 'user',
    'id': authored ? pickerViewer : 'Uother000001',
    'display_name': authored ? 'Viewer' : 'Other author',
    'description': '',
    'scores': <Object>[],
  },
};

Map<String, dynamic> postSource(
  String id,
  String text, {
  BeaconStatus status = BeaconStatus.open,
  bool authored = true,
  bool expired = false,
}) => myPostsWireRow(
  id: id,
  excerpt: text,
  lastActivityAt: DateTime.parse(_at),
  status: status.smallintValue,
  isAuthor: authored,
  expiresAt: status == BeaconStatus.draft
      ? null
      : DateTime.utc(expired ? 2000 : 2100),
);

final class PickerWire {
  PickerWire({
    this.authored = const [],
    this.offered = const [],
    this.forwarded = const [],
    this.archived = const [],
    this.posts = const [],
  });

  final List<Map<String, dynamic>> authored;
  final List<Map<String, dynamic>> offered;
  final List<Map<String, dynamic>> forwarded;
  final List<Map<String, dynamic>> archived;
  final List<Map<String, dynamic>> posts;
  final sent = <WireSent>[];
  final documents = <String>[];

  Future<Map<String, dynamic>> respond(WireSent request) async =>
      switch (request.operationName) {
        'MyWorkInit' => {
          'authoredNonArchived': authored,
          'helpOfferedNonArchived': [
            for (final row in offered)
              {
                '__typename': 'beacon_help_offer',
                'beacon': row,
                'user_id': pickerViewer,
                'status': 0,
                'offer_kind': 0,
                'help_type': 'other',
                'stake_state': 0,
                'message': 'I can help',
                'created_at': _at,
                'updated_at': _at,
              },
          ],
          'obligationBeacons': <Object>[],
          'archivedIdHints': [
            for (final row in archived)
              {'beacon_id': row['id'], 'archived_at': _at},
          ],
        },
        'MyWorkArchived' => {
          'archivedRows': [
            for (final row in archived) {'beacon': row, 'archived_at': _at},
          ],
          'helpOfferedArchived': <Object>[],
        },
        'InboxFetch' => {
          'inbox_item': [
            for (final row in forwarded)
              {
                '__typename': 'inbox_item',
                'beacon_id': row['id'],
                'context': '',
                'forward_count': 1,
                'latest_forward_at': _at,
                'latest_note_preview': '',
                'status': 0,
                'private_note': '',
                'rejection_message': '',
                'beacon': row,
              },
          ],
        },
        'InboxRoomContextBatch' => {'InboxRoomContextBatch': <Object>[]},
        'MyPosts' => {'myPosts': posts},
        _ => {},
      };
}

final class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(
    updatedAt: DateTime.utc(2026),
    currentAccountId: pickerViewer,
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

final pickerOpenButton = find.byKey(const ValueKey('open-copy-source'));
final pickerSearch = find.byType(EditableText);

final class PickerHost {
  PickerHost(this.tester);

  final WidgetTester tester;
  late BuildContext context;
  Future<String?>? result;

  Future<void> open() async {
    result = null;
    await tester.tap(pickerOpenButton);
    await tester.pump();
    expect(result, isNotNull);
  }

  void requestChoice(BuildContext context, BeaconKind kind) {
    result = showCopySourcePickerSheet(context, kind: kind);
  }

  Future<void> dismiss() async {
    await Navigator.of(context).maybePop();
    await tester.pumpAndSettle();
    expect(pickerOpenButton.hitTestable(), findsOneWidget);
  }
}

Future<void> withPicker(
  WidgetTester tester,
  BeaconKind kind,
  PickerWire wire,
  Future<void> Function(PickerHost host) verify, {
  Locale locale = const Locale('en'),
}) async {
  // Let Ferry do real asynchronous I/O, but propagate assertion failures
  // back to the test body so a failing scenario cannot run the next one.
  final failure = await tester.runAsync<({Object error, StackTrace stack})?>(
    () async {
      try {
        await withRemoteWire(
          {},
          wire.sent,
          (remote) async {
            final host = PickerHost(tester);
            final hints = BeaconRoomHintsRepository(remote);
            final inbox = InboxRepository(remote, hints);
            GetIt.I.pushNewScope(
              init: (scope) {
                scope
                  ..registerSingleton<AuthCubit>(_Auth())
                  ..registerSingleton<MyWorkRepository>(
                    MyWorkRepository(remote),
                  )
                  ..registerSingleton<InboxRepository>(inbox)
                  ..registerSingleton<PostsRepositoryPort>(
                    PostsRepository(remote),
                  );
              },
            );
            try {
              await tester.pumpWidget(
                MaterialApp(
                  theme: TenturaTheme.light(),
                  locale: locale,
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  home: TenturaResponsiveScope(
                    child: Scaffold(
                      body: Builder(
                        builder: (context) {
                          host.context = context;
                          return TextButton(
                            key: const ValueKey('open-copy-source'),
                            onPressed: () => host.requestChoice(context, kind),
                            child: const Text('Open picker'),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              );
              await verify(host);
              expect(tester.takeException(), isNull);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await GetIt.I.popScope();
              await inbox.dispose();
            }
          },
          responseFor: wire.respond,
          selectResponse: (query, data) {
            wire.documents.add(query);
            return data;
          },
        );
        return null;
      } catch (error, stack) {
        return (error: error, stack: stack);
      }
    },
  );
  if (failure != null) {
    Error.throwWithStackTrace(failure.error, failure.stack);
  }
}

Future<void> waitForPicker(WidgetTester tester, Finder content) async {
  final timer = Stopwatch()..start();
  do {
    await tester.pump(const Duration(milliseconds: 50));
    if (content.evaluate().isNotEmpty) {
      await tester.pumpAndSettle();
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  } while (timer.elapsed < const Duration(seconds: 4));
  expect(
    content,
    findsOneWidget,
    reason: 'The source picker should show this content after opening',
  );
}

Future<void> typePickerSearch(WidgetTester tester, String query) async {
  expect(pickerSearch, findsOneWidget);
  await tester.enterText(pickerSearch, query);
  await tester.pumpAndSettle();
}

void expectPickerGroups(
  WidgetTester tester,
  Map<String, List<String>> groups, {
  List<String> headers = enHeaders,
}) {
  var previousY = double.negativeInfinity;
  for (final header in headers) {
    final label = find.text(header);
    final rows = groups[header];
    if (rows == null) {
      expect(label, findsNothing);
      continue;
    }
    expect(label, findsOneWidget);
    final y = tester.getCenter(label).dy;
    expect(y, greaterThan(previousY), reason: 'Position of $header');
    previousY = y;
    for (final title in rows) {
      final row = find.text(title);
      expect(row, findsOneWidget);
      final rowY = tester.getCenter(row).dy;
      expect(rowY, greaterThan(y), reason: '$title is below $header');
      for (final next in headers.skip(headers.indexOf(header) + 1)) {
        if (!groups.containsKey(next)) continue;
        expect(
          rowY,
          lessThan(tester.getCenter(find.text(next)).dy),
          reason: '$title belongs to $header, not $next',
        );
        break;
      }
    }
  }
}
