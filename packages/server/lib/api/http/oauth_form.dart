import 'package:shelf_plus/shelf_plus.dart';

Future<Map<String, String>?> readOAuthForm(
  Request request, {
  bool allowRepeatedScope = false,
  bool opaqueToken = false,
}) async {
  final mediaType = request.headers['content-type']?.split(';').first.trim();
  if (mediaType?.toLowerCase() != 'application/x-www-form-urlencoded') {
    return null;
  }
  try {
    return oauthRequestFields(
      Uri(query: await request.readAsString()),
      allowRepeatedScope: allowRepeatedScope,
      opaqueToken: opaqueToken,
    );
  } on FormatException {
    return null;
  }
}

Map<String, String>? oauthRequestFields(
  Uri uri, {
  bool allowRepeatedScope = false,
  bool opaqueToken = false,
}) {
  final Map<String, List<String>> values;
  try {
    values = uri.queryParametersAll;
  } on FormatException {
    return null;
  }
  for (final entry in values.entries) {
    if (entry.value.length != 1 &&
        !(allowRepeatedScope && entry.key == 'scope')) {
      return null;
    }
    if (!(opaqueToken && entry.key == 'token') &&
        entry.value.any((value) => value.contains('\u0000'))) {
      return null;
    }
  }
  return values.map((name, value) => MapEntry(name, value.join(' ')));
}
