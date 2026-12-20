abstract interface class EmailDiscoverabilityRepositoryPort {
  Future<bool> fetchEnabled();

  Future<bool> setEnabled({required bool enabled});

  Future<bool> isExplainerDismissed();

  Future<void> dismissExplainer();
}
