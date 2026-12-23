import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/languages/context_language_switch_target.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/quests/course_reload_requests.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_members_chip.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class CourseInfoChip extends StatelessWidget {
  final IconData icon;
  final String text;

  final double? fontSize;
  final double? iconSize;
  final EdgeInsets? padding;

  /// Overrides both the icon and text color — the language chip uses this to
  /// signal a mismatch with the learner's target language
  /// (language-switching.instructions.md).
  final Color? color;

  const CourseInfoChip({
    super.key,
    required this.icon,
    required this.text,
    required this.fontSize,
    required this.iconSize,
    this.padding,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? EdgeInsets.zero,
      child: Row(
        spacing: 4.0,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: iconSize, color: color),
          Text(
            text,
            style: TextStyle(fontSize: fontSize, color: color),
          ),
        ],
      ),
    );
  }
}

/// The course's language / level / activity chips, read from the quest outline.
///
/// The count is **activities**, not Missions (#8949): a Mission holds anywhere
/// from 1 to 6 activities, so the Mission count says little about how much
/// content a course carries, and "activity" is the word the rest of the app
/// uses.
///
/// It counts the activities the learner will actually *see*: those under the
/// Missions the same `objectiveGroupsWithActivities` filter the course panel
/// lists through keeps, restricted by the same per-course activity pin the
/// panel applies. Neither surface can then claim content the other hides
/// (#7976). That rules out the plan-level count
/// (`CoursePlanModel.topicIds.length`), which is the quest's whole Mission
/// sequence, activity-less ones included.
class CourseInfoChips extends StatefulWidget {
  final String courseId;

  /// The course space this quest is being shown in, where there is one. Admits
  /// the owner's private activities (membership verified server-side) and keys
  /// into the same outline-cache row the course panel and the joined-course
  /// progression cache already built — so the chips normally cost no round trip
  /// and can't count a different activity set than the panel renders.
  final String? courseRoomId;

  /// The list of a course the learner has not joined, from its room preview
  /// (client#9848). A joined [courseRoomId]'s own list wins.
  final CourseListRules? listRules;

  /// Leads the row as a [CourseMembersChip] when set. It lives in this wrap,
  /// not a sibling of it, so every chip lines up on the same runs (#9129), and
  /// it shows while the outline is still loading.
  final int? members;

  /// Whether the activity-count chip is shown. The course page turns it off
  /// (#9390): beside the course's star total it read as a completion
  /// requirement — learners and a pilot instructor tried to work out how
  /// "96 activities" become "100 stars" — when the star total alone is the
  /// goal, reached by choosing among the activities. The browse tiles,
  /// the invite page and onboarding keep it: there it says how much content a
  /// course carries, with no star total beside it to compete with.
  final bool showActivityCount;

  final double? fontSize;
  final double? iconSize;
  final EdgeInsets? padding;

  const CourseInfoChips(
    this.courseId, {
    super.key,
    this.courseRoomId,
    this.listRules,
    this.members,
    this.showActivityCount = true,
    this.fontSize,
    this.iconSize,
    this.padding,
  });

  @override
  State<CourseInfoChips> createState() => CourseInfoChipsState();
}

class CourseInfoChipsState extends State<CourseInfoChips> {
  QuestOutline? _outline;

  /// Guards against a superseded load landing last when the widget is recycled
  /// onto another course mid-flight.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    CourseReloadRequests.notifier.addListener(_retryFailedLoad);
    _loadOutline();
  }

  @override
  void dispose() {
    CourseReloadRequests.notifier.removeListener(_retryFailedLoad);
    super.dispose();
  }

  void _retryFailedLoad() {
    if (_outline == null) _loadOutline();
  }

  @override
  void didUpdateWidget(covariant CourseInfoChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.courseId != widget.courseId ||
        oldWidget.courseRoomId != widget.courseRoomId ||
        oldWidget.listRules != widget.listRules) {
      _loadOutline();
    }
  }

  Future<void> _loadOutline() async {
    _loadGeneration++;
    final loadGen = _loadGeneration;
    // Clear stale chips when recycled onto another course; on first load there
    // is nothing to clear and setState would be premature.
    if (_outline != null) setState(() => _outline = null);

    // Shown as the course shows it: a joined course's own list, or a
    // previewed course's from its room preview; a plan with no course (the
    // plan picker) shows its own selections.
    // `QuestRepo.outline` caches one outline per quest, shared by every course
    // built from it, so the course's list has to be applied per course.
    // Without it the chip would count activities the course panel does not
    // list (#7976). Read with the list's Can-Dos and revision, as the course
    // page reads it, so a Can-Do the teacher added counts too.
    final room = widget.courseRoomId == null
        ? null
        : Matrix.of(context).client.getRoomById(widget.courseRoomId!);
    final rules =
        room?.courseListRules ?? widget.listRules ?? CourseListRules.none;
    final result = await QuestRepo.outline(
      widget.courseId,
      courseRoomId: widget.courseRoomId,
      courseLoIds: rules.missions?.allLoIds ?? const {},
      copyRevision: rules.revision,
      activityIds: rules.activityIds,
    );
    if (!mounted || loadGen != _loadGeneration) return;
    // A failed read is already logged by the repo; the chips just stay hidden.
    setState(() => _outline = result.result?.forRules(rules));
  }

  @override
  Widget build(BuildContext context) {
    final outline = _outline;
    final members = widget.members;

    return Wrap(
      spacing: 8.0,
      runSpacing: 8.0,
      children: [
        if (members != null)
          CourseMembersChip(
            members,
            fontSize: widget.fontSize,
            iconSize: widget.iconSize,
            padding: widget.padding,
          ),
        if (outline != null) ...[
          // Doubles as the switch to this course's language when it isn't the
          // learner's target (language-switching.instructions.md).
          ContextLanguageSwitchTarget(
            contentLanguage: PLanguageStore.byLangCode(
              outline.quest.targetLanguage,
            ),
            builder: (context, canSwitch) => CourseInfoChip(
              icon: Icons.language,
              text: outline.quest.targetLanguageDisplay,
              fontSize: widget.fontSize,
              iconSize: widget.iconSize,
              padding: widget.padding,
              color: canSwitch ? Theme.of(context).pangea.warning : null,
            ),
          ),
          CourseInfoChip(
            icon: Icons.school,
            text: outline.quest.cefrLevel.title(context),
            fontSize: widget.fontSize,
            iconSize: widget.iconSize,
            padding: widget.padding,
          ),
          if (widget.showActivityCount)
            CourseInfoChip(
              icon: Icons.location_on,
              text: L10n.of(context).numActivities(
                objectiveGroupsWithActivities(
                  outline.groups,
                ).fold<int>(0, (sum, group) => sum + group.activities.length),
              ),
              fontSize: widget.fontSize,
              iconSize: widget.iconSize,
              padding: widget.padding,
            ),
        ],
      ],
    );
  }
}
