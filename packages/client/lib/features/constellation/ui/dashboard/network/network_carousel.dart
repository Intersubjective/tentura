part of 'dashboard_network.dart';

/// TenturaSectionHeader's single trailing slot cannot wrap the pager and
/// count action independently. This header also controls the card viewport.
class _NetworkCarousel extends StatefulWidget {
  const _NetworkCarousel({
    required this.state,
    required this.actions,
    required this.peek,
    required this.contentWidth,
    super.key,
  });

  final FieldDashboard state;
  final DashboardActions actions;
  final bool peek;
  final double contentWidth;

  @override
  State<_NetworkCarousel> createState() => _NetworkCarouselState();
}

class _NetworkCarouselState extends State<_NetworkCarousel> {
  late final _pages = PageController(
    initialPage: widget.state.cardIndex,
    viewportFraction: widget.peek ? .96 : 1,
    keepPage: false,
  );
  final _activeContent = GlobalKey();

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _move(int delta, {bool keyboard = false}) {
    final target = widget.state.cardIndex + delta;
    if (target < 0 || target >= widget.state.carousel.length) return;
    if (keyboard || MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(target);
    } else {
      _pages.animateToPage(
        target,
        duration: kThemeAnimationDuration,
        curve: Curves.easeOut,
      );
    }
    if (keyboard) {
      // The old ink button leaves the viewport. Keep Enter on the new card.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final content = _activeContent.currentContext;
        if (content != null) Focus.of(content).requestFocus();
      });
    }
  }

  Widget _header(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final state = widget.state;
    final index = state.cardIndex;
    final length = state.carousel.length;
    final total = l10n.dashboardAllCount(state.count(state.all.length));
    final fresh = l10n.dashboardNewCount(state.count(state.newCount));
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.dashboardNetwork,
            style: TenturaText.sectionTitle(tt.text),
          ),
        ),
        if (!widget.peek && length > 1)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: l10n.dashboardPreviousCard,
                onPressed: index > 0 ? () => _move(-1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                '${index + 1} / ${state.count(length)}',
                style: TenturaText.meta(tt.textMuted),
              ),
              IconButton(
                tooltip: l10n.dashboardNextCard,
                onPressed: index < length - 1 ? () => _move(1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => widget.actions.show(DashboardPage.network),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: tt.tightGap,
            children: [
              Text(total),
              if (state.newCount > 0) ...[
                const Text('·'),
                TenturaCountBadge.unread(
                  count: state.newCount,
                  text: fresh,
                ),
              ],
              Icon(Icons.chevron_right, size: tt.iconSize),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final state = widget.state;
    final cards = state.carousel;
    final scale = MediaQuery.textScalerOf(context);
    // Two title lines, time, location, and the author name and role.
    // Scale each type size (not the sum) for nonlinear accessibility scaling.
    double line(TextStyle style) =>
        (scale.scale(style.fontSize!) * style.height!).ceilToDouble();
    final largeText = scale.scale(16) > 20;
    final separateBadge =
        widget.contentWidth < scale.scale(400) &&
        cards.any((entry) => entry.isNew);
    final badgeHeight = separateBadge
        ? math.max(
                TenturaSpacing.statusPillHeight,
                line(TenturaText.titleSmall(tt.text)),
              ) +
              tt.tightGap
        : 0.0;
    final hero =
        badgeHeight +
        2 * line(TenturaText.cardTitle(tt.text)) +
        2 * line(TenturaText.meta(tt.textMuted)) +
        2 * tt.iconTextGap +
        2 * tt.tightGap;
    // At fractional scales the two author lines can outgrow the avatar.
    // The hero already includes one tightGap of line-rounding allowance.
    final twoLines =
        !largeText || cards.any((e) => e.request.admittedHelpers != null);
    final authorHeight =
        line(TenturaText.titleSmall(tt.text)) +
        (twoLines ? line(TenturaText.meta(tt.textMuted)) : 0);
    final footer = math.max(
      kMinInteractiveDimension,
      math.max(tt.avatarSize, authorHeight) + 2 * tt.iconTextGap,
    );
    return Column(
      spacing: TenturaSpacing.headingGap,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _move(-1, keyboard: true),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _move(1, keyboard: true),
          },
          child: SizedBox(
            height: hero + footer,
            child: PageView.builder(
              controller: _pages,
              padEnds: false,
              itemCount: cards.length,
              onPageChanged: widget.actions.cubit.selectCard,
              itemBuilder: (context, index) {
                final entry = cards[index];
                final active = state.cardIndex == index;
                return Padding(
                  key: ValueKey(entry.id),
                  padding: EdgeInsetsDirectional.only(
                    end: widget.peek && index < cards.length - 1
                        ? tt.cardGap
                        : 0,
                  ),
                  child: ExcludeFocus(
                    excluding: !active,
                    child: _card(
                      context,
                      entry,
                      hero,
                      active: active,
                      largeText: largeText,
                      separateBadge: separateBadge,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _card(
    BuildContext context,
    DashboardEntry entry,
    double hero, {
    required bool active,
    required bool largeText,
    required bool separateBadge,
  }) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final when = entry.when(context);
    final author = entry.author;
    final participants = entry.participants(l10n, compact: true);
    final role = l10n.updatesForwardHelpedAuthorFallback;
    final title = entry.name.isEmpty
        ? participants ?? ''
        : participants == null
        ? entry.name
        : '${entry.name} · $role';
    final subtitle = entry.name.isEmpty
        ? null
        : participants ?? (largeText ? null : role);
    void open() => widget.actions.open(entry);
    final label = [
      entry.request.title,
      when,
      entry.address,
      entry.name,
      ?participants,
      if (entry.isNew) l10n.dashboardNew,
    ].where((s) => s.isNotEmpty).join(', ');
    final canHide =
        entry.request.canHide && widget.actions.cubit.hideCase != null;
    return TenturaTechCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Expanded(
            child: OneNodeButton(
              label: label,
              enabled: true,
              onTap: open,
              child: InkWell(
                onTap: open,
                child: Ink(
                  key: active ? _activeContent : null,
                  color: tt.selection,
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: tt.rowGap,
                            vertical: tt.iconTextGap,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (separateBadge && entry.isNew) ...[
                                entry.badge(l10n)!,
                                SizedBox(height: tt.tightGap),
                              ],
                              Text(
                                entry.request.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TenturaText.cardTitle(tt.text),
                              ),
                              SizedBox(height: tt.tightGap),
                              for (final line in [when, entry.address])
                                if (line.isNotEmpty)
                                  Text(
                                    line,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TenturaText.meta(tt.textMuted),
                                  ),
                            ],
                          ),
                        ),
                      ),
                      entry.cover(
                        largeText
                            ? tt.avatarSize
                            : widget.peek || separateBadge
                            ? tt.avatarSize * 2
                            : hero,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // The footer opens the same button by pointer, but only the
          // independent Hide control gets an additional focus/semantics node.
          Row(
            children: [
              Expanded(
                child: ExcludeSemantics(
                  child: InkWell(
                    canRequestFocus: false,
                    onTap: open,
                    child: TenturaListRow(
                      inset: TenturaListRowInset.card,
                      minHeight: tt.avatarSize + 2 * tt.iconTextGap,
                      verticalPadding: tt.iconTextGap,
                      leading: author == null || entry.name.isEmpty
                          ? null
                          : TenturaAvatar(
                              size: tt.avatarSize,
                              profile: Profile(
                                id: author.id,
                                displayName: entry.name,
                                image: author.image,
                              ),
                            ),
                      title: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TenturaText.titleSmall(tt.text),
                      ),
                      subtitle: subtitle != null
                          ? Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TenturaText.meta(tt.textMuted),
                            )
                          : null,
                      trailing: separateBadge ? null : entry.badge(l10n),
                    ),
                  ),
                ),
              ),
              if (canHide) _hideButton(entry, widget.actions),
            ],
          ),
        ],
      ),
    );
  }
}
