import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:tentura/design_system/components/tentura_modal_keyboard.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Positions a context card on a graph canvas: bottom dock on compact,
/// fixed-width right rail on regular/expanded ([WindowClass]).
class AdaptiveContextOverlay extends StatelessWidget {
  const AdaptiveContextOverlay({
    required this.child,
    this.compactDetents = false,
    this.modalKeyboard = false,
    this.focusOnOpen = false,
    this.compactPeekFraction,
    this.mapStackHeight,
    this.onDismiss,
    this.onCompactExtentChanged,
    this.onCompactDetentExpandedChanged,
    super.key,
  });

  final Widget child;

  /// Treat the overlay as a modal surface for keyboard traversal.
  final bool modalKeyboard;

  /// Enter the panel immediately when it opens from a focused control.
  final bool focusOnOpen;

  /// When true on compact widths, the child is a peek/expanded bottom sheet
  /// sized against [mapStackHeight] instead of a fixed screen fraction.
  final bool compactDetents;
  final double? compactPeekFraction;

  /// Height of the map stack hosting this overlay (compact detents only).
  final double? mapStackHeight;

  final VoidCallback? onDismiss;

  /// Live sheet height in logical px (compact detents only).
  final ValueChanged<double>? onCompactExtentChanged;

  /// `true` while the sheet is on its expanded detent (compact detents only).
  final ValueChanged<bool>? onCompactDetentExpandedChanged;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    Widget panel(Widget content) => modalKeyboard
        ? TenturaModalKeyboard.inline(focusOnOpen: focusOnOpen, child: content)
        : content;

    if (context.windowClass == WindowClass.compact) {
      if (compactDetents && mapStackHeight != null) {
        return Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: panel(
            _CompactDetentSheet(
              mapStackHeight: mapStackHeight!,
              peekFraction: compactPeekFraction,
              onDismiss: onDismiss,
              onExtentChanged: onCompactExtentChanged,
              onDetentExpandedChanged: onCompactDetentExpandedChanged,
              child: child,
            ),
          ),
        );
      }
      return Positioned(
        left: tt.screenHPadding,
        right: tt.screenHPadding,
        bottom: 0,
        child: panel(
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: tt.rowGap),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight:
                      MediaQuery.sizeOf(context).height *
                      tt.graphPersonContextCompactMaxHeightFraction,
                ),
                child: child,
              ),
            ),
          ),
        ),
      );
    }

    return Positioned(
      top: tt.rowGap,
      right: tt.screenHPadding,
      bottom: tt.rowGap,
      width: tt.graphPersonContextWidth,
      child: panel(
        SafeArea(
          left: false,
          child: child,
        ),
      ),
    );
  }
}

enum _SheetDetent { peek, expanded }

class _CompactDetentSheet extends StatefulWidget {
  const _CompactDetentSheet({
    required this.mapStackHeight,
    required this.peekFraction,
    required this.child,
    this.onDismiss,
    this.onExtentChanged,
    this.onDetentExpandedChanged,
  });

  final double mapStackHeight;
  final double? peekFraction;
  final Widget child;
  final VoidCallback? onDismiss;
  final ValueChanged<double>? onExtentChanged;
  final ValueChanged<bool>? onDetentExpandedChanged;

  @override
  State<_CompactDetentSheet> createState() => _CompactDetentSheetState();
}

class _CompactDetentSheetState extends State<_CompactDetentSheet> {
  static const _snapDuration = Duration(milliseconds: 250);
  static const _dismissFlingVelocity = 700.0;
  static const _dismissDragFraction = 0.25;

  _SheetDetent _detent = _SheetDetent.peek;
  double _dragOffset = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reportDetentExpanded();
    });
  }

  TenturaTokens get _tt => context.tt;

  bool get _keyboardOpen => MediaQuery.viewInsetsOf(context).bottom > 0;

  // Give editing the available space above the keyboard. The selected
  // detent still determines the sheet height when the keyboard closes.
  double get _peekCap => _keyboardOpen
      ? widget.mapStackHeight
      : widget.mapStackHeight *
            (widget.peekFraction ?? _tt.fieldSheetPeekFraction);

  double get _expandedCap => _keyboardOpen
      ? widget.mapStackHeight
      : math.max(
          _peekCap,
          widget.mapStackHeight -
              (widget.peekFraction == null
                  ? _tt.fieldSheetMinMapHeight
                  : _tt.fieldSheetDragHandleHitSize),
        );

  double _capFor(_SheetDetent detent) =>
      detent == _SheetDetent.peek ? _peekCap : _expandedCap;

  double get _targetHeight => _capFor(_detent);

  double get _displayHeight =>
      (_targetHeight - _dragOffset).clamp(0.0, widget.mapStackHeight);

  // A zero-duration snap can finish during build. Read the actual height
  // after layout, both for the initial sheet and for detent changes.
  void _scheduleExtentReport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final size = context.size;
      if (size != null) widget.onExtentChanged?.call(size.height);
    });
  }

  void _reportDetentExpanded() {
    widget.onDetentExpandedChanged?.call(_detent == _SheetDetent.expanded);
  }

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);

  void _toggleDetent() {
    final next = _detent == _SheetDetent.peek
        ? _SheetDetent.expanded
        : _SheetDetent.peek;
    _setDetent(next, announce: true);
  }

  void _setDetent(_SheetDetent detent, {required bool announce}) {
    setState(() {
      _detent = detent;
      _dragOffset = 0;
    });
    _reportDetentExpanded();
    if (announce) {
      final l10n = L10n.of(context)!;
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          detent == _SheetDetent.expanded
              ? l10n.fieldContextSheetExpandedAnnouncement
              : l10n.fieldContextSheetCollapsedAnnouncement,
          Directionality.of(context),
        ),
      );
    }
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dragOffset += details.delta.dy;
      _dragOffset = _dragOffset.clamp(
        -(_expandedCap - _peekCap),
        _targetHeight + _peekCap * _dismissDragFraction,
      );
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_detent == _SheetDetent.peek &&
        (velocity > _dismissFlingVelocity ||
            _dragOffset > _peekCap * _dismissDragFraction)) {
      widget.onDismiss?.call();
      setState(() => _dragOffset = 0);
      return;
    }
    if (velocity.abs() >= _dismissFlingVelocity) {
      if (velocity < 0) {
        _setDetent(_SheetDetent.expanded, announce: true);
      } else if (_detent == _SheetDetent.expanded) {
        _setDetent(_SheetDetent.peek, announce: true);
      } else {
        widget.onDismiss?.call();
      }
      return;
    }
    final mid = (_peekCap + _expandedCap) / 2;
    if (_displayHeight >= mid) {
      _setDetent(
        _SheetDetent.expanded,
        announce: _detent != _SheetDetent.expanded,
      );
    } else if (_dragOffset > _peekCap * _dismissDragFraction &&
        _detent == _SheetDetent.peek) {
      widget.onDismiss?.call();
    } else {
      _setDetent(_SheetDetent.peek, announce: _detent != _SheetDetent.peek);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final theme = Theme.of(context);
    final l10n = L10n.of(context)!;
    final expanded = _detent == _SheetDetent.expanded;
    final sheetColor =
        theme.bottomSheetTheme.backgroundColor ?? theme.colorScheme.surface;

    _scheduleExtentReport();
    return AnimatedContainer(
      onEnd: _scheduleExtentReport,
      duration: _dragOffset != 0 || _reduceMotion || _keyboardOpen
          ? Duration.zero
          : _snapDuration,
      curve: Curves.easeOutCubic,
      height: _displayHeight,
      child: Material(
        color: sheetColor,
        elevation: theme.bottomSheetTheme.elevation ?? 4,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(tt.cardRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              key: const Key('field.context_sheet.handle'),
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: _onVerticalDragUpdate,
              onVerticalDragEnd: _onVerticalDragEnd,
              onTap: _toggleDetent,
              child: Actions(
                actions: {
                  ActivateIntent: CallbackAction<ActivateIntent>(
                    onInvoke: (_) {
                      _toggleDetent();
                      return null;
                    },
                  ),
                },
                child: Focus(
                  child: Semantics(
                    button: true,
                    label: expanded
                        ? l10n.fieldContextSheetCollapse
                        : l10n.fieldContextSheetExpand,
                    child: SizedBox(
                      width: double.infinity,
                      height: tt.fieldSheetDragHandleHitSize,
                      child: Center(
                        child: Container(
                          width: tt.fieldSheetDragHandleWidth,
                          height: tt.fieldSheetDragHandleHeight,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(
                              tt.fieldSheetDragHandleHeight / 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: widget.child,
            ),
          ],
        ),
      ),
    );
  }
}
