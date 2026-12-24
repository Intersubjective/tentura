/// Opaque assistant mapping, never an address or an account identifier.
const clientKeySchema = {'type': 'string', 'minLength': 1, 'maxLength': 128};

String readClientKey(Object? value) {
  if (value is! String || value.trim().isEmpty || value.runes.length > 128) {
    throw const FormatException('Invalid client_key');
  }
  return value;
}
