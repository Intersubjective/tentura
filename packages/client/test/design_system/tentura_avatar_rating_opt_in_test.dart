@TestOn('vm')
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/avatar_rating_paints.dart';

List<String> _namedBooleanOptions() {
  final source = File('lib/design_system/components/tentura_avatar.dart');
  final avatar = parseString(content: source.readAsStringSync())
      .unit
      .declarations
      .whereType<ClassDeclaration>()
      .singleWhere(
        (declaration) =>
            declaration.namePart.typeName.lexeme == 'TenturaAvatar',
      );
  final members = avatar.body.members;
  final fieldTypes = {
    for (final member in members.whereType<FieldDeclaration>())
      for (final field in member.fields.variables)
        field.name.lexeme: member.fields.type?.toSource(),
  };
  final constructor = members.whereType<ConstructorDeclaration>().singleWhere(
    (declaration) => declaration.name == null,
  );

  // Discover parameter names only. Whether an option enables either painter
  // is determined by rendering the real widget with that option alone.
  return [
    for (final parameter in constructor.parameters.parameters)
      if (parameter.isOptionalNamed &&
          const {'bool', 'bool?'}.contains(
            parameter.type?.toSource() ??
                (parameter is FieldFormalParameter
                    ? fieldTypes[parameter.name.lexeme]
                    : null),
          ))
        parameter.name!.lexeme,
  ];
}

void main() {
  testWidgets(
    'a single avatar opt-in paints both rating marks at either size',
    (
      tester,
    ) async {
      const profile = mutuallyTrustedRatedProfile;
      const bothPainters = {'_AvatarBadgePainter', '_RatingArcsPainter'};
      final options = _namedBooleanOptions();
      final paintedBySize = <double, Map<String, Set<String>>>{};

      for (final size in [40.0, 96.0]) {
        final paintedByOption = paintedBySize[size] = {};
        for (final option in [null, ...options]) {
          final avatar =
              Function.apply(TenturaAvatar.new, const [], {
                    #profile: profile,
                    #size: size,
                    if (option != null) Symbol(option): true,
                  })
                  as TenturaAvatar;
          await tester.pumpWidget(
            MaterialApp(
              theme: TenturaTheme.light(),
              home: Scaffold(body: Center(child: avatar)),
            ),
          );
          expect(tester.takeException(), isNull);
          final mountedAvatar = avatarFor(profile.id);
          expect(mountedAvatar, findsOneWidget);
          final paints = avatarRatingPaints(tester, mountedAvatar);
          if (option == null) {
            expect(paints, isEmpty, reason: 'Rating marks require an opt-in');
          } else if (paints.isNotEmpty) {
            paintedByOption[option] = paints;
          }
        }
      }

      expect(
        paintedBySize.map(
          (size, options) => MapEntry(size, options.values.toList()),
        ),
        {
          40.0: [bothPainters],
          96.0: [bothPainters],
        },
        reason:
            'The same single option must enable both painters at both sizes. '
            'Observed painters by size and option: $paintedBySize',
      );
      expect(
        paintedBySize[40.0]!.keys.single,
        paintedBySize[96.0]!.keys.single,
      );
    },
  );
}
