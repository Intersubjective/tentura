import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/request_card_localized_copy.dart';

void main() {
  for (final (language, audience, none, create) in [
    (
      'en',
      'People who can see this Request can read the questions and answers',
      'none yet',
      'Create',
    ),
    (
      'ru',
      'Вопросы и ответы видят все, кому виден запрос',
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
          RequestCardCopy.requestQuestionsEmptyBody.name: allOf(
            isA<String>(),
            isNot(isEmpty),
          ),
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
