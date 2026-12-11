import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/context/ui/bloc/context_cubit.dart';
import 'package:tentura/features/context/ui/widget/context_drop_down.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/confirm_flow.dart';

class _Topics extends Fake implements ContextCubit {
  final removed = <String>[];

  @override
  ContextState get state =>
      const ContextState(contexts: {'Work'}, selected: 'Work');

  @override
  Stream<ContextState> get stream => const Stream.empty();

  @override
  Future<void> delete(String contextName) async => removed.add(contextName);
}

Future<void> _pump(WidgetTester tester, _Topics topics, Locale locale) async {
  await useConfirmPhone(tester);
  await tester.pumpWidget(
    confirmFlowApp(
      BlocProvider<ContextCubit>.value(
        value: topics,
        child: const Scaffold(body: Center(child: ContextDropDown())),
      ),
      locale: locale,
    ),
  );
}

void main() {
  testWidgets('a Russian topic prompt offers localized Yes and Cancel', (
    tester,
  ) async {
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    await _pump(tester, _Topics(), locale);
    await tapAndSettle(tester, find.byIcon(Icons.delete_forever));

    expect(find.text(l10n.topicRemovalMessage('Work')), findsOneWidget);
    expect(find.text(l10n.buttonYes), findsOneWidget);
    expect(find.text(l10n.buttonCancel), findsOneWidget);
    expect(find.text('Yes'), findsNothing);
    expect(find.text('Cancel'), findsNothing);
  });

  testWidgets('topic removal follows Cancel and only Yes removes Work', (
    tester,
  ) async {
    const locale = Locale('en');
    final l10n = lookupL10n(locale);
    final topics = _Topics();
    await _pump(tester, topics, locale);
    final remove = find.byIcon(Icons.delete_forever);
    final cancel = find.text(l10n.buttonCancel);
    final confirm = find.text(l10n.buttonYes);
    await tapAndSettle(tester, remove);
    expect(find.text(l10n.topicRemovalMessage('Work')), findsOneWidget);
    final confirmLast = confirmFollowsCancel(tester, cancel, confirm);
    final sharedDialog = find.byType(TenturaConfirmDialog).evaluate().length;
    await tapAndSettle(tester, cancel);
    expect(topics.removed, isEmpty);
    await tapAndSettle(tester, remove);
    await tapAndSettle(tester, confirm);
    expect(topics.removed, ['Work']);
    expect(find.text(l10n.topicRemovalMessage('Work')), findsNothing);
    expect(confirmLast, isTrue, reason: 'Cancel must appear before Yes');
    expect(sharedDialog, 1);
  });
}
