import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:matrix/matrix.dart' show User;

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_state_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_start_goals.dart';
import 'package:fluffychat/routes/chat/activity_sessions/archived_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/confirmed_role_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/coursemate_avatar_stack_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/full_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import 'package:fluffychat/routes/chat/activity_sessions/not_started_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/select_role_session_controller.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/discussions/discussion_join_cta.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/layouts/cavity_controls.dart';

class ActivitySessionButtons extends StatelessWidget {
  final ActivitySessionStartState controller;
  final ActivitySessionStateController sessionController;

  /// Mobile minimized rest: render just the CTA, snug and left-aligned
  /// under the credit row (no divider, description, centering, or heavy padding),
  /// so the minimized sheet reads as densely as the course card's compact peek.
  final bool compact;

  const ActivitySessionButtons({
    super.key,
    required this.controller,
    required this.sessionController,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = sessionController.descriptionText;
    // The goals brief a learner while they choose: the role screen, and a
    // discussion's questions before it starts. The waiting room and the
    // read-only pages leave them out (#9929).
    final goals =
        sessionController is SelectRoleSessionController ||
            sessionController is NotStartedSessionController
        ? sessionController.selectedRoleGoals
        : null;

    if (compact) {
      return _ReportsCtaHeight(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12.0, 4.0, 12.0, 12.0),
          child: _SessionCTAButtons(sessionController, compact: compact),
        ),
      );
    }

    return AnimatedSize(
      alignment: Alignment.bottomCenter,
      duration: FluffyThemes.animationDuration,
      // The goals' own reveal runs while this is still growing over the cards.
      onEnd: goals != null && goals.isNotEmpty
          ? controller.revealRoleCards
          : null,
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: theme.dividerColor)),
          color: theme.colorScheme.surface,
        ),
        padding: const EdgeInsets.all(24.0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: FluffyThemes.maxTimelineWidth,
                ),
                child: Column(
                  spacing: 16.0,
                  children: [
                    if (goals != null && goals.isNotEmpty)
                      ActivityStartGoals(
                        goals: goals,
                        completedGoalIds:
                            sessionController.selectedRoleCompletedGoalIds,
                        goalXp: switch (controller.activityRoom) {
                          final room?
                              when !CourseLanguageScope.sessionInTargetLanguage(
                                room,
                              ) =>
                            null,
                          _ => controller.goalXp,
                        },
                        onShown: controller.revealRoleCards,
                        mode:
                            controller.activity?.modeIn(
                              controller.activityRoom,
                            ) ??
                            ActivityMode.roleplay,
                      ),
                    if (description != null)
                      // A role isn't asked for until a seat can be offered, but
                      // the line is held so nothing moves when it is.
                      _HeldSpace(
                        visible:
                            sessionController is! SelectRoleSessionController ||
                            !controller.awaitingLinkedSession,
                        child: Semantics(
                          label: description,
                          enabled: false,
                          child: Text(
                            description,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    _SessionCTAButtons(sessionController, compact: compact),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The session page's call-to-action button: a full-width filled button in the
/// `primary` colour when it leads, dropping to the tonal `secondaryContainer`
/// [secondary] style for any action that follows it. Public
/// because the archived fallback body renders its own leave CTA outside this
/// footer (#8064).
class ActivitySessionCTAButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;

  /// A de-emphasized variant for any action following the single primary: a
  /// fully filled tonal (secondaryContainer) button, mirroring the mobile CTA
  /// chips — e.g. "start my own" when joining an open session leads. Under the
  /// fidelity scheme primaryContainer is the vivid brand fill, a near twin of
  /// primary, so the quieter fill is the scheme's secondary container.
  final bool secondary;

  /// An optional leading glyph — the state CTAs pass their
  /// [ActivityPinState.icon] so the row echoes the map pins' iconography.
  final IconData? icon;

  const ActivitySessionCTAButton(
    this.text,
    this.onPressed, {
    this.secondary = false,
    this.icon,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20.0),
    );
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 18.0),
          const SizedBox(width: 8.0),
        ],
        Flexible(child: Text(text, textAlign: TextAlign.center)),
      ],
    );
    // Mirror the mobile CTA chips' colour hierarchy: the single lead action is
    // the filled primary; every following action is a fully filled tonal
    // secondaryContainer button (not a bare outline).
    final scheme = theme.colorScheme;
    return ElevatedButton(
      style: ElevatedButton.styleFrom(
        backgroundColor: secondary ? scheme.secondaryContainer : scheme.primary,
        foregroundColor: secondary
            ? scheme.onSecondaryContainer
            : scheme.onPrimary,
        padding: const EdgeInsets.all(8.0),
        shape: shape,
      ),
      onPressed: onPressed,
      child: child,
    );
  }
}

/// [child], or while not [visible] only the space it takes: unseen, untappable
/// and unread.
class _HeldSpace extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _HeldSpace({required this.visible, required this.child});

  @override
  Widget build(BuildContext context) => Visibility(
    visible: visible,
    maintainSize: true,
    maintainAnimation: true,
    maintainState: true,
    child: child,
  );
}

/// The loading bar shown until buttons can be offered. It takes the space of
/// [buttons], the ones expected, so that what is above them stays put when they
/// arrive, and a tap meant for it can't land on one.
class _LoadingButtons extends StatelessWidget {
  final Widget? buttons;
  const _LoadingButtons({this.buttons});

  @override
  Widget build(BuildContext context) {
    final bar = LinearProgressIndicator(
      semanticsLabel: L10n.of(context).loadingPleaseWait,
    );
    final buttons = this.buttons;
    if (buttons == null) return bar;
    return Stack(
      alignment: Alignment.center,
      children: [
        _HeldSpace(visible: false, child: buttons),
        Positioned(left: 0, right: 0, child: bar),
      ],
    );
  }
}

class _SessionCTAButtons extends StatelessWidget {
  final ActivitySessionStateController controller;

  /// True at the minimized mobile rest — lets the not-started CTAs drop actions
  /// that don't fit (and aren't needed) in the short sheet.
  final bool compact;

  const _SessionCTAButtons(this.controller, {this.compact = false});

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;

    if (controller is SelectRoleSessionController) {
      return _SelectRoleSessionCTAButtons(controller);
    }

    if (controller is FullSessionController) {
      return _FullSessionCTAButtons(controller, compact: compact);
    }

    if (controller is NotStartedSessionController) {
      return _NotStartedSessionCTAButtons(controller, compact: compact);
    }

    if (controller is ConfirmedRoleSessionController) {
      return _ConfirmedRoleSessionCTAButtons(controller);
    }

    if (controller is ArchivedSessionController) {
      return _ArchivedSessionCTAButtons(controller);
    }

    return SizedBox();
  }
}

class _SelectRoleSessionCTAButtons extends StatelessWidget {
  final SelectRoleSessionController controller;
  const _SelectRoleSessionCTAButtons(this.controller);

  @override
  Widget build(BuildContext context) {
    // A seat may not be there, or a new session not be ready to make, so the
    // choice can't be offered yet.
    final page = controller.widget.controller;
    final waiting = page.awaitingLinkedSession || page.awaitingLaunch;
    final confirm = ActivitySessionCTAButton(
      L10n.of(context).confirm,
      !waiting && controller.canConfirmRole
          ? controller.confirmRoleSelection
          : null,
    );
    return waiting ? _LoadingButtons(buttons: confirm) : confirm;
  }
}

class _FullSessionCTAButtons extends StatelessWidget {
  final FullSessionController controller;

  /// True at the minimized mobile rest, which drops the description above
  /// these buttons.
  final bool compact;
  const _FullSessionCTAButtons(this.controller, {this.compact = false});

  @override
  Widget build(BuildContext context) {
    // Where these buttons lead depends on the course.
    if (controller.widget.controller.widget.parentPending) {
      return _LoadingButtons(
        buttons: Column(
          spacing: 16.0,
          children: [
            ActivitySessionCTAButton(L10n.of(context).returnToCourse, null),
            if (controller.isInvited)
              ActivitySessionCTAButton(L10n.of(context).openChat, null),
          ],
        ),
      );
    }

    if (controller.isInvited) {
      return Column(
        spacing: 16.0,
        children: [
          // Dismiss needs its reason in view, and the phone sheet opens
          // minimized.
          if (compact)
            Text(controller.descriptionText, textAlign: TextAlign.center),
          ActivitySessionCTAButton(
            L10n.of(context).dismiss,
            controller.dismissInvite,
          ),
          ActivitySessionCTAButton(
            L10n.of(context).openChat,
            controller.openInvitedChat,
            secondary: true,
          ),
        ],
      );
    }

    final returnButton = ActivitySessionCTAButton(
      controller.course != null
          ? L10n.of(context).returnToCourse
          : L10n.of(context).returnHome,
      controller.returnFromFullSession,
    );
    // A ping or a push led here: the learner is told why there is nothing to
    // join, and the phone sheet opens minimized.
    if (compact && controller.widget.controller.linkedSessionClosed) {
      return Column(
        spacing: 16.0,
        children: [
          Text(controller.descriptionText, textAlign: TextAlign.center),
          returnButton,
        ],
      );
    }
    return returnButton;
  }
}

class _NotStartedSessionCTAButtons extends StatelessWidget {
  final NotStartedSessionController controller;
  final bool compact;
  const _NotStartedSessionCTAButtons(this.controller, {this.compact = false});

  @override
  Widget build(BuildContext context) {
    if (controller.awaitingCourse) return _loadingChoices(context);

    final activity = controller.widget.activity;
    if (activity?.activityMode.opensSharedRoom ?? false) {
      return DiscussionJoinCta(
        course: controller.course,
        activityId: controller.widget.activityId,
        activity: activity,
      );
    }
    // Other sub-pages show a single Back button.
    if (controller.subPage != NotStartedSubPage.main) {
      return ActivitySessionCTAButton(
        L10n.of(context).back,
        controller.goBackFromSubPage,
      );
    }

    return _browseChoices(context);
  }

  /// The minimized phone sheet sizes itself to its buttons
  /// ([_ReportsCtaHeight]), so there the bar holds no space.
  Widget _loadingChoices(BuildContext context) {
    if (compact) return const _LoadingButtons();
    final l10n = L10n.of(context);
    final mode = controller.widget.activity?.activityMode;
    if (mode != null && mode.opensSharedRoom) {
      return _LoadingButtons(
        buttons: ActivitySessionCTAButton(
          l10n.joinTheDiscussion,
          null,
          icon: mode.icon,
        ),
      );
    }
    return _LoadingButtons(
      buttons: Column(
        spacing: 16.0,
        children: [
          controller.offersBot
              ? _PlayChoiceTiles(
                  playWithBot: () {},
                  playWithOthers: () {},
                  coursemates: const [],
                )
              : ActivitySessionCTAButton(
                  l10n.start,
                  null,
                  icon: ActivityPinState.available.icon,
                ),
          if (controller.expectsCompletedSessions)
            ActivitySessionCTAButton(
              l10n.mapFilterCompleted,
              null,
              icon: ActivityPinState.inProgress.icon,
            ),
        ],
      ),
    );
  }

  Widget _browseChoices(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.availableParticipants,
        controller.pickedPlayLevel,
      ]),
      builder: (context, _) {
        final availableParticipants = controller.availableParticipants.value;
        // Wait on the participant count AND the open-session summaries, so the
        // join/start choice never flashes "Start" before the sessions land.
        if (availableParticipants is AsyncLoading<int> ||
            controller.summariesLoading) {
          return _loadingChoices(context);
        }

        final int neededParticipants = controller.neededCourseParticipants;
        final bool hasEnoughParticipants = neededParticipants <= 0;

        // Not enough course participants yet — a blocking notice with its own
        // invite / pick-different actions.
        if (!hasEnoughParticipants) {
          return Column(
            spacing: 16.0,
            children: [
              Text(
                neededParticipants > 1
                    ? L10n.of(context).activityNeedsMembers(neededParticipants)
                    : L10n.of(context).activityNeedsOneMember,
                textAlign: TextAlign.center,
              ),
              // Only for learners who can actually invite — without the power
              // level the invite page just errors out (#7875).
              if (controller.canInviteToCourse)
                ActivitySessionCTAButton(
                  L10n.of(context).inviteFriendsToCourse,
                  controller.inviteToCourse,
                ),
              // Only when the sheet is roomy (maximized / web). It just leaves
              // the activity — unnecessary in the minimized map view, and it
              // wouldn't fit the short rest. Maximized it returns to the course
              // card, or closes back to the map. Primary only when it leads;
              // with invite above it, it drops to the lighter secondary.
              if (!compact)
                ActivitySessionCTAButton(
                  L10n.of(context).pickDifferentActivity,
                  controller.goToCourse,
                  secondary: controller.canInviteToCourse,
                ),
            ],
          );
        }

        // The browse CTA: the same vertical layout at every size, whether or
        // not sessions are open, so the choice never changes shape under the
        // learner. Nothing scrolls sideways; a long label wraps instead. An
        // action from the minimized phone sheet maximizes it first, since the
        // view it opens (role picker, Completed) is dropped at the minimized
        // rest; Continue is exempt, as it leaves for the chat. See
        // activity-start-page.instructions.md, "The CTA row".
        final expand = CavityControls.maybeExpandToFull(context);
        VoidCallback expandThen(VoidCallback action) => () {
          expand?.call();
          action();
        };

        return Column(
          spacing: 16.0,
          children: [
            if (controller.offersContinue) ...[
              ActivitySessionCTAButton(
                L10n.of(context).continueText,
                controller.goToJoinedActivity,
                icon: ActivityPinState.ongoingActive.icon,
              ),
            ] else ...[
              // An open session to join is the encouraged choice, so it leads
              // and "start my own" drops to a de-emphasized option; with none to
              // join, starting is the single primary action.
              // The play choice asks the level first, in its own place; the
              // sheet expands once a level is picked.
              _PlayChoice(
                controller: controller,
                expand: expand,
                child: controller.offersBot
                    ? _PlayChoiceTiles(
                        playWithBot: controller.playWithBot,
                        playWithOthers: controller.playWithHuman,
                        // Only a member list that loaded gives a true count.
                        coursemates: availableParticipants is AsyncLoaded<int>
                            ? controller.coursemates
                            : const [],
                      )
                    // A larger activity's single button joins a waiting
                    // session when there is one, so it says so; otherwise it
                    // starts a new one.
                    : controller.openSessionCount > 0
                    ? ActivitySessionCTAButton(
                        L10n.of(context).joinOpenSession,
                        controller.playWithHuman,
                        icon: ActivityPinState.joinable.icon,
                      )
                    : ActivitySessionCTAButton(
                        L10n.of(context).start,
                        controller.playWithHuman,
                        icon: ActivityPinState.available.icon,
                      ),
              ),
            ],
            // Completed sits below the start/join choice, de-emphasized, for any
            // viewer with sessions to review (see [hasCompletedSessions]).
            if (controller.hasCompletedSessions)
              ActivitySessionCTAButton(
                L10n.of(context).mapFilterCompleted,
                expandThen(controller.goToViewPage),
                secondary: true,
                icon: ActivityPinState.inProgress.icon,
              ),
          ],
        );
      },
    );
  }
}

/// A removed activity's session can't be continued or finished and no one else
/// can be invited into it, so the only action left in the footer is getting it
/// out of the chat list (#8064).
class _ArchivedSessionCTAButtons extends StatelessWidget {
  final ArchivedSessionController controller;
  const _ArchivedSessionCTAButtons(this.controller);

  @override
  Widget build(BuildContext context) {
    final page = controller.widget.controller;
    if (!page.canLeaveArchivedSession) return const SizedBox.shrink();
    return ActivitySessionCTAButton(L10n.of(context).leave, page.leaveSession);
  }
}

class _ConfirmedRoleSessionCTAButtons extends StatelessWidget {
  final ConfirmedRoleSessionController controller;
  const _ConfirmedRoleSessionCTAButtons(this.controller);

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    if (controller.sessionStarted) {
      return ActivitySessionCTAButton(
        l10n.continueText,
        controller.continueToChat,
        icon: ActivityPinState.ongoingActive.icon,
      );
    }
    // A session played by call (Hard) starts by calling a friend, and has no
    // bot to play with until playing the bot by call exists.
    final room = controller.widget.room;
    final playedByCall = room.playLevel == PlayLevel.hard;
    // Bringing people in leads; the bot is the quieter fallback at the bottom.
    return Column(
      mainAxisSize: .min,
      spacing: 16.0,
      children: [
        _WaitingStatusLine(controller),
        if (playedByCall && room.canInvite)
          ActivitySessionCTAButton(
            l10n.activityCallAFriend,
            () => showCallAFriend(context, room),
          ),
        if (controller.showInviteOptions)
          ActivitySessionCTAButton(
            l10n.inviteFriends,
            controller.inviteFriends,
          ),
        if (controller.showPingCourse)
          FutureBuilder(
            future: controller.canPingParticipants,
            builder: (context, snapshot) => ActivitySessionCTAButton(
              l10n.pingParticipants,
              snapshot.data == true ? controller.pingCourse : null,
            ),
          ),
        if (controller.showInviteOptions && !playedByCall)
          ActivitySessionCTAButton(
            l10n.playWithBot,
            controller.enablePlayWithBot ? controller.playWithBot : null,
            secondary: true,
          ),
      ],
    );
  }
}

/// The play buttons ([child]), or while the learner is asked how to play and
/// until the next step is on screen, the level tiles in the same place. It
/// grows only where a level's two lines need more height (#10120).
class _PlayChoice extends StatelessWidget {
  final NotStartedSessionController controller;
  final VoidCallback? expand;
  final Widget child;

  const _PlayChoice({
    required this.controller,
    required this.expand,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller.playLevelChoices,
      controller.pickedPlayLevel,
    ]),
    builder: (context, _) {
      final levels = controller.playLevelChoices.value;
      if (levels == null) return child;
      final picked = controller.pickedPlayLevel.value;
      final page = controller.widget.controller;
      return PopScope(
        canPop: picked != null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) controller.choosePlayLevel(null);
        },
        child: IntrinsicHeight(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _HeldSpace(visible: false, child: child),
              PlayLevelChoices(
                levels: levels,
                picked: picked,
                // The level tutorial has nothing to teach once one is picked.
                targetIdFor: picked == null ? page.playLevelTargetId : null,
                onTargetMounted: page.onTutorialSurfaceChanged,
                onChosen: (level) {
                  if (level != null) expand?.call();
                  controller.choosePlayLevel(level);
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// "Play with Pangea Bot" and "Play with others" as two equal, tall tiles —
/// a two-seat activity's main choice at every size. Playing with others sits
/// on the right, the easier reach for a right thumb. The glyph sits above the
/// label, so the label has the tile's whole width to wrap in on a narrow
/// phone, where the tile is a little smaller than on web (still room for a
/// two-line label under the glyph).
class _PlayChoiceTiles extends StatelessWidget {
  final VoidCallback playWithBot;
  final VoidCallback playWithOthers;

  /// Shown on Play with others in place of its group glyph, so the learner
  /// sees who they could play with; with none, the glyph stays.
  final List<User> coursemates;

  const _PlayChoiceTiles({
    required this.playWithBot,
    required this.playWithOthers,
    required this.coursemates,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final wide = FluffyThemes.isColumnMode(context);
    // Both glyphs sit in the same height of slot, so the two labels line up.
    final glyphSlot = wide ? 32.0 : 28.0;
    return _ChoiceTiles(
      choices: [
        (
          label: l10n.playWithBot,
          detail: null,
          glyph: _BotAvatarGlyph(size: wide ? 40.0 : 36.0, slot: glyphSlot),
          action: playWithBot,
        ),
        (
          label: l10n.playWithOthers,
          detail: null,
          glyph: SizedBox(
            height: glyphSlot,
            child: coursemates.isEmpty
                ? Icon(Icons.group_outlined, size: wide ? 28.0 : 24.0)
                : CoursemateAvatarStack(
                    coursemates: coursemates,
                    avatarSize: glyphSlot,
                    // The tiles' own fill ([_ChoiceTiles]).
                    ringColor: Theme.of(context).colorScheme.primary,
                  ),
          ),
          action: playWithOthers,
        ),
      ],
    );
  }
}

/// The level choice: the play buttons' own tiles ([_ChoiceTiles]), one per
/// level offered, its name over a few words saying what it is, filling the
/// rectangle it is given (the play buttons' place). A tap goes straight on.
class PlayLevelChoices extends StatelessWidget {
  final List<PlayLevel> levels;
  final ValueChanged<PlayLevel?> onChosen;

  /// The level picked, while what it starts is on its way.
  final PlayLevel? picked;

  /// Each tile's tutorial target id, or null where this mount is not the
  /// claimant ([TutorialTarget]): the level tutorial lights them in turn.
  final String? Function(PlayLevel level)? targetIdFor;

  /// Called once a tile's target has mounted, so the tutorial check re-asks.
  final VoidCallback? onTargetMounted;

  const PlayLevelChoices({
    super.key,
    required this.levels,
    required this.onChosen,
    this.picked,
    this.targetIdFor,
    this.onTargetMounted,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final picked = this.picked;
    return _ChoiceTiles(
      minHeight: 0,
      picked: picked == null ? null : levels.indexOf(picked),
      targetIds: [for (final level in levels) targetIdFor?.call(level)],
      onTargetMounted: onTargetMounted,
      choices: [
        for (final level in levels)
          (
            label: level.title(l10n),
            detail: level.tileLine(l10n),
            glyph: null,
            action: () => onChosen(level),
          ),
      ],
    );
  }
}

/// Equal, tall tiles side by side: the activity start page's main choice.
/// The label (and an optional glyph above it) wraps
/// rather than scrolls; an optional detail sits under it, quieter.
class _ChoiceTiles extends StatelessWidget {
  final List<
    ({String label, String? detail, Widget? glyph, VoidCallback action})
  >
  choices;

  /// Overrides the least height, for tiles filling a given rectangle.
  final double? minHeight;

  /// The choice made, by index, while what it opens is on its way: its tile
  /// stands out, and none takes another tap.
  final int? picked;

  /// Tutorial target ids, one per choice in order (null: not a target).
  final List<String?> targetIds;
  final VoidCallback? onTargetMounted;

  const _ChoiceTiles({
    required this.choices,
    this.minHeight,
    this.picked,
    this.targetIds = const [],
    this.onTargetMounted,
  });

  /// The least a tile takes; it grows (all tiles together) when a label
  /// wraps onto a second line.
  static const double _minHeight = 88.0;
  static const double _phoneMinHeight = 84.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wide = FluffyThemes.isColumnMode(context);
    final fill = scheme.primary;
    final style = ElevatedButton.styleFrom(
      backgroundColor: fill,
      disabledBackgroundColor: fill,
      foregroundColor: scheme.onPrimary,
      padding: wide
          ? const EdgeInsets.all(12.0)
          : const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12.0,
        children: [
          for (final (i, choice) in choices.indexed)
            Expanded(
              child: AnimatedOpacity(
                opacity: picked == null || picked == i ? 1.0 : 0.5,
                duration: FluffyThemes.animationDuration,
                child: _maybeTarget(
                  i < targetIds.length ? targetIds[i] : null,
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight:
                          minHeight ?? (wide ? _minHeight : _phoneMinHeight),
                    ),
                    child: MergeSemantics(
                      child: Semantics(
                        selected: picked == null ? null : picked == i,
                        child: ElevatedButton(
                          style: style,
                          onPressed: picked == null ? choice.action : null,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            spacing: wide ? 6.0 : 4.0,
                            children: [
                              ?choice.glyph,
                              Text(
                                choice.label,
                                textAlign: TextAlign.center,
                                // "Play with others" takes three at twice
                                // the text size on a narrow phone.
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: scheme.onPrimary,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              // One line on every screen: a second line
                              // would push this tile's name out of line with
                              // the other tiles', so a translation too long
                              // for it is cut.
                              if (choice.detail case final detail?)
                                Text(
                                  detail,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onPrimary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _maybeTarget(String? targetId, Widget child) => targetId == null
      ? child
      : TutorialTarget(
          targetId: targetId,
          onMounted: onTargetMounted,
          child: child,
        );
}

/// The Pangea Bot's face on a filled `primary` tile, with no avatar circle: at
/// tile size his silhouette is what reads as him. He stays brand purple, in
/// the opposite shade to the tile (`inversePrimary`: light on light mode's dark
/// tile, dark on dark mode's light one), so he never melts into the button.
class _BotAvatarGlyph extends StatelessWidget {
  final double size;

  /// The height he takes in the tile. His animation has empty space around
  /// him, which spills past this (unclipped) so he can be drawn at [size]
  /// while the label under him lines up with the next tile's.
  final double slot;

  const _BotAvatarGlyph({required this.size, required this.slot});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: slot,
    child: OverflowBox(
      minHeight: size,
      maxHeight: size,
      child: BotFace(
        width: size,
        expression: BotExpression.idle,
        forceColor: Theme.of(context).colorScheme.inversePrimary,
        // He sits in a button, so he appears in place rather than dropping
        // in.
        playEntrance: false,
      ),
    ),
  );
}

/// Tells the shell how tall the minimized sheet's CTA area is on a phone
/// ([ActivitySheetCtaHeight]), so the sheet grows to fit buttons that stack or
/// wrap. It reports after every layout rather than every build: the buttons
/// arrive in a builder below it, which rebuilds without rebuilding this.
class _ReportsCtaHeight extends SingleChildRenderObjectWidget {
  const _ReportsCtaHeight({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportsCtaHeight(reports: !FluffyThemes.isColumnMode(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReportsCtaHeight renderObject,
  ) => renderObject.reports = !FluffyThemes.isColumnMode(context);
}

class _RenderReportsCtaHeight extends RenderProxyBox {
  _RenderReportsCtaHeight({required this.reports});

  bool reports;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    // The loading bar is shorter than any real set of buttons, and shows only
    // until they land. Reporting it would shrink the sheet just to grow it
    // back, so it is never reported.
    if (height < ActivitySheetCtaHeight.defaultHeight) return;
    if (!reports || height == _reported) return;
    _reported = height;
    // The shell rebuilds on it, which can't happen mid-layout.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ActivitySheetCtaHeight.set(height),
    );
  }
}

/// The waiting room's status line: how long until Pangea Bot takes the open
/// seat, or else how long this session has waited, and how many coursemates
/// are online right now.
class _WaitingStatusLine extends StatelessWidget {
  final ConfirmedRoleSessionController controller;

  const _WaitingStatusLine(this.controller);

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final style = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16.0,
      runSpacing: 8.0,
      children: [
        ValueListenableBuilder(
          valueListenable: controller.clock,
          builder: (context, now, _) {
            final botJoinsAt = controller.botJoinsAt;
            final since = controller.waitingSince;
            final IconData icon;
            final String text;
            if (botJoinsAt != null) {
              // The bot's sweep runs every few minutes, so it can join a
              // little after the hour.
              final left = botJoinsAt.difference(now);
              icon = Icons.smart_toy_outlined;
              text = left > Duration.zero
                  ? l10n.botJoinsIn(formatCallDuration(left))
                  : l10n.botIsJoining;
            } else if (since != null) {
              icon = Icons.schedule;
              text = l10n.waitingFor(formatCallDuration(now.difference(since)));
            } else {
              return const SizedBox.shrink();
            }
            return Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4.0,
              children: [
                Icon(icon, size: 16.0, color: style?.color),
                Text(text, style: style),
              ],
            );
          },
        ),
        ListenableBuilder(
          listenable: Listenable.merge([
            controller.coursemateIds,
            controller.presence,
          ]),
          builder: (context, _) {
            if (controller.coursemateIds.value == null) {
              return const SizedBox.shrink();
            }
            final count = controller.onlineCoursemateCount;
            return Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6.0,
              children: [
                Icon(
                  Icons.circle,
                  size: 10.0,
                  color: count > 0
                      ? theme.pangea.success
                      : theme.colorScheme.outline,
                ),
                Flexible(
                  child: Text(
                    l10n.onlineInCourse(
                      count,
                      controller.course?.getLocalizedDisplayname(
                            MatrixLocals(l10n),
                          ) ??
                          '',
                    ),
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
