@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_pattern.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/widget/adaptive_context_overlay.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/shared_phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/edge_stroke_recording.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Alex');
const _peerId = 'Upeer00000001';
const _peerName = 'Chris';
const _firstId = 'PH0123456789ab';
const _firstName = 'Anna';
const _secondId = 'PH0123456789cd';
const _secondName = 'Robin';
const _missingId = 'PH0123456789ef';
const _tieId = 'PT0123456789ab';
const _en = Locale('en');
const _ru = Locale('ru');
const _kindChoices = [
  ('Know each other', 'know_each_other'),
  ('Anna vouches for Chris', 'from_vouches_to'),
  ('Chris vouches for Anna', 'to_vouches_from'),
];

void main() {
  group('Field inspection: suggest a tie from More', () {
    for (final (size, locale) in const [
      (kPhoneSurface, _en),
      (kPhoneSurface, _ru),
      (Size(1280, 800), _en),
    ]) {
      testWidgets(
        '$size $locale offers sorted placeholders and saves from the viewer',
        (tester) async {
          final phone = size == kPhoneSurface;
          if (phone) await usePhoneSurface(tester);
          final wire = _FieldWire(reversePlaceholders: true);
          final l10n = lookupL10n(locale);
          await _withField(
            tester,
            wire,
            (cubit) async {
              expect(find.byType(AdaptiveContextOverlay), findsNothing);
              await _tap(
                tester,
                find.byKey(const Key('constellation.app_bar.more')),
                reason: 'More must be available outside Arrange mode',
              );
              await _tap(
                tester,
                find.text(l10n.suggestedTieAction),
                reason:
                    'Suggest a tie must be reachable without opening an Ego card',
              );
              final surface = find.byType(phone ? BottomSheet : Dialog);
              Finder inside(String text) =>
                  find.descendant(of: surface, matching: find.text(text));
              expect(surface, findsOneWidget);
              expect(inside(l10n.suggestedTieSheetTitle), findsOneWidget);
              final viewer = inside(cubit.viewer.shownName);
              expect(viewer, findsOneWidget);
              expect(
                tester.getTopLeft(viewer).dy,
                lessThan(
                  tester.getTopLeft(inside(l10n.suggestedTieChoosePerson)).dy,
                ),
              );
              final targets = find.descendant(
                of: surface,
                matching: find.byType(ListTile),
              );
              expect(targets, findsNWidgets(2));
              for (final (index, name) in [_firstName, _secondName].indexed) {
                expect(
                  find.descendant(
                    of: targets.at(index),
                    matching: find.text(name),
                  ),
                  findsOneWidget,
                  reason: 'Only placeholders, in name order, are offered',
                );
              }
              expect(inside(_peerName), findsNothing);
              expect(wire.creates, isEmpty);
              await _tap(tester, inside(_firstName));
              await _tap(
                tester,
                inside(
                  l10n.suggestedTieFromVouchesTo(
                    cubit.viewer.shownName,
                    _firstName,
                  ),
                ),
              );
              await _tap(tester, inside(l10n.buttonSave));
              expect(wire.creates, [
                {
                  'fromId': _viewer.id,
                  'toId': _firstId,
                  'kind': 'from_vouches_to',
                },
              ]);
              expect(surface, findsNothing);
              expect(
                find.text(l10n.suggestedTieSaved(_firstName)).hitTestable(),
                findsOneWidget,
              );
              _expectDottedEdge(tester, cubit, _viewer.id, _firstId);
            },
            locale: locale,
            appBarSize: size,
          );
        },
      );
    }
  });

  group('Suggested ties on the Field map', () {
    test('the Field repository preserves tie IDs, endpoint direction and kinds '
        'from GraphQL', () async {
      final wire = _FieldWire(
        initialTies: [
          _tie(_viewer.id, _firstId, 'know_each_other'),
          _tie(_secondId, _firstId, 'from_vouches_to', id: 'PT0123456789cd'),
        ],
      );
      final paths = <String>[];
      await withRemoteWire(
        const {},
        wire.sent,
        (remote) async {
          final field = await ConstellationRepository(remote).fetch();
          expect(paths.single, endsWith('/api/v2/graphql'));
          expect(
            field.phantoms.map((entry) => entry.id),
            containsAll([_firstId, _secondId]),
          );
          expect(
            field.ties,
            unorderedEquals([
              (
                id: _tieId,
                fromId: _viewer.id,
                toId: _firstId,
                kind: PhantomTieKind.knowEachOther,
              ),
              (
                id: 'PT0123456789cd',
                fromId: _secondId,
                toId: _firstId,
                kind: PhantomTieKind.fromVouchesTo,
              ),
            ]),
            reason:
                'The repository delivers the proposed ties from the HTTP response',
          );
          expect(
            wire.firstRequestedTieFields,
            containsAll(['id', 'fromId', 'toId', 'kind']),
          );
        },
        responseFor: wire.reply,
        selectResponse: wire.inspectRequest,
        requestPaths: paths,
      );
    });

    for (final includeMissingEnd in [false, true]) {
      testWidgets(
        includeMissingEnd
            ? 'a tie with an absent node is skipped while the other edges draw'
            : 'a suggested tie draws dotted while a trust edge keeps its stroke',
        (tester) async {
          final initialTies = [
            _tie(_firstId, _secondId, 'know_each_other'),
            if (includeMissingEnd)
              _tie(
                _firstId,
                _missingId,
                'from_vouches_to',
                id: 'PT0123456789cd',
              ),
          ];
          final wire = _FieldWire(initialTies: initialTies);
          await _withField(tester, wire, (cubit) async {
            // The map reveals the direct trust path when its peer is selected.
            await _tap(tester, _node(_peerId));
            final trust = _edgesBetween(cubit, _viewer.id, _peerId);
            expect(
              trust,
              hasLength(1),
              reason: 'The Field draws its trust edge',
            );
            expect(
              wire.creates,
              isEmpty,
              reason: 'These ties come from the initial Field read',
            );
            expect(trust.single.pattern, isNot(GraphEdgePattern.dotted));
            expect(
              _paintEdge(tester, cubit, trust.single).lineDraws,
              greaterThan(0),
            );

            expect(_node(_missingId), findsNothing);
            expect(
              cubit.graphController.edges.where(
                (edge) =>
                    {edge.source.id, edge.destination.id}.contains(_missingId),
              ),
              isEmpty,
            );
            _expectDottedEdge(tester, cubit, _firstId, _secondId);
            expect(
              cubit.graphController.edges
                  .where((edge) => edge.pattern == GraphEdgePattern.dotted)
                  .map((edge) => [edge.source.id, edge.destination.id]),
              [
                unorderedEquals([_firstId, _secondId]),
              ],
              reason: 'Only the tie with both endpoints on the Field draws',
            );
            expect(tester.takeException(), isNull);
          });
        },
      );
    }
  });

  group('Suggesting a tie from a Field node', () {
    testWidgets(
      'a suggestion from an accountless node can target other visible people',
      (tester) async {
        await _withField(tester, _FieldWire(), (_) async {
          await _openSheet(tester, _firstId);
          final realTarget = _targetChoice(tester, _peerName);
          final accountlessTarget = _targetChoice(tester, _secondName);
          expect(realTarget, findsOneWidget);
          expect(accountlessTarget, findsOneWidget);
          expect(
            _targetChoice(tester, _firstName),
            findsNothing,
            reason: 'Anna is the source and cannot be picked as a target',
          );
          await _tap(tester, accountlessTarget);
          expect(_inSheet('Anna vouches for Robin'), findsOneWidget);
        });
      },
    );

    testWidgets(
      'Field inspection: Ego opens no card and More offers only accountless targets',
      (tester) async {
        await _withField(tester, _FieldWire(), (_) async {
          expect(find.byType(AdaptiveContextOverlay), findsNothing);
          await _tap(tester, _node(_viewer.id));
          expect(find.byType(AdaptiveContextOverlay), findsNothing);
          expect(_sheet, findsNothing);
          expect(find.text('Suggest a tie'), findsNothing);
          await _tap(
            tester,
            find.byKey(const Key('constellation.app_bar.more')),
          );
          await _tap(tester, find.text('Suggest a tie'));
          expect(_sheet, findsOneWidget);
          expect(
            _inSheet(lookupL10n(_en).suggestedTieSheetTitle),
            findsOneWidget,
          );
          final target = _targetChoice(tester, _firstName);
          expect(target, findsOneWidget);
          expect(_targetChoice(tester, _secondName), findsOneWidget);
          expect(_targetChoice(tester, _peerName), findsNothing);
          expect(_targetChoice(tester, _viewer.displayName), findsNothing);
          await _tap(tester, target);
          expect(
            _inSheet('Alex vouches for Anna'),
            findsOneWidget,
            reason: 'The viewer is the source',
          );
        }, appBarSize: kPhoneSurface);
      },
    );

    for (final (label, kind) in _kindChoices) {
      testWidgets('saving "$label" sends its kind and draws the new tie', (
        tester,
      ) async {
        final wire = _FieldWire();
        await _withField(tester, wire, (cubit) async {
          await _openSheet(tester, _firstId);
          await _tap(tester, _inSheet(_peerName));
          _expectKindOrder(tester, [
            for (final (label, _) in _kindChoices) label,
          ]);
          expect(
            find.descendant(
              of: _sheet,
              matching: find.textContaining(
                RegExp('Know each other|vouches for'),
              ),
            ),
            findsNWidgets(3),
          );

          expect(_edgesBetween(cubit, _firstId, _peerId), isEmpty);
          expect(
            wire.creates,
            isEmpty,
            reason: 'Choosing a kind does not save',
          );
          await _tap(tester, _inSheet(label));
          await _tap(tester, _inSheet(lookupL10n(_en).buttonSave));

          expect(wire.creates, [
            {'fromId': _firstId, 'toId': _peerId, 'kind': kind},
          ]);
          expect(_sheet, findsNothing);
          _expectDottedEdge(tester, cubit, _firstId, _peerId);
        });
      });
    }

    testWidgets('saving a tie confirms the chosen target by name', (
      tester,
    ) async {
      final wire = _FieldWire(rejectFirstCreate: true);
      await _withField(tester, wire, (cubit) async {
        await _openSheet(tester, _firstId);
        await _tap(tester, _targetChoice(tester, _peerName));
        for (final (label, _) in _kindChoices) {
          final option = find.descendant(
            of: _sheet,
            matching: find.bySemanticsLabel(label),
          );
          await _tap(tester, option);
        }
        final save = _inSheet(lookupL10n(_en).buttonSave);
        await _tap(tester, save);
        expect(_sheet, findsOneWidget);
        expect(_inSheet('Couldn’t save the tie. Try again.'), findsOneWidget);
        expect(_edgesBetween(cubit, _firstId, _peerId), isEmpty);

        final expectedWrite = {
          'fromId': _firstId,
          'toId': _peerId,
          'kind': 'to_vouches_from',
        };
        expect(wire.creates, [expectedWrite]);
        await _tap(tester, save);
        expect(wire.creates, [expectedWrite, expectedWrite]);
        expect(_sheet, findsNothing);
        final confirmation = RegExp(
          r'(?:\bChris\b.*\b(?:saved|added|created|suggested)\b|'
          r'\b(?:saved|added|created|suggested)\b.*\bChris\b)',
          caseSensitive: false,
        );
        expect(find.textContaining(confirmation).hitTestable(), findsOneWidget);
        expect(find.bySemanticsLabel(confirmation), findsOneWidget);
      });
    });

    testWidgets('a rejected tie shows a Russian error and can be saved again', (
      tester,
    ) async {
      final wire = _FieldWire(rejectFirstCreate: true);
      await _withField(tester, wire, (cubit) async {
        await _openSheet(tester, _firstId, locale: _ru);
        await _tap(tester, _inSheet(_peerName));
        final acquainted = _arbCopy(_ru, 'suggestedTieKnowEachOther');
        expect(acquainted, isNotEmpty);
        _expectKindOrder(tester, [
          acquainted!,
          _localizedVouchLabel(
            _ru,
            'suggestedTieFromVouchesTo',
            _firstName,
            _peerName,
          ),
          _localizedVouchLabel(
            _ru,
            'suggestedTieToVouchesFrom',
            _peerName,
            _firstName,
          ),
        ]);
        await _tap(tester, _inSheet(acquainted));
        final save = _inSheet(lookupL10n(_ru).buttonSave);
        await _tap(tester, save);

        final expectedWrite = {
          'fromId': _firstId,
          'toId': _peerId,
          'kind': 'know_each_other',
        };
        expect(wire.creates, [expectedWrite]);
        expect(_sheet, findsOneWidget);
        final error = _arbCopy(_ru, 'suggestedTieCreateError');
        expect(error, isNotEmpty);
        expect(_inSheet(error!), findsOneWidget);
        expect(
          find.text('Suggested tie endpoint is unavailable'),
          findsNothing,
        );
        expect(_edgesBetween(cubit, _firstId, _peerId), isEmpty);

        await _tap(tester, save);
        expect(wire.creates, [expectedWrite, expectedWrite]);
        expect(_sheet, findsNothing);
        _expectDottedEdge(tester, cubit, _firstId, _peerId);
      }, locale: _ru);
    });
  });

  group('Managing suggested ties on the Field', () {
    const otherId = 'PT0123456789cd';
    const map = ConstellationViewMode.map;
    for (final locale in const [_en, _ru]) {
      final l10n = lookupL10n(locale);
      final know = l10n.suggestedTieKnowEachOther;
      final vouch = l10n.suggestedTieFromVouchesTo(_secondName, _firstName);
      final heading = locale == _en ? 'Ties' : 'Связи';
      final known = _tie(_firstId, _peerId, 'know_each_other');
      final incoming = _tie(
        _secondId,
        _firstId,
        'from_vouches_to',
        id: otherId,
      );

      for (final mode in ConstellationViewMode.values) {
        final surface = '$locale ${mode.name}';
        testWidgets(
          '$surface: Ties lists only this person’s ties by name, kind and direction',
          (tester) async {
            await usePhoneSurface(tester);
            final wire = _FieldWire(
              initialTies: [
                known,
                incoming,
                _tie(
                  _secondId,
                  _peerId,
                  'know_each_other',
                  id: 'PT0123456789ef',
                ),
              ],
            );
            await _withField(
              tester,
              wire,
              (_) async {
                final panel = await _openPanel(tester, _firstId, mode);
                final title = _inside(panel, heading);
                expect(
                  title,
                  findsOneWidget,
                  reason: 'The panel has a distinct Ties heading',
                );
                final chris = _tieRow(panel, know, _peerName);
                expect(chris, findsOneWidget);
                expect(_inside(chris, vouch), findsNothing);
                for (final kind in [know, vouch]) {
                  final label = _inside(panel, kind);
                  expect(
                    label,
                    findsOneWidget,
                    reason: 'Only Anna’s own ties appear',
                  );
                  expect(
                    tester.getTopLeft(label).dy,
                    greaterThan(tester.getTopLeft(title).dy),
                  );
                  await tester.ensureVisible(label);
                  await _settle(tester);
                  expect(label.hitTestable(), findsOneWidget);
                }
                expect(
                  _inside(
                    panel,
                    l10n.suggestedTieFromVouchesTo(_firstName, _secondName),
                  ),
                  findsNothing,
                );
              },
              locale: locale,
              viewMode: mode,
            );
          },
        );

        testWidgets(
          '$surface: author deletion removes just that row and edge immediately and on fresh load',
          (tester) async {
            await usePhoneSurface(tester);
            final wire = _FieldWire(initialTies: [known, incoming]);
            for (final reload in [false, true]) {
              await _withField(
                tester,
                wire,
                (cubit) async {
                  final panel = await _openPanel(tester, _firstId, mode);
                  if (!reload) {
                    expect(
                      _edgesBetween(cubit, _firstId, _peerId),
                      hasLength(1),
                    );
                    final row = _tieRow(panel, know, _peerName, delete: l10n);
                    expect(
                      row,
                      findsOneWidget,
                      reason:
                          'The author can delete the Chris tie from its row',
                    );
                    await _tap(tester, _deleteControl(row, l10n));
                    await _confirmIfAsked(tester, l10n);
                  }
                  expect(wire.deletes, [
                    {'id': _tieId},
                  ]);
                  expect(_inside(panel, know), findsNothing);
                  expect(_inside(panel, _peerName), findsNothing);
                  expect(_inside(panel, vouch), findsOneWidget);
                  // A deletion made in List must update the map too, without
                  // depending on a new visit to fetch the changed Field.
                  cubit.setViewMode(map);
                  await _settle(tester);
                  expect(_edgesBetween(cubit, _firstId, _peerId), isEmpty);
                  _expectDottedEdge(tester, cubit, _secondId, _firstId);
                },
                locale: locale,
                viewMode: mode,
              );
            }
          },
        );

        testWidgets(
          '$surface: a contact’s shared tie is visible but read-only',
          (tester) async {
            await usePhoneSurface(tester);
            final wire = _FieldWire(
              sharedRobin: true,
              initialTies: [
                _tie(_peerId, _secondId, 'know_each_other'),
              ],
            );
            await _withField(
              tester,
              wire,
              (cubit) async {
                expect(_edgesBetween(cubit, _peerId, _secondId), hasLength(1));
                final panel = await _openPanel(
                  tester,
                  _secondId,
                  mode,
                  shared: true,
                );
                expect(_inside(panel, heading), findsOneWidget);
                expect(_tieRow(panel, know, _peerName), findsOneWidget);
                expect(_deleteControl(panel, l10n), findsNothing);
                expect(wire.deletes, isEmpty);
              },
              locale: locale,
              viewMode: mode,
            );
          },
        );
      }

      testWidgets(
        '$locale: linking a placeholder preserves the tie with its resolved account in the map and panel',
        (tester) async {
          await usePhoneSurface(tester);
          final wire = _FieldWire(initialTies: [incoming]);
          await _withField(tester, wire, (cubit) async {
            _expectDottedEdge(tester, cubit, _secondId, _firstId);
            final robin = await _openPanel(tester, _secondId, map);
            await _tap(tester, _inside(robin, l10n.personPanelLinkExisting));
            await _tap(tester, find.text(_peerName).hitTestable());
            expect(_node(_secondId), findsNothing);
            _expectDottedEdge(tester, cubit, _peerId, _firstId);
            cubit.setViewMode(ConstellationViewMode.text);
            await _settle(tester);
            final panel = await _openPanel(
              tester,
              _firstId,
              ConstellationViewMode.text,
            );
            expect(
              _inside(
                panel,
                l10n.suggestedTieFromVouchesTo(_peerName, _firstName),
              ),
              findsOneWidget,
            );
            expect(_inside(panel, vouch), findsNothing);
          }, locale: locale);
        },
      );

      testWidgets(
        '$locale: the picker marks already tied people separately from the kind',
        (tester) async {
          await usePhoneSurface(tester);
          await _withField(tester, _FieldWire(initialTies: [known]), (_) async {
            await _openSheet(tester, _firstId, locale: locale);
            final marker = RegExp(
              locale == _en
                  ? 'already (?:tied|connected|linked)|existing tie|already have'
                  : 'уже|есть связь|существующ',
              caseSensitive: false,
            );
            for (final name in [_peerName, _secondName]) {
              final tile = _targetTile(name);
              expect(tile, findsOneWidget);
              final marked = find.descendant(
                of: tile,
                matching: find.textContaining(marker),
              );
              expect(
                marked,
                name == _peerName ? findsOneWidget : findsNothing,
                reason: 'Only Chris is already tied to Anna',
              );
              expect(
                find.descendant(of: tile, matching: find.textContaining(know)),
                name == _peerName ? findsOneWidget : findsNothing,
              );
            }
          }, locale: locale);
        },
      );

      for (final stale in [false, true]) {
        final source = stale
            ? 'duplicate reported by the server'
            : 'duplicate already on the Field';
        testWidgets(
          '$locale: $source keeps the sheet open with a refusal and allows another kind',
          (tester) async {
            await usePhoneSurface(tester);
            final wire = _FieldWire(initialTies: [if (!stale) known]);
            await _withField(tester, wire, (cubit) async {
              await _openSheet(tester, _firstId, locale: locale);
              await _tap(tester, _targetChoice(tester, _peerName));
              // Know each other is the default selection. Simulate another
              // session saving it since the Field loaded, bypassing preflight.
              if (stale) wire._ties.add(known);
              final save = _inSheet(l10n.buttonSave);
              await _tap(tester, save);
              if (stale) {
                expect(wire.creates, [
                  {
                    'fromId': _firstId,
                    'toId': _peerId,
                    'kind': 'know_each_other',
                  },
                ]);
              }
              expect(_sheet, findsOneWidget);
              expect(
                _inSheet(l10n.suggestedTieCreateError),
                findsNothing,
                reason: 'A duplicate is not a retryable failure',
              );
              final refusal = find.descendant(
                of: _sheet,
                matching: find.textContaining(
                  locale == _en
                      ? 'You already have this tie'
                      : RegExp('уже.*связ|связ.*уже', caseSensitive: false),
                ),
              );
              expect(refusal.hitTestable(), findsOneWidget);
              expect(
                find.text(l10n.suggestedTieSaved(_peerName)),
                findsNothing,
              );
              expect(wire._ties, [known]);
              if (!stale) {
                expect(_edgesBetween(cubit, _firstId, _peerId), hasLength(1));
              }
              await _tap(
                tester,
                _inSheet(l10n.suggestedTieFromVouchesTo(_firstName, _peerName)),
              );
              await _tap(tester, save);
              expect(_sheet, findsNothing);
              expect(wire.creates.last, {
                'fromId': _firstId,
                'toId': _peerId,
                'kind': 'from_vouches_to',
              });
              expect(_edgesBetween(cubit, _firstId, _peerId), hasLength(2));
            }, locale: locale);
          },
        );
      }
      testWidgets('$locale: tapping the dotted line selects that tie', (
        tester,
      ) async {
        await usePhoneSurface(tester);

        final wire = _FieldWire(
          initialTies: [incoming, known],
        );
        await _withField(tester, wire, (cubit) async {
          _expectDottedEdge(tester, cubit, _firstId, _peerId);
          final midpoint = Offset.lerp(
            tester.getCenter(_node(_firstId)),
            tester.getCenter(_node(_peerId)),
            0.5,
          )!;
          for (final id in [_viewer.id, _peerId, _firstId, _secondId]) {
            expect(
              tester.getRect(_node(id)).contains(midpoint),
              isFalse,
              reason: 'The middle of the dotted line is clear of node $id',
            );
          }
          expect(
            find.text(l10n.suggestedTieKnowEachOther).hitTestable(),
            findsNothing,
          );

          await tester.tapAt(midpoint);
          await _settle(tester);

          expect(
            find.text(l10n.suggestedTieKnowEachOther).hitTestable(),
            findsOneWidget,
            reason: 'The selected tie shows its kind',
          );
          expect(
            find.text(vouch).hitTestable(),
            findsNothing,
            reason: 'The other dotted line was not selected',
          );
          expect(
            _deleteControl(null, l10n).hitTestable(),
            findsOneWidget,
            reason: 'The selected tie can be deleted by its author',
          );
        }, locale: locale);
      });
    }

    testWidgets(
      'the Field marks opposite ends for opposite vouches and neither for Know each other',
      (tester) async {
        await usePhoneSurface(tester);
        // Same pair and horizontal geometry for all three kinds: differences
        // in avatar radii or the phase of the dots must not count as direction.
        Future<List<double>> directionMarks(String kind) async {
          final wire = _FieldWire(
            initialTies: [_tie(_firstId, _secondId, kind)],
          );
          final marks = <double>[];
          await _withField(tester, wire, (cubit) async {
            _expectDottedEdge(tester, cubit, _firstId, _secondId);
            final edge = _edgesBetween(cubit, _firstId, _secondId).single;
            final graph = tester.widget<GraphView<NodeDetails, EdgeDetails>>(
              find.byType(GraphView<NodeDetails, EdgeDetails>),
            );
            final canvas = RecordingEdgeCanvas();
            Offset position(NodeDetails node) =>
                Offset(node.id == _firstId ? 100 : 300, 100);
            graph.edgePainter.paint(
              canvas,
              edge,
              position(edge.source),
              position(edge.destination),
            );
            // Arrowheads extend above/below the horizontal dotted stroke.
            for (final draw in canvas.pathDraws) {
              if (draw.bounds.height > 0) marks.add(draw.bounds.center.dx);
            }
          });
          return marks;
        }

        final neutral = await directionMarks('know_each_other');
        final forward = await directionMarks('from_vouches_to');
        final reverse = await directionMarks('to_vouches_from');
        expect(neutral, isEmpty);
        expect(
          forward,
          allOf(isNotEmpty, everyElement(greaterThan(200))),
          reason: 'Anna vouches for Robin on the right',
        );
        expect(
          reverse,
          allOf(isNotEmpty, everyElement(lessThan(200))),
          reason: 'Robin vouches for Anna on the left',
        );
      },
    );
  });
}

Future<void> _withField(
  WidgetTester tester,
  _FieldWire wire,
  Future<void> Function(ConstellationCubit cubit) scenario, {
  Locale locale = _en,
  Size? appBarSize,
  ConstellationViewMode? viewMode,
}) => withRemoteWire(
  const {},
  wire.sent,
  (remote) async {
    final store = ConstellationStoreFixture(
      ConstellationRepository(remote),
      accountId: _viewer.id,
    );
    final cubit = store.createCubit(viewer: _viewer);
    final getIt = GetIt.I
      ..pushNewScope(
        init: (scope) => scope
          ..registerSingleton<RemoteApiService>(remote)
          ..registerSingleton<RemoteRequestClient>(remote)
          ..registerSingleton<ConstellationFieldStoreCase>(store.store)
          ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote)),
      );
    addTearDown(getIt.popScope);

    await cubit.load().timeout(const Duration(seconds: 4));
    expect(cubit.state.loadError, isNull);
    expect(
      wire.sent.map((call) => call.operationName),
      contains('ConstellationFieldFetch'),
    );
    if (viewMode != null) cubit.setViewMode(viewMode);
    await pumpConstellationBody(
      tester,
      cubit,
      size: appBarSize ?? kPhoneSurface,
      locale: locale,
      disableAnimations: true,
      wrapBody: (body) => Scaffold(
        body: appBarSize == null
            ? body
            : Column(
                children: [
                  ConstellationAppBarRow(
                    legendExpanded: false,
                    onToggleLegend: () {},
                  ),
                  Expanded(child: body),
                ],
              ),
      ),
    );
    try {
      await _settle(tester);
      if (viewMode != ConstellationViewMode.text) {
        for (final id in [_viewer.id, _peerId, _firstId, _secondId]) {
          expect(_node(id), findsOneWidget, reason: 'The Field shows $id');
        }
      }
      await scenario(cubit);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  },
  responseFor: wire.reply,
  errorFor: wire.reject,
  selectResponse: wire.inspectRequest,
);

Finder _node(String id) => find.byKey(
  TestIds.key(TestIds.graphNode(id.startsWith('PH') ? 'fh:$id' : id)),
);

Finder get _sheet => find.byType(BottomSheet);

Finder _inSheet(String copy) =>
    find.descendant(of: _sheet, matching: find.text(copy));

Finder _targetChoice(WidgetTester tester, String name) {
  final labels = _inSheet(name);
  final choices = {
    for (final (index, element) in labels.evaluate().indexed)
      if (tester
          .getSemantics(labels.at(index))
          .getSemanticsData()
          .hasAction(SemanticsAction.tap))
        element,
  };
  return find.byElementPredicate(
    choices.contains,
    description: 'selectable target "$name" in the create sheet',
  );
}

void _expectKindOrder(WidgetTester tester, List<String> labels) {
  expect(labels.toSet(), hasLength(3));
  final positions = <Offset>[];
  for (final label in labels) {
    final choice = _inSheet(label);
    expect(choice, findsOneWidget, reason: 'The sheet offers "$label"');
    positions.add(tester.getTopLeft(choice));
  }
  final readingOrder = [...positions]
    ..sort(
      (a, b) => a.dy == b.dy ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy),
    );
  expect(
    positions,
    readingOrder,
    reason: 'The choices read in this order: $labels',
  );
}

String? _arbCopy(Locale locale, String key) {
  final arb =
      jsonDecode(
            File('l10n/app_${locale.languageCode}.arb').readAsStringSync(),
          )
          as Map<String, dynamic>;
  return arb[key] as String?;
}

String _localizedVouchLabel(
  Locale locale,
  String key,
  String voucher,
  String vouchedFor,
) {
  final english = _arbCopy(_en, key);
  final translated = _arbCopy(locale, key);
  expect(english, isNotEmpty);
  expect(translated, isNotEmpty);
  // Identify each placeholder's role from the English copy. A translation
  // can order the same roles differently and still express the same direction.
  final roles = RegExp(
    r'^(\{\w+\}) vouches for (\{\w+\})$',
  ).firstMatch(english!);
  expect(roles, isNotNull, reason: '$key names both ends of the tie');
  return translated!
      .replaceAll(roles!.group(1)!, voucher)
      .replaceAll(roles.group(2)!, vouchedFor);
}

Future<void> _openSheet(
  WidgetTester tester,
  String from, {
  Locale locale = _en,
}) async {
  await _tap(tester, _node(from));
  final control = find.text(
    locale == _en
        ? 'Suggest a tie'
        : _arbCopy(locale, 'suggestedTieAction') ?? 'Предложить связь',
  );
  final panel = find.byType(PhantomContextPanel);
  expect(
    panel,
    findsOneWidget,
    reason: 'The selected node opens its context panel',
  );
  final action = find.descendant(of: panel, matching: control);
  await _tap(tester, action, reason: 'The selected node offers Suggest a tie');
  expect(_sheet, findsOneWidget);
  final title = _arbCopy(locale, 'suggestedTieSheetTitle');
  expect(title, isNotEmpty);
  expect(_inSheet(title!), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, Finder finder, {String? reason}) async {
  expect(finder, findsOneWidget, reason: reason);
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
  expect(tester.takeException(), isNull);
}

Iterable<EdgeDetails> _edgesBetween(
  ConstellationCubit cubit,
  String a,
  String b,
) => cubit.graphController.edges.where((edge) {
  final ends = {edge.source.id, edge.destination.id};
  return ends.contains(a) && ends.contains(b);
});

void _expectDottedEdge(
  WidgetTester tester,
  ConstellationCubit cubit,
  String from,
  String to,
) {
  final edges = _edgesBetween(cubit, from, to);
  expect(edges, hasLength(1), reason: 'The Field draws the suggested tie');
  expect(edges.single.pattern, GraphEdgePattern.dotted);
  final stroke = _paintEdge(tester, cubit, edges.single);
  expect(
    stroke.lineDraws,
    0,
    reason: 'The stroke does not join the whole pair',
  );
  expect(
    stroke.pathDraws.any((path) => path.contours > 1) || stroke.drawOps > 2,
    isTrue,
    reason: 'The mounted Field painter leaves gaps between the dots',
  );
}

RecordingEdgeCanvas _paintEdge(
  WidgetTester tester,
  ConstellationCubit cubit,
  EdgeDetails edge,
) {
  final graph = tester.widget<GraphView<NodeDetails, EdgeDetails>>(
    find.byType(GraphView<NodeDetails, EdgeDetails>),
  );
  final snapshot = cubit.graphController.renderSnapshot;
  Offset position(NodeDetails node) {
    final point = snapshot.resolvePosition(node.graphNodeId);
    expect(point, isNotNull, reason: 'The edge endpoint is on the map');
    return Offset(point!.x, point.y);
  }

  final canvas = RecordingEdgeCanvas();
  graph.edgePainter.paint(
    canvas,
    edge,
    position(edge.source),
    position(edge.destination),
  );
  return canvas;
}

Finder _targetTile(String name) => find.ancestor(
  of: _inSheet(name),
  matching: find.byType(ListTile),
);

Finder _inside(Finder panel, String text) =>
    find.descendant(of: panel, matching: find.text(text));

Future<Finder> _openPanel(
  WidgetTester tester,
  String id,
  ConstellationViewMode mode, {
  bool shared = false,
}) async {
  await _tap(
    tester,
    mode == ConstellationViewMode.text
        ? find.byKey(Key('constellation.text.phantom.$id'))
        : _node(id),
  );
  final panel = find.byType(
    shared ? SharedPhantomContextPanel : PhantomContextPanel,
  );
  expect(panel, findsOneWidget, reason: 'The person panel opens');
  return panel;
}

/// Find the smallest group with the name, kind and (for author actions)
/// delete control. Never borrow another tie’s control or Remove person.
Finder _tieRow(Finder panel, String kind, String name, {L10n? delete}) {
  Element? row;
  final root = panel.evaluate().single;
  _inside(panel, kind).evaluate().singleOrNull?.visitAncestorElements((
    element,
  ) {
    if (identical(element, root)) return false;
    final scope = find.byElementPredicate((e) => identical(e, element));
    if (_inside(scope, name).evaluate().isEmpty) return true;
    if (delete != null) {
      if (_inside(scope, delete.personPanelRemove).evaluate().isNotEmpty) {
        return false;
      }
      if (_deleteControl(scope, delete).evaluate().isEmpty) return true;
    }
    row = element;
    return false;
  });
  return find.byElementPredicate(
    (e) => identical(e, row),
    description: 'tie row "$kind" with $name',
  );
}

Finder _deleteControl(Finder? scope, L10n l10n) {
  final labels = RegExp(
    '${RegExp.escape(l10n.buttonDelete)}|${RegExp.escape(l10n.buttonRemove)}',
    caseSensitive: false,
  );
  Finder within(Finder finder) =>
      scope == null ? finder : find.descendant(of: scope, matching: finder);
  final candidates = [
    within(find.byTooltip(labels)),
    within(find.bySemanticsLabel(labels)),
    within(find.textContaining(labels)),
    within(find.byIcon(Icons.delete_outline)),
    within(find.byIcon(Icons.delete)),
  ];
  return candidates.firstWhere(
    (finder) => finder.evaluate().isNotEmpty,
    orElse: () => candidates.first,
  );
}

Future<void> _confirmIfAsked(WidgetTester tester, L10n l10n) async {
  final dialog = find.byType(Dialog);
  if (dialog.evaluate().isEmpty) return;
  final confirm = find.descendant(
    of: dialog,
    matching: find.textContaining(
      RegExp(
        '${RegExp.escape(l10n.buttonDelete)}|'
        '${RegExp.escape(l10n.buttonRemove)}',
      ),
    ),
  );
  await _tap(tester, confirm.last);
}

Map<String, Object?> _tie(
  String from,
  String to,
  String kind, {
  String id = _tieId,
}) => {'id': id, 'fromId': from, 'toId': to, 'kind': kind};

final class _FieldWire {
  _FieldWire({
    List<Map<String, Object?>> initialTies = const [],
    this.rejectFirstCreate = false,
    this.reversePlaceholders = false,
    this.sharedRobin = false,
  }) : _ties = [...initialTies];

  final bool rejectFirstCreate;
  final bool reversePlaceholders;
  final bool sharedRobin;
  bool linkedRobin = false;
  final sent = <WireSent>[];
  final List<Map<String, Object?>> _ties;
  Set<String>? firstRequestedTieFields;
  final _now = DateTime.utc(2026, 11, 24, 12);

  bool _isCreate(WireSent request) =>
      request.operationName.toLowerCase() == 'phantomtiecreate';

  bool _isDelete(WireSent request) =>
      request.operationName.toLowerCase() == 'phantomtiedelete';

  List<Map<String, Object?>> get deletes => [
    for (final request in sent)
      if (_isDelete(request)) request.variables,
  ];

  List<Map<String, Object?>> get creates => [
    for (final request in sent)
      if (_isCreate(request)) request.variables,
  ];

  Map<String, dynamic>? reject(WireSent request) {
    if (!_isCreate(request)) return null;
    if (rejectFirstCreate && creates.length == 1) {
      return {
        'message': 'Suggested tie endpoint is unavailable',
        'extensions': {'code': '1001'},
      };
    }
    final vars = request.variables;
    if (_ties.any(
      (tie) =>
          tie['fromId'] == vars['fromId'] &&
          tie['toId'] == vars['toId'] &&
          tie['kind'] == vars['kind'],
    )) {
      // Example V2 IdDuplicateException payload, not the localized UI copy.
      return {
        'message': 'Suggested tie already exists',
        'extensions': {'code': '1003'},
      };
    }
    return null;
  }

  Future<Map<String, dynamic>> reply(WireSent request) async {
    if (request.operationName == 'PhantomLink') {
      expect(request.variables, {'phantomId': _secondId, 'userId': _peerId});
      linkedRobin = true;
      return {'__typename': 'mutation_root', 'phantomLink': true};
    }
    if (_isCreate(request)) {
      final vars = request.variables;
      final id = _ties.any((tie) => tie['id'] == _tieId)
          ? 'PTcreated${_ties.length.toString().padLeft(5, '0')}'
          : _tieId;
      _ties.add({...vars, 'id': id});
      return {'__typename': 'mutation_root', 'phantomTieCreate': id};
    }
    if (_isDelete(request)) {
      final before = _ties.length;
      _ties.removeWhere((tie) => tie['id'] == request.variables['id']);
      return {
        '__typename': 'mutation_root',
        'phantomTieDelete': _ties.length != before,
      };
    }
    expect(request.operationName, 'ConstellationFieldFetch');
    final data = constellationFieldWire(
      now: _now,
      viewerId: _viewer.id,
      phantoms: [
        if (reversePlaceholders)
          constellationPhantomWire(_secondId, _secondName, now: _now),
        constellationPhantomWire(_firstId, _firstName, now: _now),
        if (!reversePlaceholders && !sharedRobin && !linkedRobin)
          constellationPhantomWire(_secondId, _secondName, now: _now),
      ],
      contacts: const {_peerId: _peerName},
    );
    final field = data['constellationField'] as Map<String, dynamic>;
    if (sharedRobin) {
      field['foreignPhantoms'] = [
        {
          '__typename': 'v2_ConstellationForeignPhantom',
          'id': _secondId,
          'displayName': _secondName,
          'attribution': {
            '__typename': 'v2_ConstellationPhantomAttribution',
            'visibleOwners': [
              {
                '__typename': 'v2_ConstellationPhantomVisibleOwner',
                'id': _peerId,
                'displayName': _peerName,
              },
            ],
            'otherOwnerCount': 0,
          },
        },
      ];
    }
    field['ties'] = [
      for (final tie in _ties)
        {
          '__typename': 'v2_PhantomTie',
          ...tie,
          if (linkedRobin && tie['fromId'] == _secondId) 'fromId': _peerId,
        },
    ];
    return data;
  }

  // Inspect the request, then send the original JSON through Ferry and the
  // real repository mapper. No fixture logic deserializes the tie rows.
  Map<String, dynamic> inspectRequest(
    String document,
    Map<String, dynamic> data,
  ) {
    final fields = parseString(document).definitions
        .whereType<OperationDefinitionNode>()
        .single
        .selectionSet
        .selections
        .whereType<FieldNode>();
    if (data.containsKey('phantomLink')) return data;
    if (data.containsKey('phantomTieDelete')) {
      expect(
        fields.map((node) => node.name.value),
        contains('phantomTieDelete'),
      );
      return data;
    }
    if (data.containsKey('phantomTieCreate')) {
      expect(
        fields.map((node) => node.name.value),
        contains('phantomTieCreate'),
      );
      return data;
    }
    final field = fields.singleWhere(
      (node) => node.name.value == 'constellationField',
    );
    final tieSelection = field.selectionSet!.selections
        .whereType<FieldNode>()
        .where((node) => node.name.value == 'ties')
        .singleOrNull;
    firstRequestedTieFields ??= {
      if (tieSelection != null)
        for (final field
            in tieSelection.selectionSet!.selections.whereType<FieldNode>())
          field.name.value,
    };
    return data;
  }
}
