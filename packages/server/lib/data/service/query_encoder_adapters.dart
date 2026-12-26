import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';

final class UnavailableQueryEncoder extends QueryEncoderPort {
  const UnavailableQueryEncoder() : super(_encode);

  static Future<QueryEncoding> _encode(String query) async =>
      const QueryEncodingUnavailable();
}

/// Search by meaning is off, or this process has no shared encoder.
final class DisabledSemanticSearchStatus implements SemanticSearchStatusPort {
  const DisabledSemanticSearchStatus();

  @override
  Future<SemanticSearchState> status() async => SemanticSearchState.disabled;
}

/// Model-free fixture encoder. Centering bytes on a half-integer guarantees
/// a nonzero norm, even for an empty query.
final class DeterministicQueryEncoder extends QueryEncoderPort {
  const DeterministicQueryEncoder() : super(_encode);

  static Future<QueryEncoding> _encode(String query) async {
    final bytes = sha256.convert(utf8.encode(query)).bytes;
    final vector = [for (final byte in bytes) byte - 127.5];
    final norm = sqrt(vector.fold<double>(0, (sum, x) => sum + x * x));
    return QueryEncoded([for (final x in vector) x / norm]);
  }
}
