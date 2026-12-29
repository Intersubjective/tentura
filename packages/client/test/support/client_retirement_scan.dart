import 'dart:convert';
import 'dart:io';

const retiredOperations = {
  'CapabilityPrivateLabelSet',
  'CapabilitySetViewerVisible',
  'CapabilityTagEvidence',
  'MyPrivateLabelsForUser',
  'MyRoutingTags',
  'PersonCapabilityCues',
  'PersonTopCapabilitiesBatch',
  'SubjectiveTags',
  'TagExplanation',
  'SeedRoutingAttestation',
  'RevokeAcknowledgement',
  'ForwardContext',
  'ForwardReasonsByBeacon',
  'SetRoutingMute',
  'ClosureSaveAcknowledgements',
  'PhantomCapabilityLabels',
  'PhantomCapabilityLabelsSet',
};

final retiredMessage = RegExp(
  '^@?(?:capabilityTag.*|capabilityGroup.*|capabilityEditorTitle|'
  r'phantomCapabilityTags.*|helpTagVisibility(?:Link|Person|Beacon|Fallback))$',
);

final _operation = RegExp(
  '\\b(?:${retiredOperations.join('|')})\\b',
  caseSensitive: false,
);
final _fields = RegExp(
  r'\b(?:recipientBandProvenance|recipientReasons|(?:reasons|capabilities)(?=\s*:)|'
  r'needs|primary_?need_?slug|help_?types?|(?:forward_?)?reason_?slugs?|'
  r'(?:invite_?(?:seed_?)?prompt_?)?slugs?|tag_?slug|prioritize_?slugs)\b',
  caseSensitive: false,
);

/// The same boundary applies to operation files and actual HTTP documents.
Iterable<String> retiredSelections(String source) {
  final code = source.replaceAll(RegExp(r'#[^\n]*|"(?:[^"\\]|\\.)*"'), ' ');
  return [
    for (final pattern in [_operation, _fields])
      for (final match in pattern.allMatches(code)) match[0]!,
  ];
}

final _symbols = RegExp(
  r'\b_?(?:CapabilityRepository(?:Port)?|PersonCapabilityCues|CapabilityWithSource|'
  r'TagEvidence\w*|TagProjection|ProjectionTier|ForwardBandRow|TagBeaconRef|TagCount|'
  r'Capability(?:Tag\w*|Group\w*|Swatch|Chip\w*|Picker\w*|Requirement\w*|'
  r'SelectionCountBadge|ReservedCountSlot|Evidence\w*)|ForwardCapabilityChips|'
  r'EditCapabilitiesDialog\w*|BeaconRequirementsBar|TenturaCapability(?:Glyph|Colors)|capabilityColors|'
  'helpTagVisibilityNotice|help_tag_visibility_notice|capability_repository_port|'
  'primaryNeedSlug|primary_need_slug|helpType[s]?|help_type|reasonSlugs?|'
  r'forwardReasonSlugs?|invitePromptSlugs?)\b|\.needs\b|\bneeds\s*:',
);
final _generated = RegExp(
  r'/_g/|/ui/l10n/l10n(?:_\w+)?\.dart$|\.(?:g|gr|config|schema|freezed|gql|steps)\.dart$',
);
final _comments = RegExp(r'//[^\n]*|/\*[\s\S]*?\*/');
final capabilityStorage = RegExp(
  'capabilit(?:y|ies)|routing[_.:-]?tags?|private[_.:-]?labels?|'
  'subjective[_.:-]?tags?|tag[_.:-]?(?:projection|evidence)',
  caseSensitive: false,
);
final _storageUse = RegExp(
  r'''["']([\w.:-]*(?:capability|capabilities|routing[_.:-]?tags?|private[_.:-]?labels?|subjective[_.:-]?tags?|tag[_.:-]?(?:projection|evidence))[\w.:-]*)["']'''
  r'|(?:CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?|class\s+)(\w+)\s*(?:\(|extends\s+Table\b)',
  caseSensitive: false,
);

/// Return relative paths, including for a checkout outside the working tree.
Map<String, Set<String>> retirementViolations(Directory client) {
  final hits = <String, Set<String>>{};
  for (final root in ['lib', 'l10n']) {
    for (final file in Directory(
      '${client.path}/$root',
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      final path = file.path.substring(client.path.length + 1);
      void report(String token) => (hits[path] ??= {}).add(token);
      if (path.endsWith('.graphql') && path != 'lib/data/gql/schema.graphql') {
        retiredSelections(file.readAsStringSync()).forEach(report);
      } else if (path.endsWith('.arb')) {
        final catalog =
            jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        catalog.keys.where(retiredMessage.hasMatch).forEach(report);
      } else if (path.endsWith('.dart') &&
          (!_generated.hasMatch(path) ||
              path.endsWith('/di_current.config.dart'))) {
        if (path.endsWith('/help_tag_visibility_notice.dart')) {
          report('retired notice');
        }
        final source = file.readAsStringSync().replaceAll(_comments, ' ');
        for (final pattern in [_symbols, _operation]) {
          for (final match in pattern.allMatches(source)) {
            report(match[0]!);
          }
        }
        // A one-way cleanup may delete a stale preference, not read or write it.
        // The shared realtime protocol still decodes server event kinds.
        // A switch pattern mapping to an enum is not a storage key.
        final retained = source
            .replaceAll(RegExp(r'\.remove\s*\([^)]*\)'), '')
            .replaceAll(
              RegExp(
                r"^\s*'\w+'(?:\s*\|\|\s*'\w+')*\s*=> RealtimeEntityKind\.",
                multiLine: true,
              ),
              '',
            );
        for (final match in _storageUse.allMatches(retained)) {
          final name = match[1] ?? match[2]!;
          if (capabilityStorage.hasMatch(name) &&
              !{
                'RoomCapabilities',
                'BeaconHierarchyCapabilities',
              }.contains(name)) {
            report(name);
          }
        }
      }
    }
  }
  return hits;
}
