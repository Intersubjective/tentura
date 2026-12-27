import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'tentura_capability_colors.dart';
import 'tentura_colors.dart';
import 'tentura_field_colors.dart';
import 'tentura_radii.dart';
import 'tentura_spacing.dart';
import 'tentura_tag_colors.dart';
import 'tentura_text.dart';
import 'tentura_tokens.dart';
import 'tentura_window_class.dart';

/// Root [ThemeData] for Tentura: Material 3 + [TenturaTokens] extension.
abstract final class TenturaTheme {
  static ThemeData light() => fromPalette(TenturaColorPalette.light);

  static ThemeData dark() => fromPalette(TenturaColorPalette.dark);

  /// Full theme from one [TenturaColorPalette]; nothing else picks colours.
  static ThemeData fromPalette(TenturaColorPalette palette) => _base(
    colorScheme: palette.toColorScheme(),
    tokens: TenturaTokens.fromPalette(palette),
    capabilityColors: palette.capabilities,
    activityGlow: palette.activityGlow,
    tagColors: palette.brightness == Brightness.dark
        ? TenturaTagColors.dark
        : TenturaTagColors.light,
  );

  static ThemeData _base({
    required ColorScheme colorScheme,
    required TenturaTokens tokens,
    required TenturaCapabilityColors capabilityColors,
    required TenturaTagColors tagColors,
    required Color activityGlow,
  }) {
    final buttonText = TenturaText.labelLarge(colorScheme.primary);
    final buttonStyle = ButtonStyle(
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      minimumSize: WidgetStatePropertyAll(Size(0, tokens.buttonHeight)),
      textStyle: WidgetStatePropertyAll(buttonText),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: tokens.buttonHPadding),
      ),
      iconSize: WidgetStatePropertyAll(tokens.controlIconSize),
    );

    final expansionTileShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(TenturaRadii.button),
      side: BorderSide(color: tokens.divider),
    );

    final onSurface = colorScheme.onSurface;
    final textTheme = baseTextTheme(
      onSurface: onSurface,
      onSurfaceVariant: colorScheme.onSurfaceVariant,
    );

    // One selection language in both modes (UI review #196).
    final navIndicatorColor = colorScheme.secondaryContainer;
    final navSelectedIconColor = colorScheme.onSecondaryContainer;
    const insetCorners = BorderRadius.all(Radius.circular(TenturaRadii.inset));
    const paneCorner = Radius.circular(TenturaRadii.pane);

    return ThemeData(
      useMaterial3: true,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      colorScheme: colorScheme,
      brightness: colorScheme.brightness,
      canvasColor: colorScheme.surface,
      scaffoldBackgroundColor: colorScheme.surface,
      unselectedWidgetColor: colorScheme.onSurface,
      extensions: <ThemeExtension<dynamic>>[
        tokens,
        capabilityColors,
        tagColors,
        TenturaFieldColors.fromScheme(
          colorScheme,
          good: tokens.good,
          card: tokens.card,
          photoHairline: tokens.photoHairline,
          activityGlow: activityGlow,
        ),
      ],
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(paneCorner),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: tokens.inset,
        // Keep Material's non-outline field insets in both focus states.
        border: const UnderlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: insetCorners,
        ),
        focusedBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
          borderRadius: insetCorners,
        ),
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.buttonRadius),
          ),
          minimumSize: Size(0, tokens.buttonHeight),
          textStyle: buttonText,
          elevation: 0,
          backgroundColor: colorScheme.secondaryContainer,
          foregroundColor: colorScheme.onSecondaryContainer,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: buttonStyle.copyWith(
          side: WidgetStatePropertyAll(BorderSide(color: colorScheme.outline)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: buttonStyle.merge(
          FilledButton.styleFrom(
            disabledBackgroundColor: colorScheme.surfaceContainerHighest,
            disabledForegroundColor: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(style: buttonStyle),
      tabBarTheme: TabBarThemeData(
        labelColor: colorScheme.primary,
        unselectedLabelColor: colorScheme.onSurfaceVariant,
        labelStyle: TenturaText.tabLabel(colorScheme.primary),
        unselectedLabelStyle: TenturaText.tabLabel(
          colorScheme.onSurfaceVariant,
          selected: false,
        ),
        indicatorSize: TabBarIndicatorSize.label,
        indicator: UnderlineTabIndicator(
          borderSide: BorderSide(
            color: colorScheme.primary,
            width: TenturaSpacing.tabIndicatorHeight,
          ),
          borderRadius: TenturaRadii.tabIndicator,
        ),
        dividerColor: tokens.divider,
        dividerHeight: 1,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          textStyle: WidgetStatePropertyAll(textTheme.labelMedium),
          minimumSize: const WidgetStatePropertyAll(
            Size(0, kMinInteractiveDimension),
          ),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
      ),
      chipTheme: ChipThemeData(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(TenturaRadii.filterChip),
          ),
        ),
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? BorderSide.none
              : BorderSide(color: colorScheme.outline),
        ),
        backgroundColor: Colors.transparent,
        selectedColor: colorScheme.secondaryContainer,
        checkmarkColor: colorScheme.onSecondaryContainer,
        labelStyle: TenturaText.labelLarge(colorScheme.onSurface),
      ),
      badgeTheme: BadgeThemeData(
        smallSize: 8,
        largeSize: 18,
        backgroundColor: tokens.neutralCounter,
        textColor: tokens.onNeutralCounter,
        textStyle: TenturaText.withTabular(
          TenturaText.labelMedium(tokens.onNeutralCounter),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colorScheme.inverseSurface,
          borderRadius: BorderRadius.circular(TenturaRadii.cardDense),
        ),
        textStyle: TenturaText.bodySmall(colorScheme.onInverseSurface),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: insetCorners,
          side: BorderSide(color: tokens.divider),
        ),
        labelTextStyle: WidgetStatePropertyAll(
          TenturaText.bodyMedium(colorScheme.onSurface),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.card,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: paneCorner),
        ),
        showDragHandle: true,
        dragHandleSize: const Size(32, 4),
        dragHandleColor: colorScheme.outlineVariant,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primaryContainer,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(TenturaRadii.railFab)),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.frame,
        minWidth: tokens.railWidth,
        minExtendedWidth: tokens.extendedRailWidth,
        indicatorColor: navIndicatorColor,
        selectedIconTheme: IconThemeData(color: navSelectedIconColor),
        unselectedIconTheme: IconThemeData(
          color: colorScheme.onSurfaceVariant,
        ),
        selectedLabelTextStyle: TenturaText.labelMedium(
          colorScheme.onSurface,
        ),
        unselectedLabelTextStyle: TenturaText.labelMedium(
          colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        collapsedShape: expansionTileShape,
        shape: expansionTileShape,
      ),
      iconTheme: IconThemeData(color: tokens.icon, size: tokens.iconSize),
      // Plain ListTiles use the same body and metadata roles as Tentura rows.
      listTileTheme: ListTileThemeData(
        titleTextStyle: TenturaText.bodyMedium(colorScheme.onSurface),
        subtitleTextStyle: TenturaText.bodySmall(colorScheme.onSurfaceVariant),
      ),
      // Keep off switches and empty checkboxes distinct from disabled controls.
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? const Icon(Icons.check)
              : null,
        ),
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
              : tokens.insetStrong;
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
        color: tokens.divider,
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: tokens.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: tokens.bottomNavHeight,
        backgroundColor: tokens.navSurface,
        elevation: 0,
        shadowColor: Colors.transparent,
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

          return TenturaText.labelMedium(
            color,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          );
        }),
      ),
      textTheme: textTheme,
    );
  }

  /// Base roles mapped to the [TenturaText] type scale.
  static TextTheme baseTextTheme({
    required Color onSurface,
    required Color onSurfaceVariant,
    WindowClass windowClass = WindowClass.compact,
  }) {
    return TextTheme(
      displayLarge: TenturaText.displayLarge(onSurface),
      displayMedium: TenturaText.displayMedium(onSurface),
      displaySmall: TenturaText.displaySmall(
        onSurface,
        windowClass: windowClass,
      ),
      headlineLarge: TenturaText.headlineLarge(onSurface),
      headlineMedium: TenturaText.headlineMedium(onSurface),
      headlineSmall: TenturaText.headlineSmall(
        onSurface,
        windowClass: windowClass,
      ),
      titleLarge: TenturaText.sectionTitle(onSurface),
      titleMedium: TenturaText.cardTitle(onSurface),
      titleSmall: TenturaText.titleSmall(onSurface),
      bodyLarge: TenturaText.bodyLarge(onSurface),
      bodyMedium: TenturaText.bodyMedium(onSurface),
      bodySmall: TenturaText.meta(onSurface),
      labelLarge: TenturaText.labelLarge(onSurface),
      labelMedium: TenturaText.labelMedium(onSurface),
      labelSmall: TenturaText.labelSmall(onSurfaceVariant),
    ).apply(
      bodyColor: onSurface,
      displayColor: onSurface,
    );
  }
}

/// Opt-in semantic styles for filled buttons.
extension TenturaButtonStyles on BuildContext {
  static ButtonStyle attention(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      backgroundColor: scheme.tertiary,
      foregroundColor: scheme.onTertiary,
    );
  }

  /// Use for a destructive action such as confirming deletion.
  static ButtonStyle destructive(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      backgroundColor: scheme.error,
      foregroundColor: scheme.onError,
    );
  }
}

/// Opt-in Material badge styles for counts of the viewer's pending decisions.
extension TenturaBadgeStyles on BuildContext {
  static BadgeThemeData attention(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return BadgeTheme.of(context).copyWith(
      backgroundColor: scheme.tertiary,
      textColor: scheme.onTertiary,
    );
  }

  /// Dot-only nav unread marker — `onNeutralCounter` fill, not the neutral
  /// counter container colour used for count-badge pills.
  static BadgeThemeData navUnreadDot(BuildContext context) {
    final badge = BadgeTheme.of(context);
    final tokens = Theme.of(context).extension<TenturaTokens>();
    // Pill labels use [BadgeThemeData.textColor] for on-counter ink; dot fill
    // matches that. Without [TenturaTokens] (e.g. bare MaterialApp in tests),
    // keep the ambient badge theme instead of throwing on `context.tt`.
    final fill = tokens?.onNeutralCounter ?? badge.textColor;
    return badge.copyWith(backgroundColor: fill);
  }
}
