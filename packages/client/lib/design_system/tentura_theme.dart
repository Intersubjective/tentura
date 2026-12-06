import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'tentura_capability_colors.dart';
import 'tentura_colors.dart';
import 'tentura_field_colors.dart';
import 'tentura_radii.dart';
import 'tentura_tag_colors.dart';
import 'tentura_text.dart';
import 'tentura_tokens.dart';

/// Root [ThemeData] for Tentura: Material 3 + [TenturaTokens] extension.
abstract final class TenturaTheme {
  static ThemeData light() => fromPalette(TenturaColorPalette.light);

  static ThemeData dark() => fromPalette(TenturaColorPalette.dark);

  /// Full theme from one [TenturaColorPalette]; nothing else picks colours.
  static ThemeData fromPalette(TenturaColorPalette palette) => _base(
    colorScheme: palette.toColorScheme(),
    tokens: TenturaTokens.fromPalette(palette),
    capabilityColors: palette.capabilities,
    tagColors: palette.brightness == Brightness.dark
        ? TenturaTagColors.dark
        : TenturaTagColors.light,
  );

  static ThemeData _base({
    required ColorScheme colorScheme,
    required TenturaTokens tokens,
    required TenturaCapabilityColors capabilityColors,
    required TenturaTagColors tagColors,
  }) {
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(tokens.buttonRadius),
    );
    final buttonMinSize = Size(0, tokens.buttonHeight);
    final buttonText = TenturaText.labelLarge(colorScheme.primary);

    final expansionTileShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(TenturaRadii.button),
      side: BorderSide(color: colorScheme.outline),
    );

    final onSurface = colorScheme.onSurface;
    final textTheme = baseTextTheme(
      onSurface: onSurface,
      onSurfaceVariant: colorScheme.onSurfaceVariant,
    );

    final isDark = colorScheme.brightness == Brightness.dark;
    // One selection language in both modes (UI review #196).
    final navIndicatorColor = colorScheme.primaryContainer;
    final navSelectedIconColor = colorScheme.onPrimaryContainer;

    // In dark M3, [ColorScheme.primary] is often a dark tone; default [Icon]s
    // (no explicit color) would inherit [iconTheme] and disappear on dark surfaces.
    final defaultIconColor = isDark
        ? colorScheme.onSurfaceVariant
        : colorScheme.primary;

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      brightness: colorScheme.brightness,
      canvasColor: colorScheme.surface,
      scaffoldBackgroundColor: colorScheme.surface,
      unselectedWidgetColor: colorScheme.onSurface,
      extensions: <ThemeExtension<dynamic>>[
        tokens,
        capabilityColors,
        tagColors,
        TenturaFieldColors.fromScheme(colorScheme, good: tokens.good),
      ],
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surfaceContainer,
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      // Button hierarchy (UI review #197): Filled = the one primary action,
      // Filled.tonal = secondary (brand container), Text = tertiary.
      // Outlined is neutral-framed. All share radius, height and type.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: buttonShape,
          minimumSize: buttonMinSize,
          textStyle: buttonText,
          elevation: 0,
          backgroundColor: colorScheme.secondaryContainer,
          foregroundColor: colorScheme.onSecondaryContainer,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: buttonShape,
          minimumSize: buttonMinSize,
          textStyle: buttonText,
          foregroundColor: colorScheme.primary,
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: buttonShape,
          minimumSize: buttonMinSize,
          textStyle: buttonText,
          disabledBackgroundColor: colorScheme.surfaceContainerHighest,
          disabledForegroundColor: colorScheme.onSurfaceVariant,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: buttonShape,
          textStyle: buttonText,
          foregroundColor: colorScheme.primary,
        ),
      ),
      badgeTheme: BadgeThemeData(
        // Counts are news, not errors (UI review #199).
        backgroundColor: colorScheme.primary,
        textColor: colorScheme.onPrimary,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colorScheme.inverseSurface,
          borderRadius: BorderRadius.circular(TenturaRadii.cardDense),
        ),
        textStyle: TenturaText.bodySmall(colorScheme.onInverseSurface),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colorScheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: colorScheme.outline),
        ),
        labelTextStyle: WidgetStatePropertyAll(
          TenturaText.bodyMedium(colorScheme.onSurface),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colorScheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: colorScheme.surfaceContainer,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colorScheme.surface,
        indicatorColor: navIndicatorColor,
        selectedIconTheme: IconThemeData(color: navSelectedIconColor),
        unselectedIconTheme: IconThemeData(
          color: colorScheme.onSurfaceVariant,
        ),
        selectedLabelTextStyle: TenturaText.bodySmall(
          colorScheme.onSurface,
        ).copyWith(fontWeight: FontWeight.w600),
        unselectedLabelTextStyle: TenturaText.bodySmall(
          colorScheme.onSurfaceVariant,
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        collapsedShape: expansionTileShape,
        shape: expansionTileShape,
      ),
      iconTheme: IconThemeData(color: defaultIconColor),
      // List rows on the Tentura scale (15 / 13), not Material's 16 / 14-15:
      // plain ListTiles (notification settings, pickers) stood a size above
      // the design-system rows on the next screen.
      listTileTheme: ListTileThemeData(
        titleTextStyle: TenturaText.bodyMedium(colorScheme.onSurface),
        subtitleTextStyle: TenturaText.bodySmall(colorScheme.onSurfaceVariant),
      ),
      // [ColorScheme.outline] is overridden with the light hairline border, and
      // Material 3 draws unselected controls with it — off switches and empty
      // checkboxes read as disabled. Unselected controls use onSurfaceVariant.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.38);
          }
          return states.contains(WidgetState.selected)
              ? colorScheme.onPrimary
              : colorScheme.onSurfaceVariant;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.12);
          }
          return states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.surfaceContainerHighest;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.transparent;
          }
          return states.contains(WidgetState.disabled)
              ? colorScheme.onSurface.withValues(alpha: 0.12)
              : colorScheme.onSurfaceVariant;
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? BorderSide.none
              : BorderSide(
                  color: states.contains(WidgetState.disabled)
                      ? colorScheme.onSurface.withValues(alpha: 0.38)
                      : colorScheme.onSurfaceVariant,
                  width: 2,
                ),
        ),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
      ),
      appBarTheme: AppBarThemeData(
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: TenturaText.bodyMedium(colorScheme.onInverseSurface),
        actionTextColor: colorScheme.inversePrimary,
        dismissDirection: kIsWeb
            ? DismissDirection.none
            : DismissDirection.down,
      ),
      dividerTheme: DividerThemeData(
        color: tokens.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: tokens.border),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: tokens.bottomNavHeight,
        backgroundColor: colorScheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        indicatorColor: navIndicatorColor,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return IconThemeData(
              size: 24,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.38),
            );
          }
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(
              size: 24,
              color: navSelectedIconColor,
            );
          }
          return IconThemeData(
            size: 24,
            color: colorScheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final disabled = states.contains(WidgetState.disabled);
          final selected = states.contains(WidgetState.selected);

          final color = disabled
              ? colorScheme.onSurfaceVariant.withValues(alpha: 0.38)
              : selected
              ? colorScheme.onSurface
              : colorScheme.onSurfaceVariant;

          return TenturaText.navLabel(color).copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          );
        }),
      ),
      textTheme: textTheme,
    );
  }

  /// Base roles mapped to [TenturaText] for dense operational screens (Inter).
  static TextTheme baseTextTheme({
    required Color onSurface,
    required Color onSurfaceVariant,
  }) {
    return TextTheme(
      displayLarge: TenturaText.displayLarge(onSurface),
      displayMedium: TenturaText.displayMedium(onSurface),
      displaySmall: TenturaText.displaySmall(onSurface),
      headlineLarge: TenturaText.headlineLarge(onSurface),
      headlineMedium: TenturaText.headlineMedium(onSurface),
      headlineSmall: TenturaText.headlineSmall(onSurface),
      titleLarge: TenturaText.titleLarge(onSurface),
      titleMedium: TenturaText.title(onSurface),
      titleSmall: TenturaText.titleSmall(onSurface),
      bodyLarge: TenturaText.bodyLarge(onSurface),
      bodyMedium: TenturaText.bodyMedium(onSurface),
      bodySmall: TenturaText.bodySmall(onSurface),
      labelLarge: TenturaText.labelLarge(onSurface),
      labelMedium: TenturaText.labelMedium(onSurface),
      labelSmall: TenturaText.labelSmall(onSurfaceVariant),
    ).apply(
      bodyColor: onSurface,
      displayColor: onSurface,
    );
  }
}
