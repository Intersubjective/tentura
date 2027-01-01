import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';

import '../database/tentura_db.dart';

/// For already authorized rosters only. Apply before counting or paging;
/// admission itself does not depend on the viewer being able to see a name.
const visibleAdmittedHelpersSql = r'''
SELECT h.beacon_id, h.user_id, u.display_name, u.image_id::text AS avatar
FROM public.beacon_admitted_helper h
JOIN public."user" u ON u.id = h.user_id
WHERE NOT public.user_hidden_for_viewer(u, json_build_object('x-hasura-user-id', $1::text))
  AND u.display_name ~ '[^[:space:]]'
''';

BeaconHierarchyOwnerSummary readAdmittedHelper(QueryRow row) =>
    BeaconHierarchyOwnerSummary(
      id: row.read<String>('user_id'),
      displayName: row.read<String>('display_name'),
      avatarImageId: row.readNullable<String>('avatar'),
    );
