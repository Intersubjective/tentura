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
    this.maxLines,
    super.key,
  });

  final ConstellationFieldSearchQuote quote;
  final bool isSelfDescription;

  /// Whom the words are about.
  final String name;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final style = TenturaText.body(tt.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          searchMatchSpan(context, quote.text, quote.highlights),
          style: style,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
        ),
        Text(
          switch (quote.source) {
            SearchQuoteSource.ownNote => l10n.searchOwnNote,
            SearchQuoteSource.ownUnapproved => l10n.searchOwnUnapprovedReview,
            SearchQuoteSource.published =>
              isSelfDescription
                  ? l10n.profileStatementSelfDescription(name)
                  : quote.isByViewer
                  ? l10n.statementByViewer
                  : quote.authorName,
          },
          style: TenturaText.meta(tt.textMuted),
        ),
      ],
    );
  }
}

/// Preserves the original words, emphasizing only literal matches.
TextSpan searchMatchSpan(
  BuildContext context,
  String text,
  Iterable<({int start, int end})> highlights,
) {
  final matched = TenturaText.body(
    context.tt.text,
  ).copyWith(fontWeight: FontWeight.w700);
  final spans = <TextSpan>[];
  var end = 0;
  for (final range in highlights) {
    spans
      ..add(TextSpan(text: text.substring(end, range.start)))
      ..add(
        TextSpan(
          text: text.substring(range.start, range.end),
          style: matched,
        ),
      );
    end = range.end;
  }
  spans.add(TextSpan(text: text.substring(end)));
  return TextSpan(children: spans);
}
