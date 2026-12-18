import 'package:tentura/domain/capability/projection_tier.dart';

// Expected user-facing copy, independent of the UI and localization loader so
// widget tests can check rendering before the feature's ARB entries are added.
const profileTierCopy = {
  'en': {
    ProjectionTier.ownOutcome: (
      label: 'You confirmed',
      sentence: 'You confirmed this person helped with this on a Request.',
    ),
    ProjectionTier.networkOutcome: (
      label: 'Network confirmed',
      sentence:
          'Someone in your network confirmed this person helped with this on a Request.',
    ),
    ProjectionTier.ownRouting: (
      label: 'You forwarded',
      sentence:
          'You picked this person when forwarding a Request for this kind of help.',
    ),
    ProjectionTier.networkSeed: (
      label: 'Network suggested',
      sentence:
          'Someone in your network picked this person for this kind of help when routing a Request.',
    ),
  },
  'ru': {
    ProjectionTier.ownOutcome: (
      label: 'Вы подтвердили',
      sentence: 'Вы подтвердили, что этот человек помог с этим в запросе.',
    ),
    ProjectionTier.networkOutcome: (
      label: 'Сеть подтвердила',
      sentence:
          'Кто-то из вашей сети подтвердил, что этот человек помог с этим в запросе.',
    ),
    ProjectionTier.ownRouting: (
      label: 'Вы переслали',
      sentence:
          'Вы выбрали этого человека, когда пересылали запрос с такой просьбой о помощи.',
    ),
    ProjectionTier.networkSeed: (
      label: 'Сеть предложила',
      sentence:
          'Кто-то из вашей сети выбрал этого человека, когда решал, кому переслать запрос с такой просьбой о помощи.',
    ),
  },
};

const personalViewPrefix = {
  'en':
      'This is your personal view, built from your own experience and people you trust',
  'ru':
      'Это ваш личный взгляд, основанный на вашем опыте и мнении людей, которым вы доверяете',
};
