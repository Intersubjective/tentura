import 'package:injectable/injectable.dart';
import 'package:mockito/mockito.dart';

import '../../domain/port/constellation_activity_port.dart';

@Injectable(
  as: ConstellationActivityPort,
  env: [Environment.test],
  order: 1,
)
class ConstellationActivityRepositoryMock extends Mock
    implements ConstellationActivityPort {}
