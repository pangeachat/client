import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat_details/course_header_actions.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/world/left_panel/floor_chevron.dart';
import 'package:fluffychat/routes/world/panel_header.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The miniature course overview shown while a course is selected and its
/// panel is closed (#8736): the course panel's header with the panel shut —
/// the same [PanelHeader] chrome, the course's name, its two header actions
/// ([CourseHeaderActions]) and, trailing them, the same chevron the open card
/// carries, one rotation apart ([ChevronToggle]) — over the course's progress
/// bar at the header's content inset ([CoursePeekProgressBar]). It is the
/// course panel's FLOOR, drawn in that panel's own slot in the left column, so
/// it is already the card's width and the card grows out of it and shrinks back
/// into it ([CourseCardReveal]) — the two states read as one surface changing
/// height rather than two widgets swapping (#8866), and nothing open beside the
/// course moves when it changes state (#9037).
///
/// It exists so the scoped map always says WHICH course it is scoped to: with
/// the card closed the only signal was the rail's course highlight, easy to
/// miss, and a learner could start a course activity thinking they were on the
/// world map. It is deliberately **not closeable** — the course context is
/// what it reports, and `?c=` is cleared by the World control, not here — and
/// tapping it anywhere but its actions reopens the course card, whose own
/// header collapses it back the same way ([SpaceDetailsHeader], #8909).
///
/// **Wide only** (#8816). Narrow has no bar at all: the course panel there is
/// always mounted at least at its peek, and that peek is this same header in
/// this same place, so a bar would duplicate the panel it points at. See
/// world-map.instructions.md → The course context bar.
///
/// Owns its own [QuestObjectivesLoader] rather than borrowing the card's:
/// the card is not built while this is, so there is none to borrow.
/// Both read the same cached outline + shared progression, so the two can't
/// disagree about the star totals (quests.instructions.md).
class CourseContextBar extends StatefulWidget {
  final String spaceId;

  /// Browse-order key for the bar's semantic container — the map view passes
  /// [WorkspaceOrder.mapChrome] (#8755); the shell's single-column floating bar
  /// passes none.
  final SemanticsSortKey? sortKey;

  /// Whether the bar carries the course's share / focus-on-map actions.
  final bool showActions;

  const CourseContextBar({
    required this.spaceId,
    this.sortKey,
    this.showActions = true,
    super.key,
  });

  /// The space under the stars, closing the card at the height they
  /// need to breathe.
  static const double bottomInset = 6.0;

  /// The bar's height on wide at the default text size, stated from its parts: the panel header, the
  /// card body's top inset, the stars and name, and [bottomInset]. The course
  /// card's reveal starts and ends at exactly this ([CourseCardReveal]), which
  /// is what lets the bar take over from the card without a visible jump.
  static const double height =
      PanelHeader.wideHeight + CourseItineraryPeek.height + bottomInset;

  /// [height] at the device's text size.
  static double heightOf(BuildContext context) =>
      height +
      PanelHeader.wideTextGrowth(context) +
      ObjectiveStarRow.textGrowth(context);

  @override
  State<CourseContextBar> createState() => _CourseContextBarState();
}

class _CourseContextBarState extends State<CourseContextBar> {
  late final QuestObjectivesLoader _objectivesProvider;

  Room? get _room => Matrix.of(context).client.getRoomById(widget.spaceId);

  /// The course the loaded outline belongs to. Loaded in `initState` when the
  /// room is there — collapsing the card mounts this bar over the outline the
  /// card just read, which then draws on the first frame (#10221) — and
  /// re-checked on every build, because the course can also arrive late: a
  /// new `?c=` over a column that stays empty keeps this bar mounted, and a
  /// cold link resolves `?c=` before the sync that brings the room. A plan
  /// that arrives after its room, or is replaced, the loader reloads on its
  /// own (#9875).
  String? _loadedFor;

  @override
  void initState() {
    super.initState();
    _objectivesProvider = QuestObjectivesLoader(
      client: Matrix.of(context).client,
    );
    final room = _room;
    if (room != null) _loadOutline(room);
  }

  @override
  void dispose() {
    _objectivesProvider.dispose();
    super.dispose();
  }

  void _loadOutline(Room room) {
    _loadedFor = room.id;
    _objectivesProvider.loadOutline(
      room.coursePlan?.uuid,
      courseRoomId: room.id,
    );
  }

  /// A course that arrived after the first frame. Post-frame because this
  /// runs from `build`: [loadOutline] seats its state synchronously, and
  /// notifying the progress bar's listeners mid-build is a
  /// setState-during-build. The course scope cannot wait that long — this
  /// very build reads the progress — so it is set here, now.
  void _ensureOutline(Room room) {
    if (_loadedFor == room.id) return;
    _loadedFor = room.id;
    _objectivesProvider.scopeToCourse(room.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadOutline(room);
    });
  }

  /// Reopen the course card over the same `?c=` context — the whole point of
  /// the bar being tappable.
  void _openCourse() =>
      context.go(WorkspaceNav.openCourseTab(GoRouterState.of(context).uri));

  @override
  Widget build(BuildContext context) {
    final room = _room;
    // Nothing to name yet — a `?c=` from a cold link, before the sync that
    // brings its room. The stream rebuilds this the moment the room lands.
    if (room == null) {
      return StreamBuilder(
        stream: Matrix.of(context).client.onSync.stream,
        builder: (context, _) => const SizedBox.shrink(),
      );
    }
    _ensureOutline(room);
    final theme = Theme.of(context);
    final name = room.getLocalizedDisplayname(MatrixLocals(L10n.of(context)));
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppConfig.borderRadius),
    );

    // A named GROUP, not a button. The bar holds controls of its own — the
    // share action, the chevron — and a button that contains announced
    // children is invalid nesting that assistive tech walks straight past:
    // the cursor went from the map's zoom control to the star track inside
    // here, and the whole-surface "Go to course" button was never a stop at
    // all. So the surface tap is pointer-only (below) and the chevron is the
    // one announced control, exactly as in the open card.
    return Semantics(
      label: L10n.of(context).goToCourse(name),
      sortKey: widget.sortKey,
      container: true,
      child: Material(
        elevation: 4,
        color: theme.colorScheme.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        // Tapping anywhere reopens the card, but for POINTERS only: it is a
        // second hit area for the chevron's own action, so it announces
        // nothing and takes no focus. A focusable node with no name would be
        // an invisible dead stop for a keyboard user (2.4.7), and an
        // announced one would read this same tap twice.
        child: InkWell(
          onTap: _openCourse,
          customBorder: shape,
          excludeFromSemantics: true,
          canRequestFocus: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The open panel's own header chrome, so title, actions and
              // chevron sit exactly where the card's do (#8866). The name
              // rides the bar's semantics label above; PanelHeader excludes
              // its title from semantics already.
              PanelHeader(
                // REVIEW MOCK-UP: the open card's X, in the same place:
                // leaves the course for home.
                leading: IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: () => context.go(PRoutes.world),
                ),
                title: name,
                titleWidget: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.showActions)
                      CourseHeaderActions(
                        room: room,
                        objectivesProvider: _objectivesProvider,
                      ),
                    // The panel header's chevron, in the same trailing slot
                    // and one rotation apart. Wide follows the disclosure
                    // convention, so this points DOWN to say it reveals the
                    // card and the open panel's points UP to say it hides it
                    // again (#8816). It is also the bar's one announced,
                    // focusable control, carrying the collapsed state the
                    // open card's chevron carries expanded — so a screen
                    // reader hears the same control in both states.
                    ChevronToggle(
                      expanded: false,
                      onTap: _openCourse,
                      meaning: ChevronMeaning.disclosure,
                    ),
                  ],
                ),
              ),
              Padding(
                // REVIEW MOCK-UP: the stars sit close under the header.
                padding: const EdgeInsets.only(
                  bottom: CourseContextBar.bottomInset,
                ),
                child: CoursePeekProgressBar(
                  objectivesProvider: _objectivesProvider,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
