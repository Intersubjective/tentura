import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/auth/ui/screen/auth_login_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../../support/phone_surface.dart';

class _SignedOutAuthCubit extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(updatedAt: DateTime.utc(2026));

  @override
  Stream<AuthState> get stream => const Stream.empty();

  @override
  String get inviteEmail => 'invite@tentura.io';
}

void main() {
  for (final (size, textScale) in [
    (const Size(320, 568), 1.0),
    (const Size(320, 568), 2.0),
    (kPhoneSurface, 1.0),
  ]) {
    testWidgets(
      'RU account actions stay reachable at $size with ${textScale}x text',
      (
        tester,
      ) async {
        if (size == kPhoneSurface) {
          await usePhoneSurface(tester);
        } else {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
        }
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        GetIt.I.registerSingleton<AuthCubit>(_SignedOutAuthCubit());
        addTearDown(() => GetIt.I.unregister<AuthCubit>());
        final screenCubit = ScreenCubit.local();
        addTearDown(screenCubit.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('ru'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: BlocProvider.value(
              value: screenCubit,
              child: const TenturaResponsiveScope(child: AuthLoginScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final copy = L10nRu();
        for (final label in [
          copy.recoverFromQR,
          copy.recoverFromClipboard,
          copy.createNewAccount,
        ]) {
          final action = find.text(label);
          expect(action, findsOneWidget);
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          expect(action.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
