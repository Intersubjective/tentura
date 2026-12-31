import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart' show GetIt;
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';

import '../../support/graphql_round_trip_server.dart';
import '../../support/phone_surface.dart';
import '../../support/statement_app_harness.dart';

const _missing = 'Bdeadbeef0000';
const _post = 'Btrailwalk01';
const _request = 'Btoolshed001';
const _opening = 'Who wants to walk the river trail?';
const _requestTitle = 'Help organize the tool shed';
const _root = 'Mtrailwalk01';

class _DetailPeer {
  _DetailPeer(StatementApp app, {required String id, required int? kind}) {
    final wire = GraphqlRoundTripServer(
      viewerId: accountA.id,
      overrides: (type, field, operation) => switch ((type, field)) {
        ('query_root', 'beacon_by_pk') when kind == null => null,
        ('query_root', 'RoomMessageList') || ('query_root', 'beaconThreads')
            when kind == 1 =>
          GraphqlRoundTripServer.oneRow,
        ('beacon', 'id') ||
        ('v2_RoomMessageRow', 'beaconId') ||
        ('v2_PostSummary', 'id') => id,
        ('beacon', 'kind') => kind,
        ('beacon', 'title') => kind == 0 ? _requestTitle : '',
        ('beacon', 'post_root_message_id') when kind == 1 => _root,
        ('beacon', 'can_read_content') => true,
        ('v2_BeaconThreadRow', 'threadId') ||
        ('v2_BeaconThreadRow', 'threadKind') => 'general',
        ('v2_BeaconThreadRow', 'messageCount') => 1,
        ('v2_BeaconThreadRow', 'lastMessagePreview') ||
        ('v2_RoomMessageRow', 'quotedFact') ||
        ('v2_RoomMessageRow', 'threadItemId') ||
        ('v2_RoomMessageRow', 'semanticMarker') ||
        ('v2_RoomMessageRow', 'systemMessageKind') ||
        ('v2_RoomMessageRow', 'linkedItemKind') ||
        ('v2_RoomMessageRow', 'linkedEventKind') ||
        ('v2_RoomMessageRow', 'linkedItemStatus') => null,
        ('v2_RoomMessageRow', final name)
            when name.startsWith('linked') || name.startsWith('replyTo') =>
          null,
        ('v2_PostSummary', 'rootImageUrls') ||
        ('v2_PostSummary', 'previewParticipants') ||
        ('v2_RoomMessageRow', 'mentions') => const <Object>[],
        ('user', 'id') || ('v2_RoomMessageRow', 'authorId') => accountA.id,
        ('user', 'display_name') ||
        ('v2_RoomMessageRow', 'authorTitle') => accountA.displayName,
        ('v2_RoomMessageRow', 'id') => _root,
        ('v2_RoomMessageRow', 'body') ||
        ('v2_PostSummary', 'rootExcerpt') => _opening,
        _ => GraphqlRoundTripServer.auto,
      },
    );
    app.peer.intercept = (request) {
      if (!request.url.path.endsWith('/graphql')) return null;
      if (offline) throw http.ClientException('Failed to fetch');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (!const {
        'BeaconKindFetch',
        'BeaconFetchById',
        'BeaconThreadsList',
        'RoomMessageList',
        'PostSummary',
      }.contains(body['operationName'])) {
        return null;
      }
      return wire.respondImmediately(request);
    };
  }

  bool offline = false;
}

Future<void> _openDetail(
  WidgetTester tester,
  StatementApp app,
  String path,
  String display,
) async {
  const desktop = Size(1440, 900);
  final phone = display == 'RU phone';
  if (phone) {
    await usePhoneSurface(tester);
  } else {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = desktop;
    addTearDown(tester.view.reset);
  }
  tester.platformDispatcher.textScaleFactorTestValue = 1;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await app.openAt(path, locale: Locale(display == 'EN desktop' ? 'en' : 'ru'));
  final navigator = find.byType(Navigator).first;
  expect(tester.getSize(navigator), phone ? kPhoneSurface : desktop);
  expect(MediaQuery.textScalerOf(tester.element(navigator)).scale(16), 16);
}

Finder _text(String copy) => find.text(copy, findRichText: true);
Finder _barText(String copy, {bool partial = false}) => find.descendant(
  of: find.byType(TenturaTopBar),
  matching: partial
      ? find.textContaining(copy, findRichText: true)
      : _text(copy),
);

List<String> _watchAddresses() {
  final router = GetIt.I<RootRouter>();
  final addresses = <String>[];
  void sample() => addresses.add(Uri.parse(router.currentUrl).path);
  router.navigationHistory.addListener(sample);
  addTearDown(() => router.navigationHistory.removeListener(sample));
  return addresses;
}

void main() {
  for (final display in ['EN desktop', 'RU desktop', 'RU phone']) {
    final ru = display != 'EN desktop';
    final retry = ru ? 'Повторить' : 'Try again';
    final back = ru ? 'Назад' : 'Go back';
    final requestUnavailable = ru ? 'Запрос недоступен' : 'Request unavailable';
    final postUnavailable = ru ? 'Пост недоступен' : 'Post unavailable';
    final postTitle = ru ? 'Пост' : 'Post';
    final requestLabel = ru ? 'Запрос' : 'Request';
    final noConnection = ru ? 'Нет соединения' : 'No connection';

    statementTest(
      'A missing Request has actions but no live header ($display)',
      (
        tester,
        app,
      ) async {
        _DetailPeer(app, id: _missing, kind: null);
        await _openDetail(
          tester,
          app,
          '/#/beacon/view/$_missing?tab=now',
          display,
        );
        await app.until(
          'the unavailable Request body',
          () => _text(requestUnavailable).evaluate().isNotEmpty,
        );
        expect(_text(requestUnavailable), findsOneWidget);
        expect(_text(retry), findsOneWidget);
        expect(_text(back), findsOneWidget);
        final liveStatus = ru
            ? ['Ищем помощь', 'нет предложений']
            : ['Looking for helpers', 'no offers yet'];
        for (final copy in [requestLabel, ...liveStatus]) {
          expect(_barText(copy, partial: true), findsNothing);
        }
        expect(tester.takeException(), isNull);
      },
    );

    statementTest(
      'A missing Post keeps its address and has Post-specific actions ($display)',
      (
        tester,
        app,
      ) async {
        _DetailPeer(app, id: _missing, kind: null);
        final addresses = _watchAddresses();
        await _openDetail(tester, app, '/#/post/view/$_missing', display);
        await app.until(
          'the unavailable detail body',
          () =>
              _text(postUnavailable).evaluate().isNotEmpty ||
              _text(requestUnavailable).evaluate().isNotEmpty,
        );
        expect(tester.takeException(), isNull);
        expect(app.address, '/post/view/$_missing');
        expect(addresses, isNot(contains('/beacon/view/$_missing')));
        expect(_text(postUnavailable), findsOneWidget);
        expect(_text(requestUnavailable), findsNothing);
        expect(_text(retry), findsOneWidget);
        expect(_text(back), findsOneWidget);
      },
    );

    statementTest(
      'An offline Post keeps its address and Post header ($display)',
      (
        tester,
        app,
      ) async {
        _DetailPeer(app, id: _post, kind: 1).offline = true;
        final addresses = _watchAddresses();
        await _openDetail(tester, app, '/#/post/view/$_post', display);
        await app.until(
          'the offline message',
          () => _text(noConnection).evaluate().isNotEmpty,
        );
        expect(tester.takeException(), isNull);
        expect(app.address, '/post/view/$_post');
        expect(addresses, isNot(contains('/beacon/view/$_post')));
        expect(_barText(postTitle), findsOneWidget);
        expect(_barText(requestLabel), findsNothing);
      },
    );

    statementTest(
      'An offline Post offers retry without technical details ($display)',
      (
        tester,
        app,
      ) async {
        _DetailPeer(app, id: _post, kind: 1).offline = true;
        await _openDetail(tester, app, '/#/post/view/$_post', display);
        await app.until(
          'the offline message',
          () => _text(noConnection).evaluate().isNotEmpty,
        );
        expect(tester.takeException(), isNull);
        expect(_text(noConnection), findsOneWidget);
        expect(_text(retry), findsOneWidget);
        expect(
          find.textContaining(
            RegExp('Reference:|Справка:'),
            findRichText: true,
          ),
          findsNothing,
        );
        expect(
          find.textContaining(
            RegExp('Copy to clipboard|Скопировать в буфер'),
            findRichText: true,
          ),
          findsNothing,
        );
        expect(
          find.byTooltip(ru ? 'Скопировать в буфер' : 'Copy to clipboard'),
          findsNothing,
        );
        expect(
          find.textContaining('No Internet connection', findRichText: true),
          findsNothing,
        );
      },
    );

    statementTest(
      'Retry after reconnecting displays the Post opening message ($display)',
      (
        tester,
        app,
      ) async {
        final peer = _DetailPeer(app, id: _post, kind: 1)..offline = true;
        await _openDetail(tester, app, '/#/post/view/$_post', display);
        await app.until(
          'the offline retry action',
          () => _text(retry).evaluate().isNotEmpty,
        );
        expect(_text(noConnection), findsOneWidget);
        peer.offline = false;
        await tester.tap(_text(retry));
        await app.settle();
        expect(tester.takeException(), isNull);
        final opening = find.textContaining(_opening, findRichText: true);
        await app.until(
          'the Post opening message after tapping retry at ${app.address}',
          () => opening.evaluate().isNotEmpty,
        );
        final header = _barText(postTitle);
        expect(header, findsOneWidget);
        expect(
          tester.getTopLeft(opening.first).dy,
          greaterThan(tester.getBottomLeft(header).dy),
        );
        expect(app.address, '/post/view/$_post');
        expect(_text(noConnection), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    statementTest(
      'A Request linked as a Post opens at its Request address ($display)',
      (
        tester,
        app,
      ) async {
        _DetailPeer(app, id: _request, kind: 0);
        await _openDetail(tester, app, '/#/post/view/$_request', display);
        await app.until(
          'the real Request at its canonical address',
          () =>
              app.address == '/beacon/view/$_request' &&
              _text(_requestTitle).evaluate().isNotEmpty,
        );
        expect(find.byType(BeaconViewScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
