import 'dart:convert';
import 'dart:io';

import 'package:tentura_server/domain/policy/request_query_policy.dart';

/// Reads `[{title, description}]` from standard input and writes the search
/// text of each Request as a JSON list. The native suite measures those texts
/// with the real tokenizer.
///
/// The one place that binds that suite to the derivation: point it at the
/// function that `forwardSuggestions` calls if that has another name.
Future<void> main() async {
  final requests = jsonDecode(await utf8.decodeStream(stdin)) as List<Object?>;
  stdout.write(
    jsonEncode([
      for (final request in requests.cast<Map<String, Object?>>())
        requestSearchQuery(
          title: request['title']! as String,
          description: request['description']! as String,
        ),
    ]),
  );
}
