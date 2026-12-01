import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';

import 'web_app_version_parser.dart';

/// Reads the currently deployed web version from the same-origin manifest.
Future<Version?> getDeployedWebAppVersion() async {
  final url = Uri.base
      .resolve('/version.json')
      .replace(
        queryParameters: {
          'cachebuster': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      );
  try {
    final response = await http.get(url);
    if (response.statusCode != 200) return null;
    final version = parseWebAppVersionFromJson(response.body);
    return version == null ? null : Version.parse(version);
  } on http.ClientException {
    return null;
  } on FormatException {
    return null;
  }
}
