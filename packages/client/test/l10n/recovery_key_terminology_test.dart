import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/credential_exception.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/features/credentials/data/repository/credentials_repository.dart';
import 'package:tentura/features/credentials/domain/entity/credential_entity.dart';
import 'package:tentura/features/credentials/domain/entity/sign_in_methods.dart';
import 'package:tentura/features/credentials/domain/entity/credential_types.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/credentials/ui/bloc/credentials_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../features/auth/auth_test_helpers.dart';
import '../support/phone_surface.dart';

// #1468: Russian auth and credentials copy uses «ключ восстановления», not seed.

const _recoveryRuArbKeys = [
  'alreadyHaveAccount',
  'recoverFromSeedHint',
  'recoverFromSeedFieldLabel',
  'recoverFromSeedPrivacyNote',
  'recoverCameraNotFound',
  'recoverCameraBlocked',
  'showSeed',
  'credentialRecoverySeed',
  'recoverySeedAnotherTitle',
  'recoverySeedAnotherBody',
  'seedBackupTitle',
  'seedCopied',
  'seedDialogWarning',
  'authSeedUnreadableBody',
  'authRecoveryResetSeedWarning',
];

final _noSeedInRuValue = RegExp('seed|Seed|сид', caseSensitive: false);

class _FakeCredentialsRepository extends Fake implements CredentialsRepository {
  @override
  Future<SignInMethods> fetchCredentials() async => const SignInMethods(
    credentials: [
      CredentialEntity(
        id: 'email-1',
        type: CredentialTypes.emailOtp,
        identifier: 'user@example.com',
      ),
    ],
  );
}

class _NoopEffects implements UiEffectPort {
  @override
  Stream<UiEffect> get effects => const Stream.empty();

  @override
  void emit(UiEffect effect) {}
}

class _UnusedPlatform extends Fake implements PlatformRepositoryPort {}

class _TestRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: CredentialsRoute.page, initial: true),
  ];
}

void main() {
  final ruArb =
      jsonDecode(File('l10n/app_ru.arb').readAsStringSync())
          as Map<String, dynamic>;

  test('app_ru.arb recovery strings avoid seed vocabulary', () {
    for (final key in _recoveryRuArbKeys) {
      final value = ruArb[key] as String;
      expect(
        _noSeedInRuValue.hasMatch(value),
        isFalse,
        reason: 'app_ru.arb $key => "$value"',
      );
      expect(
        value.toLowerCase(),
        contains('ключ'),
        reason: 'app_ru.arb $key should name the recovery key',
      );
    }
  });

  test('Russian exception messages use ключ восстановления', () {
    expect(
      const CredentialLinkedMessage('seed').toRu,
      'Ключ восстановления привязан',
    );
    for (final message in [
      const AuthSeedExistsException().toRu,
      const AuthSeedIsWrongException().toRu,
      const AuthSeedUnreadableException().toRu,
    ]) {
      expect(
        message.toLowerCase(),
        contains('ключ восстановления'),
        reason: message,
      );
    }
    expect(
      _noSeedInRuValue.hasMatch(const CredentialLinkedMessage('seed').toRu),
      isFalse,
    );
  });

  test('the reset warning names Google, Telegram and email sign-in', () {
    expect(
      L10nEn().authRecoveryResetSeedWarning,
      'This device may no longer be able to sign in unless you have your '
      'recovery seed or a linked Google, Telegram or email sign-in.',
    );
    expect(
      L10nRu().authRecoveryResetSeedWarning,
      'После сброса вход с этого устройства может быть невозможен без ключа '
      'восстановления или привязанного Google/Telegram/email.',
    );
  });

  testWidgets(
    'Sign-in methods lists Ключ восстановления on a 375×667 RU phone',
    (tester) async {
      await usePhoneSurface(tester);

      GetIt.I.registerFactory<CredentialsCubit>(
        () => CredentialsCubit(
          CredentialsCase(_FakeCredentialsRepository(), EmptyAuthLocal()),
          _UnusedPlatform(),
          _NoopEffects(),
        ),
      );
      addTearDown(GetIt.I.reset);

      final router = _TestRouter();
      addTearDown(router.dispose);

      final ru = L10nRu();

      await tester.pumpWidget(
        MaterialApp.router(
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) =>
              TenturaResponsiveScope(child: child ?? const SizedBox.shrink()),
          routerConfig: router.config(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(ru.signInsAndAccess), findsOneWidget);
      expect(find.text('Ключ восстановления'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
