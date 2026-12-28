import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../bloc/constellation_cubit.dart';
import '../util/field_search_edit_shortcuts.dart';
import 'constellation_field_search_results.dart';

/// The Field and its search: the results beside the map where both fit, and
/// otherwise in place of the Field until one of them is previewed.
class ConstellationFieldSearchLayout extends StatelessWidget {
  const ConstellationFieldSearchLayout({required this.child, super.key});

  final Widget child;

  /// Whether results stay in view next to the preview opened from them.
  static bool isWideOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_ConstellationFieldSearchScope>()
          ?.wide ??
      false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // The results, and a map that still has room for its preview.
      final wide =
          constraints.maxWidth >=
          2 * TenturaSpacing.supportingPaneWidth +
              context.tt.graphPersonContextWidth;
      return _ConstellationFieldSearchScope(
        wide: wide,
        child: BlocConsumer<ConstellationCubit, ConstellationState>(
          listenWhen: (previous, current) =>
              previous.viewMode != current.viewMode ||
              !previous.isComposing && current.isComposing,
          listener: (context, _) =>
              context.read<ConstellationCubit>().fieldSearch.close(),
          buildWhen: (previous, current) =>
              previous.viewMode != current.viewMode ||
              _isCovered(previous) != _isCovered(current),
          builder: (context, state) {
            final search = context.read<ConstellationCubit>().fieldSearch;
            return ListenableBuilder(
              listenable: search,
              builder: (context, _) {
                final shown =
                    search.isOpen &&
                    state.viewMode == ConstellationViewMode.map &&
                    (wide || !_isCovered(state));
                final hidesField = shown && !wide;
                return Stack(
                  children: [
                    PositionedDirectional(
                      top: 0,
                      bottom: 0,
                      end: 0,
                      start: shown && wide
                          ? TenturaSpacing.supportingPaneWidth
                          : 0,
                      child: ExcludeFocus(
                        excluding: hidesField,
                        // Laid out all the same: the camera stays put.
                        child: Offstage(offstage: hidesField, child: child),
                      ),
                    ),
                    if (shown)
                      PositionedDirectional(
                        key: TestIds.key(TestIds.constellationFieldSearch),
                        top: 0,
                        bottom: 0,
                        start: 0,
                        width: wide
                            ? TenturaSpacing.supportingPaneWidth
                            : constraints.maxWidth,
                        child: const _SearchPane(),
                      ),
                  ],
                );
              },
            );
          },
        ),
      );
    },
  );

  static bool _isCovered(ConstellationState state) =>
      state.hasContextPanel || state.forwardTreeOverlay != null;
}

class _ConstellationFieldSearchScope extends InheritedWidget {
  const _ConstellationFieldSearchScope({
    required this.wide,
    required super.child,
  });

  final bool wide;

  @override
  bool updateShouldNotify(_ConstellationFieldSearchScope oldWidget) =>
      wide != oldWidget.wide;
}

class _SearchPane extends StatefulWidget {
  const _SearchPane();

  @override
  State<_SearchPane> createState() => _SearchPaneState();
}

class _SearchPaneState extends State<_SearchPane> {
  late final _cubit = context.read<ConstellationCubit>();
  late final _controller = TextEditingController(
    text: _cubit.fieldSearch.query,
  );
  final _input = FocusNode();

  KeyEventResult _editShortcut(KeyEvent event) =>
      handleFieldSearchEditShortcut(event, _controller);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      if (_controller.value.committedSearchText case final text?) {
        _cubit.fieldSearch.search(text);
      }
    });
    FocusManager.instance.addEarlyKeyEventHandler(_editShortcut);
    // Not autofocus: beside the map, a Field control may hold the focus.
    if (_cubit.fieldSearch.query.isEmpty) _input.requestFocus();
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_editShortcut);
    _input.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final copy = MaterialLocalizations.of(context);
    final search = _cubit.fieldSearch;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): search.back,
      },
      child: FocusTraversalGroup(
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tt.screenHPadding,
                    vertical: tt.rowGap,
                  ),
                  child: ValueListenableBuilder(
                    valueListenable: _controller,
                    builder: (context, value, _) => SearchBar(
                      controller: _controller,
                      focusNode: _input,
                      hintText: L10n.of(context)!.constellationFieldSearchHint,
                      leading: IconButton(
                        icon: const Icon(Icons.arrow_back),
                        tooltip: copy.backButtonTooltip,
                        onPressed: search.close,
                      ),
                      trailing: [
                        if (value.text.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: copy.clearButtonTooltip,
                            onPressed: () {
                              _controller.clear();
                              _cubit.clearFieldSearchBeaconPick();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(child: ConstellationFieldSearchResults(input: _input)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
