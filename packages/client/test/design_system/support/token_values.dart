/// Reads a prospective instance getter without preventing the test from loading
/// on the baseline, where that getter may not exist yet.
Object? readToken(Object? Function() getter, {Object? ifMissing}) {
  try {
    return getter();
  } on NoSuchMethodError {
    return ifMissing;
  }
}
