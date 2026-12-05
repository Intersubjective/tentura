import 'dart:convert';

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

const _blockedCode = 'I806d29daebbe';
const _unknownCode = 'I806d29daebbf';
const _account = 'U1a217e000002';
const _token = 'signed-in-invite-test-token';
const _unknownEn = "We couldn't find this invite.";
const _unknownRu = 'Мы не нашли это приглашение.';

void main() {
  test(
    'the invite preview distinguishes blocked and unknown codes in both languages',
    () async {
      await _withSignedInPreview((cubit, effects, requests) async {
        await cubit.start(_unknownCode);
        final unknown = effects.emitted.whereType<ShowMessage>().single.message;
        expect((unknown.toEn, unknown.toRu), (_unknownEn, _unknownRu));

        effects.clear();
        await cubit.start(_blockedCode);
        expect(requests, [_unknownCode, _blockedCode]);
        final blocked = effects.emitted.whereType<ShowMessage>().single.message;
        expect(
          [blocked.toEn, blocked.toRu],
          [_blockedCopy('en'), _blockedCopy('ru')],
        );
      });
    },
  );

  for (final language in ['en', 'ru']) {
    testWidgets(
      'the full invite access message is visible on a phone in $language',
      (tester) async {
        await usePhoneSurface(tester);
        GetIt.I.pushNewScope(
          init: (scope) =>
              scope.registerSingleton<AppNavigator>(FakeAppNavigator()),
        );
        addTearDown(() => GetIt.I.popScope());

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
                  child: const AcceptInviteScreen(id: _blockedCode),
                ),
              ),
            );
            // The screen starts its preview after the first frame and the
            // dispatcher shows the snackbar on a later frame.
            for (var frame = 0; frame < 20; frame++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
            expect(requests, [_blockedCode]);
            expect(tester.takeException(), isNull);
            final message = effects.emitted
                .whereType<ShowMessage>()
                .single
                .message;
            final expected = language == 'en' ? message.toEn : message.toRu;
            final copy = find.descendant(
              of: find.byType(SnackBar),
              matching: find.text(expected, findRichText: true),
            );
            expect(copy.hitTestable(), findsOneWidget);
            _expectWholeParagraphOnScreen(tester, copy, expected);
            expect(expected, _blockedCopy(language));
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
          }
        });
      },
    );
  }
}

Matcher _blockedCopy(String language) {
  final (invite, caller, access, forbidden) = language == 'en'
      ? (
          r'\binvit(?:e|ation)\b',
          r'\b(?:you|your account|this account)\b',
          "unavailable|not available|isn['’]t available|can['’]t|cannot|unable|no access|don['’]t have access|do not have access|no permission|lack access|not permitted|not allowed|restricted",
          "(?:couldn|can)['’]t find|cannot find|not found|blocked you|you (?:have |had )?blocked",
        )
      : (
          'приглашени',
          r'(?:^|\s)(?:вам|вас|вы|ваш\S*|этот аккаунт|этого аккаунта)(?=[\s.,!?:;]|$)',
          'недоступ|не доступ|не мож|нельзя|не уда|нет доступа|не смож|ограничен',
          r'не нашли|не найден|не удалось найти|не можем найти|вас заблокировал|вы заблокировал|заблокировал\S* вас',
        );
  Matcher matching(String pattern) =>
      matches(RegExp(pattern, caseSensitive: false));
  return allOf(
    matching(invite),
    isNot(matching(forbidden)),
    matching(caller),
    matching(access),
  );
}

void _expectWholeParagraphOnScreen(
  WidgetTester tester,
  Finder copy,
  String text,
) {
  final paragraph = tester.renderObject<RenderParagraph>(copy);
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
      switch ((request.method, request.url.path)) {
        case ('POST', '/api/v2/session/access-token'):
          return _json({
            'subject': _account,
            'access_token': _token,
            'expires_in': 3600,
          });
        case ('GET', '/api/v2/invite/$_blockedCode/preview'):
          expect(request.headers['authorization'], 'Bearer $_token');
          seen.add(_blockedCode);
          return _json({
            'inviter': null,
            'codeStatus': 'blocked',
            'callerStatus': 'existing-user',
            'suggestedAction': 'blocked',
          });
        case ('GET', '/api/v2/invite/$_unknownCode/preview'):
          expect(request.headers['authorization'], 'Bearer $_token');
          seen.add(_unknownCode);
          return _json({
            'inviter': null,
            'codeStatus': 'invalid',
            'callerStatus': 'anonymous',
            'suggestedAction': 'invalid',
          });
        default:
          throw StateError(
            'Unexpected HTTP request: ${request.method} ${request.url}',
          );
      }
    }),
  );
}

http.Response _json(Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);
