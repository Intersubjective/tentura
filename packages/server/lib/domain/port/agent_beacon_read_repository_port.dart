enum AgentBeaconRelation {
  author,
  helper,
  forwarded,
}

typedef AgentBeaconListItem = ({
  String id,
  String title,
  String? authorId,
  String? authorName,
  AgentBeaconRelation relation,
});

typedef AgentBeaconSummary = ({
  String id,
  String title,
  String description,
  String? authorId,
  String? authorName,
});

abstract interface class AgentBeaconReadRepositoryPort {
  Future<List<AgentBeaconListItem>> listRequests({
    required String viewerId,
    required String? after,
    required int limit,
  });

  Future<AgentBeaconSummary?> readRequest({
    required String beaconId,
    required String viewerId,
  });
}
