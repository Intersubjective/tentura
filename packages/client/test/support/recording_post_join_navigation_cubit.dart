import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';

class RecordingPostJoinNavigationCubit extends PostJoinNavigationCubit {
  final inviteBeaconIds = <String>[];

  @override
  void setFromBeaconInvite({
    required String beaconId,
    required String beaconTitle,
    String inviterName = '',
    bool showSnackbar = true,
    bool isPost = false,
  }) {
    inviteBeaconIds.add(beaconId);
    super.setFromBeaconInvite(
      beaconId: beaconId,
      beaconTitle: beaconTitle,
      inviterName: inviterName,
      showSnackbar: showSnackbar,
      isPost: isPost,
    );
  }
}
