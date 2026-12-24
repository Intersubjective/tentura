import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/env.dart';
import 'package:tentura_server/domain/capability/capability_consts.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/capability/witness_window_policy.dart';
import 'package:tentura_server/domain/use_case/capability_projection_case.dart';

import 'capability_projection_case_mocks.mocks.dart';

void main() {
  late MockWitnessWindowPort witnessWindow;
  late MockCapabilityCellPort cellPort;
  late MockCapabilityOwnEvidencePort ownEvidencePort;
  late MockRoutingMutePort routingMute;
  late MockPairBlockQueryPort pairBlockQuery;
  late MockPersonVisibilityRepositoryPort personVisibility;
  late MockUserBlockRepositoryPort userBlock;
  late CapabilityProjectionCase case_;

  const ego = 'alice';
  const carol = 'carol';
  const ctx = '';

  CapabilityProjectionCase buildCase() => CapabilityProjectionCase(
        witnessWindow,
        cellPort,
        ownEvidencePort,
        routingMute,
        pairBlockQuery,
        personVisibility,
        userBlock,
        env: Env(environment: Environment.test),
        logger: Logger('CapabilityProjectionCaseTest'),
      );

  void stubPermissiveTargetAuth() {
    when(
      userBlock.isBlockedPair(a: anyNamed('a'), b: anyNamed('b')),
    ).thenAnswer((_) async => false);
    when(
      personVisibility.mutuallyVisiblePeerIds(
        viewerId: anyNamed('viewerId'),
        peerIds: anyNamed('peerIds'),
        context: anyNamed('context'),
      ),
    ).thenAnswer((invocation) async {
      final peers = invocation.namedArguments[#peerIds] as Iterable<String>;
      return peers.toSet();
    });
  }

  void stubEmptyOwnAndTombstones() {
    when(
      ownEvidencePort.fetchOwnEvidence(
        egoId: anyNamed('egoId'),
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
      ),
    ).thenAnswer((_) async => const []);
    when(
      ownEvidencePort.fetchTombstones(
        egoId: anyNamed('egoId'),
        subjectIds: anyNamed('subjectIds'),
      ),
    ).thenAnswer((_) async => const []);
  }

  void stubNoBlocksAndMutes() {
    when(
      pairBlockQuery.blockedPairsAmong(userIds: anyNamed('userIds')),
    ).thenAnswer((_) async => const {});
    when(
      routingMute.mutedSlugsFor(subjectIds: anyNamed('subjectIds')),
    ).thenAnswer((_) async => const {});
  }

  setUp(() {
    witnessWindow = MockWitnessWindowPort();
    cellPort = MockCapabilityCellPort();
    ownEvidencePort = MockCapabilityOwnEvidencePort();
    routingMute = MockRoutingMutePort();
    pairBlockQuery = MockPairBlockQueryPort();
    personVisibility = MockPersonVisibilityRepositoryPort();
    userBlock = MockUserBlockRepositoryPort();
    case_ = buildCase();
    stubEmptyOwnAndTombstones();
    stubNoBlocksAndMutes();
    stubPermissiveTargetAuth();
  });

  group('§13.1 worked example', () {
    test('Bob-only S_out = 0.321 yields networkOutcome', () async {
      const bob = 'bob';
      when(
        witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
      ).thenAnswer(
        (_) async => [
          const WitnessWeight(witnessUserId: bob, m: 1.0, admitted: true),
        ],
      );
      when(
        cellPort.fetchCells(
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
          admittedWitnesses: anyNamed('admittedWitnesses'),
        ),
      ).thenAnswer(
        (_) async => [
          const WitnessCellRow(
            observerUserId: bob,
            subjectUserId: carol,
            tagSlug: 'transport',
            eOut: 0.321,
            eSeed: 0,
            m: 1.0,
          ),
        ],
      );

      final rows = await case_.project(
        egoId: ego,
        subjectIds: [carol],
        tagSlugs: ['transport'],
        normalizedContext: ctx,
        surface: ProjectionSurface.forwardBand,
      );

      expect(rows, hasLength(1));
      expect(rows.single.tier, ProjectionTier.networkOutcome);
      expect(rows.single.channel, EvidenceChannel.outcome);
      expect(rows.single.score, closeTo(0.321, 1e-9));
    });

    test('Bob + Dave S_out = 0.448 still networkOutcome', () async {
      const bob = 'bob';
      const dave = 'dave';
      when(
        witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
      ).thenAnswer(
        (_) async => [
          const WitnessWeight(witnessUserId: bob, m: 1.0, admitted: true),
          const WitnessWeight(witnessUserId: dave, m: 0.5, admitted: true),
        ],
      );
      when(
        cellPort.fetchCells(
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
          admittedWitnesses: anyNamed('admittedWitnesses'),
        ),
      ).thenAnswer(
        (_) async => [
          const WitnessCellRow(
            observerUserId: bob,
            subjectUserId: carol,
            tagSlug: 'transport',
            eOut: 0.321,
            eSeed: 0,
            m: 1.0,
          ),
          const WitnessCellRow(
            observerUserId: dave,
            subjectUserId: carol,
            tagSlug: 'transport',
            eOut: 0.255,
            eSeed: 0,
            m: 0.5,
          ),
        ],
      );

      final rows = await case_.project(
        egoId: ego,
        subjectIds: [carol],
        tagSlugs: ['transport'],
        normalizedContext: ctx,
        surface: ProjectionSurface.forwardBand,
      );

      expect(rows, hasLength(1));
      expect(rows.single.tier, ProjectionTier.networkOutcome);
      expect(rows.single.score, closeTo(0.448, 0.001));
    });
  });

  test(
    'cache miss read-through computes window, stores it, and yields '
    'network-derived projection',
    () async {
      const bob = 'bob';
      when(
        witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
      ).thenAnswer((_) async => const []);
      when(
        witnessWindow.rawWindowFacts(
          egoId: ego,
          normalizedContext: ctx,
          topK: kCapWitnessWindowK,
        ),
      ).thenAnswer(
        (_) async => const RawWindowFacts(
          topPeers: [
            RawPeerFact(
              peerId: bob,
              forwardMr: 1.0,
              explicitlyTrusted: true,
            ),
          ],
          trustedScores: [1.0],
        ),
      );
      when(
        witnessWindow.storeWindow(
          egoId: ego,
          normalizedContext: ctx,
          weights: anyNamed('weights'),
        ),
      ).thenAnswer((invocation) async {
        final weights =
            invocation.namedArguments[#weights] as List<WitnessWeight>;
        expect(weights, hasLength(1));
        expect(weights.single.witnessUserId, bob);
        expect(weights.single.m, closeTo(1.0, 1e-9));
        expect(weights.single.admitted, isTrue);
      });
      when(
        cellPort.fetchCells(
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
          admittedWitnesses: anyNamed('admittedWitnesses'),
        ),
      ).thenAnswer(
        (_) async => [
          const WitnessCellRow(
            observerUserId: bob,
            subjectUserId: carol,
            tagSlug: 'transport',
            eOut: 0.321,
            eSeed: 0,
            m: 1.0,
          ),
        ],
      );

      final rows = await case_.project(
        egoId: ego,
        subjectIds: [carol],
        tagSlugs: ['transport'],
        normalizedContext: ctx,
        surface: ProjectionSurface.forwardBand,
      );

      expect(rows, hasLength(1));
      expect(rows.single.tier, ProjectionTier.networkOutcome);
      expect(rows.single.score, closeTo(0.321, 1e-9));
      verify(
        witnessWindow.storeWindow(
          egoId: ego,
          normalizedContext: ctx,
          weights: anyNamed('weights'),
        ),
      ).called(1);
    },
  );

  group('witness window telemetry (G1c signal 1)', () {
    test(
      'cache miss logs window coverage and floor without user ids',
      () async {
        const bob = 'bob';
        final records = <LogRecord>[];
        Logger('CapabilityProjectionCaseTest').onRecord.listen(records.add);

        when(
          witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
        ).thenAnswer((_) async => const []);
        when(
          witnessWindow.rawWindowFacts(
            egoId: ego,
            normalizedContext: ctx,
            topK: kCapWitnessWindowK,
          ),
        ).thenAnswer(
          (_) async => const RawWindowFacts(
            topPeers: [
              RawPeerFact(
                peerId: bob,
                forwardMr: 1.0,
                explicitlyTrusted: true,
              ),
            ],
            trustedScores: [1.0],
          ),
        );
        when(
          witnessWindow.storeWindow(
            egoId: ego,
            normalizedContext: ctx,
            weights: anyNamed('weights'),
          ),
        ).thenAnswer((_) async {});
        when(
          cellPort.fetchCells(
            subjectIds: anyNamed('subjectIds'),
            tagSlugs: anyNamed('tagSlugs'),
            admittedWitnesses: anyNamed('admittedWitnesses'),
          ),
        ).thenAnswer((_) async => const []);

        await case_.project(
          egoId: ego,
          subjectIds: [carol],
          tagSlugs: ['transport'],
          normalizedContext: ctx,
          surface: ProjectionSurface.forwardBand,
        );

        final computed = records
            .where((r) => r.message.startsWith('witness_window_computed'))
            .toList();
        expect(computed, hasLength(1));
        expect(
          computed.single.message,
          'witness_window_computed ego_window_empty=false vote_list_empty=false',
        );
        expect(computed.single.message, isNot(contains(ego)));
        expect(computed.single.message, isNot(contains(bob)));

        final floor = records
            .where((r) => r.message.startsWith('witness_floor'))
            .toList();
        expect(floor, hasLength(1));
        expect(
          floor.single.message,
          'witness_floor floor=${computeFloor([1.0])}',
        );
      },
    );

    test('cache miss with empty trusted list logs vote_list_empty=true', () async {
      const bob = 'bob';
      final records = <LogRecord>[];
      Logger('CapabilityProjectionCaseTest').onRecord.listen(records.add);

      when(
        witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
      ).thenAnswer((_) async => const []);
      when(
        witnessWindow.rawWindowFacts(
          egoId: ego,
          normalizedContext: ctx,
          topK: kCapWitnessWindowK,
        ),
      ).thenAnswer(
        (_) async => const RawWindowFacts(
          topPeers: [
            RawPeerFact(
              peerId: bob,
              forwardMr: 0.5,
              explicitlyTrusted: false,
            ),
          ],
          trustedScores: [],
        ),
      );
      when(
        witnessWindow.storeWindow(
          egoId: ego,
          normalizedContext: ctx,
          weights: anyNamed('weights'),
        ),
      ).thenAnswer((_) async {});
      when(
        cellPort.fetchCells(
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
          admittedWitnesses: anyNamed('admittedWitnesses'),
        ),
      ).thenAnswer((_) async => const []);

      await case_.project(
        egoId: ego,
        subjectIds: [carol],
        tagSlugs: ['transport'],
        normalizedContext: ctx,
        surface: ProjectionSurface.forwardBand,
      );

      final computed = records
          .where((r) => r.message.startsWith('witness_window_computed'))
          .toList();
      expect(computed, hasLength(1));
      expect(
        computed.single.message,
        contains('vote_list_empty=true'),
      );
      expect(
        records.where((r) => r.message.startsWith('witness_floor')).single.message,
        'witness_floor floor=null',
      );
    });

    test('cache hit does not log witness window telemetry', () async {
      final records = <LogRecord>[];
      Logger('CapabilityProjectionCaseTest').onRecord.listen(records.add);

      when(
        witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
      ).thenAnswer(
        (_) async => [
          const WitnessWeight(witnessUserId: 'bob', m: 1.0, admitted: true),
        ],
      );
      when(
        cellPort.fetchCells(
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
          admittedWitnesses: anyNamed('admittedWitnesses'),
        ),
      ).thenAnswer((_) async => const []);

      await case_.project(
        egoId: ego,
        subjectIds: [carol],
        tagSlugs: ['transport'],
        normalizedContext: ctx,
        surface: ProjectionSurface.forwardBand,
      );

      expect(
        records.where((r) => r.message.startsWith('witness_window_computed')),
        isEmpty,
      );
      expect(
        records.where((r) => r.message.startsWith('witness_floor')),
        isEmpty,
      );
      verifyNever(
        witnessWindow.rawWindowFacts(
          egoId: anyNamed('egoId'),
          normalizedContext: anyNamed('normalizedContext'),
          topK: anyNamed('topK'),
        ),
      );
    });
  });

  test('§13.2 Sybil farm — no admitted witnesses yields no row', () async {
    when(
      witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
    ).thenAnswer(
      (_) async => [
        const WitnessWeight(witnessUserId: 'sybil1', m: 1.0, admitted: false),
        const WitnessWeight(witnessUserId: 'sybil2', m: 1.0, admitted: false),
      ],
    );
    when(
      cellPort.fetchCells(
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
        admittedWitnesses: anyNamed('admittedWitnesses'),
      ),
    ).thenAnswer((_) async => const []);

    final rows = await case_.project(
      egoId: ego,
      subjectIds: [carol],
      tagSlugs: ['transport'],
      normalizedContext: ctx,
      surface: ProjectionSurface.forwardBand,
    );

    expect(rows, isEmpty);
  });

  test('ineligible coalition summing 0.9 contributes nothing (D15)', () async {
    when(
      witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
    ).thenAnswer(
      (_) async => [
        const WitnessWeight(witnessUserId: 'w1', m: 1.0, admitted: false),
        const WitnessWeight(witnessUserId: 'w2', m: 1.0, admitted: false),
      ],
    );
    when(
      cellPort.fetchCells(
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
        admittedWitnesses: anyNamed('admittedWitnesses'),
      ),
    ).thenAnswer((_) async => const []);

    final rows = await case_.project(
      egoId: ego,
      subjectIds: [carol],
      tagSlugs: ['transport'],
      normalizedContext: ctx,
      surface: ProjectionSurface.forwardBand,
    );

    expect(rows, isEmpty);
    verify(
      cellPort.fetchCells(
        subjectIds: [carol],
        tagSlugs: ['transport'],
        admittedWitnesses: const [],
      ),
    ).called(1);
  });

  test(
    'routing mute suppresses both networkOutcome and networkSeed for the '
    'muted pair, leaving an unmuted tag untouched (architecture D4/§5.5/'
    '§12.2/§14: mute anti-joins the row feeding both S_out and S_seed)',
    () async {
      const bob = 'bob';
      when(
        witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
      ).thenAnswer(
        (_) async => [
          const WitnessWeight(witnessUserId: bob, m: 1.0, admitted: true),
        ],
      );
      when(
        cellPort.fetchCells(
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
          admittedWitnesses: anyNamed('admittedWitnesses'),
        ),
      ).thenAnswer(
        (_) async => [
          const WitnessCellRow(
            observerUserId: bob,
            subjectUserId: carol,
            tagSlug: 'transport',
            eOut: 0.35,
            eSeed: 0,
            m: 1.0,
          ),
          // 'pets' would qualify for BOTH networkOutcome (eOut 0.35 >= 0.30)
          // and networkSeed (eSeed 0.30 >= 0.25) if it were not muted.
          const WitnessCellRow(
            observerUserId: bob,
            subjectUserId: carol,
            tagSlug: 'pets',
            eOut: 0.35,
            eSeed: 0.30,
            m: 1.0,
          ),
        ],
      );
      when(
        routingMute.mutedSlugsFor(subjectIds: anyNamed('subjectIds')),
      ).thenAnswer((_) async => {carol: {'pets'}});

      final rows = await case_.project(
        egoId: ego,
        subjectIds: [carol],
        tagSlugs: ['transport', 'pets'],
        normalizedContext: ctx,
        surface: ProjectionSurface.forwardBand,
      );

      expect(rows.map((r) => (r.tagSlug, r.tier)), [
        ('transport', ProjectionTier.networkOutcome),
      ]);
    },
  );

  test('tombstone suppresses network and own evidence for the pair', () async {
    const bob = 'bob';
    when(
      witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
    ).thenAnswer(
      (_) async => [
        const WitnessWeight(witnessUserId: bob, m: 1.0, admitted: true),
      ],
    );
    when(
      cellPort.fetchCells(
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
        admittedWitnesses: anyNamed('admittedWitnesses'),
      ),
    ).thenAnswer(
      (_) async => [
        const WitnessCellRow(
          observerUserId: bob,
          subjectUserId: carol,
          tagSlug: 'transport',
          eOut: 0.35,
          eSeed: 0,
          m: 1.0,
        ),
      ],
    );
    when(
      ownEvidencePort.fetchTombstones(
        egoId: ego,
        subjectIds: anyNamed('subjectIds'),
      ),
    ).thenAnswer(
      (_) async => [
        const TombstoneRef(subjectUserId: carol, tagSlug: 'transport'),
      ],
    );
    when(
      ownEvidencePort.fetchOwnEvidence(
        egoId: ego,
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
      ),
    ).thenAnswer(
      (_) async => [
        const OwnEvidenceRow(
          subjectUserId: carol,
          tagSlug: 'transport',
          channel: EvidenceChannel.outcome,
        ),
      ],
    );

    final rows = await case_.project(
      egoId: ego,
      subjectIds: [carol],
      tagSlugs: ['transport'],
      normalizedContext: ctx,
      surface: ProjectionSurface.forwardBand,
    );

    expect(rows, isEmpty);
  });

  group('profile surface', () {
    const bob = 'bob';
    const dave = 'dave';

    OwnEvidenceRow own(String slug, EvidenceChannel channel) => OwnEvidenceRow(
      subjectUserId: carol,
      tagSlug: slug,
      channel: channel,
    );

    WitnessCellRow cell(
      String slug, {
      double outcome = 0,
      double seed = 0,
      String witness = bob,
      String subject = carol,
    }) => WitnessCellRow(
      observerUserId: witness,
      subjectUserId: subject,
      tagSlug: slug,
      eOut: outcome,
      eSeed: seed,
      m: 1.0,
    );

    void stubEvidence({
      List<OwnEvidenceRow> personal = const [],
      List<WitnessCellRow> cells = const [],
    }) {
      when(
        witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
      ).thenAnswer(
        (_) async => [
          for (final id in cells.map((c) => c.observerUserId).toSet())
            WitnessWeight(witnessUserId: id, m: 1.0, admitted: true),
        ],
      );
      when(
        cellPort.fetchCells(
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
          admittedWitnesses: anyNamed('admittedWitnesses'),
        ),
      ).thenAnswer((invocation) async {
        // Like the real port, only return cells for the requested witnesses.
        final admitted = invocation.namedArguments[#admittedWitnesses]
            as List<WitnessWeight>;
        final ids = admitted.map((w) => w.witnessUserId).toSet();
        return cells.where((c) => ids.contains(c.observerUserId)).toList();
      });
      when(
        ownEvidencePort.fetchOwnEvidence(
          egoId: ego,
          subjectIds: anyNamed('subjectIds'),
          tagSlugs: anyNamed('tagSlugs'),
        ),
      ).thenAnswer((_) async => personal);
    }

    Future<List<(String, ProjectionTier)>> profile() async {
      final rows = await case_.subjectiveTags(actorId: ego, targetId: carol);
      expect(rows.map((r) => r.subjectUserId), everyElement(carol));
      return rows.map((r) => (r.tagSlug, r.tier)).toList();
    }

    test('subjectiveTags ranks both outcome tiers before both routing tiers',
        () async {
      stubEvidence(
        personal: [
          own('pets', EvidenceChannel.seed),
          own('transport', EvidenceChannel.outcome),
        ],
        cells: [
          cell('calls', outcome: kCapThetaOut - 0.01, seed: kCapThetaSeed),
          cell('storage', outcome: kCapThetaOut),
        ],
      );

      expect(await profile(), [
        ('transport', ProjectionTier.ownOutcome),
        ('storage', ProjectionTier.networkOutcome),
        ('pets', ProjectionTier.ownRouting),
        ('calls', ProjectionTier.networkSeed),
      ]);
    });

    test('orders network outcomes by descending score, ties and own '
        'routing by slug', () async {
      stubEvidence(
        personal: [
          own('zeta', EvidenceChannel.seed),
          own('eta', EvidenceChannel.seed),
        ],
        cells: [
          cell('beta', outcome: 0.40),
          cell('gamma', outcome: 0.50),
          cell('alpha', outcome: 0.50),
        ],
      );

      final rows = await case_.project(
        egoId: ego,
        subjectIds: [carol],
        tagSlugs: ['beta', 'gamma', 'alpha', 'zeta', 'eta'],
        normalizedContext: ctx,
        surface: ProjectionSurface.profile,
      );
      expect(rows.map((r) => (r.tagSlug, r.tier)), [
        ('alpha', ProjectionTier.networkOutcome),
        ('gamma', ProjectionTier.networkOutcome),
        ('beta', ProjectionTier.networkOutcome),
        ('eta', ProjectionTier.ownRouting),
        ('zeta', ProjectionTier.ownRouting),
      ]);
    });

    test('fills six slots in priority order, retaining the strongest '
        'outcomes and leaving the forward band uncapped', () async {
      stubEvidence(
        personal: [
          own('own_tag', EvidenceChannel.outcome),
          own('routing_tag', EvidenceChannel.seed),
        ],
        cells: [
          cell('alpha', outcome: 0.50),
          cell('beta', outcome: 0.40),
          cell('gamma', outcome: 0.35),
          cell('delta', outcome: 0.31),
          cell('seed_only', seed: 0.30),
        ],
      );

      Future<List<ScoredProjection>> project(ProjectionSurface surface) =>
          case_.project(
            egoId: ego,
            subjectIds: [carol],
            tagSlugs: [
              'own_tag',
              'routing_tag',
              'alpha',
              'beta',
              'gamma',
              'delta',
              'seed_only',
            ],
            normalizedContext: ctx,
            surface: surface,
          );

      final bandRows = await project(ProjectionSurface.forwardBand);
      expect(bandRows, hasLength(7));
      expect(
        bandRows.map((r) => r.tier),
        containsAll([ProjectionTier.ownRouting, ProjectionTier.networkSeed]),
      );
      final profileRows = await project(ProjectionSurface.profile);
      expect(profileRows, hasLength(6));
      expect(profileRows.map((r) => (r.tagSlug, r.tier)), [
        ('own_tag', ProjectionTier.ownOutcome),
        ('alpha', ProjectionTier.networkOutcome),
        ('beta', ProjectionTier.networkOutcome),
        ('gamma', ProjectionTier.networkOutcome),
        ('delta', ProjectionTier.networkOutcome),
        ('routing_tag', ProjectionTier.ownRouting),
      ]);
      expect(bandRows.length, greaterThan(profileRows.length));
    });

    test('caps each subject separately after tier ordering while the '
        'forward band keeps all eight tags per subject', () async {
      const other = 'other_subject';
      stubEvidence(
        personal: [
          own('tools', EvidenceChannel.seed),
          own('writing', EvidenceChannel.outcome),
          own('repair', EvidenceChannel.seed),
          own('transport', EvidenceChannel.outcome),
        ],
        cells: [
          cell('food', seed: 0.50),
          cell('calls', seed: 0.30),
          cell('pets', outcome: 0.40),
          cell('storage', outcome: 0.50),
          // Two seeds fit for this subject, chosen by slug rather than score.
          cell('writing', subject: other, seed: 0.70),
          cell('tools', subject: other, seed: 0.60),
          cell('food', subject: other, seed: 0.50),
          cell('calls', subject: other, seed: 0.30),
          cell('storage', subject: other, outcome: 0.35),
          cell('pets', subject: other, outcome: 0.40),
          cell('repair', subject: other, outcome: 0.45),
          cell('transport', subject: other, outcome: 0.50),
        ],
      );

      Future<List<ScoredProjection>> project(ProjectionSurface surface) =>
          case_.project(
            egoId: ego,
            subjectIds: [carol, other],
            tagSlugs: [
              'calls',
              'food',
              'pets',
              'repair',
              'storage',
              'tools',
              'transport',
              'writing',
            ],
            normalizedContext: ctx,
            surface: surface,
          );

      const carolTopSix = [
        ('transport', ProjectionTier.ownOutcome),
        ('writing', ProjectionTier.ownOutcome),
        ('storage', ProjectionTier.networkOutcome),
        ('pets', ProjectionTier.networkOutcome),
        ('repair', ProjectionTier.ownRouting),
        ('tools', ProjectionTier.ownRouting),
      ];
      const otherTopSix = [
        ('transport', ProjectionTier.networkOutcome),
        ('repair', ProjectionTier.networkOutcome),
        ('pets', ProjectionTier.networkOutcome),
        ('storage', ProjectionTier.networkOutcome),
        ('calls', ProjectionTier.networkSeed),
        ('food', ProjectionTier.networkSeed),
      ];
      Iterable<(String, ProjectionTier)> tagsFor(
        List<ScoredProjection> rows,
        String subject,
      ) => rows
          .where((r) => r.subjectUserId == subject)
          .map((r) => (r.tagSlug, r.tier));

      final band = await project(ProjectionSurface.forwardBand);
      expect(
        tagsFor(band, carol),
        unorderedEquals([
          ...carolTopSix,
          ('calls', ProjectionTier.networkSeed),
          ('food', ProjectionTier.networkSeed),
        ]),
      );
      expect(
        tagsFor(band, other),
        unorderedEquals([
          ...otherTopSix,
          ('tools', ProjectionTier.networkSeed),
          ('writing', ProjectionTier.networkSeed),
        ]),
      );

      final rows = await project(ProjectionSurface.profile);
      expect(tagsFor(rows, carol), carolTopSix);
      expect(tagsFor(rows, other), otherTopSix);
    });

    test('routing mutes hide both network channels but preserve own '
        'outcomes and forwards', () async {
      stubEvidence(
        personal: [
          own('transport', EvidenceChannel.outcome),
          own('tools', EvidenceChannel.seed),
        ],
        cells: [
          cell('pets', outcome: 0.40, seed: 0.35),
          cell('food', seed: 0.35),
          cell('tools', outcome: 0.40),
          cell('calls', seed: 0.35),
        ],
      );
      when(routingMute.mutedSlugsFor(subjectIds: [carol])).thenAnswer(
        (_) async => {carol: {'pets', 'food', 'transport', 'tools'}},
      );

      expect(await profile(), [
        ('transport', ProjectionTier.ownOutcome),
        ('tools', ProjectionTier.ownRouting),
        ('calls', ProjectionTier.networkSeed),
      ]);
    });

    test('tombstones suppress all four sources without hiding other seeds',
        () async {
      stubEvidence(
        personal: [
          own('transport', EvidenceChannel.outcome),
          own('tools', EvidenceChannel.seed),
        ],
        cells: [
          cell('tools', seed: 0.35),
          cell('pets', outcome: 0.40),
          cell('food', seed: 0.35),
          cell('calls', seed: 0.35),
        ],
      );
      when(
        ownEvidencePort.fetchTombstones(egoId: ego, subjectIds: [carol]),
      ).thenAnswer(
        (_) async => [
          for (final slug in ['transport', 'tools', 'pets', 'food'])
            TombstoneRef(subjectUserId: carol, tagSlug: slug),
        ],
      );

      expect(await profile(), [('calls', ProjectionTier.networkSeed)]);
    });

    for (final pair in [(ego, bob), (bob, carol)]) {
      test('a block between $pair removes only the blocked witness', () async {
        stubEvidence(
          cells: [
            cell('pets', outcome: 0.40),
            cell('food', seed: 0.35),
            cell('calls', seed: 0.35, witness: dave),
          ],
        );
        when(
          pairBlockQuery.blockedPairsAmong(userIds: anyNamed('userIds')),
        ).thenAnswer((invocation) async {
          final ids = invocation.namedArguments[#userIds] as Set<String>;
          return {if (ids.containsAll([pair.$1, pair.$2])) pair};
        });

        expect(await profile(), [('calls', ProjectionTier.networkSeed)]);
      });
    }

    for (final blocked in [true, false]) {
      final reason = blocked ? 'blocked' : 'not mutually visible';
      test('a $reason profile hides routing tags without reading evidence '
          'until access is granted', () async {
        stubEvidence(
          personal: [own('transport', EvidenceChannel.seed)],
          cells: [cell('calls', seed: 0.35)],
        );
        if (blocked) {
          when(userBlock.isBlockedPair(a: ego, b: carol))
              .thenAnswer((_) async => true);
        } else {
          when(
            personVisibility.mutuallyVisiblePeerIds(
              viewerId: ego,
              peerIds: [carol],
              context: ctx,
            ),
          ).thenAnswer((_) async => <String>{});
        }

        expect(await profile(), isEmpty);
        verifyZeroInteractions(witnessWindow);
        verifyZeroInteractions(cellPort);
        verifyZeroInteractions(ownEvidencePort);

        stubPermissiveTargetAuth();
        expect(await profile(), [
          ('transport', ProjectionTier.ownRouting),
          ('calls', ProjectionTier.networkSeed),
        ]);
      });
    }
  });

  test('own outcome evidence overrides network outcome on same tag', () async {
    const bob = 'bob';
    when(
      witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
    ).thenAnswer(
      (_) async => [
        const WitnessWeight(witnessUserId: bob, m: 1.0, admitted: true),
      ],
    );
    when(
      cellPort.fetchCells(
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
        admittedWitnesses: anyNamed('admittedWitnesses'),
      ),
    ).thenAnswer(
      (_) async => [
        const WitnessCellRow(
          observerUserId: bob,
          subjectUserId: carol,
          tagSlug: 'transport',
          eOut: 0.35,
          eSeed: 0,
          m: 1.0,
        ),
      ],
    );
    when(
      ownEvidencePort.fetchOwnEvidence(
        egoId: ego,
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
      ),
    ).thenAnswer(
      (_) async => [
        const OwnEvidenceRow(
          subjectUserId: carol,
          tagSlug: 'transport',
          channel: EvidenceChannel.outcome,
        ),
      ],
    );

    final rows = await case_.project(
      egoId: ego,
      subjectIds: [carol],
      tagSlugs: ['transport'],
      normalizedContext: ctx,
      surface: ProjectionSurface.forwardBand,
    );

    expect(rows, hasLength(1));
    expect(rows.single.tier, ProjectionTier.ownOutcome);
    expect(rows.single.score, kCapOwnEvidenceScore);
  });

  test('ego↔witness block removes witness contribution', () async {
    const bob = 'bob';
    when(
      witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
    ).thenAnswer(
      (_) async => [
        const WitnessWeight(witnessUserId: bob, m: 1.0, admitted: true),
      ],
    );
    when(
      pairBlockQuery.blockedPairsAmong(userIds: anyNamed('userIds')),
    ).thenAnswer((_) async => {(ego, bob)});
    when(
      cellPort.fetchCells(
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
        admittedWitnesses: anyNamed('admittedWitnesses'),
      ),
    ).thenAnswer((_) async => const []);

    final rows = await case_.project(
      egoId: ego,
      subjectIds: [carol],
      tagSlugs: ['transport'],
      normalizedContext: ctx,
      surface: ProjectionSurface.forwardBand,
    );

    expect(rows, isEmpty);
    verify(
      cellPort.fetchCells(
        subjectIds: [carol],
        tagSlugs: ['transport'],
        admittedWitnesses: const [],
      ),
    ).called(1);
  });

  test('witness↔subject block drops cells for that subject only', () async {
    const bob = 'bob';
    const dave = 'dave';
    const other = 'other_subject';
    when(
      witnessWindow.cachedWindow(egoId: ego, normalizedContext: ctx),
    ).thenAnswer(
      (_) async => [
        const WitnessWeight(witnessUserId: bob, m: 1.0, admitted: true),
        const WitnessWeight(witnessUserId: dave, m: 1.0, admitted: true),
      ],
    );
    when(
      pairBlockQuery.blockedPairsAmong(userIds: anyNamed('userIds')),
    ).thenAnswer((_) async => {(bob, carol)});
    when(
      cellPort.fetchCells(
        subjectIds: anyNamed('subjectIds'),
        tagSlugs: anyNamed('tagSlugs'),
        admittedWitnesses: anyNamed('admittedWitnesses'),
      ),
    ).thenAnswer(
      (_) async => [
        const WitnessCellRow(
          observerUserId: bob,
          subjectUserId: carol,
          tagSlug: 'transport',
          eOut: 0.35,
          eSeed: 0,
          m: 1.0,
        ),
        const WitnessCellRow(
          observerUserId: bob,
          subjectUserId: other,
          tagSlug: 'transport',
          eOut: 0.35,
          eSeed: 0,
          m: 1.0,
        ),
        const WitnessCellRow(
          observerUserId: dave,
          subjectUserId: carol,
          tagSlug: 'transport',
          eOut: 0.35,
          eSeed: 0,
          m: 1.0,
        ),
      ],
    );

    final rows = await case_.project(
      egoId: ego,
      subjectIds: [carol, other],
      tagSlugs: ['transport'],
      normalizedContext: ctx,
      surface: ProjectionSurface.forwardBand,
    );

    expect(rows, hasLength(2));
    expect(
      rows.singleWhere((r) => r.subjectUserId == carol).tier,
      ProjectionTier.networkOutcome,
    );
    expect(
      rows.singleWhere((r) => r.subjectUserId == other).tier,
      ProjectionTier.networkOutcome,
    );
    expect(
      rows.singleWhere((r) => r.subjectUserId == carol).score,
      closeTo(0.35, 1e-9),
    );
  });
}
