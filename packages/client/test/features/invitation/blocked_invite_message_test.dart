@Tags(['repo-files'])
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/invitation/ui/bloc/accept_invite_cubit.dart';
import 'package:tentura/features/invitation/ui/screen/accept_invite_screen.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../data/service/_session_account_test_harness.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _blockedRequestCode = 'I806d29daebbe';
const _unknownCode = 'I806d29daebbf';
const _blockedPlainCode = 'I806d29daebbd';
const _reverseBlockedPlainCode = 'I806d29daebbc';
const _acceptCode = 'I806d29daebca';
const _usedCode = 'I806d29daebcb';
const _expiredCode = 'I806d29daebcc';
const _requestId = 'B000000000042';
const _account = 'U1a217e000002';
const _token = 'signed-in-invite-test-token';

// The landing tests assert the same fixture against the rendered paragraph.
final _expectedNeutralCopy = Map<String, String>.from(
  jsonDecode(
        File(
          '../landing/test/fixtures/neutral_invite_copy.json',
        ).readAsStringSync(),
      )
      as Map<String, dynamic>,
);

void main() {
  test(
    'preview messages distinguish unavailable plain invites, blocked Request invites, and stale links',
    () async {
      await _withSignedInPreview((cubit, effects, requests) async {
        await cubit.start(_unknownCode);
        final unknown = _shownCopy(effects);

        for (final code in [_blockedPlainCode, _reverseBlockedPlainCode]) {
          effects.clear();
          await cubit.start(code);
          expect(_shownCopy(effects), unknown);
        }

        effects.clear();
        await cubit.start(_blockedRequestCode, requestId: _requestId);
        final blocked = _shownCopy(effects);
        expect(blocked, (_blockedCopy('en'), _blockedCopy('ru')));
        expect(blocked.$1, isNot(unknown.$1));
        expect(blocked.$2, isNot(unknown.$2));
        for (final code in [_usedCode, _expiredCode]) {
          effects.clear();
          await cubit.start(code);
          expect(_shownCopy(effects), (
            'This invite is no longer valid.',
            'Это приглашение больше недействительно.',
          ));
        }

        expect(requests, [
          'GET $_unknownCode',
          'GET $_blockedPlainCode',
          'GET $_reverseBlockedPlainCode',
          'GET $_blockedRequestCode',
          'POST $_blockedRequestCode',
          'GET $_usedCode',
          'GET $_expiredCode',
        ]);
        _expectNeutralCopy(unknown);
      });
    },
  );

  test(
    'an invite that becomes unavailable during acceptance uses the invalid preview copy',
    () async {
      await _withSignedInPreview((cubit, effects, requests) async {
        await cubit.start(_unknownCode);
        final invalid = _shownCopy(effects);

        effects.clear();
        await cubit.start(_acceptCode);
        expect(cubit.state.needsConfirmation, isTrue);
        expect(effects.emitted.whereType<ShowMessage>(), isEmpty);
        await cubit.confirmAccept();
        final failed = _shownCopy(effects);
        expect(failed, invalid);
        expect(requests, [
          'GET $_unknownCode',
          'GET $_acceptCode',
          'POST $_acceptCode',
        ]);
        _expectNeutralCopy(failed);
      });
    },
  );

  for (final language in ['en', 'ru']) {
    for (final (label, code) in [
      (
        'a plain invite from an inviter who blocked the caller',
        _blockedPlainCode,
      ),
      (
        'a plain invite from an inviter the caller blocked',
        _reverseBlockedPlainCode,
      ),
      ('an unknown invite code', _unknownCode),
    ]) {
      testWidgets(
        '$label shows the full neutral SnackBar on a phone in $language',
        (tester) async {
          final copy = await _openInviteOnPhone(tester, language, code);
          expect(copy, _neutralCopy(language));
        },
      );
    }

    testWidgets(
      'a blocked Request invite shows the full caller-specific SnackBar on a phone in $language',
      (tester) async {
        final copy = await _openInviteOnPhone(
          tester,
          language,
          _blockedRequestCode,
          requestId: _requestId,
        );
        expect(copy, _blockedCopy(language));
      },
    );
  }
}

(String, String) _shownCopy(FakeUiEffectPort effects) {
  final messages = effects.emitted.whereType<ShowMessage>();
  expect(messages, hasLength(1));
  final message = messages.single.message;
  return (message.toEn, message.toRu);
}

void _expectNeutralCopy((String, String) copy) {
  expect(
    [copy.$1, copy.$2],
    orderedEquals([_neutralCopy('en'), _neutralCopy('ru')]),
  );
}

Matcher _neutralCopy(String language) {
  final (invite, availability, forbidden) = language == 'en'
      ? (
          r'\binvit(?:e|ation)\b',
          "unavailable|not available|isn['’]t available",
          "(?:couldn|can)['’]t find|cannot find|not found|blocked",
        )
      : (
          'приглашени',
          'недоступ|не доступ',
          'не нашли|не найден|не удалось найти|заблокир',
        );
  Matcher matching(String pattern) =>
      matches(RegExp(pattern, caseSensitive: false, unicode: true));
  return allOf(
    matching(invite),
    matching(availability),
    isNot(matching(forbidden)),
    equals(_expectedNeutralCopy[language]),
  );
}

String _blockedCopy(String language) => language == 'en'
    ? 'This invite is unavailable to you.'
    : 'Это приглашение недоступно для вас.';

Future<String> _openInviteOnPhone(
  WidgetTester tester,
  String language,
  String code, {
  String? requestId,
}) async {
  await usePhoneSurface(tester);
  GetIt.I.pushNewScope(
    init: (scope) => scope.registerSingleton<AppNavigator>(FakeAppNavigator()),
  );
  addTearDown(() => GetIt.I.popScope());

  late String visibleCopy;
  await _withSignedInPreview((cubit, effects, requests) async {
    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          builder: (context, child) => TenturaResponsiveScope(
            child: UiEffectHandler(effects: effects, child: child!),
          ),
          home: BlocProvider.value(
            value: cubit,
            child: AcceptInviteScreen(id: code, requestId: requestId),
          ),
        ),
      );
      // The screen starts its preview after the first frame and the
      // dispatcher shows the snackbar on a later frame.
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(requests, ['GET $code', if (requestId != null) 'POST $code']);
      expect(tester.takeException(), isNull);
      final (en, ru) = _shownCopy(effects);
      visibleCopy = language == 'en' ? en : ru;
      final copy = find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(visibleCopy, findRichText: true),
      );
      expect(copy.hitTestable(), findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(copy);
      visibleCopy = paragraph.text.toPlainText();
      _expectWholeParagraphOnScreen(paragraph, visibleCopy);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
  return visibleCopy;
}

void _expectWholeParagraphOnScreen(RenderParagraph paragraph, String text) {
  final viewport = Offset.zero & kPhoneSurface;

  // A full string in the widget can still be clipped or ellipsized. Check
  // that every word has rendered glyph boxes within the paragraph and screen.
  final words = RegExp(r'\S+').allMatches(text);
  expect(words, isNotEmpty);
  for (final word in words) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: word.start, extentOffset: word.end),
    );
    expect(boxes, isNotEmpty, reason: 'Missing text: ${word.group(0)}');
    for (final box in boxes) {
      final local = box.toRect();
      expect(
        (Offset.zero & paragraph.size).inflate(0.5).contains(local.center),
        isTrue,
      );
      final global = local.shift(paragraph.localToGlobal(Offset.zero));
      expect(global.intersect(viewport), global);
    }
  }
}

Future<void> _withSignedInPreview(
  Future<void> Function(AcceptInviteCubit, FakeUiEffectPort, List<String>)
  check,
) async {
  final seen = <String>[];
  await http.runWithClient(
    () async {
      final remote = testRealtimeClient();
      final repository = InvitationRepository(remote);
      final effects = FakeUiEffectPort();
      final postJoin = PostJoinNavigationCubit();
      final cubit = AcceptInviteCubit(repository, effects, postJoin);
      try {
        await remote.setSessionAuth();
        await check(cubit, effects, seen);
      } finally {
        await cubit.close();
        await repository.dispose();
        await remote.close();
      }
    },
    () => MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path == '/api/v2/session/access-token') {
        return _json({
          'subject': _account,
          'access_token': _token,
          'expires_in': 3600,
        });
      }

      final segments = request.url.pathSegments;
      expect(segments.take(3), ['api', 'v2', 'invite']);
      final code = segments[3];
      expect(request.headers['authorization'], 'Bearer $_token');
      expect(request.url.queryParameters, {
        if (code == _blockedRequestCode) 'r': _requestId,
      });
      seen.add('${request.method} $code');

      final status = switch ((request.method, code, segments.last)) {
        ('POST', _acceptCode, 'accept-as-existing') => null,
        ('GET' || 'POST', _blockedRequestCode, 'preview') => 'blocked',
        (
          'GET',
          _unknownCode || _blockedPlainCode || _reverseBlockedPlainCode,
          'preview',
        ) =>
          'invalid',
        ('GET', _acceptCode, 'preview') => 'available',
        ('GET', _usedCode, 'preview') => 'consumed',
        ('GET', _expiredCode, 'preview') => 'expired',
        _ => throw StateError(
          'Unexpected HTTP request: ${request.method} ${request.url}',
        ),
      };
      if (status == null) return _json({'ok': false}, statusCode: 404);
      return _json({
        'inviter': status == 'available'
            ? {'id': 'U000000000003', 'displayName': 'Morgan Gardener'}
            : null,
        'codeStatus': status,
        'callerStatus': 'existing-user',
        'suggestedAction': status == 'available'
            ? 'accept-as-existing'
            : status,
      });
    }),
  );
}

http.Response _json(Map<String, Object?> body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: {'content-type': 'application/json'},
    );
