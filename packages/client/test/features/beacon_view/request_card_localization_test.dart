import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/request_card_localized_copy.dart';

void main() {
  for (final (language, audience, emptyBody, none, create) in [
    (
      'en',
      'Request access does not always include access to Questions',
      'Only people with access to Questions can read the questions and answers here.',
      'none yet',
      'Create',
    ),
    (
      'ru',
      'Доступ к запросу не всегда даёт доступ к вопросам',
      'Вопросы и ответы здесь видны только тем, у кого есть доступ к вопросам.',
      'пока нет',
      'Создать',
    ),
  ]) {
    test(
      'Request cards and empty Questions ship their $language ARB translations',
      () {
        final locale = Locale(language);
        final arb = requestCardArb(locale);
        final source = {
          for (final key in RequestCardCopy.values) key.name: arb[key.name],
        };
        expect(source, {
          RequestCardCopy.requestQuestionsAudience.name: audience,
          RequestCardCopy.requestChildRequestsNone.name: none,
          RequestCardCopy.requestChildRequestsCreate.name: create,
          RequestCardCopy.requestQuestionsEmptyTitle.name: allOf(
            isA<String>(),
            isNot(isEmpty),
          ),
          RequestCardCopy.requestQuestionsEmptyBody.name: emptyBody,
        });
        for (final key in RequestCardCopy.values) {
          expect(
            key.text(locale),
            source[key.name],
            reason: '${key.name} must match the ARB after generation',
          );
        }
      },
    );
  }
}
