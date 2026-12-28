import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

import '../entity/constellation_field_search_result.dart';
import '../port/constellation_field_search_port.dart';
import 'attribute_search_quotes.dart';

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
        .then((page) async {
          final profiles = _profiles;
          if (profiles == null) return page;
          return page.copyWith(
            people: await attributeSearchQuotes(page.people, profiles),
          );
        });
    final notes = _notes;
    if (notes == null || cursor != null) return page;
    final (named, subjects) = await (page, _searchNotes(notes, query)).wait;
    return named.copyWith(noteSubjects: subjects);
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
