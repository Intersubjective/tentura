import 'package:injectable/injectable.dart';
import 'package:mockito/mockito.dart';

import '../../domain/entity/constellation_field_hidden_item.dart';
import '../../domain/port/constellation_field_hide_port.dart';

@Injectable(as: ConstellationFieldHidePort, env: [Environment.test], order: 1)
class ConstellationFieldHideRepositoryMock extends Mock
    implements ConstellationFieldHidePort {
  @override
  Future<void> hide({required int targetKind, required String targetId, String? duration}) async {}
  @override
  Future<void> unhide({required int targetKind, required String targetId}) async {}
  @override
  Future<List<ConstellationFieldHiddenItem>> fetchHiddenItems({String? cursor}) async => const [];
}
