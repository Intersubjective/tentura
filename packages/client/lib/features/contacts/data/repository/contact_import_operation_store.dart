import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom_import.dart';
import 'package:tentura_root/domain/contact_import_limits.dart';
import 'package:uuid/uuid.dart';

import 'contact_import_lock.dart'
    if (dart.library.js_interop) 'contact_import_lock_web.dart';

/// Keeps an opaque server replay ID until the submission finishes or expires.
/// The lookup digest stays on this device. Neither the file nor its rows are
/// stored here, and the digest is never sent to the server.
final class ContactImportOperationStore {
  ContactImportOperationStore(String accountId) : _accountId = accountId;

  final String _accountId;

  String _key(List<PhantomImportContact> rows, bool keepContacts) {
    final input = jsonEncode([
      _accountId,
      keepContacts,
      for (final row in rows)
        [
          row.name,
          // Keep the old digest for submissions with at most one of each.
          if (row.emails.length > 1) row.emails else row.emails.firstOrNull,
          if (row.phones.length > 1) row.phones else row.phones.firstOrNull,
        ],
    ]);
    return 'contact_import:${sha256.convert(utf8.encode(input))}';
  }

  Future<T> run<T>(
    List<PhantomImportContact> rows,
    bool keepContacts,
    Future<T> Function(String operationId) import,
  ) {
    final key = _key(rows, keepContacts);
    return withContactImportLock(key, () async {
      final preferences = await SharedPreferences.getInstance();
      await preferences.reload();
      final now = clock.now().toUtc();
      final cutoff = now.subtract(kContactImportReplayLifetime);
      final saved = preferences.get(key);
      final String id;
      if (saved case [
        final String pending,
        final String timestamp,
      ] when DateTime.tryParse(timestamp)?.isAfter(cutoff) ?? false) {
        id = pending;
      } else {
        id = const Uuid().v4();
        if (!await preferences.setStringList(key, [
          id,
          now.toIso8601String(),
        ])) {
          throw const UnknownException();
        }
      }
      final result = await import(id);
      await preferences.remove(key);
      return result;
    });
  }
}
