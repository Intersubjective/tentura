import 'package:injectable/injectable.dart';
import 'package:mockito/mockito.dart' show Fake;

import 'package:tentura_server/domain/port/notification_preference_repository_port.dart';
import 'package:tentura_server/domain/port/user_bookkeeping_repository_port.dart';
import 'package:tentura_server/domain/port/verified_contact_repository_port.dart';

// The full schema constructs these resolvers before executing any query.
// Keep the test graph offline and fail loudly on unexpected repository calls.
@Injectable(as: NotificationPreferenceRepositoryPort, env: [Environment.test])
class NotificationPreferenceRepositoryMock extends Fake
    implements NotificationPreferenceRepositoryPort {}

@Injectable(as: UserBookkeepingRepositoryPort, env: [Environment.test])
class UserBookkeepingRepositoryMock extends Fake
    implements UserBookkeepingRepositoryPort {}

@Injectable(as: VerifiedContactRepositoryPort, env: [Environment.test])
class VerifiedContactRepositoryMock extends Fake
    implements VerifiedContactRepositoryPort {}
