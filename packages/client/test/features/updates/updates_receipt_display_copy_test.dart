import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

void main() {
  final l10n = L10nEn();

  test(
    'deadline receipts preserve the localized month and the previous year',
    () {
      final currentYear = DateTime.now().year;
      final previousYear = currentYear - 1;
      for (final (locale, current, previous) in [
        (
          L10nEn(),
          'Deadline: 15 Nov, 18:07',
          'Deadline: 15 Nov $previousYear, 18:07',
        ),
        (
          L10nRu(),
          'Срок: 15 ноября, 18:07',
          'Срок: 15 ноября $previousYear, 18:07',
        ),
      ]) {
        for (final (year, expected) in [
          (currentYear, current),
          (previousYear, previous),
        ]) {
          final deadline = DateTime(year, 11, 15, 18, 7).toUtc();
          final copy = resolveUpdatesFeedRowCopy(
            title: '',
            body: '',
            presentationKey: 'deadline_reminder',
            presentationPayloadJson: jsonEncode({
              'newEndAt': deadline.toIso8601String(),
            }),
            l10n: locale,
          );
          expect(
            copy.headline,
            expected,
            reason: '${locale.localeName}, $year',
          );
        }
      }
    },
  );

  test('blank title uses presentation-key fallback', () {
    final copy = resolveUpdatesReceiptDisplayCopy(
      title: '',
      body: 'Body line',
      presentationKey: 'needs_me',
      l10n: l10n,
    );

    expect(copy.title, l10n.updatesFallbackTitleNeedsMe);
    expect(copy.body, 'Body line');
  });

  test('blank body uses presentation-key fallback', () {
    final copy = resolveUpdatesReceiptDisplayCopy(
      title: 'Title line',
      body: '   ',
      presentationKey: 'commitment_accepted',
      l10n: l10n,
    );

    expect(copy.title, 'Title line');
    expect(copy.body, l10n.updatesFallbackBodyCommitmentAccepted);
  });

  test('both blank use keyed fallbacks', () {
    final copy = resolveUpdatesReceiptDisplayCopy(
      title: '',
      body: '',
      presentationKey: 'relay_received',
      l10n: l10n,
    );

    expect(copy.title, l10n.updatesFallbackTitleRelayReceived);
    expect(copy.body, l10n.updatesFallbackBodyRelayReceived);
  });

  test('unknown presentation key uses generic fallbacks', () {
    final copy = resolveUpdatesReceiptDisplayCopy(
      title: '',
      body: '',
      presentationKey: 'future_server_key',
      l10n: l10n,
    );

    expect(copy.title, l10n.updatesFallbackTitleGeneric);
    expect(copy.body, l10n.updatesFallbackBodyGeneric);
  });

  test('trust change presentation keys use grouped fallbacks', () {
    final given = resolveUpdatesReceiptDisplayCopy(
      title: '',
      body: '',
      presentationKey: 'trust_given_changed_down',
      l10n: l10n,
    );
    final received = resolveUpdatesReceiptDisplayCopy(
      title: '',
      body: '',
      presentationKey: 'trust_received_changed_neutral',
      l10n: l10n,
    );

    expect(given.title, l10n.updatesFallbackTitleTrustGivenChanged);
    expect(given.body, l10n.updatesFallbackBodyTrustGivenChanged);
    expect(received.title, l10n.updatesFallbackTitleTrustReceivedChanged);
    expect(received.body, l10n.updatesFallbackBodyTrustReceivedChanged);
  });

  test('beaconTitleFromPresentationPayload reads beacon title', () {
    expect(
      beaconTitleFromPresentationPayload(
        '{"beaconTitle":"Garden cleanup","eventType":"needsMe"}',
      ),
      'Garden cleanup',
    );
    expect(beaconTitleFromPresentationPayload('{}'), isNull);
    expect(beaconTitleFromPresentationPayload('not-json'), isNull);
  });

  test('feed row copy uses beacon title as headline and keeps excerpt', () {
    final copy = resolveUpdatesFeedRowCopy(
      title: 'Alex accepted your ask',
      body: 'Garden cleanup — Bring tools',
      presentationKey: 'commitment_accepted',
      presentationPayloadJson:
          '{"beaconTitle":"Garden cleanup","eventType":"commitmentAccepted"}',
      l10n: l10n,
    );

    // #736: the headline is the event; the server title is only data.
    expect(copy.headline, l10n.updatesFallbackTitleCommitmentAccepted);
    expect(copy.body, 'Garden cleanup');
  });

  test('feed row copy for a room message shows its words, not the Request '
      'title', () {
    final copy = resolveUpdatesFeedRowCopy(
      title: 'Anna',
      body: 'Garden cleanup — Bring a ladder',
      presentationKey: 'room_message_posted',
      presentationPayloadJson:
          '{"beaconTitle":"Garden cleanup","eventType":"roomMessagePosted", '
          '"excerpt":"Bring a ladder"}',
      l10n: l10n,
      actorName: 'Anna',
    );

    expect(copy.body, 'Bring a ladder');
    expect(copy.body, isNot(contains('Garden cleanup')));
  });

  test('feed row copy keeps trust excerpt after stripping request title', () {
    final copy = resolveUpdatesFeedRowCopy(
      title: 'Trust in Alex increased',
      body:
          'Move help this weekend — After the request closed, your trust shifted.',
      presentationKey: 'trust_given_changed_up',
      presentationPayloadJson:
          '{"beaconTitle":"Move help this weekend","eventType":"trustGivenChanged"}',
      l10n: l10n,
      actorName: 'Alex',
    );

    // The row names the person instead of «them».
    expect(copy.headline, 'You trust Alex more');
    expect(copy.body, 'Move help this weekend');
  });

  test('help_offer_submitted keeps personal-note excerpt as body', () {
    final withNote = resolveUpdatesFeedRowCopy(
      title: 'Vadim',
      body: 'I can sew the costume',
      presentationKey: 'help_offer_submitted',
      presentationPayloadJson: '{}',
      l10n: l10n,
    );
    expect(withNote.headline, 'Vadim offered help');
    expect(withNote.body, 'I can sew the costume');

    final emptyNote = resolveUpdatesFeedRowCopy(
      title: 'Vadim',
      body: '',
      presentationKey: 'help_offer_submitted',
      presentationPayloadJson: '{}',
      l10n: l10n,
    );
    // The headline says what happened (#736); no sentence restates it.
    expect(emptyNote.headline, 'Vadim offered help');
    expect(emptyNote.body, isEmpty);
  });

  group('requestScopedEventCopy — under a Request header', () {
    const request = 'Group Hikes & Nature Photography Sessions';

    RequestScopedEventCopy scoped(String title, String body, String key) =>
        requestScopedEventCopy(
          title: title,
          body: body,
          presentationKey: key,
          requestTitle: request,
          l10n: l10n,
        );

    test('a message keeps its words and loses the Request prefix', () {
      final copy = scoped(
        request,
        '$request — see you at 9',
        'room_message_posted',
      );

      expect(copy.event, l10n.updatesFallbackTitleRoomMessagePosted);
      expect(copy.excerpt, 'see you at 9');
    });

    test('a canned English fallback body is never quoted', () {
      final copy = scoped(
        'Plan updated',
        'Coordination changed',
        'coordination_changed',
      );

      expect(copy.event, l10n.updatesFallbackTitleCoordinationChanged);
      expect(copy.excerpt, isEmpty);
    });

    test('a help-offer note survives; the canned sentence does not', () {
      expect(
        scoped('Anna', 'I can sew', 'help_offer_submitted').excerpt,
        'I can sew',
      );
      expect(
        scoped('Anna', 'Anna offered help', 'help_offer_submitted').excerpt,
        isEmpty,
      );
    });

    test('an unknown kind keeps its server title unless it is the Request', () {
      expect(scoped('Something new', '', 'future_kind').event, 'Something new');
      expect(
        scoped(request, '', 'future_kind').event,
        l10n.updatesFallbackTitleGeneric,
      );
    });
  });

  group('server boilerplate in feed rows', () {
    test('an English label reads in the locale; its restating body goes', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'New connection',
        body: 'You and Anna are now connected.',
        presentationKey: 'mutual_connection_formed',
        presentationPayloadJson: '{}',
        l10n: l10n,
      );

      expect(copy.headline, l10n.updatesFallbackTitleMutualConnectionFormed);
      expect(copy.body, isEmpty);
    });

    test('a name used as the title leads the offer event', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Anna',
        body: 'I can sew',
        presentationKey: 'help_offer_submitted',
        presentationPayloadJson: '{}',
        l10n: l10n,
      );

      expect(copy.headline, 'Anna offered help');
      expect(copy.body, 'I can sew');
    });

    test('a trust change says its direction, never the Request again', () {
      final copy = requestScopedEventCopy(
        title: 'Trust update',
        body: 'Your trust in Anna increased after "Hikes".',
        presentationKey: 'trust_given_changed_up',
        requestTitle: 'Hikes',
        l10n: l10n,
      );

      expect(copy.event, l10n.attentionEventTrustGivenUp);
      expect(copy.excerpt, isEmpty);
    });
  });

  group('structured payload (excerpt, toStatus)', () {
    test('the payload excerpt is the quote; body is not parsed', () {
      final copy = requestScopedEventCopy(
        title: 'Hikes',
        body: 'Hikes — see you at 9',
        presentationKey: 'room_message_posted',
        presentationPayloadJson: '{"excerpt":"see you at 9"}',
        requestTitle: 'Hikes',
        l10n: l10n,
      );

      expect(copy.event, l10n.updatesFallbackTitleRoomMessagePosted);
      expect(copy.excerpt, 'see you at 9');
    });

    test('an empty excerpt means no words, whatever body says', () {
      final copy = requestScopedEventCopy(
        title: 'Some label we have never seen',
        body: 'A sentence no list knows about',
        presentationKey: 'coordination_changed',
        presentationPayloadJson: '{"excerpt":""}',
        l10n: l10n,
      );

      expect(copy.event, l10n.updatesFallbackTitleCoordinationChanged);
      expect(copy.excerpt, isEmpty);
    });

    test('a help offer with a note: localized event, note as quote', () {
      final copy = requestScopedEventCopy(
        title: 'Anna',
        body: 'I can sew',
        presentationKey: 'help_offer_submitted',
        presentationPayloadJson: '{"excerpt":"I can sew"}',
        l10n: l10n,
      );

      expect(copy.event, l10n.updatesFallbackTitleHelpOfferSubmitted);
      expect(copy.excerpt, 'I can sew');
    });

    test('status comes from toStatus, not from the English body', () {
      final copy = requestScopedEventCopy(
        title: 'Request status changed',
        body: 'whatever',
        presentationKey: 'request_status_changed',
        presentationPayloadJson: '{"excerpt":"","toStatus":"closed"}',
        l10n: l10n,
      );

      expect(
        copy.event,
        l10n.attentionEventStatusChanged(l10n.requestStatusActivityClosed),
      );
    });

    test('feed rows take the payload excerpt too', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Anna',
        body: 'Anna offered help',
        presentationKey: 'help_offer_submitted',
        presentationPayloadJson: '{"excerpt":""}',
        l10n: l10n,
      );

      // The headline names the offer (#736); the empty excerpt still wins
      // over the English body.
      expect(copy.headline, 'Anna offered help');
      expect(copy.body, isEmpty);
    });
  });

  group('shared Post preview keeps the typed text', () {
    test('keeps tags typed in the post excerpt and note (EN)', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Bob Q',
        body: '',
        presentationKey: 'relay_received',
        presentationPayloadJson: jsonEncode({
          'eventType': 'relayReceived',
          'personal': true,
          'actorUserId': 'u-bob',
          'beaconId': 'P1',
          'excerpt': '<i>note</i>',
        }),
        l10n: l10n,
        isPost: true,
        actorName: 'Bob Q',
        postRootExcerpt: 'Hello <b>bold</b> end',
      );

      expect(copy.headline, l10n.postRowSharedBy('Bob Q'));
      expect(copy.body, 'Hello <b>bold</b> end · <i>note</i>');
    });

    test('preserves comparisons and unicode (RU)', () {
      final ru = L10nRu();
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Боб',
        body: '',
        presentationKey: 'relay_received',
        presentationPayloadJson: '{}',
        l10n: ru,
        isPost: true,
        actorName: 'Боб',
        postRootExcerpt: 'если a < b то ок مرحبا',
      );

      expect(copy.headline, ru.postRowSharedBy('Боб'));
      expect(copy.body, 'если a < b то ок مرحبا');
    });

    test('keeps typed tags in a first response to a Post (EN)', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Bob Q',
        body: '',
        presentationKey: 'post_first_response',
        presentationPayloadJson: jsonEncode({'excerpt': '2 <3'}),
        l10n: l10n,
        isPost: true,
        actorName: 'Bob Q',
        postRootExcerpt: 'a <b>bold</b> word',
      );

      expect(copy.body, 'Post: a <b>bold</b> word · 2 <3');
    });
  });

  group('notices stored with fixed server text are worded from their type', () {
    const stored = 'Stored server text';
    for (final (key, eventType, copyL10n, headline, body) in [
      (
        'feedback_prompt',
        'feedbackPrompt',
        L10nEn() as L10n,
        'Give feedback',
        'What did they help with?',
      ),
      (
        'feedback_prompt',
        'feedbackPrompt',
        L10nRu() as L10n,
        'Написать об участниках',
        'С чем они помогли?',
      ),
      (
        'statement_review_requested',
        'statementReviewRequested',
        L10nEn() as L10n,
        'Ready for review',
        'Something in Activity is waiting for your review',
      ),
      (
        'statement_review_requested',
        'statementReviewRequested',
        L10nRu() as L10n,
        'Ждёт проверки',
        'В «Активности» кое-что ждёт вашей проверки',
      ),
      (
        'statement_response',
        'statementResponse',
        L10nEn() as L10n,
        'New response',
        'There is a private message for you in Activity',
      ),
      (
        'statement_response',
        'statementResponse',
        L10nRu() as L10n,
        'Новый ответ',
        'В «Активности» есть личное сообщение для вас',
      ),
    ]) {
      test('$key, ${copyL10n.localeName}', () {
        final copy = resolveUpdatesFeedRowCopy(
          title: stored,
          body: stored,
          presentationKey: key,
          presentationPayloadJson: jsonEncode({'eventType': eventType}),
          l10n: copyL10n,
        );

        expect(copy.headline, headline);
        expect(copy.body, body);
      });
    }
  });
}
