/// The model whose vectors this release writes and reads. A new model or
/// background needs a new version, which rebuilds the index next to the old
/// one. Pinned to docs/plans/statement-search/model by a test.
const kEncoderVersion = 'gemma-mini20-int8a4-v1';
const kBackgroundVersion = 'nl-en-ru-v1';

/// The length of every vector of that model, as the index stores them.
const kEncoderDimension = 768;

/// Queries on other subjects. A statement's mean similarity to them says how
/// near it is to any query at all.
const kBackgroundQueries = [
  'Wie kan me leren een appelboom te snoeien?',
  'Hoe maak ik een plattegrond voor een buurtfeest?',
  'Can someone help me tune a violin?',
  'Who can show me how to mend a wool sweater?',
  'Кто поможет выбрать телескоп для наблюдения за звёздами?',
  'Как научиться печь хлеб на закваске?',
];
