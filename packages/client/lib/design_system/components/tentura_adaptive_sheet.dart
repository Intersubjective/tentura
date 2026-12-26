import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../tentura_spacing.dart';
import '../tentura_tokens.dart';
import '../tentura_window_class.dart';
import 'tentura_modal_bottom_sheet_route.dart';
import 'tentura_modal_keyboard.dart';
import 'tentura_sheet_dismiss_guard.dart';
import 'tentura_sheet_snack_bar_host.dart';

/// Shows app-owned modal content as a bottom sheet on compact windows and as a
/// centered constrained dialog on regular/expanded windows (or an end-edge
/// pane when [wideEndSheet] is set). The dialog is at most
/// [TenturaSpacing.dialogMaxWidth] wide; pass [maxWidth] only for content that
/// needs another width (a table, two panes, a graph). [surfaceKey] identifies the visible
/// sheet bounds, not the modal barrier.
///
/// Compact sheets use [TenturaModalBottomSheetRoute] so drag-to-dismiss goes
/// through [Navigator.maybePop] and respects [TenturaSheetDismissGuard].
/// Set [alwaysBottomSheet] when the feature needs a bottom sheet on wide windows.
/// Set [limitCompactHeight] to apply [maxHeightFraction] to the compact sheet
/// as well, including its drag handle.
/// Set [useBottomSafeArea] to reserve bottom system padding on compact sheets
/// when [useSafeArea] is enabled.
///
/// Escape closes the topmost sheet through [Navigator.maybePop] even when
/// keyboard focus is outside it (as can happen on the web), unless
/// [isDismissible] is false. On close, keyboard focus returns to
/// the control that opened the sheet; a text field that held focus is not
/// refocused (#403).
///
/// A sheet opened from a home-tab root must pass `useRootNavigator: true`:
/// the compact bottom bar sits outside the tab's navigator, so a sheet on that
/// navigator opens under the bar and can hide its actions. The root navigator
/// does not see providers below the app root, so pass the sheet its cubits.
///
/// [focusDialogOnOpen] moves focus to the first control in the wide dialog
/// when its content does not already own focus. Leave it off for sheets that
/// manage their own initial focus or intentionally start on the route scope.
///
/// [showSnackBars] gives the route its own messenger above the modal barrier.
/// Feedback sent from the calling page after a sheet closes can reach another
/// sheet still open above that page.
///
/// While the sheet animates away the route no longer takes taps, so the
/// second tap of a double tap on its last button would land on the page
/// underneath (#684). For [kTenturaSheetCloseTapShield] after it closes a
/// transparent layer swallows taps on the page. Taps that reach the app before
/// the next frame (a fast double click) are swallowed by the closing sheet
/// itself, so its button cannot pop the page under it.
Future<T?> showTenturaAdaptiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  RouteSettings? routeSettings,
  bool isScrollControlled = true,
  bool showDragHandle = true,
  bool useRootNavigator = false,
  bool useSafeArea = true,
  bool useBottomSafeArea = false,
  bool enableDrag = true,
  bool isDismissible = true,
  bool showSnackBars = false,
  bool focusDialogOnOpen = false,
  double? maxWidth,
  bool wideEndSheet = false,
  bool alwaysBottomSheet = false,
  Key? surfaceKey,
  double maxHeightFraction = 0.9,
  bool limitCompactHeight = false,
}) async {
  final windowClass = windowClassForWidth(MediaQuery.sizeOf(context).width);
  final trigger = FocusManager.instance.primaryFocus;
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final snackBarOwner = showSnackBars ? ModalRoute.of(context) : null;
  final T? result;
  if (windowClass == WindowClass.compact || alwaysBottomSheet) {
    final localizations = MaterialLocalizations.of(context);
    result = await navigator.push<T>(
      TenturaModalBottomSheetRoute<T>(
        settings: routeSettings,
        builder: (sheetContext) => _AbsorbTapsWhileClosing(
          child: TenturaModalKeyboard(
            child: builder(sheetContext),
          ),
        ),
        surfaceKey: surfaceKey,
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: navigator.context,
        ),
        isScrollControlled: isScrollControlled,
        maxHeightFraction: limitCompactHeight ? maxHeightFraction : null,
        showSnackBars: showSnackBars,
        snackBarOwner: snackBarOwner,
        showDragHandle: showDragHandle,
        enableDrag: enableDrag,
        isDismissible: isDismissible,
        useSafeArea: useSafeArea,
        useBottomSafeArea: useBottomSafeArea,
        barrierLabel: localizations.scrimLabel,
        modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
      ),
    );
  } else {
    result = await showDialog<T>(
      routeSettings: routeSettings,
      requestFocus: focusDialogOnOpen ? true : null,
      context: context,
      useRootNavigator: useRootNavigator,
      barrierDismissible: isDismissible,
      builder: (dialogContext) {
        final tt = dialogContext.tt;
        final size = MediaQuery.sizeOf(dialogContext);
        final resolvedMaxWidth =
            maxWidth ??
            (wideEndSheet
                ? tt.contentMaxWidth ??
                      tt.applyWindowClass(windowClass).contentMaxWidth ??
                      size.width
                : TenturaSpacing.dialogMaxWidth);
        final maxHeight = size.height * maxHeightFraction;
        final child = builder(dialogContext);

        final dialog = _AbsorbTapsWhileClosing(
          child: SafeArea(
            child: Dialog(
              alignment: wideEndSheet ? AlignmentDirectional.centerEnd : null,
              insetPadding: wideEndSheet ? EdgeInsets.zero : null,
              child: ConstrainedBox(
                key: surfaceKey,
                constraints: BoxConstraints(
                  maxWidth: resolvedMaxWidth,
                  maxHeight: wideEndSheet ? size.height : maxHeight,
                ),
                child: TenturaModalKeyboard(
                  focusOnOpen: focusDialogOnOpen,
                  child: child,
                ),
              ),
            ),
          ),
        );
        if (!showSnackBars) return dialog;
        return TenturaSheetSnackBarHost(
          isDismissible: isDismissible,
          ownerRoute: snackBarOwner,
          child: dialog,
        );
      },
    );
  }
  _shieldTapsAfterClose(navigator);
  restoreTenturaModalFocus(trigger, clearIfUnavailable: true);
  return result;
}

/// How long taps on the page are swallowed after a sheet closes: its exit
/// animation plus the gap of a quick double tap or double click (#684).
const kTenturaSheetCloseTapShield = Duration(milliseconds: 400);

/// Puts a transparent, tap-swallowing layer over [navigator]'s overlay for
/// [kTenturaSheetCloseTapShield].
void _shieldTapsAfterClose(NavigatorState navigator) {
  final overlay = navigator.mounted ? navigator.overlay : null;
  if (overlay == null || !overlay.mounted) return;
  late final OverlayEntry entry;
  var removed = false;
  void remove() {
    if (removed) return;
    removed = true;
    entry
      ..remove()
      ..dispose();
  }

  entry = OverlayEntry(builder: (_) => _TapShield(onDone: remove));
  overlay.insert(entry);
}

/// Swallows pointer events for [kTenturaSheetCloseTapShield], then calls
/// [onDone]. Timed by a ticker, not a timer, so it ends with the frames
/// (and never outlives a widget test as a pending timer). Taken out of the
/// tree early (its overlay rebuilt without it), it calls [onDone] too, so
/// the entry never comes back as a fresh shield.
class _TapShield extends StatefulWidget {
  const _TapShield({required this.onDone});

  final VoidCallback onDone;

  @override
  State<_TapShield> createState() => _TapShieldState();
}

class _TapShieldState extends State<_TapShield>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: kTenturaSheetCloseTapShield,
  );

  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _clock.forward().whenCompleteOrCancel(() {
      if (!_disposed && mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _clock.dispose();
    widget.onDone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const AbsorbPointer(
    key: Key('tenturaSheetCloseTapShield'),
    child: SizedBox.expand(),
  );
}

/// Swallows taps on [child] from the moment its route starts closing.
///
/// The route's own pointer block only takes effect on the next frame, so the
/// second tap of a fast double click (both taps before that frame) used to
/// reach the closing sheet's button again; its `Navigator.pop` then popped
/// the page under the sheet (#684). This checks the route at hit-test time.
class _AbsorbTapsWhileClosing extends SingleChildRenderObjectWidget {
  const _AbsorbTapsWhileClosing({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAbsorbTapsWhileClosing(ModalRoute.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAbsorbTapsWhileClosing renderObject,
  ) {
    renderObject.route = ModalRoute.of(context);
  }
}

class _RenderAbsorbTapsWhileClosing extends RenderProxyBox {
  _RenderAbsorbTapsWhileClosing(this.route);

  ModalRoute<Object?>? route;

  bool get _closing {
    final r = route;
    if (r == null) return false;
    return !r.isActive || r.animation?.status == AnimationStatus.reverse;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => _closing
      ? size.contains(position)
      : super.hitTest(result, position: position);
}
