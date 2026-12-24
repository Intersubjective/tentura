import 'dart:async';
import 'dart:io';
import 'dart:isolate';
// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:test/test.dart';

import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

// Test driver for the pure ranking suite, like field_content_maintenance.dart.
// The plan specifies behavior but there is no production Dart API yet. These
// fixture types belong only to tests. When choosing the real API, adapt the
// calls and projections IN THIS FILE, not the scenarios or expectations. In
// particular, the server need not accept these records, use the provisional
// spellings below, or construct its encoders without dependencies. The driver
// must not rank, select quotes, assign reasons or strip fields from results.

/// `mean` is the passage's mean similarity to the background requests.
typedef StatementVectorFixture = ({
  VisibleStatementRevision statement,
  List<double> vector,
  double mean,
});
typedef PeopleFixture = ({
  List<String> direct,
  List<StatementSearchHit> keyword,
  List<StatementVectorFixture> semantic,
});

/// The fields of a statement hit, for the readable text of a Request or Post.
typedef ContentHitFixture = ({
  String id,
  String text,
  int matchedTerms,
  int totalTerms,
  bool exactPhrase,
  List<StatementHighlight> highlights,
});

/// Only statements have a mean: content is scored by plain similarity.
typedef ContentVectorFixture = ({String id, List<double> vector});
typedef ContentFixture = ({
  List<String> direct,
  List<ContentHitFixture> keyword,
  List<ContentVectorFixture> semantic,
});

// Keep the original result objects for the public-shape assertions. Mirrors
// read named fields on both records and classes, including inherited getters.
extension type RankedHitView(Object raw) {
  String get id => vm.reflect(raw).getField(#id).reflectee as String;

  Object get reason => vm.reflect(raw).getField(#reason).reflectee as Object;

  QuoteView? get quote {
    final value = vm.reflect(raw).getField(#quote).reflectee;
    return value == null ? null : QuoteView(value as Object);
  }
}

extension type QuoteView(Object raw) {
  StatementRevisionView get statement =>
      vm.reflect(raw).getField(#statement).reflectee as StatementRevisionView;
  Object get highlights =>
      vm.reflect(raw).getField(#highlights).reflectee as Object;
}

typedef RankedGroups = ({
  List<RankedHitView> people,
  List<RankedHitView> requests,
  List<RankedHitView> posts,
});

typedef SearchFixture = ({
  String query,
  Map<String, Set<({String term, bool exact})>> matchesByForm,
  List<double>? queryVector,
  PeopleFixture people,
  ContentFixture requests,
  ContentFixture posts,
  int limit,
  int? k,
});

enum EncoderFixture { deterministic, unavailable }

// Preserve the production outcome discriminator separately from the vector.
typedef EncodingObservation = ({Object status, List<double>? vector});

// Provisional VM binding only. This is the single replaceable call site for
// each future API; the behavior suite doesn't discover or assert any symbols.
const _policyLibrary =
    'package:tentura_server/domain/policy/search_rank_policy.dart';
const _portLibrary =
    'package:tentura_server/domain/port/query_encoder_port.dart';
const _adapterLibrary =
    'package:tentura_server/data/service/query_encoder_adapters.dart';

Future<vm.LibraryMirror> _library(String uri, String behavior) async {
  final file = await Isolate.resolvePackageUri(Uri.parse(uri));
  if (file == null || !File.fromUri(file).existsSync()) {
    fail('$behavior is not available: there is no $uri.');
  }
  // Errors inside an existing library propagate unchanged.
  return vm.currentMirrorSystem().isolate.loadUri(Uri.parse(uri));
}

Future<RankedGroups> rankFixture(SearchFixture input) async {
  final library = await _library(_policyLibrary, 'Search result ranking');
  // Omit k when testing the production default.
  final result = library.invoke(#rankSearchResults, const <Object>[], {
    #query: input.query,
    #matchesByForm: input.matchesByForm,
    #queryVector: input.queryVector,
    #people: input.people,
    #requests: input.requests,
    #posts: input.posts,
    #limit: input.limit,
    #k: ?input.k,
  });
  List<RankedHitView> group(Symbol name) => [
    for (final row in result.getField(name).reflectee as Iterable<Object>)
      RankedHitView(row),
  ];
  return (
    people: group(#people),
    requests: group(#requests),
    posts: group(#posts),
  );
}

Future<EncodingObservation> encodeFixture(
  EncoderFixture fixture,
  String query,
) async {
  final port = await _library(_portLibrary, 'The query encoder port');
  final adapters = await _library(_adapterLibrary, 'Query encoding');
  final constructor = switch (fixture) {
    EncoderFixture.deterministic => #DeterministicQueryEncoder,
    EncoderFixture.unavailable => #UnavailableQueryEncoder,
  };
  final type = adapters.declarations[constructor]! as vm.ClassMirror;
  final encoder = type.newInstance(Symbol.empty, const <Object>[]);
  final contract = port.declarations[#QueryEncoderPort]! as vm.ClassMirror;
  expect(
    encoder.type.isSubtypeOf(contract),
    isTrue,
    reason: 'Both adapters must be usable through the same query port',
  );
  final outcome =
      await (encoder.invoke(#encode, [query]).reflectee as FutureOr<Object>);
  final response = vm.reflect(outcome);
  // Only a typed unavailable outcome can map to a missing query vector.
  final unavailable =
      port.declarations[#QueryEncodingUnavailable]! as vm.ClassMirror;
  return (
    status: outcome.runtimeType,
    vector: response.type.isSubtypeOf(unavailable)
        ? null
        : response.getField(#vector).reflectee as List<double>,
  );
}
