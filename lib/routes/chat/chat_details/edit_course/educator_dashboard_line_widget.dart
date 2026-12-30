import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/utils/url_launcher.dart';

/// The edit-course page's pointer to the educator dashboard, where a teacher
/// edits their course's curriculum: one sentence with the dashboard's name as
/// a link to it. The name is plain text in an environment with no dashboard.
class EducatorDashboardLine extends StatelessWidget {
  const EducatorDashboardLine({super.key});

  @override
  Widget build(BuildContext context) {
    const name = AppConfig.educatorDashboardName;
    final sentence = L10n.of(context).editCurriculumInDashboard(name);
    final nameStart = sentence.indexOf(name);
    final url = Environment.dashboardUrl;
    if (nameStart < 0 || url == null) return Text(sentence);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: sentence.substring(0, nameStart)),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Semantics(
              link: true,
              child: InkWell(
                onTap: () => UrlLauncher(context, url.toString()).launchUrl(),
                child: Text(
                  name,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ),
          TextSpan(text: sentence.substring(nameStart + name.length)),
        ],
      ),
    );
  }
}
