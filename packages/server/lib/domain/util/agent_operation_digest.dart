import 'dart:convert';

import 'package:crypto/crypto.dart';

/// SHA-256 of JSON canonicalized with UTF-16 property ordering and the
/// ECMAScript number representation.
String agentOperationArgumentHash(Map<String, Object?> arguments) => sha256
    .convert(utf8.encode(_canonicalJson(agentBusinessArguments(arguments))))
    .toString();

const _operationControls = {'operation_id', 'confirm', 'requestState', '_meta'};

Map<String, Object?> agentBusinessArguments(Map<String, Object?> arguments) => {
  for (final MapEntry(:key, :value) in arguments.entries)
    if (!_operationControls.contains(key)) key: value,
};

String _canonicalJson(Object? value) => switch (value) {
  null => 'null',
  final bool boolean => boolean.toString(),
  final String string => _canonicalString(string),
  final num number => _canonicalNumber(number.toDouble()),
  final List<Object?> list => '[${list.map(_canonicalJson).join(',')}]',
  final Map<String, Object?> map =>
    '{${(map.keys.toList()..sort()).map((key) => '${_canonicalString(key)}:${_canonicalJson(map[key])}').join(',')}}',
  _ => throw const FormatException('Invalid agent operation JSON value'),
};

String _canonicalString(String value) {
  if (utf8.decode(utf8.encode(value)) != value) {
    throw const FormatException('Invalid Unicode in agent operation arguments');
  }
  return jsonEncode(value);
}

String _canonicalNumber(double value) {
  if (!value.isFinite) {
    throw const FormatException('Non-finite agent operation argument');
  }
  if (value == 0) return '0';
  final text = value.toString();
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

String deriveAgentOperationKey(
  String grantId,
  String tool,
  String operationId,
  int effectIndex,
  int targetLimit,
) {
  const prefix = 'ag1_';
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  RangeError.checkNotNegative(effectIndex, 'effectIndex');
  if (targetLimit <= prefix.length) {
    throw ArgumentError.value(
      targetLimit,
      'targetLimit',
      'No room for a digest',
    );
  }

  final digest = sha256.convert(
    utf8.encode('$grantId$tool$operationId$effectIndex'),
  );
  final key = StringBuffer(prefix);
  var pending = 0;
  var bits = 0;
  for (final byte in digest.bytes) {
    pending = (pending << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      key.write(alphabet[(pending >> bits) & 31]);
    }
    pending &= (1 << bits) - 1;
  }
  if (bits > 0) key.write(alphabet[(pending << (5 - bits)) & 31]);
  final value = key.toString();
  return value.length <= targetLimit ? value : value.substring(0, targetLimit);
}
