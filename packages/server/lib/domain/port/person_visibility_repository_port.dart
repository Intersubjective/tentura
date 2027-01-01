import 'statement_repository_port.dart';

export 'statement_repository_port.dart' show StatementCandidate;

typedef SharedContext = ({String beaconId, String title});

/// Half-open UTF-16 offsets into the original revision, not the folded tokens.
typedef StatementHighlight = ({int start, int end, String kind});

typedef StatementSearchHit = ({
  SearchPassage statement,
  int matchedTerms,
  int totalTerms,
  bool exactPhrase,
  List<StatementHighlight> highlights,
});

abstract class PersonVisibilityRepositoryPort {
  /// Peers in [peerIds] that are mutually visible to [viewerId] in [context],
  /// using the canonical `person_visibility_peers` SQL projection.
  ///
  /// Incoming-only MeritRank is not a visibility signal (m0151): first for
  /// speed, second for simplicity. Mixed `trustIn + mrOut` is unchanged.
  Future<Set<String>> mutuallyVisiblePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
    required String context,
  });

  /// Published or authored by the seeker, subject to mutual visibility.
  Future<List<VisibleStatementRevision>> discoverStatements({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  });

  /// Published revisions on a profile, including for the author and subject.
  Future<List<VisibleStatementRevision>> readProfileStatements({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  });

  /// One hit per discoverable revision or private note matching any distinct query term.
  Future<List<StatementSearchHit>> searchStatements({
    required String viewerId,
    required String context,
    required String query,
  });

  /// The author retains access to their submissions even after a block.
  Future<List<VisibleStatementRevision>> readOwnedStatements({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  });

  /// A publisher manages their own descriptions without a self check.
  Future<List<VisibleStatementRevision>> readSelfDescriptions({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  });

  /// Only the subject can review a currently visible author.
  Future<List<VisibleStatementRevision>> readStatementsForReview({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  });

  /// Peers sharing an active request (open / reviewOpen / needsMoreHelp /
  /// enoughHelp) with [viewerId], minus blocks (`person_bond_peers`).
  Future<Set<String>> bondPeerIds({required String viewerId});

  /// Peers in [peerIds] that are mutually visible (trust) OR bonded to
  /// [viewerId]. Used for forwarding only; the bond never feeds discovery (D4).
  Future<Set<String>> personVisiblePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
    required String context,
  });

  /// Active requests shared by [viewerId] and [peerId] (at most 20).
  Future<List<SharedContext>> sharedContexts({
    required String viewerId,
    required String peerId,
  });

  Future<Map<String, List<SharedContext>>> sharedContextsBatch({
    required String viewerId,
    required List<String> peerIds,
  });

  /// Only the viewer's own block is disclosable, never the reverse.
  Future<bool> blockedByViewer({
    required String viewerId,
    required String peerId,
  });

  /// Bounded, visible reciprocal connections common to both people.
  Future<List<String>> mutualConnectionIds({
    required String viewerId,
    required String peerId,
  });
}
