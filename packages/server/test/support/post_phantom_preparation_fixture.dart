import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

/// The committed open state between the status stamp and root-message delivery.
Future<String> seedPostAwaitingRoot(Connection writer, String author) async {
  final id =
      (await writer.execute(
            Sql.named('''
INSERT INTO public.beacon
  (user_id, title, description, kind, status, forward_policy, is_discoverable, published_at)
VALUES (@author, '', '', 1, 0, 1, false, now()) RETURNING id
'''),
            parameters: {'author': author},
          )).single.single!
          as String;

  final post = await getIt<BeaconRepositoryPort>().getBeaconById(beaconId: id);
  expect(post.kind, BeaconKind.post);
  expect(post.status, BeaconStatus.open);
  expect(post.author.id, author);
  expect(post.postRootMessageId, isNull);
  return id;
}

/// Keep the test-facing inputs independent of the production signature.
Future<Map<String, String>> preparePostRecipients(
  String post,
  String author,
  List<String> phantoms, [
  Map<String, String>? notes,
]) => Future.sync(
  () => getIt<PhantomCase>().preparePostRecipients(
    beaconId: post,
    ownerId: author,
    ids: phantoms,
    notes: notes ?? const {},
  ),
);
