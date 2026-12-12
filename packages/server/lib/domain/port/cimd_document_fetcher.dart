typedef CimdDocument = ({
  List<int> bytes,
  Uri url,
  List<String> cacheControl,
  List<String> age,
});

abstract interface class CimdDocumentFetcher {
  Future<CimdDocument?> fetch(Uri url, {required int byteCap});
}
