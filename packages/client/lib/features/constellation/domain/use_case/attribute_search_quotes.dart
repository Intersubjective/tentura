import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

import '../entity/constellation_field_search_result.dart';

/// Field and Forward receive only author IDs. If a third-party author cannot
/// be named, keep the match but omit its quote.
Future<List<ConstellationFieldSearchPersonHit>> attributeSearchQuotes(
  List<ConstellationFieldSearchPersonHit> people,
  ProfileRepositoryPort profiles,
) async {
  final authorIds = {
    for (final hit in people)
      if (hit.quote case final quote? when !hit.isSelfDescription)
        quote.authorId,
  };
  if (authorIds.isEmpty) return people;
  final names = await _namesOf(profiles, authorIds);
  return [
    for (final hit in people)
      if (hit.quote case final quote? when !hit.isSelfDescription)
        hit.withQuote(switch (names[quote.authorId]) {
          final name? when name.isNotEmpty => quote.by(name),
          _ => null,
        })
      else
        hit,
  ];
}

Future<Map<String, String>> _namesOf(
  ProfileRepositoryPort profiles,
  Set<String> ids,
) async {
  try {
    return {
      for (final profile in await profiles.fetchProfilesByIds(ids))
        profile.id: profileWithContactOverlay(profile).shownName,
    };
  } on Exception {
    return const {};
  }
}
