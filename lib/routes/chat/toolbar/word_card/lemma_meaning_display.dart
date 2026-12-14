import 'package:flutter/material.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/pangea/lemmas/lemma_meaning_builder.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_provider.dart';
import 'package:fluffychat/widgets/text_loading_shimmer.dart';

class LemmaMeaningDisplay extends StatelessWidget {
  final ConstructIdentifier constructId;
  final LemmaMeaningBuilderState controller;

  /// Shows ??? for the meaning alone, leaving the lemma and its part of
  /// speech readable, while the meaning answers an open practice item.
  final bool concealMeaning;

  const LemmaMeaningDisplay({
    super.key,
    required this.constructId,
    required this.controller,
    this.concealMeaning = false,
  });

  @override
  Widget build(BuildContext context) {
    switch (controller.state) {
      case AsyncError(error: final error):
        return ErrorIndicator(
          message: L10n.of(context).errorFetchingDefinition,
          error: error,
          style: const TextStyle(fontSize: 14.0),
        );
      case AsyncLoaded(value: final lemmaInfo):
        final tagCopy = GrammarConstructsProvider.getTagTitle(
          feature: "Pos",
          tag: constructId.category,
        );

        final pos = tagCopy ?? L10n.of(context).other;
        final lemma = constructId.lemma;
        return RichText(
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          text: TextSpan(
            style: DefaultTextStyle.of(context).style.copyWith(fontSize: 14.0),
            children: [
              TextSpan(text: lemma.length > 50 ? "($pos)" : "$lemma ($pos)"),
              const WidgetSpan(child: SizedBox(width: 8.0)),
              const TextSpan(text: ":"),
              const WidgetSpan(child: SizedBox(width: 8.0)),
              TextSpan(text: concealMeaning ? '???' : lemmaInfo.meaning),
            ],
          ),
        );
      default:
        return const TextLoadingShimmer(width: 125.0, height: 20.0);
    }
  }
}
