import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';

import '../fixtures/field_viewer_session.dart';
import 'dashboard_fixture.dart';

void main() {
  for (final compact in [true, false]) {
    testWidgets(
      'Retry marks only the Requests present when Mark all was tapped '
      '(${compact ? 'phone, RU' : 'desktop, EN'})',
      (tester) async {
        final (
          markAll,
          saveError,
          retry,
          first,
          second,
          duringSave,
          afterError,
        ) = compact
            ? (
                'Отметить всё прочитанным',
                'Не удалось сохранить отметки',
                'Повторить',
                'Нужны грабли',
                'Нужна лопата',
                'Нужна пила',
                'Нужна лестница',
              )
            : (
                'Mark all as read',
                'Could not save read marks',
                'Retry',
                'Need a rake',
                'Need a shovel',
                'Need a saw',
                'Need a ladder',
              );
        final store = _DelayedFirstWriteFailure();
        addTearDown(store.releaseFailure);
        var arrivals = 0;
        final session = FieldViewerSession(
          tester,
          overview: true,
          dashboardReadStore: store,
          fieldResponse: () {
            final response = dashboardWire(
              viewerId: 'a',
              authorId: 'peer',
              capped: false,
            );
            final field =
                response['constellationField'] as Map<String, dynamic>;
            final template =
                (field['requests'] as List<Map<String, Object?>>).single;
            field['loadedAt'] = dashboardMonday
                .add(Duration(minutes: arrivals))
                .toUtc()
                .toIso8601String();
            field['requests'] = [
              if (arrivals >= 2)
                {...template, 'id': 'req-after', 'title': afterError},
              if (arrivals >= 1)
                {...template, 'id': 'req-during', 'title': duringSave},
              {...template, 'title': first},
              {...template, 'id': 'req-b', 'title': second},
            ];
            return response;
          },
        );
        Finder newsTitle(String title) => find.descendant(
          of: find.byType(DashboardNews),
          matching: find.textContaining(title, findRichText: true),
        );
        await session.run(() async {
          expect(newsTitle(first).hitTestable(), findsOneWidget);
          expect(newsTitle(second).hitTestable(), findsOneWidget);
          await tester.tap(find.byTooltip(markAll).hitTestable());
          await session.pump();
          expect(find.byType(DashboardNews), findsNothing);

          arrivals = 1;
          await session.refreshField();
          expect(newsTitle(duringSave).hitTestable(), findsOneWidget);
          expect(newsTitle(first), findsNothing);
          expect(newsTitle(second), findsNothing);

          store.releaseFailure();
          await session.pump();
          expect(find.text(saveError).hitTestable(), findsOneWidget);
          expect(newsTitle(first).hitTestable(), findsOneWidget);
          expect(newsTitle(second).hitTestable(), findsOneWidget);

          arrivals = 2;
          await session.refreshField();
          expect(newsTitle(afterError).hitTestable(), findsOneWidget);
          expect(find.text(retry).hitTestable(), findsOneWidget);
          await tester.tap(find.text(retry).hitTestable());
          await session.pump();

          expect(tester.takeException(), isNull);
          expect(find.text(saveError), findsNothing);
          expect(newsTitle(first), findsNothing);
          expect(newsTitle(second), findsNothing);
          expect(
            [
              for (final title in [duringSave, afterError])
                if (newsTitle(title).hitTestable().evaluate().isNotEmpty) title,
            ],
            [duringSave, afterError],
            reason: 'Retry must not remove Requests that arrived after the tap',
          );
          expect(await store.read('a'), {'req-a', 'req-b'});
        }, compact: compact);
      },
    );
  }
}

class _DelayedFirstWriteFailure extends DashboardMemoryStore {
  final _failure = Completer<void>();
  bool _firstWrite = true;

  void releaseFailure() {
    if (!_failure.isCompleted) _failure.complete();
  }

  @override
  Future<void> update(
    String viewerId,
    Set<String> ids, {
    required bool read,
  }) async {
    if (_firstWrite) {
      _firstWrite = false;
      await _failure.future;
      throw StateError('not saved');
    }
    await super.update(viewerId, ids, read: read);
  }
}
