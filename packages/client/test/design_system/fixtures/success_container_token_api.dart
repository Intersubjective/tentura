import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

({Color fill, Color ink}) successContainerColors(TenturaTokens tokens) => (
  fill: tokens.goodContainer,
  ink: tokens.onGoodContainer,
);

List<({Color fill, Color ink})> themeExtensionSuccessColors() {
  final light = TenturaTokens.fromPalette(TenturaColorPalette.light);
  final dark = TenturaTokens.fromPalette(TenturaColorPalette.dark);
  const fill = Color(0xFF123456);
  const ink = Color(0xFF654321);
  final copy = light.copyWith(goodContainer: fill, onGoodContainer: ink);
  return [
    (fill: light.goodContainer, ink: light.onGoodContainer),
    (fill: copy.goodContainer, ink: copy.onGoodContainer),
    successContainerColors(light.copyWith()),
    successContainerColors(light.lerp(dark, 0)),
    successContainerColors(light.lerp(dark, 1)),
    for (final size in WindowClass.values)
      successContainerColors(light.applyWindowClass(size)),
  ];
}
