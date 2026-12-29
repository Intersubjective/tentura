@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_server/domain/exception.dart';

import '../../../support/field_events_pg_fixture.dart';

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('graphql')) return;

  test(
    'the same V2 query returns both transitions only to the JWT holder with access',
    () async {
      const closed = 'Bfeclosed001';
      const enough = 'Bfeenough001';
      await f.beacon(closed, status: 6, forwarded: true);
      await f.beacon(
        enough,
        title: 'Ремонт',
        status: 8,
        author: fieldOther,
        forwarded: true,
      );
      final earlier = await f.log(enough, at: "now() - interval '1 hour'");
      final later = await f.log(closed, to: 6);
      final stranger = await f.strangerJwt();
      for (final id in [closed, enough]) {
        expect(await f.readable(id), isTrue);
        expect(await f.readable(id, fieldStranger), isFalse);
      }
      final readerBody = await f.post(f.jwt);
      final strangerBody = await f.post(stranger);
      final reader = f.decode(readerBody);
      expect(reader.capped, isFalse);
      expect(reader.events, hasLength(2));
      for (final (index, id, type, at, author, name, image) in [
        (0, closed, 'closure', later, fieldAuthor, 'Анна', fieldAvatar),
        (1, enough, 'enoughHelp', earlier, fieldOther, 'Мария 1', null),
      ]) {
        final event = reader.events[index];
        expect(eventTime(event), at);
        expect(event['type'], type);
        expect(event['beaconId'], id);
        expect(event['title'], id == closed ? fieldTitle : 'Ремонт');
        expect(event['authorId'], author);
        expect(event['authorName'], name);
        expect(event, containsPair('authorImage', image));
      }
      final other = f.decode(strangerBody);
      expect(other.events, isEmpty);
      expect(other.capped, isFalse);
    },
  );

  test('an unsigned request cannot read Field events', () async {
    final body = await f.post(null);
    expect(body['data'], isNull);
    final error = (body['errors']! as List).single as FieldEventJson;
    expect(error, containsPair('extensions', isA<FieldEventJson>()));
    final extensions = error['extensions']! as FieldEventJson;
    expect(
      '${extensions['code']}',
      '${const UnauthorizedException().code.codeNumber}',
    );
  });
}
