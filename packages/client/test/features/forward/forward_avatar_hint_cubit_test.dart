import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/features/forward/ui/bloc/forward_avatar_hint_cubit.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

class _DeviceSettings extends Fake implements SettingsRepositoryPort {
  bool dismissed = false;

  @override
  Future<bool> getForwardAvatarHintDismissed() async => dismissed;

  @override
  Future<void> setForwardAvatarHintDismissed(bool value) async =>
      dismissed = value;
}

void main() {
  test('the hint shows until dismissed, then never again here', () async {
    final settings = _DeviceSettings();
    final first = ForwardAvatarHintCubit(settings: settings);
    addTearDown(first.close);
    expect(first.state, isFalse, reason: 'nothing flashes before the answer');
    await first.load();
    expect(first.state, isTrue);
    await first.dismiss();
    expect(first.state, isFalse);

    final next = ForwardAvatarHintCubit(settings: settings);
    addTearDown(next.close);
    await next.load();
    expect(next.state, isFalse);
  });
}
