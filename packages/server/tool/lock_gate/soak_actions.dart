import 'dart:math';

import 'package:postgres/postgres.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/constellation_anchor_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';
import 'package:tentura_server/domain/use_case/person_note_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';

enum SoakPath {
  tag('tag ops', 4),
  pin('anchor batch', 4),
  vote('votes', 2),
  invite('invite accept', 2),
  forward('pending-forward recording', 2);

  const SoakPath(this.label, this.weight);
  final String label;
  final int weight;
}

typedef SoakOwner = ({String name, String id, String tag, String privateNote});
typedef SoakContact = ({String name, String id});
typedef SoakPair = ({SoakOwner actor, SoakOwner peer});

final class SoakAction {
  const SoakAction({
    required this.path,
    required this.owner,
    required this.target,
    required this.run,
    this.pair,
    this.request,
    this.contact,
  });

  final SoakPath path;
  final SoakOwner owner;
  final String target;
  final Future<void> Function() run;
  final SoakPair? pair;
  final String? request;
  final SoakContact? contact;

  Map<String, String> get choice => {
    'action': path.label,
    'actor': owner.name,
    'target': target,
  };
}

final class SoakActions {
  SoakActions(this.owners, this.contacts, this.requests)
    : pairs = [
        for (final actor in owners)
          for (final peer in owners)
            if (actor != peer) (actor: actor, peer: peer),
      ];

  static Future<SoakActions> load(Connection db) async {
    final tags = getIt<PeopleTagsCase>();
    final owners = <SoakOwner>[];
    final contacts = <SoakOwner, List<SoakContact>>{};
    final rows = await db.execute('''
SELECT u.display_name, u.id, p.display_name, p.id
FROM public."user" u JOIN public.phantom p ON p.owner_id = u.id
ORDER BY u.display_name, p.display_name
''');
    final people = <({String name, String id}), List<SoakContact>>{};
    for (final row in rows) {
      if (row case [
        final String name,
        final String id,
        final String contact,
        final String contactId,
      ]) {
        people.putIfAbsent((name: name, id: id), () => []).add((
          name: contact,
          id: contactId,
        ));
      } else {
        throw StateError('Invalid collision fixture contact');
      }
    }
    for (final MapEntry(key: (:id, :name), value: owned) in people.entries) {
      final tag = await tags.create(
        ownerId: id,
        name: 'Neighbours',
        clientOpId: 'soak-setup-tag',
      );
      final privateNote = 'Private lock-gate note ${owners.length + 1}';
      await getIt<PersonNoteCase>().upsert(
        id,
        PersonSubject.phantom(owned.first.id),
        privateNote,
      );
      final owner = (name: name, id: id, tag: tag.id, privateNote: privateNote);
      owners.add(owner);
      contacts[owner] = owned;
    }
    final shared = await db.execute(
      "SELECT id, user_id FROM public.beacon WHERE title = 'Shared Request'",
    );
    final (requested, author) = switch (shared.single) {
      [String requested, String author] => (requested, author),
      _ => throw StateError('Invalid collision fixture Request'),
    };
    final second = await getIt<BeaconCase>().create(
      userId: author,
      title: 'Neighbourhood Request',
      description: 'Another shared Request for the local lock gate.',
    );
    return SoakActions(owners, contacts, {
      'Shared Request': requested,
      'Neighbourhood Request': second.id,
    });
  }

  final List<SoakOwner> owners;
  final Map<SoakOwner, List<SoakContact>> contacts;
  final Map<String, String> requests;
  final List<SoakPair> pairs;

  SoakOwner get hotOwner => owners[1];
  SoakPair get hotPair => (actor: hotOwner, peer: owners[2]);
  String get hotRequest => requests.keys.first;

  T _pick<T>(Random random, T hot, List<T> choices) =>
      random.nextInt(5) < 4 ? hot : choices[random.nextInt(choices.length)];

  SoakAction choose(Random random, int index) {
    var ticket = random.nextInt(
      SoakPath.values.fold(0, (sum, path) => sum + path.weight),
    );
    final path = SoakPath.values.firstWhere((path) {
      ticket -= path.weight;
      return ticket < 0;
    });
    final op = 'soak-${path.name}-$index';
    switch (path) {
      case SoakPath.tag || SoakPath.pin:
        final owner = _pick(random, hotOwner, owners);
        final owned = contacts.entries.firstWhere((e) => e.key == owner).value;
        final index = random.nextInt(owned.length);
        final contact = owned[index];
        return SoakAction(
          path: path,
          owner: owner,
          contact: contact,
          target: '${owner.name} contact #${index + 1}',
          run: path == SoakPath.tag
              ? () => getIt<PeopleTagsCase>().applyMembers(
                  ownerId: owner.id,
                  clientOpId: op,
                  ops: [
                    {
                      'tagId': owner.tag,
                      'personId': contact.id,
                      'op': 'add',
                      'source': kPersonTagSourceManual,
                    },
                  ],
                )
              : () async {
                  await getIt<ConstellationAnchorCase>().apply(
                    viewerId: owner.id,
                    ops: [
                      AnchorApplyOp(
                        clientOpId: op,
                        kind: AnchorOpKind.upsert,
                        target: ConstellationAnchorPhantomTarget(contact.id),
                        position: const ConstellationAnchorPosition(
                          xUnits: 9.5,
                          yUnits: 1.5,
                          coordinateSpaceVersion: 1,
                        ),
                      ),
                    ],
                  );
                },
        );
      case SoakPath.vote || SoakPath.invite:
        final pair = _pick(random, hotPair, pairs);
        return SoakAction(
          path: path,
          owner: pair.actor,
          pair: pair,
          target: pair.peer.name,
          run: path == SoakPath.vote
              ? () => getIt<UserTrustEdgeCase>().setUserVote(
                  subjectUserId: pair.actor.id,
                  objectUserId: pair.peer.id,
                  amount: 1,
                )
              : () async {
                  final invites = getIt<InvitationCase>();
                  final invite = await invites.create(
                    userId: pair.actor.id,
                    addresseeName: pair.peer.name,
                  );
                  final result = await invites.acceptAsExisting(
                    code: invite.id,
                    userId: pair.peer.id,
                  );
                  if (!result.isConsumed) {
                    throw const FormatException(
                      'The newly created invite was not claimed',
                    );
                  }
                },
        );
      case SoakPath.forward:
        final owner = owners.first;
        final owned = contacts.entries.firstWhere((e) => e.key == owner).value;
        final index = 1 + random.nextInt(owned.length - 1);
        final contact = owned[index];
        final request = _pick(random, hotRequest, requests.keys.toList());
        final requestId = requests.entries
            .firstWhere((entry) => entry.key == request)
            .value;
        return SoakAction(
          path: path,
          owner: owner,
          request: request,
          target: '$request / contact #${index + 1}',
          run: () async {
            await getIt<PhantomCase>().forwardRequest(
              ownerId: owner.id,
              phantomId: contact.id,
              beaconId: requestId,
              note: 'Neighbourhood Request forward',
            );
          },
        );
    }
  }
}
