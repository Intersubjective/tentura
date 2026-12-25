import 'dart:isolate';

import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';

/// What a worker isolate asks the owner of the shared encoder. Every request
/// gets exactly one reply on [reply].
sealed class SharedEncoderRequest {
  const SharedEncoderRequest(this.reply);

  final SendPort reply;
}

/// Replied to with a [QueryEncoding].
final class EncodeQueryRequest extends SharedEncoderRequest {
  const EncodeQueryRequest(super.reply, this.query);

  final String query;
}

/// Replied to with a [SemanticSearchState].
final class EncoderStatusRequest extends SharedEncoderRequest {
  const EncoderStatusRequest(super.reply);
}

/// The process-wide encoder as seen from a web or task worker isolate.
final class SharedQueryEncoder extends QueryEncoderPort
    implements SemanticSearchStatusPort {
  SharedQueryEncoder(SendPort owner)
    : _owner = owner,
      super(
        (query) => _ask(owner, (reply) => EncodeQueryRequest(reply, query)),
      );

  final SendPort _owner;

  @override
  Future<SemanticSearchState> status() =>
      _ask(_owner, EncoderStatusRequest.new);

  static Future<T> _ask<T>(
    SendPort owner,
    SharedEncoderRequest Function(SendPort reply) request,
  ) async {
    final reply = ReceivePort();
    owner.send(request(reply.sendPort));
    return await reply.first as T;
  }
}
