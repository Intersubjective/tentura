import 'package:flutter/widgets.dart';
import 'package:tentura_root/domain/entity/localizable.dart';

import '../l10n/l10n.dart';

final class OkMessage extends LocalizableMessage {
  const OkMessage();

  @override
  String get toEn => 'Ok';

  @override
  String get toRu => 'Ок';
}

final class NoValidSeedMessage extends LocalizableMessage {
  const NoValidSeedMessage();

  @override
  String get toEn => 'There is no valid seed in clipboard';

  @override
  String get toRu => 'В буфере обмена нет корректной seed-фразы';
}

final class NoValidCodeMessage extends LocalizableMessage {
  const NoValidCodeMessage();

  @override
  String get toEn => 'There is no valid code in clipboard';

  @override
  String get toRu => 'В буфере обмена нет подходящего кода';
}

final class ClipboardCopiedMessage extends LocalizableMessage {
  const ClipboardCopiedMessage();

  @override
  String get toEn => lookupL10n(const Locale('en')).beaconRoomCopiedToClipboard;

  @override
  String get toRu => lookupL10n(const Locale('ru')).beaconRoomCopiedToClipboard;
}

final class LinkCopiedToClipboardMessage extends LocalizableMessage {
  const LinkCopiedToClipboardMessage();

  @override
  String get toEn => 'The link has been copied to the clipboard';

  @override
  String get toRu => 'Ссылка скопирована в буфер обмена';
}

/// The clipboard refused the write (e.g. a browser without permission); the
/// link stays selectable in the dialog (#349).
final class LinkCopyFailedMessage extends LocalizableMessage {
  const LinkCopyFailedMessage();

  @override
  String get toEn => "Couldn't copy the link. Select it above to copy it.";

  @override
  String get toRu =>
      'Не удалось скопировать ссылку. Выделите её выше, чтобы скопировать.';
}

final class NoHelpOffererForwardPathMessage extends LocalizableMessage {
  const NoHelpOffererForwardPathMessage();

  @override
  String get toEn =>
      'No forward path to this help offerer (showing your visible chain instead).';

  @override
  String get toRu =>
      'Нет цепочки пересылок до этого помощника (показываю видимую вам цепочку).';
}
