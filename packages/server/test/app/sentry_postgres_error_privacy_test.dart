import 'dart:convert';

import 'package:postgres/src/exceptions.dart'
    show buildExceptionFromErrorFields, transformServerException;
import 'package:postgres/src/messages/server_messages.dart'
    show ErrorField, ErrorFieldId;
import 'package:sentry/sentry.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/sentry/sentry_event_scrub.dart';

void main() {
  group('Sentry privacy for database errors outside GraphQL', () {
    for (final fixture in [
      (
        description: 'a check violation omits the failing row',
        contact: 'Alice Example',
        code: '23514',
        table: 'phantom',
        constraint: 'phantom_display_name_check',
        message: 'new row violates check constraint',
        detail: 'Failing row contains (PH0123456789ab, Alice Example, null).',
      ),
      (
        description: 'a unique violation omits the conflicting key value',
        contact: 'alice@example.com',
        code: '23505',
        table: 'phantom_contact_point',
        constraint: 'phantom_contact_point_kind_value_key',
        message: 'duplicate key value violates unique constraint',
        detail: 'Key (kind, value)=(email, alice@example.com) already exists.',
      ),
    ]) {
      test(fixture.description, () {
        final error = transformServerException(
          buildExceptionFromErrorFields([
            ErrorField(ErrorFieldId.severity, 'ERROR'),
            ErrorField(ErrorFieldId.code, fixture.code),
            ErrorField(ErrorFieldId.message, fixture.message),
            ErrorField(ErrorFieldId.detail, fixture.detail),
            ErrorField(ErrorFieldId.schema, 'public'),
            ErrorField(ErrorFieldId.table, fixture.table),
            ErrorField(ErrorFieldId.constraint, fixture.constraint),
          ]),
        );
        final event = SentryEvent(
          throwable: error,
          transaction: 'background contact maintenance',
          exceptions: [
            SentryException(
              type: error.runtimeType.toString(),
              value: error.toString(),
            ),
          ],
        );
        expect(jsonEncode(event.toJson()), contains(fixture.contact));

        final scrubbed = scrubAndFilterSentryEvent(event, Hint());

        expect(scrubbed, isNotNull);
        expect(scrubbed!.transaction, 'background contact maintenance');
        expect(jsonEncode(scrubbed.toJson()), isNot(contains(fixture.contact)));
      });
    }
  });
}
