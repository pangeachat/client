import 'package:fluffychat/pangea/common/utils/report_data.dart';

abstract class BaseRequest {
  String get storageKey;
  Map<String, dynamic> toJson();

  /// What a failed request reports to Sentry alongside the error: the body
  /// with every free-text value replaced by its length ([ReportData.scrub]),
  /// because bodies carry what the learner wrote (#10191). A request narrows
  /// it further when even a safe-looking field must stay out, such as a promo
  /// code (#9281).
  Map<String, dynamic> toReportData() => ReportData.scrub(toJson());
}
