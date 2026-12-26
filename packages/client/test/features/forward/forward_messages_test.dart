import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/message/forward_messages.dart';
import 'package:tentura/features/forward/ui/message/person_forward_messages.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/message/action_message_base.dart';

void main() {
  group('ForwardLocationMessage', () {
    test('watching copy without pause', () {
      const message = ForwardLocationMessage(beaconId: 'B1');
      expect(message.toEn, "Request forwarded. It's in Following.");
      expect(message.toRu, 'Запрос переслан. Он во вкладке «Слежу».');
      expect(message.label.toEn, 'Open in Following');
      expect(message.label.toRu, 'Открыть в «Слежу»');
      expect(message.onPressed, isNotNull);
    });

    test('watching copy with one pause name', () {
      const message = ForwardLocationMessage(
        beaconId: 'B1',
        skippedName: 'Alice',
      );
      expect(
        message.toEn,
        "Request forwarded. It's in Following. — Alice isn't taking new requests right now.",
      );
      expect(
        message.toRu,
        'Запрос переслан. Он во вкладке «Слежу». — Alice сейчас не принимает новые запросы.',
      );
    });

    test('watching copy with many pause count', () {
      const message = ForwardLocationMessage(
        beaconId: 'B1',
        skippedCount: 2,
      );
      expect(
        message.toEn,
        "Request forwarded. It's in Following. — 2 people aren't taking new requests right now.",
      );
    });

    test('is a LocalizableActionMessage', () {
      const message = ForwardLocationMessage(beaconId: 'B1');
      expect(message, isA<LocalizableActionMessage>());
    });
  });

  group('ForwardLocationMyWorkMessage', () {
    test('my work copy without pause', () {
      const message = ForwardLocationMyWorkMessage();
      expect(message.toEn, "Request forwarded. It's in Requests.");
      expect(message.toRu, 'Запрос переслан. Он в разделе «Запросы».');
    });

    test('my work copy with pause has no action seam', () {
      const message = ForwardLocationMyWorkMessage(skippedName: 'Bob');
      expect(message, isNot(isA<LocalizableActionMessage>()));
      expect(
        message.toEn,
        "Request forwarded. It's in Requests. — Bob isn't taking new requests right now.",
      );
    });
  });

  group('ForwardPartialDeliveryMessage', () {
    test('zero delivered keeps availability-only copy', () {
      const message = ForwardPartialDeliveryMessage(
        deliveredCount: 0,
        requestedCount: 1,
        skippedName: 'Alice',
      );
      expect(
        message.toEn,
        "Delivered to 0 of 1 — Alice isn't taking new requests right now.",
      );
    });
  });

  // #501: Post surfaces never say "request".
  group('Post copy', () {
    test('forwarding a Post names the Post, not a Following home', () {
      const message = ForwardPostSentMessage();
      expect(message.toEn, 'Post forwarded.');
      expect(message.toRu, 'Пост переслан.');
      const paused = ForwardPostSentMessage(skippedName: 'Alice');
      expect(paused.toEn, startsWith('Post forwarded. — Alice'));
    });

    test('sending a Post to one person', () {
      expect(
        const PersonForwardSentMessage('Ann', isPost: true).toEn,
        'Post sent to Ann',
      );
      expect(
        const PersonForwardSentMessage('Ann', isPost: true).toRu,
        'Пост отправлен: Ann',
      );
      expect(const PersonForwardSentMessage('Ann').toEn, 'Request sent to Ann');
    });

    test('the author row of a Post says «post author»', () {
      const author = ForwardCandidate(
        profile: Profile(id: 'a', displayName: 'Ann'),
        involvement: CandidateInvolvement.author,
      );
      expect(
        forwardRecipientChainStatus(L10nEn(), author, isPost: true)?.status,
        'Post author',
      );
      expect(
        forwardRecipientChainStatus(L10nRu(), author, isPost: true)?.status,
        'Автор поста',
      );
      expect(
        forwardRecipientChainStatus(L10nEn(), author)?.status,
        'Request author',
      );
    });
  });
}
