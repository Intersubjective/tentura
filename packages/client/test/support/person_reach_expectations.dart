import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';

const sharedRequestFallback =
    'Видите друг друга, пока оба участвуете в общем запросе';
const sharedRequestWithTitle =
    'Видите друг друга, пока оба участвуете в запросе «Сбор»';

const reachExamples = [
  (
    description: 'mutual visibility',
    profile: Profile(id: 'U-peer', displayName: 'Алиса', score: 1, rScore: 1),
    text: 'Вы видите друг друга',
    icon: Icons.link,
  ),
  (
    description: 'a shared Request',
    profile: Profile(
      id: 'U-peer',
      displayName: 'Алиса',
      sharesActiveContext: true,
    ),
    text: sharedRequestFallback,
    icon: Icons.link,
  ),
  (
    description: 'only the viewer sees the person',
    profile: Profile(id: 'U-peer', displayName: 'Алиса', myVote: 1),
    text: 'Этот человек пока не видит вас — запрос ему не отправить',
    icon: Icons.link_off,
  ),
  (
    description: 'only the person sees the viewer',
    profile: Profile(id: 'U-peer', displayName: 'Алиса', rScore: 1),
    text: 'Вы пока не видите этого человека — запрос ему не отправить',
    icon: Icons.link_off,
  ),
  (
    description: 'neither person sees the other',
    profile: Profile(id: 'U-peer', displayName: 'Алиса'),
    text: 'Вы пока не видите друг друга — запрос не отправить',
    icon: Icons.link_off,
  ),
];

void expectReachTextToWrapInFull(
  WidgetTester tester,
  Finder label,
  String text,
) {
  final paragraph = tester.renderObject<RenderParagraph>(label);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
  );
  expect(boxes.map((box) => box.top).toSet().length, greaterThan(1));
  final lastCharacter = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: text.length - 1, extentOffset: text.length),
  );
  expect(
    lastCharacter,
    isNotEmpty,
    reason: 'The end of the sentence is visible',
  );
  expect(lastCharacter.last.bottom, lessThanOrEqualTo(paragraph.size.height));
}
