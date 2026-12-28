// Repository test doubles for injectable [Environment.test].

import 'package:injectable/injectable.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/data/repository/app_update_repository.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/domain/attention/port/attention_repository_port.dart';
import 'package:tentura/domain/attention/offer_accepted_dismissals.dart';

import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/auth/domain/port/auth_remote_repository_port.dart';

import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_lobby/domain/port/beacon_lobby_port.dart';
import 'package:tentura/features/beacon_plan/data/repository/beacon_plan_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';

import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/complaint/data/repository/complaint_repository.dart';
import 'package:tentura/features/context/data/repository/context_repository.dart';

import 'package:tentura/features/favorites/data/repository/favorites_remote_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/geo/data/repository/geo_repository.dart';
import 'package:tentura/features/graph/data/repository/forwards_graph_repository.dart';
import 'package:tentura/features/graph/data/repository/graph_repository.dart';

import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';

import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';

import 'package:tentura/features/notification/domain/port/fcm_local_repository_port.dart';
import 'package:tentura/features/notification/domain/port/fcm_remote_repository_port.dart';

import 'package:tentura/features/polling/data/repository/polling_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/data/repository/mutual_friends_repository.dart';

import 'package:tentura/features/rating/data/repository/rating_repository.dart';
import 'package:tentura/features/settings/domain/port/email_test_remote_repository_port.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/statement/domain/port/feedback_prompt_repository_port.dart';
import 'package:tentura/features/statement/domain/port/statement_repository_port.dart';

@Injectable(as: ComplaintRepository, env: [Environment.test], order: 1)
class ComplaintRepositoryMock extends Mock implements ComplaintRepository {}

@Injectable(as: BeaconLobbyPort, env: [Environment.test], order: 1)
class BeaconLobbyRepositoryMock extends Mock implements BeaconLobbyPort {}

@Injectable(as: InboxRepository, env: [Environment.test], order: 1)
class InboxRepositoryMock extends Mock implements InboxRepository {}

@Injectable(as: PostsRepositoryPort, env: [Environment.test], order: 1)
class PostsRepositoryMock extends Mock implements PostsRepositoryPort {
  @override
  Future<List<PostSummary>> myPosts() async => const [];
}

@Injectable(as: GraphRepository, env: [Environment.test], order: 1)
class GraphRepositoryMock extends Mock implements GraphRepository {}

@Injectable(as: ForwardsGraphRepository, env: [Environment.test], order: 1)
class ForwardsGraphRepositoryMock extends Mock
    implements ForwardsGraphRepository {}

@Injectable(as: InvitationRepository, env: [Environment.test], order: 1)
class InvitationRepositoryMock extends Mock implements InvitationRepository {}

@Injectable(as: ClosureRepository, env: [Environment.test], order: 1)
class ClosureRepositoryMock extends Mock implements ClosureRepository {}

@Injectable(as: CoordinationRepository, env: [Environment.test], order: 1)
class CoordinationRepositoryMock extends Mock
    implements CoordinationRepository {}

@Injectable(as: AuthLocalRepositoryPort, env: [Environment.test], order: 1)
class AuthLocalRepositoryMock extends Mock implements AuthLocalRepositoryPort {}

@Injectable(as: FavoritesRemoteRepository, env: [Environment.test], order: 1)
class FavoritesRemoteRepositoryMock extends Mock
    implements FavoritesRemoteRepository {}

@Injectable(as: ForwardRepository, env: [Environment.test], order: 1)
class ForwardRepositoryMock extends Mock implements ForwardRepository {}

@Injectable(as: AuthRemoteRepositoryPort, env: [Environment.test], order: 1)
class AuthRemoteRepositoryMock extends Mock
    implements AuthRemoteRepositoryPort {}

@Injectable(as: FriendsRemoteRepository, env: [Environment.test], order: 1)
class FriendsRemoteRepositoryMock extends Mock
    implements FriendsRemoteRepository {}

@Injectable(as: RatingRepository, env: [Environment.test], order: 1)
class RatingRepositoryMock extends Mock implements RatingRepository {}

@Injectable(as: FcmLocalRepositoryPort, env: [Environment.test], order: 1)
class FcmLocalRepositoryMock extends Mock implements FcmLocalRepositoryPort {}

@Injectable(as: LikeRemoteRepository, env: [Environment.test], order: 1)
class LikeRemoteRepositoryMock extends Mock implements LikeRemoteRepository {}

@Injectable(as: ImageRepository, env: [Environment.test], order: 1)
class ImageRepositoryMock extends Mock implements ImageRepository {}

@Injectable(as: ClipboardImageRepository, env: [Environment.test], order: 1)
class ClipboardImageRepositoryMock extends Mock
    implements ClipboardImageRepository {
  @override
  bool get isSupported => true;
}

@Injectable(as: AppUpdateRepository, env: [Environment.test], order: 1)
class AppUpdateRepositoryMock extends Mock implements AppUpdateRepository {}

@Injectable(as: GeoRepository, env: [Environment.test], order: 1)
class GeoRepositoryMock extends Mock implements GeoRepository {}

@Injectable(as: MyWorkRepository, env: [Environment.test], order: 1)
class MyWorkRepositoryMock extends Mock implements MyWorkRepository {}

@Injectable(as: ProfileRepositoryPort, env: [Environment.test], order: 1)
class ProfileRepositoryMock extends Mock implements ProfileRepositoryPort {}

@Injectable(as: BeaconRepository, env: [Environment.test], order: 1)
class BeaconRepositoryMock extends Mock implements BeaconRepository {
  @override
  Stream<RepositoryEvent<Beacon>> get changes => const Stream.empty();
}

@Injectable(as: BeaconPlanRepository, env: [Environment.test], order: 1)
class BeaconPlanRepositoryMock extends Mock implements BeaconPlanRepository {
  @override
  Stream<String> get changes => const Stream.empty();
}

@Injectable(as: PollingRepository, env: [Environment.test], order: 1)
class PollingRepositoryMock extends Mock implements PollingRepository {}

@Injectable(as: ContextRepository, env: [Environment.test], order: 1)
class ContextRepositoryMock extends Mock implements ContextRepository {}

@Injectable(as: PlatformRepositoryPort, env: [Environment.test], order: 1)
class PlatformRepositoryMock extends Mock implements PlatformRepositoryPort {}

@Injectable(as: SettingsRepositoryPort, env: [Environment.test], order: 1)
class SettingsRepositoryMock extends Mock implements SettingsRepositoryPort {
  @override
  Future<bool?> getFieldActivityEnabled() async => null;
}

@Injectable(as: AttentionRepositoryPort, env: [Environment.test], order: 1)
class AttentionRepositoryMock extends Mock implements AttentionRepositoryPort {}

@Injectable(as: OfferAcceptedDismissalPort, env: [Environment.test], order: 1)
class OfferAcceptedDismissalRepositoryMock extends Mock
    implements OfferAcceptedDismissalPort {
  @override
  Future<Set<String>> load({required String viewerId}) async => const {};

  @override
  Future<Set<String>> dismiss({
    required String viewerId,
    required String beaconId,
  }) async => {beaconId};
}

@Injectable(as: MutualFriendsRepository, env: [Environment.test], order: 1)
class MutualFriendsRepositoryMock extends Mock
    implements MutualFriendsRepository {}

@Injectable(as: StatementRepositoryPort, env: [Environment.test], order: 1)
class StatementRepositoryMock extends Mock implements StatementRepositoryPort {}

@Injectable(
  as: FeedbackPromptRepositoryPort,
  env: [Environment.test],
  order: 1,
)
class FeedbackPromptRepositoryMock extends Mock
    implements FeedbackPromptRepositoryPort {}

@Injectable(as: FcmRemoteRepositoryPort, env: [Environment.test], order: 1)
class FcmRemoteRepositoryMock extends Mock implements FcmRemoteRepositoryPort {}

@Injectable(
  as: EmailTestRemoteRepositoryPort,
  env: [Environment.test],
  order: 1,
)
class EmailTestRemoteRepositoryMock extends Mock
    implements EmailTestRemoteRepositoryPort {}
