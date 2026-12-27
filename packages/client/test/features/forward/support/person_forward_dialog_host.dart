import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/forward/ui/screen/person_forward_screen.dart';

/// [PersonForwardPage] over another page, as its route opens it. Providers
/// above the host reach the dialog.
class PersonForwardDialogHost extends StatelessWidget {
  const PersonForwardDialogHost({super.key});

  static const pageKey = Key('PersonForwardDialogHost.page');

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Navigator(
      onGenerateInitialRoutes: (navigator, _) => [
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => const SizedBox.expand(key: pageKey),
        ),
        DialogRoute<void>(
          context: navigator.context,
          useSafeArea: false,
          builder: (_) => const PersonForwardPage(),
        ),
      ],
    ),
  );
}

final Finder personForwardDialog = find.byType(PersonForwardPage);
