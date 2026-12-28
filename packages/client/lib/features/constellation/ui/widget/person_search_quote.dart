import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/constellation_field_search_result.dart';

/// The words that explain a person hit, and who wrote them: under a Field
/// search result and in the card of a Forward recipient.
class PersonSearchQuote extends StatelessWidget {
  const PersonSearchQuote({
    required this.quote,
    required this.isSelfDescription,
    required this.name,
    super.key,
  });

  final ConstellationFieldSearchQuote quote;
  final bool isSelfDescription;

  /// Whom the words are about.
  final String name;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final style = TenturaText.body(tt.text);
    final matched = style.copyWith(fontWeight: FontWeight.w700);
    final spans = <TextSpan>[];
    var end = 0;
    for (final range in quote.highlights) {
      spans
        ..add(TextSpan(text: quote.text.substring(end, range.start)))
        ..add(
          TextSpan(
            text: quote.text.substring(range.start, range.end),
            style: matched,
          ),
        );
      end = range.end;
    }
    spans.add(TextSpan(text: quote.text.substring(end)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(TextSpan(children: spans), style: style),
        Text(
          isSelfDescription
              ? L10n.of(context)!.profileStatementSelfDescription(name)
              : quote.authorName,
          style: TenturaText.meta(tt.textMuted),
        ),
      ],
    );
  }
}
