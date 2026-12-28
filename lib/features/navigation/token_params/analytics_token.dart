import 'package:flutter/widgets.dart';

import 'package:fluffychat/features/navigation/token_params/token_param.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';

class AnalyticsTokenParam extends TokenParam {
  static const String deletedLeaf = 'deleted';

  final ProgressIndicatorEnum subpage;
  final bool deleted;

  const AnalyticsTokenParam({required this.subpage, this.deleted = false});

  @override
  bool get isPushed => deleted;

  @override
  AnalyticsTokenParam? get poppedParam =>
      deleted ? AnalyticsTokenParam(subpage: subpage) : null;

  @override
  String build() => deleted ? '${subpage.route}/$deletedLeaf' : subpage.route;

  /// The visible heading of the page this param opens. The right-panel
  /// dispatcher names the panel's semantic group and its close button by it,
  /// so a screen reader hears the heading the page shows (#8729, #10338).
  ///
  /// Only the vocab tab has a deleted-words page; `/deleted` typed after
  /// another tab still opens that tab.
  String title(BuildContext context) =>
      deleted && subpage == ProgressIndicatorEnum.wordsUsed
      ? L10n.of(context).deletedVocab
      : subpage.tooltip(context);

  factory AnalyticsTokenParam.parse(String param) {
    final parts = param.split('/');
    return AnalyticsTokenParam(
      subpage: ProgressIndicatorEnum.fromRoute(parts.first),
      deleted: parts.length > 1 && parts[1] == deletedLeaf,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AnalyticsTokenParam &&
      other.subpage.route == subpage.route &&
      other.deleted == deleted;

  @override
  int get hashCode => Object.hashAll([subpage.route, deleted]);
}
