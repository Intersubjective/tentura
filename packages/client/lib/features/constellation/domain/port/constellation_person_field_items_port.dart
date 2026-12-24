import '../entity/constellation_person_field_item.dart';

mixin ConstellationPersonFieldItemsPort {
  Future<ConstellationPersonFieldItemsPage> fetch({
    required String personId,
    required ConstellationPersonFieldBucket bucket,
    String query,
    String? cursor,
  });
}
