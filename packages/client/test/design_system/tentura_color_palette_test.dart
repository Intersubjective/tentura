// Runtime access lets the tests report missing getters as assertion failures.
// The compatibility tests also exercise the surface aliases before and after
// their deprecation annotations are added.
// ignore_for_file: avoid_dynamic_calls, deprecated_member_use_from_same_package, unnecessary_ignore

import 'dart:io';
import 'dart:math' as math;

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

// Invoke the public getters at runtime so a missing role fails an assertion
// while the rest of the palette tests still compile and run.
typedef _ColourRole = ({
  Color Function(dynamic) read,
  int? lightArgb,
  int darkArgb,
});

final _newRoles = <String, _ColourRole>{
  'card': (
    read: (p) => p.card as Color,
    lightArgb: 0xFFFFFFFF,
    darkArgb: 0xFF1F262D,
  ),
  'inset': (
    read: (p) => p.inset as Color,
    lightArgb: 0xFFE3E9F0,
    darkArgb: 0xFF27313A,
  ),
  'insetStrong': (
    read: (p) => p.insetStrong as Color,
    lightArgb: 0xFFD3DCE5,
    darkArgb: 0xFF394650,
  ),
  'frame': (
    read: (p) => p.frame as Color,
    lightArgb: 0xFFDDE4EC,
    darkArgb: 0xFF161C22,
  ),
  'navSurface': (
    read: (p) => p.navSurface as Color,
    lightArgb: 0xFFFFFFFF,
    darkArgb: 0xFF182129,
  ),
  'navDivider': (
    read: (p) => p.navDivider as Color,
    lightArgb: 0xFFD3DCE5,
    darkArgb: 0xFF394650,
  ),
  'paneBorder': (
    read: (p) => p.paneBorder as Color,
    lightArgb: 0xFFD5DEE8,
    darkArgb: 0xFF303B45,
  ),
  'divider': (
    read: (p) => p.divider as Color,
    lightArgb: 0xFFE3E9F0,
    darkArgb: 0xFF303B45,
  ),
  'chipInCard': (
    read: (p) => p.chipInCard as Color,
    lightArgb: 0xFFE3E9F0,
    darkArgb: 0xFF313D48,
  ),
  'photoHairline': (
    read: (p) => p.photoHairline as Color,
    lightArgb: 0x0F000000,
    darkArgb: 0x14FFFFFF,
  ),
  'icon': (
    read: (p) => p.icon as Color,
    lightArgb: 0xFF46515B,
    darkArgb: 0xFFC0CBD4,
  ),
  'outline': (
    read: (p) => p.outline as Color,
    lightArgb: 0xFF71787E,
    darkArgb: 0xFF8B9198,
  ),
  'outlineVariant': (
    read: (p) => p.outlineVariant as Color,
    lightArgb: 0xFFC1C7CE,
    darkArgb: 0xFF41474D,
  ),
  'addTagOutline': (
    read: (p) => p.addTagOutline as Color,
    lightArgb: 0xFF7A848E,
    darkArgb: 0xFF8A949E,
  ),
  'selection': (
    read: (p) => p.selection as Color,
    lightArgb: 0xFFD2E5F5,
    darkArgb: 0xFF304B5D,
  ),
  'onSelection': (
    read: (p) => p.onSelection as Color,
    lightArgb: 0xFF0C1D29,
    darkArgb: 0xFFD3E5F6,
  ),
  'attention': (
    read: (p) => p.attention as Color,
    lightArgb: 0xFFA8361C,
    darkArgb: 0xFFFFB4A0,
  ),
  'onAttention': (
    read: (p) => p.onAttention as Color,
    lightArgb: 0xFFFFFFFF,
    darkArgb: 0xFF4D1609,
  ),
  'attentionContainer': (
    read: (p) => p.attentionContainer as Color,
    lightArgb: 0xFFFFDBD1,
    darkArgb: 0xFF5A2A20,
  ),
  'onAttentionContainer': (
    read: (p) => p.onAttentionContainer as Color,
    lightArgb: 0xFF3A0B01,
    darkArgb: 0xFFFFDBD1,
  ),
  'attentionInset': (
    read: (p) => p.attentionInset as Color,
    lightArgb: 0xFFFFF1EC,
    darkArgb: 0xFF3D1D17,
  ),
  'attentionInsetBorder': (
    read: (p) => p.attentionInsetBorder as Color,
    lightArgb: null,
    darkArgb: 0xFF7E3F31,
  ),
  'attentionCounter': (
    read: (p) => p.attentionCounter as Color,
    lightArgb: 0xFFFFDAD1,
    darkArgb: 0xFF5A2A20,
  ),
  'onAttentionCounter': (
    read: (p) => p.onAttentionCounter as Color,
    lightArgb: 0xFF7C2410,
    darkArgb: 0xFFFFDBD1,
  ),
  'neutralCounter': (
    read: (p) => p.neutralCounter as Color,
    lightArgb: 0xFFE3E9F0,
    darkArgb: 0xFF29333C,
  ),
  'onNeutralCounter': (
    read: (p) => p.onNeutralCounter as Color,
    lightArgb: 0xFF40484F,
    darkArgb: 0xFFC4CFD9,
  ),
  'finishedTile': (
    read: (p) => p.finishedTile as Color,
    lightArgb: 0xFFE3E9F0,
    darkArgb: 0xFF313D48,
  ),
  'onFinishedTile': (
    read: (p) => p.onFinishedTile as Color,
    lightArgb: 0xFF52606D,
    darkArgb: 0xFFC0CBD4,
  ),
};

Color? _readColour(_ColourRole role, Object source) {
  try {
    return role.read(source);
    // ignore: avoid_catching_errors -- a missing public role fails the test.
  } on NoSuchMethodError {
    return null;
  }
}

Map<String, Color?> _roleColours(Object source) => {
  for (final entry in _newRoles.entries)
    entry.key: _readColour(entry.value, source),
};

void _expectContrasts(
  Map<String, Color?> colours,
  Iterable<(String, String, double)> pairs,
) {
  final violations = <String, String>{};
  for (final (first, second, minimum) in pairs) {
    final a = colours[first];
    final b = colours[second];
    if (a == null || b == null) {
      violations['$first / $second'] = 'missing ${a == null ? first : second}';
      continue;
    }
    final ratio = _contrast(a, b);
    if (ratio < minimum) {
      violations['$first / $second'] =
          '${ratio.toStringAsFixed(4)}:1, minimum $minimum:1';
    }
  }
  expect(violations, isEmpty);
}

void _expectRoleColours(Object source, Map<String, Color?> expected) {
  final actual = _roleColours(source);
  for (final entry in expected.entries) {
    expect(actual[entry.key], isA<Color>(), reason: '${entry.key} is missing');
    expect(actual[entry.key], entry.value, reason: entry.key);
  }
}

const _lightAvatarHues = [
  (Color(0xFFD5E3FF), Color(0xFF001B3C)),
  (Color(0xFFC4E7FF), Color(0xFF001E2E)),
  (Color(0xFFE1E0FF), Color(0xFF16134A)),
  (Color(0xFFF7DCFF), Color(0xFF2E1A36)),
  (Color(0xFFCDE8E1), Color(0xFF05201C)),
  (Color(0xFFC9E6FF), Color(0xFF001E30)),
];

const _darkAvatarHues = [
  (Color(0xFF284777), Color(0xFFD5E3FF)),
  (Color(0xFF264458), Color(0xFFC4E7FF)),
  (Color(0xFF3E3D74), Color(0xFFE1E0FF)),
  (Color(0xFF46324E), Color(0xFFF2D9F9)),
  (Color(0xFF1F4A43), Color(0xFFB6EFE4)),
  (Color(0xFF004B70), Color(0xFFC9E6FF)),
];

void main() {
  for (final (name, p) in [
    ('light', TenturaColorPalette.light),
    ('dark', TenturaColorPalette.dark),
  ]) {
    group('TenturaColorPalette.$name', () {
      // These floors are the re-theming contract documented on the class: a
      // palette edit that breaks readability fails here, not in review.
      test('text tiers are readable on bg and surface', () {
        for (final bg in [p.bg, p.surface]) {
          expect(_contrast(p.text, bg), greaterThanOrEqualTo(4.5));
          expect(_contrast(p.textMuted, bg), greaterThanOrEqualTo(4.5));
          // textFaint carries timestamps, day headers and card meta, so it
          // is held to the text minimum, not the 3:1 non-text one.
          expect(_contrast(p.textFaint, bg), greaterThanOrEqualTo(4.5));
        }
      });

      test('secondary text stays readable on sunken surfaces', () {
        // The composer, hovered rows and inset fields sit on surfaceSunken.
        expect(
          _contrast(p.textMuted, p.surfaceSunken),
          greaterThanOrEqualTo(4.5),
        );
        // Activity timestamps and day headers (textFaint) sit there too.
        expect(
          _contrast(p.textFaint, p.surfaceSunken),
          greaterThanOrEqualTo(4.5),
        );
      });

      test('secondary text stays readable on a hovered row', () {
        // Material's hover state layer: onSurface (text) at 8% over surface.
        final hovered = Color.alphaBlend(
          p.text.withValues(alpha: 0.08),
          p.surface,
        );
        expect(_contrast(p.textMuted, hovered), greaterThanOrEqualTo(4.5));
        expect(_contrast(p.textFaint, hovered), greaterThanOrEqualTo(4.5));
      });

      test('faint text stays lighter than muted text', () {
        expect(
          _contrast(p.textFaint, p.surface),
          lessThan(_contrast(p.textMuted, p.surface)),
        );
      });

      test('brand pairs are readable', () {
        expect(_contrast(p.onBrand, p.brand), greaterThanOrEqualTo(4.5));
        expect(
          _contrast(p.onBrandContainer, p.brandContainer),
          greaterThanOrEqualTo(4.5),
        );
        // Brand doubles as link / info ink on page and card backgrounds.
        expect(_contrast(p.brand, p.bg), greaterThanOrEqualTo(4.5));
        expect(_contrast(p.brand, p.surface), greaterThanOrEqualTo(4.5));
      });

      test('semantic tones are readable', () {
        for (final tone in [p.good, p.warn, p.danger]) {
          expect(_contrast(tone, p.surface), greaterThanOrEqualTo(4.5));
        }
        expect(
          _contrast(p.onGoodContainer, p.goodContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(p.onWarnContainer, p.warnContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(p.onDangerContainer, p.dangerContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(_contrast(p.onDanger, p.danger), greaterThanOrEqualTo(4.5));
      });

      test('avatar hues and capability swatches are readable', () {
        expect(p.avatarHues, hasLength(greaterThanOrEqualTo(6)));
        for (final hue in p.avatarHues) {
          expect(
            _contrast(hue.onContainer, hue.container),
            greaterThanOrEqualTo(4.5),
          );
        }
        for (final group in [
          p.capabilities.logistics,
          p.capabilities.communication,
          p.capabilities.knowledge,
          p.capabilities.care,
          p.capabilities.resources,
          p.capabilities.technical,
          p.capabilities.rpg,
          p.capabilities.special,
        ]) {
          expect(
            _contrast(group.onContainer, group.container),
            greaterThanOrEqualTo(4.5),
          );
        }
      });

      test('theme, tokens and capability colours all come from it', () {
        final theme = TenturaTheme.fromPalette(p);
        final tokens = theme.extension<TenturaTokens>()!;
        expect(theme.colorScheme.primary, p.brand);
        expect(tokens.bg, p.bg);
        expect(tokens.surface, p.surface);
        expect(tokens.text, p.text);
        expect(tokens.info, p.brand);
        expect(tokens.good, p.good);
        expect(tokens.danger, p.danger);
        expect(theme.extension<TenturaCapabilityColors>(), p.capabilities);
      });

      group('semantic colour contract', () {
        final light = p.brightness == Brightness.light;

        test('publishes the specified colour roles', () {
          final existingRoles = {
            'warn': (p.warn, 0xFFB45309, 0xFFFBBF24),
            'warnContainer': (p.warnContainer, 0xFFFEF3C7, 0xFF43300C),
            'onWarnContainer': (p.onWarnContainer, 0xFF92400E, 0xFFFDE68A),
            'bg': (p.bg, 0xFFEFF3F8, 0xFF0E1216),
            'text': (p.text, 0xFF181C20, 0xFFE0E2E8),
            'textMuted': (p.textMuted, 0xFF465563, 0xFFBBC7D2),
            'textFaint': (p.textFaint, 0xFF586673, 0xFFA7B4C0),
            'brand': (p.brand, 0xFF006493, 0xFF8DCDFF),
            'onBrand': (p.onBrand, 0xFFFFFFFF, 0xFF00344F),
            'brandContainer': (p.brandContainer, 0xFFC9E6FF, 0xFF004B70),
            'onBrandContainer': (p.onBrandContainer, 0xFF001E30, 0xFFC9E6FF),
            'good': (p.good, 0xFF047857, 0xFF7DDB9E),
            'goodContainer': (p.goodContainer, 0xFFB7F1C4, 0xFF00522A),
            'onGoodContainer': (p.onGoodContainer, 0xFF00210C, 0xFFB7F1C4),
            'danger': (p.danger, 0xFFBA1A1A, 0xFFFFB4AB),
            'onDanger': (p.onDanger, 0xFFFFFFFF, 0xFF690005),
            'dangerContainer': (p.dangerContainer, 0xFFFFDAD6, 0xFF93000A),
            'onDangerContainer': (p.onDangerContainer, 0xFF410002, 0xFFFFDAD6),
            'scrim': (p.scrim, 0xFF000000, 0xFF000000),
          };
          for (final entry in existingRoles.entries) {
            final (actual, lightArgb, darkArgb) = entry.value;
            expect(
              actual,
              Color(light ? lightArgb : darkArgb),
              reason: entry.key,
            );
          }
          final roles = _roleColours(p);
          for (final entry in _newRoles.entries) {
            final actual = roles[entry.key];
            final expected = light
                ? entry.value.lightArgb
                : entry.value.darkArgb;
            expect(actual, isA<Color>(), reason: '${entry.key} is missing');
            if (expected == null) {
              // The light inset border specifies only transparency.
              expect(actual!.a, 0, reason: entry.key);
            } else {
              expect(actual, Color(expected), reason: entry.key);
            }
          }
          expect(
            p.brandBorder,
            Color.alphaBlend(p.brand.withValues(alpha: 0.4), roles['card']!),
          );
        });

        test(
          'keeps the previous surface names as aliases of the tonal roles',
          () {
            final roles = _roleColours(p);
            expect(
              [roles['card'], roles['inset'], roles['insetStrong']],
              [p.surface, p.surfaceSunken, p.surfaceSunkenStrong],
            );
          },
        );

        test('keeps text and control outlines readable on their fills', () {
          _expectContrasts(
            {
              ..._roleColours(p),
              'bg': p.bg,
              'text': p.text,
              'textMuted': p.textMuted,
              'textFaint': p.textFaint,
              'warn': p.warn,
              for (final (index, hue) in p.avatarHues.indexed) ...{
                'avatar ink $index': hue.onContainer,
                'avatar fill $index': hue.container,
              },
            },
            [
              for (final ink in ['text', 'textMuted', 'textFaint'])
                for (final fill in [
                  'bg',
                  'card',
                  'inset',
                  'attentionContainer',
                  'attentionInset',
                ])
                  (ink, fill, 4.5),
              for (final fill in [
                'bg',
                'card',
                'attentionInset',
                'attentionContainer',
              ])
                ('attention', fill, 4.5),
              for (final fill in ['bg', 'card']) ('warn', fill, 4.5),
              ('onAttention', 'attention', 4.5),
              ('onAttentionContainer', 'attentionContainer', 4.5),
              ('onNeutralCounter', 'neutralCounter', 4.5),
              ('onAttentionCounter', 'attentionCounter', 4.5),
              ('onSelection', 'selection', 4.5),
              for (var index = 0; index < p.avatarHues.length; index++)
                ('avatar ink $index', 'avatar fill $index', 4.5),
              for (final fill in ['bg', 'card', 'navSurface'])
                ('icon', fill, 3.0),
              ('addTagOutline', 'inset', 3.0),
            ],
          );
        });

        test('keeps adjacent surfaces distinguishable by tone', () {
          _expectContrasts(
            {..._roleColours(p), 'bg': p.bg},
            light
                ? const [
                    ('bg', 'card', 1.10),
                    ('card', 'inset', 1.18),
                    ('bg', 'navSurface', 1.10),
                    ('frame', 'bg', 1.07),
                    ('frame', 'card', 1.10),
                  ]
                : const [
                    ('bg', 'card', 1.20),
                    ('card', 'inset', 1.14),
                    ('bg', 'navSurface', 1.12),
                    ('frame', 'bg', 1.08),
                    ('frame', 'card', 1.10),
                  ],
          );
        });

        test(
          'ColorScheme maps attention, selection, surfaces and outlines',
          () {
            final scheme = p.toColorScheme();
            final roles = _roleColours(p);
            expect(scheme.brightness, p.brightness);
            expect(scheme.primary, p.brand);
            expect(scheme.onPrimary, p.onBrand);
            expect(scheme.primaryContainer, p.brandContainer);
            expect(scheme.primaryFixed, p.brandContainer);
            expect(scheme.error, p.danger);
            expect(scheme.surface, p.bg);
            expect(scheme.onSurface, p.text);
            expect(scheme.onSurfaceVariant, p.textMuted);
            expect(scheme.tertiary, isNot(p.good));
            expect(
              {
                'attention': scheme.tertiary,
                'onAttention': scheme.onTertiary,
                'attentionContainer': scheme.tertiaryContainer,
                'onAttentionContainer': scheme.onTertiaryContainer,
                'selection': scheme.secondaryContainer,
                'onSelection': scheme.onSecondaryContainer,
                'card': scheme.surfaceContainerLowest,
                'inset': scheme.surfaceContainerHigh,
                'insetStrong': scheme.surfaceContainerHighest,
                'outline': scheme.outline,
                'outlineVariant': scheme.outlineVariant,
              },
              {
                for (final role in [
                  'attention',
                  'onAttention',
                  'attentionContainer',
                  'onAttentionContainer',
                  'selection',
                  'onSelection',
                  'card',
                  'inset',
                  'insetStrong',
                  'outline',
                  'outlineVariant',
                ])
                  role: roles[role],
              },
            );
            expect(
              [
                scheme.inverseSurface,
                scheme.onInverseSurface,
                scheme.inversePrimary,
              ],
              light
                  ? const [
                      Color(0xFF2D3135),
                      Color(0xFFEEF1F6),
                      Color(0xFF8DCDFF),
                    ]
                  : const [
                      Color(0xFFE0E2E8),
                      Color(0xFF2D3135),
                      Color(0xFF006493),
                    ],
            );
          },
        );

        test(
          'selects initials colours from the six approved avatar swatches',
          () {
            final expected = light ? _lightAvatarHues : _darkAvatarHues;
            expect(
              p.avatarHues.map((hue) => (hue.container, hue.onContainer)),
              orderedEquals(expected),
            );
            for (var index = 0; index < 64; index++) {
              final id = 'U${index.toRadixString(16).padLeft(12, '0')}';
              final hue = p.avatarHueFor(id);
              expect(
                expected,
                contains((hue.container, hue.onContainer)),
                reason: id,
              );
            }
          },
        );

        test(
          'exposes palette roles through factory and installed theme tokens',
          () {
            final roles = _roleColours(p);
            for (final tokens in [
              TenturaTokens.fromPalette(p),
              TenturaTheme.fromPalette(p).extension<TenturaTokens>()!,
            ]) {
              _expectRoleColours(tokens, roles);
              expect(tokens.attentionHighlight, roles['attentionContainer']);
              expect(tokens.skyBorder, p.brandBorder);
            }
          },
        );

        test(
          'copies attention independently and accepts overrides for all roles',
          () {
            final tokens = TenturaTokens.fromPalette(p);
            const accent = Color(0xFF123456);
            TenturaTokens copyWith(Map<Symbol, Color> overrides) {
              try {
                return Function.apply(tokens.copyWith, const [], overrides)
                    as TenturaTokens;
                // ignore: avoid_catching_errors -- a missing override fails the test.
              } on NoSuchMethodError {
                fail(
                  'TenturaTokens.copyWith must accept ${overrides.keys.join(', ')}',
                );
              }
            }

            final changedAttention = copyWith({#attention: accent});
            final originalRoles = _roleColours(tokens);
            expect(
              changedAttention.attentionHighlight,
              originalRoles['attentionContainer'],
            );
            _expectRoleColours(changedAttention, {
              ...originalRoles,
              'attention': accent,
            });
            final overrides = {
              for (final (index, role) in _newRoles.keys.indexed)
                role: Color(0xFF123400 + index),
            };
            final changedRoles = copyWith({
              for (final entry in overrides.entries)
                Symbol(entry.key): entry.value,
            });
            expect(
              changedRoles.attentionHighlight,
              overrides['attentionContainer'],
            );
            _expectRoleColours(changedRoles, overrides);
          },
        );
      });
    });
  }

  group('semantic colour contract', () {
    test('marks all legacy palette surface getters as deprecated', () async {
      final path = File('lib/design_system/tentura_colors.dart').absolute.path;
      final flutterRoot = Platform.environment['FLUTTER_ROOT'];
      final contexts = AnalysisContextCollection(
        includedPaths: [path],
        sdkPath: flutterRoot == null ? null : '$flutterRoot/bin/cache/dart-sdk',
      );
      addTearDown(contexts.dispose);
      final result = await contexts
          .contextFor(path)
          .currentSession
          .getLibraryByUri(
            'package:tentura/design_system/tentura_colors.dart',
          );
      expect(result, isA<LibraryElementResult>());
      final palette = (result as LibraryElementResult).element.getClass(
        'TenturaColorPalette',
      );
      expect(palette, isNotNull);
      expect(
        {
          for (final alias in [
            'surface',
            'surfaceSunken',
            'surfaceSunkenStrong',
          ])
            alias: palette!.getGetter(alias)?.metadata.hasDeprecated,
        },
        {'surface': true, 'surfaceSunken': true, 'surfaceSunkenStrong': true},
      );
    });

    test('interpolates each role and preserves both palette endpoints', () {
      final light = TenturaTokens.light;
      final dark = TenturaTokens.dark;
      final lightRoles = _roleColours(light);
      final darkRoles = _roleColours(dark);
      final midpoint = {
        for (final role in _newRoles.keys)
          role: Color.lerp(lightRoles[role], darkRoles[role], 0.5),
      };
      for (final (t, expected) in [
        (0.0, lightRoles),
        (0.5, midpoint),
        (1.0, darkRoles),
      ]) {
        final interpolated = light.lerp(dark, t);
        expect(
          interpolated.attentionHighlight,
          expected['attentionContainer'],
          reason: 't = $t',
        );
        _expectRoleColours(interpolated, expected);
      }
    });
  });

  test('a re-themed palette flows through the whole theme', () {
    const brand = Color(0xFF7C3AED);
    const selection = Color(0xFFCCFBF1);
    final custom = TenturaColorPalette(
      brightness: Brightness.light,
      brand: brand,
      onBrand: const Color(0xFFFFFFFF),
      brandContainer: const Color(0xFFEDE9FE),
      onBrandContainer: const Color(0xFF5B21B6),
      bg: TenturaColorPalette.light.bg,
      card: TenturaColorPalette.light.card,
      inset: TenturaColorPalette.light.inset,
      insetStrong: TenturaColorPalette.light.insetStrong,
      frame: TenturaColorPalette.light.frame,
      navSurface: TenturaColorPalette.light.navSurface,
      navDivider: TenturaColorPalette.light.navDivider,
      paneBorder: TenturaColorPalette.light.paneBorder,
      divider: TenturaColorPalette.light.divider,
      chipInCard: TenturaColorPalette.light.chipInCard,
      photoHairline: TenturaColorPalette.light.photoHairline,
      icon: TenturaColorPalette.light.icon,
      outline: TenturaColorPalette.light.outline,
      outlineVariant: TenturaColorPalette.light.outlineVariant,
      addTagOutline: TenturaColorPalette.light.addTagOutline,
      selection: selection,
      onSelection: TenturaColorPalette.light.onSelection,
      attention: TenturaColorPalette.light.attention,
      onAttention: TenturaColorPalette.light.onAttention,
      attentionContainer: TenturaColorPalette.light.attentionContainer,
      onAttentionContainer: TenturaColorPalette.light.onAttentionContainer,
      attentionInset: TenturaColorPalette.light.attentionInset,
      attentionInsetBorder: TenturaColorPalette.light.attentionInsetBorder,
      attentionCounter: TenturaColorPalette.light.attentionCounter,
      onAttentionCounter: TenturaColorPalette.light.onAttentionCounter,
      neutralCounter: const Color(0xFFE6E2ED),
      onNeutralCounter: const Color(0xFF342F3A),
      finishedTile: TenturaColorPalette.light.finishedTile,
      onFinishedTile: TenturaColorPalette.light.onFinishedTile,
      text: TenturaColorPalette.light.text,
      textMuted: TenturaColorPalette.light.textMuted,
      textFaint: TenturaColorPalette.light.textFaint,
      good: TenturaColorPalette.light.good,
      goodContainer: TenturaColorPalette.light.goodContainer,
      onGoodContainer: TenturaColorPalette.light.onGoodContainer,
      warn: TenturaColorPalette.light.warn,
      warnContainer: TenturaColorPalette.light.warnContainer,
      onWarnContainer: TenturaColorPalette.light.onWarnContainer,
      danger: TenturaColorPalette.light.danger,
      onDanger: TenturaColorPalette.light.onDanger,
      dangerContainer: TenturaColorPalette.light.dangerContainer,
      onDangerContainer: TenturaColorPalette.light.onDangerContainer,
      scrim: TenturaColorPalette.light.scrim,
      avatarHues: TenturaColorPalette.light.avatarHues,
      capabilities: TenturaColorPalette.light.capabilities,
    );
    final theme = TenturaTheme.fromPalette(custom);
    expect(theme.colorScheme.primary, brand);
    expect(theme.extension<TenturaTokens>()!.info, brand);
    expect(theme.colorScheme.secondaryContainer, selection);
    expect(theme.navigationBarTheme.indicatorColor, selection);
    expect(theme.navigationRailTheme.indicatorColor, selection);
    expect(theme.badgeTheme.backgroundColor, custom.neutralCounter);
    expect(theme.badgeTheme.textColor, custom.onNeutralCounter);
  });

  group('avatarHueFor', () {
    test('is stable for the same key', () {
      const p = TenturaColorPalette.light;
      expect(p.avatarHueFor('U9828d11a1555'), p.avatarHueFor('U9828d11a1555'));
    });

    test('spreads look-alike ids across the hue set', () {
      const p = TenturaColorPalette.light;
      final used = {
        for (var i = 0; i < 64; i++)
          p.avatarHues.indexOf(
            p.avatarHueFor('U${i.toRadixString(16).padLeft(12, '0')}'),
          ),
      };
      expect(used.length, p.avatarHues.length);
    });

    test('picks stable swatch indices for reference ids', () {
      // Pinned so web (JS doubles), wasm and native agree on a person's hue.
      const p = TenturaColorPalette.light;
      final indices = [
        for (final id in [
          'Ufd5a20b6d581',
          'U3be0418e51a3',
          'U5fd6d2c16ce6',
          'U9828d11a1555',
          'Ud6eafcf973d8',
          'Ucfc5f775514b',
        ])
          p.avatarHues.indexOf(p.avatarHueFor(id)),
      ];
      expect(indices, [3, 4, 3, 5, 2, 1]);
    });
  });
}
