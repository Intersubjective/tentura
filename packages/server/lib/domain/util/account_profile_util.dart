import 'package:tentura_root/consts.dart' show kTitleMaxLength, kTitleMinLength;

String? normalizeAccountDisplayName(String? raw) {
  final name = raw?.trim();
  if (name == null ||
      name.length < kTitleMinLength ||
      name.length > kTitleMaxLength) {
    return null;
  }
  return name;
}
