import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

import '../entity/constellation_field_search_result.dart';
import '../port/constellation_field_search_port.dart';

@lazySingleton
final class ConstellationFieldSearchCase {
  ConstellationFieldSearchCase(this._port) : _notes = null, _profiles = null;

  @factoryMethod
  ConstellationFieldSearchCase.withNotes(
    this._port,
    PersonNoteRepositoryPort notes, {
    this._profiles,
  }) : _notes = notes;

  final ConstellationFieldSearchPort _port;
  final PersonNoteRepositoryPort? _notes;
  final ProfileRepositoryPort? _profiles;

  /// The first page, or the one at [cursor]. Private notes are searched once,
  /// with the first page.
  Future<ConstellationFieldSearchResult> search({
    required String query,
    required String context,
    String? cursor,
  }) async {
    final page = _port
        .search(query: query, context: context, cursor: cursor)
        .then(_withAuthors);
    final notes = _notes;
    if (notes == null || cursor != null) return page;
    final (named, subjects) = await (page, _searchNotes(notes, query)).wait;
    return named.copyWith(noteSubjects: subjects);
  }

  /// Names the author of every quote; the server sends only the ID. A quote
  /// nobody can be named for is left out, and its person stays.
  Future<ConstellationFieldSearchResult> _withAuthors(
    ConstellationFieldSearchResult page,
  ) async {
    final profiles = _profiles;
    final authorIds = {
      for (final hit in page.people)
        if (hit.quote case final quote? when !hit.isSelfDescription)
          quote.authorId,
    };
    if (profiles == null || authorIds.isEmpty) return page;
    final names = await _namesOf(profiles, authorIds);
    return page.copyWith(
      people: [
        for (final hit in page.people)
          if (hit.quote case final quote? when !hit.isSelfDescription)
            hit.withQuote(switch (names[quote.authorId]) {
              final name? when name.isNotEmpty => quote.by(name),
              _ => null,
            })
          else
            hit,
      ],
    );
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

  Future<List<PersonNoteSubject>> _searchNotes(
    PersonNoteRepositoryPort notes,
    String query,
  ) async {
    try {
      return await notes.search(query);
    } on Exception {
      // A failed note lookup leaves name, Request and Post results available.
      return const [];
    }
  }
}
