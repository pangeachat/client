import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/widgets/bold_tonal_button.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/start_practice.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';

/// What the course page's Learning Objective section shows once every
/// Mission with an activity is complete (#9437): there is no next Mission to
/// name (#8997), so the section says the course is done and offers practice
/// to keep what was learned fresh. The Mission stars above it show every
/// Mission's star.
class CourseCompleteCard extends StatelessWidget {
  final int objectiveCount;

  const CourseCompleteCard({required this.objectiveCount, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return Container(
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        // The completion green, so the purple Practice button stands out.
        color: theme.pangea.successContainer,
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8.0,
        children: [
          Row(
            spacing: 8.0,
            children: [
              Icon(Icons.check_circle, size: 32.0, color: theme.pangea.success),
              Expanded(
                child: Text(
                  l10n.courseComplete,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.pangea.onSuccessContainer,
                  ),
                ),
              ),
            ],
          ),
          Text(
            l10n.courseCompleteCanDosDesc(objectiveCount, CanDoTerm.plural),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.pangea.onSuccessContainer,
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: BoldTonalButton(
              icon: MissionRingPalette.practiceIcon,
              label: l10n.practice,
              onPressed: () => startPractice(context, ConstructTypeEnum.vocab),
            ),
          ),
        ],
      ),
    );
  }
}
