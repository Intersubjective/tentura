import 'dart:typed_data';

import 'package:tentura_root/domain/contact_import_limits.dart';

final class ImportedContact {
  ImportedContact._(
    this.name,
    List<String> emails,
    List<String> phones, {
    Uint8List? photoBytes,
    this.mergedDuplicates = 0,
  }) : emails = List.unmodifiable(emails),
       phones = List.unmodifiable(phones),
       photoBytes = photoBytes?.asUnmodifiableView();

  factory ImportedContact._merge(List<ImportedContact> group) {
    final emails = <String, String>{};
    final phones = <String>{};
    Uint8List? photo;
    for (final contact in group) {
      for (final email in contact.emails) {
        if (emails.length == kContactImportMaxDetailsPerKind) break;
        emails.putIfAbsent(email.toLowerCase(), () => email);
      }
      for (final phone in contact.phones) {
        if (phones.length == kContactImportMaxDetailsPerKind) break;
        phones.add(phone);
      }
      photo ??= contact.photoBytes;
    }
    return ImportedContact._(
      group.first.name,
      emails.values.toList(),
      phones.toList(),
      photoBytes: photo,
      mergedDuplicates: group.length - 1,
    );
  }

  final String name;
  final List<String> emails;
  final List<String> phones;
  final Uint8List? photoBytes;
  final int mergedDuplicates;

  static ImportedContact? fromFields(
    String name,
    List<String> emails,
    List<String> phones, {
    Uint8List? photoBytes,
  }) {
    if (name.isEmpty && emails.isEmpty && phones.isEmpty) return null;
    return ImportedContact._(name, emails, phones, photoBytes: photoBytes);
  }

  static List<ImportedContact> mergeByEmail(List<ImportedContact> contacts) {
    final parents = List.generate(contacts.length, (index) => index);
    int root(int index) {
      var current = index;
      while (parents[current] != current) {
        parents[current] = parents[parents[current]];
        current = parents[current];
      }
      return current;
    }

    // Find all links before trimming details. A card can connect two groups
    // even when their shared addresses would not fit in the merged row.
    final firstByEmail = <String, int>{};
    for (final (index, contact) in contacts.indexed) {
      for (final email in contact.emails) {
        final first = root(
          firstByEmail.putIfAbsent(email.toLowerCase(), () => index),
        );
        final current = root(index);
        // The earliest source card represents the group.
        if (first < current) {
          parents[current] = first;
        } else {
          parents[first] = current;
        }
      }
    }

    final groups = <int, List<ImportedContact>>{};
    for (final (index, contact) in contacts.indexed) {
      (groups[root(index)] ??= []).add(contact);
    }
    return [
      for (final group in groups.values)
        if (group.length == 1) group.single else ImportedContact._merge(group),
    ];
  }
}
