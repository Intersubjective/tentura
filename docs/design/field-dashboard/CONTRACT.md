# Field Overview v1 — parallel section contract

Implement **A2 only**, with the owner's v1 scope below. Do not copy the prototype or its assets into the project. The three sections are intentionally stubs. Each section owns **both** its embedded and full-page presentation. Work under `packages/client/`:

| Agent | Exclusive source subtree under `lib/features/constellation/ui/dashboard/` | Entry widget (keep constructor) | Exclusive tests under `test/features/constellation/dashboard/` |
| --- | --- | --- | --- |
| News | `news/` | `dashboard_news.dart` → `DashboardNews` | `news/` |
| Network | `network/` | `dashboard_network.dart` → `DashboardNetwork` | `network/` |
| Calendar | `calendar/` | `dashboard_calendar.dart` → `DashboardCalendar` | `calendar/` |

Create helpers and tests **only inside your two directories**. Do not change the shell, ARBs, generated files, shared models, fixtures, other agents' widgets or this file. Import `../../bloc/field_dashboard_cubit.dart` (exports domain types) and `../dashboard_actions.dart` from the entry file. Use the existing design system (see `AGENTS.md`), local `L10n.of(context)!`, and locale-aware `intl` dates/times. Each stub's `copy` record enumerates its reserved `dashboard*` keys; use all of them (the localization gate rejects orphaned strings). Keys are not private: e.g. calendar may also use `dashboardNew`, network `dashboardAll`. Reuse existing generic strings/icons. No demo dates, fake participants or new queries.

## Host and navigation

- Keep `({required FieldDashboard state, required DashboardActions actions, bool fullPage = false, super.key})`. Both hosts rebuild on state changes. Use stable IDs, not indices, for request identity. Do not cache the snapshot or create another cubit.
- Inline: shrink-wrap vertically in `FieldOverview`'s single scroll view. No nested vertical scroll, `Scaffold`, page padding or app bar. Use available **column** width, not screen width; constrain horizontal pagers vertically. Under 960 logical px: News → Network → Calendar. From 960: News over Network, Calendar at top right. Host handles loading and empty Field. Inline News unmounts immediately at zero; a page stays mounted even when its collection empties.
- `actions.show(DashboardPage.news | network | month)` pushes `/home/constellation/overview/{news,network,month}` in the existing Field branch. In `fullPage` provide the whole `Scaffold`, design-system top bar and scrolling body. Standard Back (`Navigator.of(context).maybePop()` for an explicit button) reveals Overview. No private routes or router imports. Selection survives Back, graph toggles and refresh in this viewer session.
- `actions.open(entry)` opens Request details via AppNavigator and marks that request read in the dashboard only. Use it for every request tap. Showing a section, changing date, scrolling, filtering, opening All or switching modes **never** consumes news. No changes to discussion/Activity reads or server `hasUnread`.

## Shared projection and commands

`state.all` is the current `constellationField` open-family, non-placeholder request snapshot in server order, unique by ID, independent of graph camera/layers. Each `DashboardEntry` has `id`, `request` (`ConstellationRequest`), nullable `author` (`ConstellationPerson` from peers), nullable **local** `start`, `isNew`. Use only supplied data (title, coverThumb/coverImage/coverSource, addressLabel, author displayName/image, viewer flags). Omit unavailable details. `helpOfferCount` is **not** participants. No friends activity, results, participation events or flexible help. Use **`state.count(n)` for every collection count**, including `dashboardAllCount(String)` / `dashboardNewCount(String)`; it adds `+` when `requestsCapped`. Do not guess missing rows.

1. **News**: `state.news` = all locally unmarked requests, in snapshot order. Show `.take(3)` inline, all on the page. X or either horizontal swipe calls `actions.cubit.markRead(entry.id)`; double check calls `markAll()` (all currently new, not only the top three). `undo()` reverses the last dismissal/batch, `state.canUndo` reflects availability. Writes are optimistic and serialized, return `Future<bool>`; false means rollback, offer retry. Capture the messenger and cubit **before** mutation (last dismissal removes the widget); own the 6.5s undo affordance, replace the previous one, and keep it on this screen. Prefer existing undo snackbar helpers. Animate the next row up from below in 240 ms (immediate for reduced motion). Preserve vertical scrolling, no tap after swipe. The All page needs its own empty/back state. Read IDs live in device Drift settings keyed by viewer; first visit starts unmarked. Editing a request does not re-add it.
2. **Network**: `state.carousel` = first up to five. Set `actions.cubit.selectCard(index)` and restore `state.cardIndex` (clamped on refresh). All page: `state.filtered(state.filter)`, `actions.cubit.setFilter(DashboardFilter.all / week / weekend)`. `all` includes undated requests. Date filters use the **current** local Mon–Sun / Sat–Sun, independent of Calendar. Use `state.news.length` for the network's new count, `entry.isNew` for badges. No mutation buttons on cards.
3. **Calendar**: `state.today`, `state.selectedDay`, `state.week` (Mon–Sun), `state.onDay(date)` (start ascending, ID tie-break), `state.hasNews(date)`. `actions.cubit.selectDay(date)` changes both month and week selection; `shiftWeek(-1 / 1)` preserves weekday. Browse month grids with civil `DateTime(year, month + delta)` and `dashboardDay(date, offset)` / `dashboardWeek(date)`, not 24-hour durations. Show starts with tint and weight, new with a dot, today with an underline, selection with a dark fill. Only `startAt.toLocal()` determines membership; no deadline, end-date expansion or undated fallback. At local midnight today advances and selection follows if on today. Back does not reset the day.

## Testing from repository root

After a fresh checkout follow `DEVELOPMENT.md` and the client codegen instructions (`flutter gen-l10n` and `dart run build_runner build -d` in `packages/client` if generated files are missing). No section needs to add annotations or change DI.

- Import `../dashboard_fixture.dart` in your tests. `final cubit = dashboardCubit(field: dashboardField(capped: true)); addTearDown(cubit.close); await cubit.ready;` supplies Mon 11 Sep 2028, eight dated requests and one undated. Override with `dashboardField(requests: [dashboardRequest('id', start: ...)])`; inject `DashboardMemoryStore()` (including `fail`), `viewerId`, `now`; use `cubit.replaceField(...)` for new arrivals/revocations. Pump your entry inside `BlocBuilder<FieldDashboardCubit, FieldDashboard>` with `bloc: cubit` and `DashboardActions(cubit)`, using the project app harness and `test/support/fake_app_navigator.dart` for navigation where needed.
- Include a real-path test like `../overview_wire_test.dart` (`FieldViewerSession`, `overview: true`, `fieldResponse: dashboardWire`, `compact: true` = RU 375×667, false = EN 1280×800). See `../dashboard_routes_test.dart` for real router and Back. Test both presentations, empty and capped data, gestures, semantics and read changes; no goldens.
- Run one command at a time; replace `news` with your own directory. Keep CPU lane and the wrapper. Pass files, not a directory.

```sh
export TENTURA_TEST_MAX_JOBS=1
D=packages/client/test/features/constellation/dashboard
TENTURA_TEST_LANE=cpu scripts/run_tests.sh client-files "$D"/news/*_test.dart
TENTURA_TEST_LANE=cpu scripts/run_tests.sh client-files "$D"/*_test.dart
TENTURA_TEST_LANE=cpu scripts/run_tests.sh client-gates
```
