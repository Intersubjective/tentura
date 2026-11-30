import 'package:flutter/widgets.dart';

class JoinerReviewEntryScope extends InheritedWidget {
  const JoinerReviewEntryScope({
    required this.openReview,
    required super.child,
    super.key,
  });

  final VoidCallback? openReview;

  static VoidCallback? openReviewOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<JoinerReviewEntryScope>()
      ?.openReview;

  @override
  bool updateShouldNotify(JoinerReviewEntryScope oldWidget) =>
      openReview != oldWidget.openReview;
}
