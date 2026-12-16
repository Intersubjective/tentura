import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_capability_projection.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/capability_projection_case.dart';
import 'package:tentura_server/domain/use_case/capability_routing_case.dart';
import 'package:tentura_server/domain/use_case/forward_band_case.dart';
import 'package:tentura_server/env.dart';

import 'capability_projection_case_mocks.mocks.dart';
import 'capability_routing_case_mocks.mocks.dart'
    show MockCapabilityEvidencePort;
import 'forward_band_case_mocks.mocks.dart';

void main() {
  const viewer = 'Utagviewer001';
  const subject = 'Utagsubject01';
  late MockPersonVisibilityRepositoryPort visibility;
  late MockCapabilityEvidencePort evidence;
  late MockCapabilityOwnEvidencePort ownEvidence;
  late MockCapabilityCellPort cells;
  late TenturaGraphQL schema;

  setUp(() {
    final env = Env(environment: Environment.test);
    final logger = Logger('HelpTagEvidenceAccess');
    final blocks = MockUserBlockRepositoryPort();
    final mute = MockRoutingMutePort();
    visibility = MockPersonVisibilityRepositoryPort();
    evidence = MockCapabilityEvidencePort();
    ownEvidence = MockCapabilityOwnEvidencePort();
    cells = MockCapabilityCellPort();
    when(
      blocks.isBlockedPair(a: viewer, b: subject),
    ).thenAnswer((_) async => false);
    final projection = CapabilityProjectionCase(
      MockWitnessWindowPort(),
      cells,
      ownEvidence,
      mute,
      MockPairBlockQueryPort(),
      visibility,
      blocks,
      env: env,
      logger: logger,
    );
    // Drive the real use case through its authenticated entry point, with
    // only the capability queries and no database or background services.
    final query = QueryCapabilityProjection(
      capabilityProjectionCase: projection,
      capabilityRoutingCase: CapabilityRoutingCase(
        evidence,
        mute,
        env: env,
        logger: logger,
      ),
      forwardBandCase: ForwardBandCase(
        MockBandCandidatePort(),
        MockBeaconRepositoryPort(),
        projection,
        MockBeaconAccessGuard(),
        env: env,
        logger: logger,
      ),
    );
    schema = TenturaGraphQL(
      GraphQLSchema(
        queryType: GraphQLObjectType('Query', 'Query root')
          ..fields.addAll(query.all),
      ),
    );
  });

  Future<void> expectNoEvidence(String slug, {required bool visible}) async {
    when(
      visibility.mutuallyVisiblePeerIds(
        viewerId: viewer,
        peerIds: [subject],
        context: '',
      ),
    ).thenAnswer((_) async => visible ? {subject} : <String>{});
    final result = await schema.parseAndExecute(
      '''
query {
  capabilityTagEvidence(targetId: "$subject", slug: "$slug") {
    events { kind }
  }
}
''',
      globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: viewer)},
    );
    expect(result, {
      'capabilityTagEvidence': {'events': <Object>[]},
    });
    verifyZeroInteractions(evidence);
    verifyZeroInteractions(ownEvidence);
    verifyZeroInteractions(cells);
  }

  group('Help tag evidence access', () {
    test(
      'a person outside mutual visibility has no events and triggers no evidence reads',
      () async {
        await expectNoEvidence('transport', visible: false);
        verify(
          visibility.mutuallyVisiblePeerIds(
            viewerId: viewer,
            peerIds: [subject],
            context: '',
          ),
        ).called(1);
      },
    );

    test(
      'an unknown slug on a visible profile returns no events without reading evidence',
      () async {
        await expectNoEvidence('unknown_tag', visible: true);
      },
    );
  });
}
