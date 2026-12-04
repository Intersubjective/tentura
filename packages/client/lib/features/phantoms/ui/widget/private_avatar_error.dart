import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/exception/private_photo_pick_exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/consts.dart';

String privateAvatarErrorMessage(L10n l10n, Exception error) => switch (error) {
  PrivatePhotoPickException.invalidFormat ||
  RemoteApiException(
    message: 'Invalid JPEG image',
  ) => l10n.personPhotoInvalidFormat,
  PrivatePhotoPickException.tooLarge ||
  RemoteApiException(
    message: kPrivateAvatarDimensionsError,
  ) => l10n.personPhotoDimensionsTooLarge,
  _ => l10n.errorGenericAction,
};
