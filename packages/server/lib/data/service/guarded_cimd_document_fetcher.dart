import 'dart:io';

import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/cimd_document_fetcher.dart';

import 'guarded_fetcher.dart';

@LazySingleton(
  as: CimdDocumentFetcher,
  env: [Environment.dev, Environment.prod],
)
final class GuardedCimdDocumentFetcher implements CimdDocumentFetcher {
  GuardedCimdDocumentFetcher() : this.withFetcher(GuardedFetcher());

  const GuardedCimdDocumentFetcher.withFetcher(this._fetcher);

  final GuardedFetcher _fetcher;

  @override
  Future<CimdDocument?> fetch(Uri url, {required int byteCap}) async {
    try {
      return await _fetcher.fetchDocument(url, byteCap: byteCap);
    } on FetchRefusal {
      return null;
    } on IOException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
