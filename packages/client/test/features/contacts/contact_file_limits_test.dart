@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tentura/features/contacts/data/service/contact_file_parser.dart';
import 'package:tentura/features/contacts/data/service/contact_import_file.dart';
import 'package:test/test.dart';

void main() {
  final emails = [
    '${'a' * 241}@example.test',
    for (var i = 2; i <= 12; i++) 'contact$i@example.test',
  ];
  final phones = [
    '+${'5' * 63}',
    for (var i = 2; i <= 12; i++) '+155555501${i.toString().padLeft(2, '0')}',
  ];
  final sentEmails = [emails.first, 'b${emails.first}', ...emails.skip(1)];
  final sentPhones = [phones.first, '${phones.first}6', ...phones.skip(1)];

  for (final format in ['vCard', 'Google Contacts CSV']) {
    test(
      '$format drops overlong values and keeps the first ten valid details',
      () {
        final contacts = switch (format) {
          'vCard' => parseVCard(
            _card('Imported Person', [
              for (final email in sentEmails) 'EMAIL:$email',
              for (final phone in sentPhones) 'TEL:$phone',
            ]),
          ),
          _ => parseGoogleContactsCsv(
            utf8.encode(
              'Name,E-mail 1 - Value,Phone 1 - Value\n'
              'Imported Person,${sentEmails.join(' ::: ')},${sentPhones.join(' ::: ')}\n',
            ),
          ),
        };

        final contact = contacts.single;
        expect(contact.name, 'Imported Person');
        expect(
          {'emails': contact.emails, 'phones': contact.phones},
          {
            'emails': emails.take(10).toList(),
            'phones': phones.take(10).toList(),
          },
        );
      },
    );
  }

  test('drops a decoded photo over 1 MB and keeps the rest of the card', () {
    final photo = File(
      'test/features/contacts/fixtures/contact_photo.jpg',
    ).readAsBytesSync();
    final oversized = Uint8List(1024 * 1024 + 1)..setAll(0, photo);
    final contacts = parseVCard([
      ..._card('Small Photo', ['PHOTO;ENCODING=b:${base64Encode(photo)}']),
      ..._card('Large Photo', [
        'PHOTO;ENCODING=b:${base64Encode(oversized)}',
        'EMAIL:photo@example.test',
      ]),
    ]);

    expect(contacts.map((contact) => contact.name), [
      'Small Photo',
      'Large Photo',
    ]);
    expect(contacts.first.photoBytes, orderedEquals(photo));
    expect(contacts.last.emails, ['photo@example.test']);
    expect(contacts.last.photoBytes?.length, isNull);
  });

  for (final axis in ['width', 'height']) {
    test(
      'rejects an avatar from its oversized $axis before decoding pixels',
      () {
        Uint8List png(int longSide) => img.encodePng(
          img.Image(
            width: axis == 'width' ? longSide : 2,
            height: axis == 'height' ? longSide : 2,
          ),
        );
        expect(prepareContactAvatar(png(4096)), isNotNull);

        final oversized = png(4097);
        // Keep the 8-byte PNG signature, the 25-byte IHDR and the 12-byte IEND.
        // The header is readable but there is no IDAT pixel data to decode.
        final incomplete = Uint8List.fromList([
          ...oversized.take(33),
          ...oversized.skip(oversized.length - 12),
        ]);
        final header = img.PngDecoder().startDecode(incomplete)!;
        expect(axis == 'width' ? header.width : header.height, 4097);
        expect(() => img.decodeImage(incomplete), throwsA(isA<Error>()));

        expect(prepareContactAvatar(incomplete), isNull);
        expect(prepareContactAvatar(oversized), isNull);
      },
    );
  }

  test(
    'returns promptly on unterminated records and keeps only complete records',
    () async {
      expect(await _parseUnterminated(vCard: true), isEmpty);
      expect(await _parseUnterminated(vCard: false), ['Before']);
    },
    tags: ['timing'],
  );
}

List<int> _card(String name, List<String> properties) => utf8.encode(
  [
    'BEGIN:VCARD',
    'VERSION:3.0',
    'FN:$name',
    ...properties,
    'END:VCARD',
    '',
  ].join('\r\n'),
);

Future<List<String>> _parseUnterminated({required bool vCard}) async {
  final results = ReceivePort();
  final isolate = await Isolate.spawn(
    _parseUnterminatedInWorker,
    (vCard, results.sendPort),
    onError: results.sendPort,
  );
  try {
    final reply = await results.first.timeout(const Duration(seconds: 6));
    expect(
      reply,
      isA<(Duration, List<String>)>(),
      reason: 'Parser result: $reply',
    );
    final (elapsed, names) = reply as (Duration, List<String>);
    expect(elapsed, lessThan(const Duration(seconds: 5)));
    return names;
  } finally {
    isolate.kill(priority: Isolate.immediate);
    results.close();
  }
}

void _parseUnterminatedInWorker((bool, SendPort) input) {
  final (vCard, reply) = input;
  const csvPrefix = 'Name,E-mail 1 - Value\nBefore,before@example.test\n"';
  const csvSuffix = '\nAfter,after@example.test\n';
  final bytes = utf8.encode(
    vCard
        ? 'BEGIN:VCARD\nVERSION:3.0\nFN:Unfinished\nNOTE:${'x' * (4 * 1024 * 1024)}'
        : '$csvPrefix${'x' * (4 * 1024 * 1024 - csvPrefix.length - csvSuffix.length)}$csvSuffix',
  );
  final stopwatch = Stopwatch()..start();
  final contacts = vCard ? parseVCard(bytes) : parseGoogleContactsCsv(bytes);
  stopwatch.stop();
  Isolate.exit(reply, (
    stopwatch.elapsed,
    contacts.map((c) => c.name).toList(),
  ));
}
