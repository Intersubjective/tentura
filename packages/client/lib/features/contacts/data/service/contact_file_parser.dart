import 'dart:convert';
import 'dart:typed_data';

import 'package:tentura_root/domain/contact_import_limits.dart';

import '../../domain/entity/imported_contact.dart';

export '../../domain/entity/imported_contact.dart';

final _vCardFold = RegExp(r'\r?\n[ \t]');
final _vCardEscape = RegExp(r'\\([\\,;nN])');
final _vCardNameParts = RegExp(r'^((?:\\.|[^;\\])*)(?:;((?:\\.|[^;\\])*))?');
final _telephoneScheme = RegExp('^tel:', caseSensitive: false);
final _imageDataUri = RegExp(
  '^data:image/[^;,]+;base64,',
  caseSensitive: false,
);

final _binaryControls = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]');

String _decodeContactText(List<int> bytes) {
  final text = utf8.decode(bytes);
  if (_binaryControls.hasMatch(text)) {
    throw const FormatException('Contact file contains binary data');
  }
  return text;
}

List<ImportedContact> parseVCard(
  List<int> bytes, {
  int? maxContacts,
  bool validateFile = false,
}) {
  final text = _decodeContactText(bytes);
  if (text.trim().isEmpty) return [];
  final contacts = <ImportedContact>[];
  List<String>? card;
  var sawSupportedCard = false;
  for (final line in const LineSplitter().convert(
    text.replaceAll(_vCardFold, ''),
  )) {
    switch (line.toUpperCase()) {
      case 'BEGIN:VCARD':
        card = [];
      case 'END:VCARD':
        if (card == null ? null : _parseCard(card) case (:final contact)) {
          sawSupportedCard = true;
          if (contact != null) {
            contacts.add(contact);
            if (contacts.length == maxContacts) return contacts;
          }
        }
        card = null;
      default:
        card?.add(line);
    }
  }
  if (validateFile && !sawSupportedCard) {
    throw const FormatException('No complete, supported vCard');
  }
  return contacts;
}

({ImportedContact? contact})? _parseCard(List<String> lines) {
  var version = '';
  var name = '';
  var structuredName = '';
  final emails = <String, String>{};
  final phones = <String>[];
  Uint8List? photo;

  for (final line in lines) {
    final delimiter = line.indexOf(':');
    if (delimiter < 1) continue;
    final property = line.substring(0, delimiter).toUpperCase().split(';');
    final value = line.substring(delimiter + 1).trim();
    if (value.isEmpty) continue;

    switch (property.first.split('.').last) {
      case 'VERSION':
        version = value;
      case 'FN':
        name = _vCardText(value);
      case 'N':
        final parts = _vCardNameParts.firstMatch(value);
        structuredName = _joinName(
          _vCardText(parts?[2] ?? ''),
          _vCardText(parts?[1] ?? ''),
        );
      case 'EMAIL':
        if (emails.length == kContactImportMaxDetailsPerKind) continue;
        final email = _vCardText(value);
        if (_isValidDetail(email, kContactImportMaxEmailLength)) {
          emails.putIfAbsent(email.toLowerCase(), () => email);
        }
      case 'TEL':
        final phone = _vCardText(value.replaceFirst(_telephoneScheme, ''));
        _addDetail(phones, phone, kContactImportMaxPhoneLength);
      case 'PHOTO':
        photo ??= _decodePhoto(property, value);
    }
  }

  if (version != '3.0' && version != '4.0') return null;
  return (
    contact: ImportedContact.fromFields(
      name.isEmpty ? structuredName : name,
      emails.values.toList(),
      phones,
      photoBytes: photo,
    ),
  );
}

String _vCardText(String value) =>
    value.replaceAllMapped(_vCardEscape, (match) {
      final escaped = match.input[match.start + 1];
      return escaped == 'n' || escaped == 'N' ? '\n' : escaped;
    }).trim();

Uint8List? _decodePhoto(List<String> property, String value) {
  final imageUri = _imageDataUri.matchAsPrefix(value);
  if (imageUri == null && !property.contains('ENCODING=B')) return null;
  final payload = imageUri == null ? value : value.substring(imageUri.end);
  if (payload.isEmpty) return null;
  const maxPhotoBytes = 1024 * 1024;
  const maxBase64Length = 4 * ((maxPhotoBytes + 2) ~/ 3);
  try {
    final encoded = payload.contains('%') ? base64.normalize(payload) : payload;
    if (encoded.length > maxBase64Length) return null;
    final decoded = base64Decode(encoded);
    return decoded.length <= maxPhotoBytes ? decoded : null;
  } on FormatException {
    return null;
  }
}

final _csvUnquotedValue = RegExp(r'[^",\r\n]*');
final _csvDelimiter = RegExp(r',|\r\n?|\n|$');
final _lineBreak = RegExp(r'\r\n?|\n');
final _emailHeader = RegExp(r'^E-mail [0-9]+ - Value$');
final _phoneHeader = RegExp(r'^Phone [0-9]+ - Value$');
final _capabilityHeader = RegExp(
  r'^capabilit(?:y|ies|y tags)$',
  caseSensitive: false,
);

List<ImportedContact> parseGoogleContactsCsv(
  List<int> bytes, {
  int? maxContacts,
  bool validateFile = false,
}) {
  final text = _decodeContactText(bytes);
  if (text.trim().isEmpty) return [];
  final header = _readCsvHeader(text);
  final columns = header.columns;
  if (columns == null) {
    if (validateFile) throw const FormatException('Malformed CSV header');
    return [];
  }
  final name = columns.indexOf('Name');
  final firstName = _nameColumn(columns, 'First Name', 'Given Name');
  final lastName = _nameColumn(columns, 'Last Name', 'Family Name');
  final emails = _valueColumns(columns, _emailHeader);
  final phones = _valueColumns(columns, _phoneHeader);
  if (name < 0 &&
      firstName < 0 &&
      lastName < 0 &&
      emails.isEmpty &&
      phones.isEmpty) {
    if (validateFile) throw const FormatException('Unknown contact CSV header');
    return [];
  }

  final contacts = <ImportedContact>[];
  var offset = header.end;
  var sawMalformedRow = false;
  // Short malformed rows can be skipped. Bound the work spent retrying rows
  // after a delimiter or quote error, especially quotes that run to EOF.
  var recoveryBudget = 64 * 1024;
  while (offset < text.length) {
    final row = _readCsvRow(text, offset);
    final cells = row.cells;
    if (cells == null) {
      sawMalformedRow = true;
      recoveryBudget -= row.end - offset + 1;
      if (recoveryBudget < 0) break;
      final newline = _lineBreak.allMatches(text, offset).firstOrNull;
      if (newline == null) break;
      offset = newline.end;
      continue;
    }
    offset = row.end;
    final displayName = _cell(cells, name).trim();
    final contact = ImportedContact.fromFields(
      displayName.isNotEmpty
          ? displayName
          : _joinName(
              _cell(cells, firstName).trim(),
              _cell(cells, lastName).trim(),
            ),
      _csvValues(cells, emails, kContactImportMaxEmailLength),
      _csvValues(cells, phones, kContactImportMaxPhoneLength),
    );
    if (contact != null) {
      contacts.add(contact);
      if (contacts.length == maxContacts) break;
    }
  }
  if (validateFile && contacts.isEmpty && sawMalformedRow) {
    throw const FormatException('No readable rows in malformed contact CSV');
  }
  return contacts;
}

/// Whether the file has a column for the capabilities contacts once had. The
/// import ignores such a column.
bool hasCapabilityColumn(List<int> bytes) =>
    _readCsvHeader(
      _decodeContactText(bytes),
    ).columns?.any(_capabilityHeader.hasMatch) ??
    false;

({List<String>? columns, int end}) _readCsvHeader(String text) {
  final row = _readCsvRow(text, 0);
  return (
    columns: row.cells?.map((cell) => cell.trim()).toList(),
    end: row.end,
  );
}

({List<String>? cells, int end}) _readCsvRow(String text, int start) {
  final cells = <String>[];
  var offset = start;
  while (true) {
    if (text.startsWith('"', offset)) {
      final valueStart = ++offset;
      // Scan each quoted value once. Doubled quotes are escaped characters.
      while (true) {
        final quote = text.indexOf('"', offset);
        if (quote < 0) return (cells: null, end: text.length);
        offset = quote + 1;
        if (text.startsWith('"', offset)) {
          offset++;
          continue;
        }
        cells.add(text.substring(valueStart, quote).replaceAll('""', '"'));
        break;
      }
    } else {
      final match = _csvUnquotedValue.matchAsPrefix(text, offset);
      if (match == null) return (cells: null, end: offset);
      cells.add(text.substring(offset, match.end));
      offset = match.end;
    }
    final delimiter = _csvDelimiter.matchAsPrefix(text, offset);
    if (delimiter == null) return (cells: null, end: offset);
    if (!text.startsWith(',', offset)) {
      return (cells: cells, end: delimiter.end);
    }
    offset = delimiter.end;
  }
}

int _nameColumn(List<String> columns, String current, String legacy) {
  final index = columns.indexOf(current);
  return index >= 0 ? index : columns.indexOf(legacy);
}

List<int> _valueColumns(List<String> columns, RegExp header) => [
  for (final (index, column) in columns.indexed)
    if (header.hasMatch(column)) index,
];

String _cell(List<String> cells, int index) =>
    index >= 0 && index < cells.length ? cells[index] : '';

List<String> _csvValues(List<String> cells, List<int> columns, int maxLength) {
  final values = <String>[];
  for (final index in columns) {
    for (final value in _cell(cells, index).split(' ::: ')) {
      _addDetail(values, value.trim(), maxLength);
      if (values.length == kContactImportMaxDetailsPerKind) return values;
    }
  }
  return values;
}

void _addDetail(List<String> values, String value, int maxLength) {
  if (values.length < kContactImportMaxDetailsPerKind &&
      _isValidDetail(value, maxLength)) {
    values.add(value);
  }
}

bool _isValidDetail(String value, int maxLength) =>
    value.isNotEmpty && value.runes.length <= maxLength;

String _joinName(String first, String last) =>
    [first, last].where((part) => part.isNotEmpty).join(' ');
