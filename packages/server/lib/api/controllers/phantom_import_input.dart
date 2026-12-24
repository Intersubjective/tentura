import 'package:tentura_root/domain/contact_import_limits.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

List<PhantomImportRow> readPhantomImportRows(Object? value) {
  if (value is! List<Object?>) {
    throw const IdWrongException(description: 'Expected a list of contacts');
  }
  if (value.length > kContactImportMaxRows) {
    throw const IdWrongException(
      description:
          'A maximum of $kContactImportMaxRows contacts is allowed per import',
    );
  }
  return [for (final row in value) _readContact(row)];
}

PhantomImportRow _readContact(Object? row) {
  if (row
      case final Map<String, Object?> fields && {'name': final String name}) {
    return PhantomImportRow(
      (
        name: name,
        emails: readContactValues(fields['emails']),
        phones: readContactValues(fields['phones']),
      ),
      emoji: readContactText(fields['emoji']),
      note: readContactText(fields['note']),
      tagIds: readContactValues(fields['tagIds']),
      capabilities: readContactValues(fields['capabilities']),
    );
  }
  throw const IdWrongException(description: 'Invalid contact row');
}

List<String> readContactValues(Object? values) => switch (values) {
  null => const [],
  final List<Object?> items => [
    for (final item in items)
      if (item is String)
        item
      else
        throw const IdWrongException(description: 'Invalid contact detail'),
  ],
  _ => throw const IdWrongException(description: 'Invalid contact detail'),
};

String? readContactText(Object? value) => switch (value) {
  null => null,
  final String text => text,
  _ => throw const IdWrongException(description: 'Invalid contact detail'),
};
