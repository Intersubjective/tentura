import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/field_hidden_item.dart';
import 'package:tentura_server/domain/entity/field_search_result.dart';
import 'package:tentura_server/domain/entity/person_field_items_page.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/field_visibility_repository_port.dart';
import 'package:tentura_server/domain/util/search_words.dart';

@injectable
final class FieldVisibilityCase {
  const FieldVisibilityCase(this._repository);

  final FieldVisibilityRepositoryPort _repository;

  static List<String> queryWords(String query) {
    final folded = foldSearchQuery(query);
    return folded.runes.length < 2 ? const [] : searchWords(folded);
  }

  Future<FieldSearchResult> search({
    required String viewerId,
    required String query,
    required String context,
  }) {
    final words = queryWords(query);
    if (viewerId.trim().isEmpty || words.isEmpty) {
      return Future.value(emptyFieldSearchResult);
    }
    return _repository.search(
      viewerId: viewerId,
      context: context,
      words: words,
    );
  }

  Future<PersonFieldItemsPage> personItems({
    required String viewerId,
    required String personId,
    required PersonFieldBucket bucket,
    String query = '',
    PersonFieldCursor? cursor,
  }) {
    if (personId.trim().isEmpty) throw IdWrongException(id: personId);
    return _repository.personItems(
      viewerId: viewerId,
      personId: personId,
      bucket: bucket,
      words: searchWords(foldSearchQuery(query)),
      cursor: cursor,
    );
  }

  Future<void> setHidden({
    required String viewerId,
    required FieldTargetKind targetKind,
    required String targetId,
    required bool hidden,
    FieldHideDuration duration = FieldHideDuration.forever,
  }) {
    if (targetId.trim().isEmpty) throw IdWrongException(id: targetId);
    return _repository.setHidden(
      viewerId: viewerId,
      targetKind: targetKind,
      targetId: targetId,
      hidden: hidden,
      duration: hidden && targetKind == FieldTargetKind.request
          ? duration
          : null,
    );
  }

  Future<List<FieldHiddenItem>> hiddenItems({
    required String viewerId,
    DateTime? before,
  }) => _repository.hiddenItems(viewerId: viewerId, before: before);
}
