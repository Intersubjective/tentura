import 'dev_login_path.dart';

const _redactedValue = '<redacted>';
final _devLoginSecret = RegExp('($devLoginPath)[^\\s]*');

// Developer MCP has no query parameters. Do not log a bearer mistakenly
// sent in the URL, regardless of which query name the caller chose.
final _devMcpQuery = RegExp(r'(/_qa/mcp\?)[^\s]*');

// Shelf logs the normalized URI, where the BOM remains percent-encoded.
// Dart drops a leading UTF-8 BOM when decoding a query parameter name.
final _sensitiveQueryParameter = RegExp(
  '[?&](?:%EF%BB%BF)?(?:_qa_token|objectKey|code|t)=',
);
final _queryParameter = RegExp(r'([?&][^?&=\s]+=)([^&\s]*)');

// Decode ASCII escapes for inspection only, including further encodings of
// the percent sign. Unrelated bytes and malformed UTF-8 cannot stop redaction.
final _encodedAscii = RegExp('%(?:25)*[0-7][0-9A-Fa-f]');

String sanitizeRequestLogMessage(String message) => message
    .replaceAllMapped(_devLoginSecret, (match) => '${match[1]}$_redactedValue')
    .replaceAllMapped(_devMcpQuery, (match) => '${match[1]}$_redactedValue')
    .replaceAllMapped(
      _queryParameter,
      (match) {
        final prefix = match[1] ?? '';
        final value = match[2] ?? '';
        return _sensitiveQueryParameter.hasMatch(prefix) ||
                _sensitiveQueryParameter.hasMatch(
                  value.replaceAllMapped(
                    _encodedAscii,
                    (escape) => String.fromCharCode(
                      int.parse(
                        escape.input.substring(escape.end - 2, escape.end),
                        radix: 16,
                      ),
                    ),
                  ),
                )
            ? '$prefix$_redactedValue'
            : '$prefix$value';
      },
    );

void sanitizedRequestLogger(
  String message, {
  required bool isError,
}) {
  final sanitized = sanitizeRequestLogMessage(message);
  if (isError) {
    print('[ERROR] $sanitized');
  } else {
    print(sanitized);
  }
}
