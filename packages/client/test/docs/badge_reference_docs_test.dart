@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _doc(String name) => File('../../docs/$name.md').readAsStringSync();

String _section(String document, String title) {
  final heading = RegExp('^## ${RegExp.escape(title)}\$', multiLine: true);
  final start = heading.firstMatch(document);
  expect(start, isNotNull, reason: 'Missing section: $title');
  return document.substring(start!.end).split(RegExp(r'\n## ')).first;
}

List<String> _tableRow(String line) => line
    .trim()
    .replaceAll(RegExp(r'^\||\|$'), '')
    .split('|')
    .map((cell) => cell.replaceAll(RegExp('[`*]'), '').trim().toLowerCase())
    .toList();

String _prose(String text) => text
    .toLowerCase()
    .replaceAll(RegExp('[`*]'), '')
    .replaceAll(RegExp(r'\s+'), ' ');

List<String> _missingRules(String text, Map<String, String> rules) {
  final prose = _prose(text);
  return [
    for (final entry in rules.entries)
      if (!RegExp(entry.value).hasMatch(prose)) entry.key,
  ];
}

void _expectRules(String text, Map<String, String> rules) =>
    expect(_missingRules(text, rules), isEmpty, reason: 'Badge rules');

// Accept the plan's formula and the equivalent prose in either order.
final _directionFormula = [
  r'viewer trusts subject\s+or\s+viewer\s*(?:→|->)\s*subject\s+(?:mr|meritrank)\s*>\s*0\s*\)?\s*and\s*\(?\s*subject trusts viewer\s+or\s+subject\s*(?:→|->)\s*viewer\s+(?:mr|meritrank)\s*>\s*0',
  r'(?:trust|trusts?).{0,26}\bor\b.{0,26}(?:positive (?:mr|meritrank)|(?:mr|meritrank)\s*>\s*0).{0,40}(?:in (?:each|both) direction|(?:each|both) direction)',
  r'(?:each direction|both directions).{0,60}trust.{0,22}\bor\b.{0,22}(?:positive (?:mr|meritrank)|(?:mr|meritrank)\s*>\s*0)',
].join('|');

final _reachRules = {
  'Trust or positive MeritRank independently in both directions':
      _directionFormula,
  'The bond joins members of the same open-family or reviewOpen Request':
      r'\b(?:bond|co-participant).{0,220}(?:members?|participants?).{0,180}(?:same|shared).{0,80}(?:open-family.{0,40}reviewopen|reviewopen.{0,40}open-family).{0,40}request',
  'Blocks override reach, including the bond':
      r'\bblocks? (?:override|trump|take precedence over) (?:all|everything|both)',
};

const _discoveryBondRule =
    '(?:bond.{0,36}(?:never|does not|cannot|can.t).{0,40}discover|discover.{0,110}(?:never|not).{0,40}bond)';

void main() {
  test('the relationship legend explains reach and rating-only marks', () {
    final legend = _section(
      _doc('relationship-states'),
      'Icons & graph legend',
    );
    _expectRules(legend, {
      ..._reachRules,
      'The obsolete eye row and its one-way explanation are removed':
          r'^(?!.*(?:open\s*/\s*closed eye|the closed eye merges))',
      'The bond ends with the Request window or membership':
          '(?:until|ends? (?:when|if)).{0,120}(?:window|status|request).{0,100}or.{0,60}membership|(?:until|ends? (?:when|if)).{0,60}membership.{0,70}or.{0,60}(?:window|status|request)',
      'Post membership creates no bond':
          'post membership.{0,32}(?:not|no|never).{0,35}bond|bond.{0,60}(?:excludes|never|does not include).{0,30}post',
      'Only trust visibility grants discovery':
          'trust visibility only|only (?:via |through |from )?trust visibility',
      'The bond does not grant discovery': _discoveryBondRule,
      'Short reach text appears in forward picker and People rows':
          '(?:short|compact).{0,30}(?:text|form|label).{0,100}(?:forward[- ]picker.{0,66}people|people.{0,66}forward[- ]picker)',
      'Long reach text and link icons appear on the profile and graph/Field person panel':
          '(?:long|full).{0,35}(?:text|form|label).{0,220}(?:profile.{0,130}(?:graph|field).{0,80}panel|(?:graph|field).{0,80}panel.{0,130}profile)',
      'Long reach text uses link and link_off icons':
          r'\blink\b.{0,28}\blink_off\b|\blink_off\b.{0,28}\blink\b',
      'Eye and rating arcs are reserved for Rating':
          'eye.{0,70}arcs.{0,60}(?:only|exclusive).{0,50}rating|only.{0,40}rating.{0,90}eye.{0,60}arcs|rating screen.{0,70}only.{0,70}eye.{0,70}arcs',
      'Reach and trust glyphs are absent from ordinary surfaces':
          '(?:no|without).{0,30}(?:reach|trust).{0,40}(?:glyph|mark|badge).{0,260}chat.{0,80}(?:request people|people tab).{0,90}facepile.{0,80}my work.{0,85}updates.{0,80}graph nodes.{0,70}legend',
      'The Field keeps its trust disc and contactOnly means you trust them':
          'field.{0,55}trust disc.{0,100}contactonly.{0,100}(?:you trust them|youtrust)',
    });
  });

  test('the visibility matrix explains picker reach and discovery reads', () {
    final matrix = _doc('beacon-visibility-matrix');
    final terminology = _section(matrix, 'Terminology');
    final forwarding = _section(matrix, 'Forwarding: two separate gates');
    final content = _section(matrix, 'Content-read predicate');

    final pickerRules = {
      ..._reachRules,
      'The obsolete MeritRank-only picker gate is removed':
          r'^(?!.*(?:mr bidirectional visibility|i\.e\. meritrank both ways))',
    };
    const discoveryRules = {
      'Discovery requires a discoverable, published open-family Request and mutual author visibility':
          'discoverable.{0,180}(?:open-family.{0,120}published|published.{0,120}open-family).{0,150}mutually visible.{0,55}author',
      'Discovery uses symmetric, global visibility':
          'symmetric.{0,65}global|global.{0,65}symmetric',
      'The bond does not grant discovery': _discoveryBondRule,
      'MeritRank alone does not grant reads':
          'meritrank.{0,38}(?:alone|by itself).{0,35}(?:never|not|cannot|insufficient).{0,35}(?:read|visibility gate)|meritrank.{0,22}(?:never|not).{0,42}(?:read gate|visibility gate).{0,25}(?:alone|by itself)',
    };
    expect(
      [
        ..._missingRules('$terminology $forwarding', pickerRules),
        ..._missingRules(content, discoveryRules),
      ],
      isEmpty,
      reason: 'Picker and content-read rules',
    );
  });

  test('avatars, Field nodes and graph nodes have documented badge slots', () {
    final design = _doc('tentura-design-system');
    final lines = design.split('\n');
    final start = lines.indexWhere((line) {
      if (!line.trimLeft().startsWith('|')) return false;
      final row = _tableRow(line);
      return row.length == 4 &&
          row[0] == 'slot' &&
          row[1].startsWith('avatars') &&
          row[2].startsWith('field nodes') &&
          row[3].startsWith('graph nodes');
    });
    expect(start, isNonNegative, reason: 'The badge slot map is missing');

    final columns = _tableRow(lines[start]).skip(1).toList();
    final slots = <String, List<String>>{};
    for (final line in lines.skip(start + 2)) {
      if (!line.trimLeft().startsWith('|')) break;
      final row = _tableRow(line);
      expect(row, hasLength(4), reason: 'Malformed slot row: $line');
      final slot = row.first.split(' (').first;
      expect(slots, isNot(contains(slot)), reason: 'Duplicate slot: $slot');
      slots[slot] = row.skip(1).toList();
    }
    const occupants = {
      'top-start': ['', 'object state.*trust disc', ''],
      'top-end': ['author star', 'unread', 'forwarded on'],
      'bottom-end': ['presence dot', 'forward.tree outcome', ''],
      'bottom-start': [
        '',
        r'\+n',
        r'\+n.*(?:anonymous.forwarder.*(?:wins|beats|priority|precedence|first)|(?:prefer|prioriti[sz]e).*anonymous.forwarder)',
      ],
      'bottom-centre': ['', '', 'recipient.*label'],
    };
    for (final entry in occupants.entries) {
      final cells = slots[entry.key];
      expect(cells, isNotNull, reason: 'Missing slot: ${entry.key}');
      for (var column = 0; column < entry.value.length; column++) {
        final pattern = entry.value[column];
        expect(
          cells![column],
          matches(pattern.isEmpty ? r'^(?:[-–—]|n/a)?$' : pattern),
          reason: '${entry.key} in the ${columns[column]} column',
        );
      }
    }
    _expectRules(lines.skip(start).join(' '), {
      'Overlays use directional start/end geometry, with no left or right':
          'positioneddirectional.{0,100}start.{0,15}end.{0,100}(?:never|no|avoid).{0,20}left.{0,18}right',
      'A slot holds a single badge': '(?:one|single) badge per slot',
      'An object state takes precedence over the trust disc':
          'object state.{0,55}(?:beats|wins|overrides|takes precedence).{0,65}trust disc|object state.{0,140}(?:else|otherwise).{0,20}trust disc',
    });
  });

  test('avatar guidance reserves debug decoration for the rating screen', () {
    final principles = _section(_doc('tentura-design-system'), 'Principles');
    final avatarEntry = RegExp(
      r'^\d+\.\s+\*\*Avatars\*\*[^\n]*(?:\n[ \t]+[^\n]*)*',
      multiLine: true,
    ).firstMatch(principles);
    expect(avatarEntry, isNotNull, reason: 'Missing TenturaAvatar API prose');
    final avatarApi = avatarEntry![0]!;
    expect(avatarApi, contains('`TenturaAvatar`'));
    expect(
      RegExp(
        r'`([a-zA-Z_]\w*)`',
      ).allMatches(avatarApi).map((match) => match[1]),
      containsAll(['showAuthorStar', 'isSelf', 'isOnline', 'meritDebugChrome']),
      reason: 'The TenturaAvatar API prose lists the supported flags',
    );

    const badge = 'Badge';
    final oldFlags = RegExp(
      '\\b(?:withRating|withContact$badge|overlay$badge)\\b',
    );
    expect(
      oldFlags.allMatches(avatarApi).map((match) => match[0]).toSet(),
      isEmpty,
      reason: 'Avatar guidance names retired flags',
    );
    final debugChrome = avatarApi
        .split(RegExp(r'\n\s*\n'))
        .where((paragraph) => paragraph.contains('meritDebugChrome'))
        .join(' ')
        .toLowerCase();
    for (final concept in ['rating screen', 'arcs', 'eye', 'mutual']) {
      expect(debugChrome, contains(concept));
    }
  });
}
