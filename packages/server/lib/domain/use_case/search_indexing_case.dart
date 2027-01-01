import 'dart:async';
import 'dart:typed_data';

import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/domain/policy/statement_passages.dart';
import 'package:tentura_server/domain/port/index_encoder_port.dart';
import 'package:tentura_server/domain/port/search_index_port.dart';

/// Works off the indexing jobs, one native call at a time, so that a crash
/// points at one revision and a query never waits for more than one passage.
final class SearchIndexingCase {
  SearchIndexingCase(
    this._index,
    this._encoder, {
    required this._onError,
  });

  static const _idle = Duration(seconds: 1);

  final SearchIndexPort _index;
  final IndexEncoderPort _encoder;
  final void Function(Object error) _onError;
  final _stopped = Completer<void>();

  var _staged = false;
  var _backfilled = false;
  var _active = false;
  List<Float32List>? _background;

  Future<void> run() async {
    while (!_stopped.isCompleted) {
      var worked = false;
      try {
        worked = await _work();
      } on Object catch (error) {
        _onError(error);
      }
      if (!worked) {
        await Future.any([_stopped.future, Future<void>.delayed(_idle)]);
      }
    }
  }

  /// Begins nothing new. The call in progress may still end.
  void stop() {
    if (!_stopped.isCompleted) _stopped.complete();
  }

  /// Returns whether there may be more to do at once.
  Future<bool> _work() async {
    if (!_staged) {
      await _index.stage();
      _staged = true;
    }
    if (!_backfilled) _backfilled = await _index.backfill();
    final job = await _index.claim();
    if (job != null) return _process(job);
    if (_backfilled && !_active) _active = await _index.activate();
    return !_backfilled;
  }

  Future<bool> _process(SearchIndexJob job) async {
    final passage = job.passage;
    if (passage == null || _stopped.isCompleted) {
      await _index.release(job);
      return false;
    }
    final background = job.sourceType == 'statement'
        ? await _encodeBackground()
        : const <Float32List>[];
    if (background == null) {
      await _index.release(job);
      return false;
    }
    if (!await _index.begin(job)) return true;
    final parts = background.isEmpty
        ? const <String>[]
        : statementPassages(passage);
    final passages = <StatementPassage>[];
    late Float32List vector;
    for (final (index, text) in [passage, ...parts].indexed) {
      if (_stopped.isCompleted) {
        await _index.release(job);
        return false;
      }
      switch (await _encoder.encodePassage(text)) {
        case IndexEncoded(vector: final encoded):
          if (index == 0) {
            vector = encoded;
          } else {
            passages.add((vector: encoded, mean: _mean(encoded, background)));
          }
        case IndexEncodingFailed():
          await _index.fail(job);
          return true;
        case IndexEncodingRefused():
          await _index.release(job);
          return false;
      }
    }
    final stored = await _index.store(
      job,
      vector,
      background.isEmpty ? null : _mean(vector, background),
      passages: passages,
    );
    // If the lease is lost this changes nothing.
    if (!stored) await _index.fail(job);
    return true;
  }

  /// Null while the encoder does not deliver it.
  Future<List<Float32List>?> _encodeBackground() async {
    if (_background case final background?) return background;
    final vectors = <Float32List>[];
    for (final query in kBackgroundQueries) {
      final encoding = await _encoder.encodeBackground(query);
      if (encoding is! IndexEncoded) return null;
      vectors.add(encoding.vector);
    }
    return _background = vectors;
  }

  static double _mean(Float32List vector, List<Float32List> background) {
    var sum = 0.0;
    for (final query in background) {
      for (var i = 0; i < vector.length; i++) {
        sum += vector[i] * query[i];
      }
    }
    return sum / background.length;
  }
}
