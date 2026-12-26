import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/localizable.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';

import '../effect/ui_effect.dart';
import '../effect/ui_effect_bus.dart';
import '../effect/ui_effect_port.dart';
import 'screen_state.dart';
import 'package:tentura/features/constellation/ui/util/constellation_forward_tree_request.dart';

export 'screen_state.dart';
export 'state_base.dart';

@singleton
class ScreenCubit extends Cubit<ScreenState> {
  /// App-wide singleton: navigation/messaging via [UiEffectPort].
  @factoryMethod
  ScreenCubit(UiEffectPort effects)
    : _effects = effects,
      super(const ScreenState());

  /// Route-local bus for screens that provide their own effect handler.
  factory ScreenCubit.local([UiEffectPort? effects]) =>
      ScreenCubit(effects ?? UiEffectBus());

  final UiEffectPort _effects;

  UiEffectPort get effects => _effects;

  void back() => _effects.emit(const NavigateBack());

  // People graph button only (#1368 removes the caller). Opens the Field, not
  // the retired trust-graph screen.
  void showGraphFor(String _) => showConstellation();

  /// [kind] lets the forwards graph name a Post as a post before the beacon
  /// itself has loaded (#501); omitted, the screen waits for the beacon.
  void showForwardsGraphFor(String id, {BeaconKind? kind}) {
    final path = '$kPathForwardsGraph/$id';
    _navigateTo(
      kind == BeaconKind.post
          ? '$path?$kQueryForwardsGraphKind=${BeaconKind.post.name}'
          : path,
    );
  }

  void showHelpOffererForwardPathFor({
    required String beaconId,
    required String helpOffererId,
    String? helpOffererName,
  }) {
    final query = StringBuffer(
      'committer=${Uri.encodeQueryComponent(helpOffererId)}',
    );
    if (helpOffererName != null && helpOffererName.isNotEmpty) {
      query
        ..write('&committerName=')
        ..write(Uri.encodeQueryComponent(helpOffererName));
    }
    _navigateTo('$kPathForwardsGraph/$beaconId?$query');
  }

  void showConstellation() => _navigateTo(kPathConstellation);

  /// Opens Constellation and shows the Request forward tree on the Field (#774).
  void showConstellationForwardTreeFor({
    required String beaconId,
    String? helpOffererId,
  }) {
    ConstellationForwardTreeRequest.instance.pendingPayload =
        ConstellationForwardTreeRequestPayload(
          beaconId: beaconId,
          helpOffererId: helpOffererId,
        );
    showConstellation();
  }

  void showRating() => _navigateTo(kPathRating);

  void showBeaconsOf(String id) => _navigateTo('$kPathBeaconViewAll/$id');

  void showInvolvedBeaconsOf(String id) =>
      _navigateTo('$kPathBeaconInvolvedAll/$id');

  void showBeaconCreate() => _navigateTo(kPathBeaconNew);

  void showPostCreate() => _navigateTo(kPathPostNew);

  void showBeaconCreateFor(String userId) => _navigateTo(
    '$kPathBeaconNew?$kQueryBeaconForwardTo='
    '${Uri.encodeQueryComponent(userId)}',
  );

  /// Opens the Post composer with [userId] already picked as a recipient.
  void showPostCreateFor(String userId) => _navigateTo(
    '$kPathPostNew?$kQueryBeaconForwardTo=${Uri.encodeQueryComponent(userId)}',
  );

  void showBeaconEditDraft(String id) =>
      _navigateTo('$kPathBeaconNew?$kQueryBeaconDraftId=$id');

  void showBeacon(
    String id, {
    String entry = kBeaconEntryUnknown,
    BeaconKind? kind,
  }) {
    final prefix = kind == BeaconKind.post ? kPathPostView : kPathBeaconView;
    _navigateTo(
      '$prefix/$id?$kQueryBeaconEntry=${Uri.encodeQueryComponent(entry)}',
    );
  }

  void showPost(String id, {String entry = kBeaconEntryUnknown}) =>
      showBeacon(id, entry: entry, kind: BeaconKind.post);

  void showProfile(String id, {String? entry}) => _navigateTo(
    entry == null
        ? '$kPathProfileView/$id'
        : '$kPathProfileView/$id?$kQueryProfileEntry='
              '${Uri.encodeQueryComponent(entry)}',
  );

  void showForwardToPerson(String id) => _navigateTo('$kPathForwardPerson/$id');

  void showProfileEditor() => _navigateTo(kPathProfileEdit);

  void showProfileCreator() => _navigateTo(kPathSignUp);

  void showInviteGenealogy() => _navigateTo(kPathInviteGenealogy);

  void showInviteGenealogyWith(String id) => _navigateTo(
    '$kPathInviteGenealogy?$kQueryGenealogyWith=${Uri.encodeQueryComponent(id)}',
  );

  void showSettings() => _navigateTo(kPathSettings);

  void showMyFacts() => _navigateTo(kPathMyFacts);

  void showBlockedUsers() => _effects.emit(const NavigateBlockedUsers());

  void showComplaint(String id) => _navigateTo('$kPathComplaint/$id');

  void showAccountDeletionRequest(String profileId) => _navigateTo(
    '$kPathComplaint/$profileId?fixedType=${ComplaintType.accountDeletionRequest.name}',
  );

  void showMessaging(LocalizableMessage message) {
    _effects.emit(ShowMessage(message));
  }

  void _navigateTo(String path) => _effects.emit(NavigatePush(path));
}
