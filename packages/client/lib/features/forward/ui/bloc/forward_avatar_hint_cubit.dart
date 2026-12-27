import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

/// Whether to say, once on this device, that a photo in the picker opens the
/// profile.
class ForwardAvatarHintCubit extends Cubit<bool> {
  ForwardAvatarHintCubit({SettingsRepositoryPort? settings})
    : _settings = settings ?? GetIt.I.maybeGet<SettingsRepositoryPort>(),
      super(false);

  final SettingsRepositoryPort? _settings;

  Future<void> load() async {
    final settings = _settings;
    if (settings == null) return;
    final dismissed = await settings.getForwardAvatarHintDismissed();
    if (!isClosed) emit(!dismissed);
  }

  /// Closed by hand, or not needed any more: a photo was tapped.
  Future<void> dismiss() async {
    if (!state) return;
    emit(false);
    await _settings?.setForwardAvatarHintDismissed(true);
  }
}
