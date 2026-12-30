import 'dart:math';
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/navigation/app_section.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/pangea_icon_button.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card.dart';
import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/widgets/layouts/cavity_controls.dart';
import 'package:fluffychat/widgets/layouts/mobile_course_slot.dart';

/// The cavity's resting heights, as a fraction of [MobileNavWidget.maxHeightFraction]:
/// rail-only, roughly half the growth bound, or the full bound.
enum NavCavityHeight { collapsed, half, full }

/// Single-column bottom chrome (world_v2): one floating rounded-corner box
/// anchored to the bottom of the safe area, combining the 4-item nav rail
/// (World / Chats / Courses / course shortcut) with an expandable cavity above
/// it that hosts the active section or course card. Replaces the old
/// `MobileBottomNav` + `MobileCourseSheet` pair with the single widget the
/// design calls for. See "Single-column bottom nav" in `routing.instructions.md`.
/// Figma: [component](https://www.figma.com/design/n2qX4WsnVhYqT2KV6pMVbl/Everything-outside-of-Chat?node-id=13126-42905); the four
/// rail items opened: [World](https://www.figma.com/design/n2qX4WsnVhYqT2KV6pMVbl/Everything-outside-of-Chat?node-id=13369-63515),
/// [Chat list](https://www.figma.com/design/n2qX4WsnVhYqT2KV6pMVbl/Everything-outside-of-Chat?node-id=13394-61038),
/// [Courses list](https://www.figma.com/design/n2qX4WsnVhYqT2KV6pMVbl/Everything-outside-of-Chat?node-id=13394-61048),
/// [Active course](https://www.figma.com/design/n2qX4WsnVhYqT2KV6pMVbl/Everything-outside-of-Chat?node-id=13394-61069).
///
/// This widget is purely presentational: it reports taps and drag-driven
/// height changes upward, and the shell (via [onSectionTap]) is the one that
/// actually navigates. The cavity adds only the drag handle — every hosted
/// surface brings its own header and close/back affordance. The rail row
/// stays visible and tappable at every cavity height. Mount it
/// `Positioned.fill`: the widget bottom-aligns its own box, and its
/// tap-outside barrier needs the whole screen to collapse on a map tap.
class MobileNavWidget extends StatefulWidget {
  /// Which rail item is highlighted — computed by the shell (`sectionFor`).
  final AppSection activeSection;

  /// The 4th rail item's visual (an add-course icon, a single course avatar,
  /// or the most-recently-opened course avatar) — resolved by the shell.
  final Widget? courseShortcutIcon;

  /// Whether the 4th rail item is drawn at all. Off for a managed student with
  /// no course and no way to add one: the app hides what a student may not
  /// use rather than showing it locked (managed-accounts.instructions.md).
  final bool showCourseShortcut;

  /// Semantic label / tooltip for the course shortcut.
  final String courseShortcutLabel;

  /// Whether the Courses item is drawn. Off for a managed student who cannot
  /// join other courses and has fewer than 3: the list would only repeat their
  /// courses (managed-accounts.instructions.md).
  final bool showCoursesItem;

  /// A second course drawn after the shortcut, for that student with two
  /// courses, so each course has its own slot in the Courses list's order.
  final MobileCourseSlot? secondCourseSlot;

  /// The shortcut's course is the active workspace context: the shortcut gets
  /// the highlight and the Courses item stays unlit (mirrors the web rail
  /// highlighting the specific course avatar over the section icon).
  final bool courseShortcutSelected;

  final VoidCallback onCourseShortcutTap;

  /// World / Chats / Courses rail taps. The shell performs the actual token
  /// navigation (`WorkspaceNav.setSection`, etc).
  final void Function(AppSection section) onSectionTap;

  /// Wraps the Chats rail item with the all-chats unread badge, so the narrow
  /// tab carries the same count the web rail's Chats item wears (#8129).
  /// Injected by the shell — which owns the Matrix lookups and the sync-driven
  /// rebuilds — so this widget stays presentational. Null renders the plain
  /// button.
  final Widget Function(Widget child)? chatsBadgeBuilder;

  /// Wraps the Courses rail item with the number of the courses the bar gives
  /// no slot of their own, so what waits in them, a pending invitation
  /// included, is visible without opening the hub (#8190). Injected by
  /// the shell for the same reason as [chatsBadgeBuilder]. Null renders the
  /// plain button.
  final Widget Function(Widget child)? coursesBadgeBuilder;

  /// The open section/course content hosted in the cavity. Null means nothing
  /// is cavity-hosted (rail-only, no matter the last height).
  final Widget? cavityChild;

  /// Which rail item's OWN surface the cavity hosts — [AppSection.chats] for
  /// the chat list, [AppSection.courses] for the add-course hub, null for
  /// anything else (a course sheet, an activity plan). Drives the
  /// tap-the-active-item toggle: [activeSection] alone can't, because the
  /// highlight resolves a whole course context to Courses while the cavity
  /// hosts a specific course, and the Courses tap must then NAVIGATE to the
  /// hub, not toggle the course sheet (#7537).
  final AppSection? cavitySection;

  /// True when the cavity hosts the shortcut's own course sheet: the shortcut
  /// tap then toggles collapse/re-expand instead of a same-URL no-op (#7537).
  final bool courseShortcutHostsCavity;

  /// Height-memory identity for the current [cavityChild]: a course space id,
  /// or a fixed key like `'chats'` / `'courses'`. A different key opens at its
  /// own default rather than inheriting the previous key's height.
  final String? cavityKey;

  /// The active COURSE context (`?c=` / `activeSpaceId`), or null when the
  /// workspace isn't course-scoped. This is what says a course is still "open":
  /// a chat or an activity opened from a course keeps the same context (only the
  /// cavity — hence [cavityKey] — swaps), and even closing the course card keeps
  /// it; the context leaves a course only via World or choosing another course
  /// (routing.instructions.md → The course context: closing a panel never
  /// resets scope). A course's
  /// remembered height is forgotten exactly when the context leaves it, so
  /// sub-navigation preserves it (#7332) while a genuinely fresh course open
  /// starts at peek (#7609). See [didUpdateWidget].
  final String? cavityContextId;

  /// True for a course card (opens at a small peek by default); false for a
  /// section (opens at half by default).
  final bool cavityDefaultsToPeek;

  /// True for a surface whose content is unrelated to the map behind it (the
  /// add-course subpages: start my own / browse public / a course preview) —
  /// it opens at FULL height so the sheet, not the map, leads (#8659).
  /// Mutually exclusive with [cavityDefaultsToPeek]; peek wins if both are set.
  final bool cavityDefaultsToFull;

  /// Upper growth bound for the cavity, as a fraction of the screen height,
  /// computed by the shell (so the search bar + analytics bar stay visible
  /// above it at full height).
  final double maxHeightFraction;

  /// Content-fit height for the DEFAULT (half) rest state, in pixels: the
  /// cavity opens just tall enough to show all of its content, capped by
  /// [maxHeightFraction] (the chats sheet shows all its chats by default).
  /// Null keeps the plain half-of-max default. The
  /// full state is unaffected — dragging up still grows to the cap.
  final double? preferredCavityHeightPx;

  /// Rendered directly above the rounded box (outside it, small gap), riding
  /// the widget's expansion for free — the floating search bar's slot
  /// (routing.instructions.md → Single-column search bar). Null renders
  /// nothing. It marks its own drawn parts as drawn over the map
  /// ([MapPinObstacle]); this widget marks only the rounded box (#10319).
  final Widget? topAttachment;

  /// Draws [topAttachment] only while the cavity rests collapsed (a course at
  /// its peek, or no cavity). For an attachment about the map above the box,
  /// such as a course map's empty-view notice: a sheet drawn taller leaves
  /// too little map for it to be about, and no room above for it to sit in
  /// (#10372).
  final bool topAttachmentWhileCollapsedOnly;

  /// When non-null, a dismissal gesture — dragging the sheet fully down (and,
  /// unless [mapStaysLive], tapping outside it) — CLOSES the hosted surface
  /// (the shell navigates its token away) instead of the ephemeral collapse.
  /// Wired for the activity plan sheet, where dismissing must also clear the
  /// map's activity focus (#7614; world-map.instructions.md — focus is
  /// cleared by closing the plan or focusing another activity). Null keeps
  /// collapse-not-close, the design for section sheets and the course card.
  final VoidCallback? onDismissed;

  /// The map stays interactive around this cavity: no tap-outside barrier is
  /// mounted, so taps, pans, and pinches in the exposed map area fall through
  /// to the map below — tapping another pin selects it directly, and panning
  /// never collapses or dismisses the sheet. Wired for the map-ground
  /// cavities (the activity plan and the course card), where the map is the
  /// ground the sheet rides over; dismissal is the drag-down handle or the
  /// sheet's own close control. Section sheets (chats, the hub) keep the
  /// barrier: tap-outside collapse is their whole dismissal model.
  final bool mapStaysLive;

  /// Reports whether the hosted cavity is settled at its FULL height, so the
  /// shell can drop the floating search bar over a full course sheet and hand
  /// that reserved strip to the course content (#7697). Latched to the settled
  /// rest state — it deliberately does NOT toggle mid-drag, so the reserved
  /// height (and thus the drag's coordinate space) stays stable while the
  /// finger moves.
  ///
  /// LEVEL-triggered, not edge-triggered: the latched value is re-sent after
  /// every frame, including the first frame of a fresh mount. Consumers must
  /// dedupe (#8247 — the shell's consumer is a process-global the shell reads
  /// even when this widget is gone, so the live State has to keep asserting it
  /// rather than assume a previous instance left it false).
  final ValueChanged<bool>? onCavityFullChanged;

  /// A tap on the hosted surface's dead space (not a button) expands the cavity
  /// to full — the same tap-to-expand a course peek has, extended to the
  /// activity plan's minimized rest so a map explorer can open the full page
  /// with a tap as well as a drag. Only meaningful below full. See
  /// activity-start-page.instructions.md.
  final bool tapBodyExpands;

  /// Hide the 4-item nav rail so the hosted surface OWNS the whole rounded
  /// container. Wired for the activity plan: its nav items don't apply while a
  /// map explorer is looking at an activity, so the sheet covers them and its
  /// own close control (the app-bar X/back) is the way out — dismissing the
  /// cavity brings the rail back. Section sheets keep the rail so the learner
  /// can keep navigating. See activity-start-page.instructions.md.
  final bool hideRail;

  /// The keyboard's overlap BEYOND the bottom safe area, computed by the shell
  /// (which reads `viewInsets` above its Scaffold — a resizing Scaffold hides it
  /// from the body — and nets out the home-indicator inset the SafeArea stops
  /// reserving once the keyboard covers it). Trimmed from the cavity —
  /// INSTANTLY, not through the rest-height animation — so the top holds its
  /// position the whole time the keyboard opens: no jump-then-readjust, and no
  /// settle a few pt low (#7754). Zero when no keyboard is up.
  final double keyboardInset;

  /// Whether this cavity persists its rest height across opens (the static
  /// [_heightByKey] memory that lets a course/chats sheet reopen at the size the
  /// learner left it). False for the activity plan: its open stop is
  /// deterministic — every open re-derives to the default (minimized), and a
  /// manual drag/expand is never remembered — so a maximized activity can't
  /// carry that height into a later reopen (activity-start-page.instructions.md).
  final bool rememberHeight;

  const MobileNavWidget({
    required this.activeSection,
    this.courseShortcutIcon,
    this.showCourseShortcut = true,
    this.showCoursesItem = true,
    this.secondCourseSlot,
    required this.courseShortcutLabel,
    this.courseShortcutSelected = false,
    required this.onCourseShortcutTap,
    required this.onSectionTap,
    this.chatsBadgeBuilder,
    this.coursesBadgeBuilder,
    this.cavityChild,
    this.cavitySection,
    this.courseShortcutHostsCavity = false,
    this.cavityKey,
    this.cavityContextId,
    this.cavityDefaultsToPeek = false,
    this.cavityDefaultsToFull = false,
    required this.maxHeightFraction,
    this.preferredCavityHeightPx,
    this.topAttachment,
    this.topAttachmentWhileCollapsedOnly = false,
    this.onDismissed,
    this.mapStaysLive = false,
    this.onCavityFullChanged,
    this.tapBodyExpands = false,
    this.hideRail = false,
    this.keyboardInset = 0.0,
    this.rememberHeight = true,
    super.key,
  });

  /// The rail row's fixed height — the box below the cavity. Public because
  /// [maxHeightFraction] caps the CAVITY only; the shell must add this (plus
  /// its own margins) when reserving vertical space, or a fully-expanded
  /// widget overshoots the reservation by exactly this much.
  static const double railRowHeight = 64.0;

  /// Last settled height per [cavityKey], surviving disposal when a full-screen
  /// surface (a live chat, an activity) mounts over this widget — mirrors
  /// `MobileCourseSheet._expandedBySheet` (#7332), generalized to any section
  /// or course key and to three rest states instead of two. A course entry is
  /// dropped when the course CONTEXT leaves it (World / a different course), so a
  /// fresh course open starts at peek (#7609; [didUpdateWidget]) while opening a
  /// chat or activity from the course — or a chat that only disposes this widget
  /// — keeps the context and restores the height on return (#7332). Section keys
  /// persist for the session (#7510).
  static final Map<String, NavCavityHeight> _heightByKey = {};

  @visibleForTesting
  static void resetHeightMemoryForTest() => _heightByKey.clear();

  @override
  State<MobileNavWidget> createState() => _MobileNavWidgetState();
}

class _MobileNavWidgetState extends State<MobileNavWidget> {
  static const double _railHeight = MobileNavWidget.railRowHeight;

  /// Anchors the cavity's outer sizing box — the box whose height is the
  /// animated rest height MINUS the (instant) keyboard trim. Tests read its
  /// rendered height to assert the keyboard behaviour (#7754).
  static const Key _cavityBoxKey = ValueKey('navCavityBox');

  /// The collapsed peek height for a course sheet (the only cavity that
  /// peeks): the drag handle and the card's header ([_peekChrome]), then the
  /// collapsed course's body ([CourseItineraryPeek]) — its stars, the Can-Do
  /// on show and its progress bar. The body this leaves the card stays under
  /// the card's compact threshold (`compactCardMaxHeight` in
  /// space_details_content.dart), so the card renders only that and never
  /// overflows; its sections slide in as the learner drags up (#7597). It
  /// grows with the Can-Do's line at large text sizes.
  static const double _peekChrome = 86.0;
  static const double _peekHeight = _peekChrome + CourseItineraryPeek.height;
  static const Duration _animationDuration = Duration(milliseconds: 320);

  /// True while a finger is moving the sheet, so the height follows it at
  /// once and is not eased toward each new position.
  bool _dragging = false;

  /// The height the hosted surface was last laid out at while open, kept so
  /// it holds its shape while the sheet closes over it.
  double _lastOpenLayoutPx = 0.0;

  /// The least the keyboard trim may leave of an OPEN cavity — the drag handle
  /// plus one text-field row. Trimming past it drops the hosted surface
  /// entirely (see `showContent` in [build]), and whatever interaction summoned
  /// the keyboard dies with it: a focused field's node is disposed, which
  /// closes the keyboard, which un-trims the cavity, which remounts the field —
  /// the #8072 loop where a tapped input deselects itself. The floor is
  /// UNCONDITIONAL (any open cavity, any keyboard) because the keyboard's owner
  /// can sit outside the cavity's focus subtree while its anchor sits inside:
  /// a hosted dropdown opens an overlay-route menu whose search field summons
  /// the keyboard, and gating the floor on in-cavity focus let the trim unmount
  /// the menu's anchor and dismiss it (#8072 reopened). The trim itself
  /// (#7754) still absorbs everything above the floor.
  static const double _keyboardFloor = 96.0;

  /// The rest stop the cavity currently sits at. Non-null means the drawn
  /// fraction is DERIVED from this each build ([_currentFraction]), so it
  /// tracks the live max height and content-fit hint — a cold mount, a
  /// viewport change, or a chat arriving while the sheet rests all resolve
  /// against fresh numbers. Null while the fraction is ad hoc (mid-drag, or
  /// an ephemeral tap-outside collapse), where [_fraction] holds the value.
  NavCavityHeight? _restState;

  /// Ad-hoc fraction, meaningful only while [_restState] is null.
  double _fraction = 0.0;
  double? _dragStartFraction;

  /// Whether the cavity is settled at full height, LATCHED across drags: it
  /// flips only when the sheet settles at a rest stop ([_openAt]) or the cavity
  /// opens / closes / changes key — never on the transient null rest state
  /// mid-drag. That keeps the shell's search-bar reservation (#7697) from
  /// thrashing (and the box from jumping) while the finger is dragging.
  bool _fullLatched = false;

  /// Something inside [MobileNavWidget.cavityChild] holds focus — in practice a
  /// text input the learner just tapped. Drives the grow-to-full below. (The
  /// [_keyboardFloor] deliberately does NOT depend on this: focus can live in
  /// an overlay route — a dropdown's menu — that is not a cavity descendant.)
  bool _cavityHasFocus = false;

  /// The grow-to-full has already fired for the current focus/keyboard episode,
  /// so a later rebuild does not undo a height the learner chose by dragging
  /// while the keyboard is still up. Cleared when focus or the keyboard leaves.
  bool _grewForKeyboard = false;

  /// Whether the cavity sits above its rest floor, published to the hosted
  /// surface so a floor cavity's chevron can rotate to say which way it goes
  /// ([CavityControls.expanded], #8816). Tracks the SETTLED rest stop rather
  /// than the live drag, so the icon never flickers mid-gesture.
  final ValueNotifier<bool> _expanded = ValueNotifier<bool>(false);

  /// Safe during a build, as in [didUpdateWidget]: every listener is below this
  /// widget, so the same build reaches it.
  void _publishExpanded() {
    _expanded.value =
        _restState != null && _restState != NavCavityHeight.collapsed;
  }

  @override
  void initState() {
    super.initState();
    _restState = _restoreHeight();
    _fullLatched = _restState == NavCavityHeight.full;
    _publishExpanded();
  }

  @override
  void dispose() {
    _expanded.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MobileNavWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    final openedNow =
        oldWidget.cavityChild == null && widget.cavityChild != null;
    final closedNow =
        oldWidget.cavityChild != null && widget.cavityChild == null;
    final keyChanged =
        widget.cavityChild != null && oldWidget.cavityKey != widget.cavityKey;
    // A course and its own pages (Invite, Edit) share a key, but only the
    // course has a visible small height.
    final peekChanged =
        widget.cavityChild != null &&
        oldWidget.cavityDefaultsToPeek != widget.cavityDefaultsToPeek;

    // Forget a course's remembered height exactly when the course CONTEXT leaves
    // it — i.e. World or choosing a different course, the only two things that
    // reset scope (routing.instructions.md). That is the deterministic fresh
    // open (#7609). Everything that keeps the context — opening a chat or an
    // activity from the course, or even closing the course card — is still the
    // same course "open", so its height is preserved (#7332). Keyed by the OLD
    // context (== the leaving course's [cavityKey]); a chat covering the course
    // instead DISPOSES the widget with the context unchanged, so nothing is
    // cleared and the height is restored on return.
    final contextLeft =
        oldWidget.cavityContextId != null &&
        oldWidget.cavityContextId != widget.cavityContextId;
    if (contextLeft) {
      MobileNavWidget._heightByKey.remove(oldWidget.cavityContextId);
    }

    if (closedNow) {
      setState(() {
        _restState = null;
        _fraction = 0.0;
      });
      _fullLatched = false;
      _publishExpanded();
    } else if (openedNow || keyChanged || peekChanged) {
      final restored = _restoreHeight();
      setState(() => _restState = restored);
      _fullLatched = restored == NavCavityHeight.full;
      _publishExpanded();
    }
    // The keyboard arrives a frame or two after the focus that summoned it, so
    // this — not [_onCavityFocusChanged] alone — is where the grow usually
    // fires.
    _growForKeyboardIfNeeded();
    // A preferredCavityHeightPx change needs no handling: a resting sheet
    // derives its fraction from the current hint every build.
  }

  void _onCavityFocusChanged(bool hasFocus) {
    if (!mounted || _cavityHasFocus == hasFocus) return;
    setState(() => _cavityHasFocus = hasFocus);
    _growForKeyboardIfNeeded();
  }

  /// Grow the cavity to full while a hosted input holds focus and the software
  /// keyboard is up. At peek — or at a short content-fit half — the keyboard
  /// covers the whole cavity, leaving the learner typing into a field they
  /// cannot see, so full (the most room the widget has) is the only height that
  /// works. It mirrors the peek's own tap-to-expand (#7609), which a text
  /// field's tap otherwise claims for itself. Deliberately NOT remembered: the
  /// keyboard picked this height, not the learner, so the next open still uses
  /// the height they left it at (#7332, #7510). #8072.
  void _growForKeyboardIfNeeded() {
    if (!_cavityHasFocus || widget.keyboardInset <= 0) {
      _grewForKeyboard = false;
      return;
    }
    if (_grewForKeyboard ||
        widget.cavityChild == null ||
        _restState == NavCavityHeight.full) {
      return;
    }
    _grewForKeyboard = true;
    _openAt(NavCavityHeight.full, remember: false);
  }

  /// The fraction actually drawn this frame: derived from the rest state
  /// against the last-known max height, or the ad-hoc [_fraction] mid-drag.
  double get _currentFraction => switch (_restState) {
    null => _fraction,
    final rest => _fractionForState(rest, _lastMaxHeightPx),
  };

  NavCavityHeight _restoreHeight() {
    // Restore the height this cavity was left at. For a course (peek) cavity this
    // is what bridges a chat opening over it and closing: the widget is DISPOSED
    // then freshly mounted, and the static [_heightByKey] is the only survivor,
    // so the course reopens at the size the learner left it (#7332). A genuine
    // close FORGETS the entry ([didUpdateWidget]), so a fresh open with no stored
    // height falls back to the peek default — the deterministic entry state
    // (#7609). Section sheets read the same memory (#7510).
    // A non-remembering cavity (the activity plan) ignores the stored height and
    // always re-derives its default, so every open is deterministic.
    if (!widget.rememberHeight) return _defaultHeight();
    final key = widget.cavityKey;
    if (key == null) return NavCavityHeight.collapsed;
    final remembered = MobileNavWidget._heightByKey[key];
    // Collapsed is the course's small height; its pages have none, so there it
    // would open them at 0px.
    if (remembered == null ||
        (remembered == NavCavityHeight.collapsed &&
            !widget.cavityDefaultsToPeek)) {
      return _defaultHeight();
    }
    return remembered;
  }

  NavCavityHeight _defaultHeight() {
    if (widget.cavityDefaultsToPeek) return NavCavityHeight.collapsed;
    if (widget.cavityDefaultsToFull) return NavCavityHeight.full;
    return NavCavityHeight.half;
  }

  void _remember(NavCavityHeight height) {
    // The activity plan never persists its height (see [rememberHeight]).
    if (!widget.rememberHeight) return;
    final key = widget.cavityKey;
    if (key == null) return;
    // Dragging a SECTION sheet fully down is a dismissal, not a height
    // preference: collapsed renders 0px there (no handle left to grab), so
    // persisting it would make every reopen arrive already-dismissed and
    // stuck (#7510). The sheet still collapses now; the memory just keeps
    // the last real height for the reopen. A peek cavity's collapsed IS a
    // visible, draggable rest height (the 128px peek), so it is remembered
    // like any other — dragging a course down to peek and returning from a
    // chat must restore the peek, not a stale expanded height (#7332).
    if (height == NavCavityHeight.collapsed && !widget.cavityDefaultsToPeek) {
      return;
    }
    MobileNavWidget._heightByKey[key] = height;
  }

  /// The peek height (course default) is a small static inset, like
  /// `MobileCourseSheet`'s 240px peek — not zero, so the header + a little
  /// content shows, but well short of half.
  double _peekFraction(double maxHeightPx) {
    if (maxHeightPx <= 0) return 0.2;
    final height = _peekHeight + MissionCard.statementTextGrowth(context);
    return (height / maxHeightPx).clamp(0.05, 0.9);
  }

  double _fractionForState(NavCavityHeight height, double maxHeightPx) {
    switch (height) {
      case NavCavityHeight.collapsed:
        return widget.cavityDefaultsToPeek ? _peekFraction(maxHeightPx) : 0.0;
      case NavCavityHeight.half:
        // Content-fit when the shell provided one: just tall enough to show
        // everything (a short chat list yields a short sheet), capped at the
        // max. The state keeps its name — it is still the default rest stop
        // between collapsed and full.
        final preferred = widget.preferredCavityHeightPx;
        if (preferred != null && maxHeightPx > 0) {
          return (preferred / maxHeightPx).clamp(0.1, 1.0);
        }
        if (!widget.cavityDefaultsToPeek) return 0.5;
        // On a short screen, or at a large text size, the peek can be taller
        // than half, and the stop never rests under the floor a drag stops
        // at. A half that shows less than [_minHalfGain] more than the peek
        // is not a stop of its own either: the course page does not fit in
        // it, so it showed the peek over a blank band. There the two are one
        // stop, the peek ([_halfIsPeek]).
        final peek = _peekFraction(maxHeightPx);
        return 0.5 * maxHeightPx - peek * maxHeightPx >= _minHalfGain
            ? 0.5
            : peek;
      case NavCavityHeight.full:
        return 1.0;
    }
  }

  // Resolved lazily against the current context in build(); stored here so
  // gesture callbacks (no BuildContext dependency) can reuse the last-known
  // value between frames.
  double _lastMaxHeightPx = 0.0;

  /// How much more than the peek a course's half stop must show, in pixels,
  /// to be a stop of its own.
  static const double _minHalfGain = 120.0;

  /// The sheet's height as last drawn, on its way to a rest stop or at it.
  /// Null with no sheet.
  double? _drawnCavityPx;

  /// Whether the box is at its collapsed rest, [restPx] tall, and has
  /// arrived: what [MobileNavWidget.topAttachmentWhileCollapsedOnly] waits
  /// for. A sheet closing from full height is at the collapsed stop by name
  /// at once, while still drawn tall with no room above it (#10372).
  bool _restsCollapsed(double restPx) {
    final collapsed =
        _restState == NavCavityHeight.collapsed ||
        (_restState == NavCavityHeight.half && _halfIsPeek);
    final drawn = _drawnCavityPx;
    return collapsed && (drawn == null || drawn <= restPx + 1.0);
  }

  /// The course's half stop is no taller than its peek, so they are one stop:
  /// the collapsed one, whose body opens the sheet when tapped.
  bool get _halfIsPeek =>
      widget.cavityDefaultsToPeek &&
      _lastMaxHeightPx > 0 &&
      _fractionForState(NavCavityHeight.half, _lastMaxHeightPx) <=
          _peekFraction(_lastMaxHeightPx);

  void _openAt(NavCavityHeight height, {bool remember = true}) {
    if (height == NavCavityHeight.half && _halfIsPeek) {
      height = NavCavityHeight.collapsed;
    }
    if (remember) _remember(height);
    _fullLatched = height == NavCavityHeight.full;
    setState(() => _restState = height);
    _publishExpanded();
  }

  /// Re-assert the latched full height to the shell AFTER the frame — calling
  /// back synchronously from build would `setState` the shell mid-build.
  ///
  /// Unconditional, every build. The report used to be edge-triggered off a
  /// per-State `_reportedFull`, which stranded the shell's PROCESS-GLOBAL
  /// `ActivitySheetFull` at true whenever this State was disposed while full
  /// — launching a session from a full activity plan drops the plan token
  /// (`liveView` siblings), tearing the widget down with nothing left to
  /// report false. The next State started at false, matched its own latched
  /// false, and stayed silent, so the analytics bar rendered at opacity 0 for
  /// the rest of the process (#8247). The value the shell derives also folds
  /// in ITS own state (`isActivityCavity && full`), which an edge trigger on
  /// our half alone can never track. `ActivitySheetFull.set` dedupes, so the
  /// repeats cost nothing.
  void _syncFullReport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onCavityFullChanged?.call(_fullLatched);
    });
  }

  /// Handle tap: toggles half <-> full (the #7128 pattern) — reachable without
  /// a drag gesture for keyboard / switch access.
  void _toggleHandle() {
    // On a very short screen the peek alone can pass three quarters; it is
    // still the small course, so the handle opens it.
    final peek = widget.cavityDefaultsToPeek
        ? _peekFraction(_lastMaxHeightPx)
        : 0.0;
    if (_currentFraction <= max(0.75, peek)) {
      _openAt(NavCavityHeight.full);
      return;
    }
    // Where half is no taller than the peek, they are one stop: the collapsed
    // one, so the chevron and a tap on the body still open the sheet.
    _openAt(NavCavityHeight.half);
  }

  void _onDragStart(DragStartDetails details) {
    // Leave the rest state: from here the fraction is the finger's.
    _fraction = _currentFraction;
    _restState = null;
    _dragStartFraction = _fraction;
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_lastMaxHeightPx <= 0) return;
    final start = _dragStartFraction ?? _fraction;
    final deltaFraction = -details.primaryDelta! / _lastMaxHeightPx;
    // A FLOOR cavity never drags below its peek (#8816): the LIVE fraction is
    // clamped, not only the settle in [_onDragEnd]. The settle alone let the
    // sheet shrink to nothing under the finger and spring back on release —
    // and any path that leaves the drag without a settle keeps whatever the
    // gesture last rendered. The floor belongs where the value is produced,
    // so no state of the gesture can show the course menu below its peek.
    final floor = widget.cavityDefaultsToPeek
        ? _peekFraction(_lastMaxHeightPx)
        : 0.0;
    setState(() {
      _fraction = (_fraction + deltaFraction).clamp(floor, 1.0);
    });
    _dragStartFraction = start;
  }

  void _onDragEnd(DragEndDetails details) {
    _dragging = false;
    // Settle to the nearest of the three rest fractions (half is the
    // content-fit height when the shell provided one).
    final peek = widget.cavityDefaultsToPeek
        ? _peekFraction(_lastMaxHeightPx)
        : 0.0;
    final candidates = <NavCavityHeight, double>{
      NavCavityHeight.collapsed: peek,
      NavCavityHeight.half: _fractionForState(
        NavCavityHeight.half,
        _lastMaxHeightPx,
      ),
      NavCavityHeight.full: 1.0,
    };
    NavCavityHeight nearest = NavCavityHeight.half;
    double nearestDistance = double.infinity;
    for (final entry in candidates.entries) {
      final distance = (entry.value - _fraction).abs();
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearest = entry.key;
      }
    }
    // Dragging a dismiss-on-close sheet (the activity plan) fully down is a
    // CLOSE, not a collapse: the shell drops the token, which also clears the
    // map's activity focus (#7614). Peek cavities never take this branch —
    // their collapsed is a visible rest height, and the shell doesn't wire
    // [onDismissed] for them.
    if (nearest == NavCavityHeight.collapsed &&
        !widget.cavityDefaultsToPeek &&
        widget.onDismissed != null) {
      widget.onDismissed!();
      return;
    }
    _openAt(nearest);
  }

  // Scrolling the course moves its sheet, the usual bottom-sheet behaviour
  // (a map app's place sheet): below full height the page does not scroll, so
  // a drag or a scroll on it moves the sheet; at full height the page scrolls,
  // and pulling down past its top brings the sheet back down. Course sheet
  // only.

  bool _contentAtTop = true;
  bool _sheetDragFromScroll = false;
  DateTime? _lastWheelEvent;

  Widget _scrollLinked(Widget child) {
    if (!widget.cavityDefaultsToPeek) return child;
    return Listener(
      onPointerSignal: _onCavityPointerSignal,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onCavityScroll,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            physics: _fullLatched
                ? const ClampingScrollPhysics()
                : const _NoVerticalScrollPhysics(),
          ),
          child: child,
        ),
      ),
    );
  }

  /// A mouse wheel or trackpad: one step per scroll gesture.
  void _onCavityPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0 || dy.abs() < event.scrollDelta.dx.abs()) return;
    final now = DateTime.now();
    final last = _lastWheelEvent;
    _lastWheelEvent = now;
    // A trackpad keeps sending events as it coasts: only the start of a
    // gesture moves the sheet, so one scroll never skips a state.
    if (last != null && now.difference(last).inMilliseconds < 200) return;
    final state = _restState;
    if (state == null) return;
    if (dy > 0 && state != NavCavityHeight.full) {
      _openAt(
        state == NavCavityHeight.collapsed && !_halfIsPeek
            ? NavCavityHeight.half
            : NavCavityHeight.full,
      );
    } else if (dy < 0 &&
        state != NavCavityHeight.collapsed &&
        (state != NavCavityHeight.full || _contentAtTop)) {
      _openAt(
        state == NavCavityHeight.full
            ? NavCavityHeight.half
            : NavCavityHeight.collapsed,
      );
    }
  }

  /// A finger pulling the full-height page down past its top drags the sheet.
  bool _onCavityScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    _contentAtTop = n.metrics.pixels <= n.metrics.minScrollExtent + 0.5;
    if (!_fullLatched || _lastMaxHeightPx <= 0) return false;
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0) {
      if (!_sheetDragFromScroll) {
        _sheetDragFromScroll = true;
        _dragging = true;
        _fraction = _currentFraction;
        _restState = null;
      }
      // Never below the peek, as in [_onDragUpdate] (#8816).
      final floor = _peekFraction(_lastMaxHeightPx);
      setState(() {
        _fraction = (_fraction + n.overscroll / _lastMaxHeightPx).clamp(
          floor,
          1.0,
        );
      });
    } else if (n is ScrollEndNotification && _sheetDragFromScroll) {
      _sheetDragFromScroll = false;
      _onDragEnd(DragEndDetails());
    }
    return false;
  }

  /// Tapping outside the cavity — an ephemeral collapse, NOT a close: the
  /// shell's tokens stay, so re-expanding restores the same height. A
  /// dismiss-on-close sheet (the activity plan) instead closes outright: on
  /// narrow, tapping outside the sheet IS tapping the map, which clears the
  /// activity focus (#7614; world-map.instructions.md).
  void _collapseEphemeral() {
    final onDismissed = widget.onDismissed;
    if (onDismissed != null) {
      onDismissed();
      return;
    }
    // A FLOOR cavity (the course panel) collapses to its peek, never to zero:
    // the peek is the course menu's floor on narrow, so no gesture may take it
    // off screen (#8816; routing.instructions.md -> Closing a panel). Its
    // collapsed fraction already resolves to the peek, so this is the same
    // rest stop a drag-down settles at.
    if (widget.cavityDefaultsToPeek) {
      _openAt(NavCavityHeight.collapsed);
      return;
    }
    _fullLatched = false;
    setState(() {
      _restState = null;
      _fraction = 0.0;
    });
    _publishExpanded();
  }

  /// Collapse an expanded cavity, or re-expand a collapsed one to its
  /// remembered height — the tap-the-active-item gesture.
  void _toggleCavity() {
    // A floor cavity toggles between its floor and FULL: there is no zero to
    // collapse to, and its remembered height at the floor IS the floor, so
    // [_restoreHeight] would make this a no-op (#8816).
    if (widget.cavityDefaultsToPeek) {
      _openAt(
        _restState == NavCavityHeight.collapsed
            ? NavCavityHeight.full
            : NavCavityHeight.collapsed,
      );
      return;
    }
    if (_currentFraction > 0.01) {
      _collapseEphemeral();
    } else {
      // A page's default height must not become its course's.
      _openAt(_restoreHeight(), remember: false);
    }
  }

  void _onRailItemTap(AppSection section) {
    // Toggle only when the cavity is hosting THIS rail item's own surface
    // (the chat list for Chats, the hub for Courses) — NOT merely when the
    // item is highlighted. The highlight ([activeSection]) resolves a whole
    // course context to Courses, so with a course sheet hosted the Courses
    // icon looked active and this shortcut swallowed the tap that should
    // navigate to the hub (#7537).
    if (widget.cavityChild != null && section == widget.cavitySection) {
      _toggleCavity();
      return;
    }
    // Any other rail item: the shell handles token navigation and the next
    // build's didUpdateWidget resolves the resulting height.
    widget.onSectionTap(section);
  }

  Widget _withChatsBadge(Widget child) =>
      widget.chatsBadgeBuilder?.call(child) ?? child;

  Widget _withCoursesBadge(Widget child) =>
      widget.coursesBadgeBuilder?.call(child) ?? child;

  void _onCourseShortcutTap() {
    // The shortcut's own toggle: when its course IS the hosted sheet, the tap
    // collapses/re-expands like any active rail item — a same-URL navigation
    // would be a visible no-op (#7537). Anything else navigates.
    if (widget.cavityChild != null && widget.courseShortcutHostsCavity) {
      _toggleCavity();
      return;
    }
    widget.onCourseShortcutTap();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxHeightPx = screenHeight * widget.maxHeightFraction;
    _lastMaxHeightPx = maxHeightPx;

    // The cavity's rest/drag height, WITHOUT the keyboard. This is the value
    // that animates on section snaps. The keyboard trim is applied separately,
    // instantly, in the builder below (#7754) — see [_cavityBox].
    if (widget.cavityChild == null) _drawnCavityPx = null;
    final baseCavityPx = widget.cavityChild == null
        ? 0.0
        : (maxHeightPx * _currentFraction).clamp(0.0, maxHeightPx);

    final isExpanded = widget.cavityChild != null && _currentFraction > 0.01;

    // Report a settled full-height change up to the shell (post-frame).
    _syncFullReport();

    return Stack(
      children: [
        // Tap-outside barrier: only present while expanded, so it never
        // intercepts taps meant for whatever is behind the collapsed widget —
        // and never for a map-ground cavity ([mapStaysLive]), whose exposed
        // map must keep receiving taps/pans/pinches.
        if (isExpanded && !widget.mapStaysLive)
          Positioned.fill(
            // On web with the semantics tree on, a tappable node here took the
            // taps on the sheet's empty areas, which publish no node of their
            // own, and closed it. An opaque node with no tap action still
            // covers the map's buttons, and leaves the tap to normal hit
            // testing.
            child: Semantics(
              container: true,
              hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: _collapseEphemeral,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        Align(
          alignment: Alignment.bottomCenter,
          // child: SafeArea(
          //   top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12.0, 0.0, 12.0, 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The floating search bar rides here, above the rounded box,
                // keeping its gap at every cavity height, so it rides upward
                // as the widget expands.
                if (widget.topAttachment != null &&
                    (!widget.topAttachmentWhileCollapsedOnly ||
                        _restsCollapsed(baseCavityPx))) ...[
                  widget.topAttachment!,
                  const SizedBox(height: 8.0),
                ],
                // The sheet and the rail are drawn over the map at the height
                // they are drawn, so its cards and mid pins keep clear of
                // them. Whatever rides above marks its own drawn parts: the
                // room around those shows the map and lets taps through.
                MapPinObstacle(
                  inBottomMenu: true,
                  child: Material(
                    color: theme.colorScheme.surface,
                    elevation: 4,
                    shadowColor: Colors.black26,
                    borderRadius: BorderRadius.circular(AppConfig.borderRadius),
                    clipBehavior: Clip.antiAlias,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          AppConfig.borderRadius,
                        ),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                          width: 1,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.cavityChild != null)
                            // Only `baseCavityPx` (the rest/drag height) drives
                            // the tween, so section snaps still animate. The
                            // keyboard inset is subtracted from the ANIMATED
                            // value inside the builder with a plain SizedBox —
                            // instant, in lockstep with the Scaffold's keyboard
                            // lift — so the widget's top never jumps up and
                            // readjusts when the keyboard opens (#7754).
                            TweenAnimationBuilder<double>(
                              // A sheet that has just been given
                              // something to show rises from nothing
                              // (begin is read on the first build only), a
                              // finger moves it with no easing, and a settle
                              // decelerates into its rest height.
                              duration: _dragging
                                  ? Duration.zero
                                  : _animationDuration,
                              curve: Curves.easeOutCubic,
                              tween: Tween<double>(
                                begin: 0.0,
                                end: baseCavityPx,
                              ),
                              // The attachment for the collapsed rest
                              // waits for this ([_restsCollapsed]).
                              // It is called before the last frame is
                              // built, so the arrival is recorded here.
                              // Not during a drag: its zero-length
                              // steps end inside this build, and the builder
                              // records the height then.
                              onEnd: _dragging
                                  ? null
                                  : () {
                                      if (!mounted) return;
                                      setState(
                                        () => _drawnCavityPx = baseCavityPx,
                                      );
                                    },
                              child: _NavCavity(
                                onHandleTap: _toggleHandle,
                                // A tap anywhere on the sheet (not claimed by an
                                // inner button) expands to full: at a course peek
                                // (#7609), and — for [tapBodyExpands], the activity
                                // plan — at its minimized rest, since that view is
                                // header + info + CTA with no content to interact
                                // with. Null once full so content taps pass through.
                                onBodyTap:
                                    (widget.cavityDefaultsToPeek &&
                                            (_restState ==
                                                    NavCavityHeight.collapsed ||
                                                (_restState ==
                                                        NavCavityHeight.half &&
                                                    _halfIsPeek))) ||
                                        (widget.tapBodyExpands &&
                                            _restState == NavCavityHeight.half)
                                    ? () => _openAt(NavCavityHeight.full)
                                    : null,
                                onDragStart: _onDragStart,
                                onDragUpdate: _onDragUpdate,
                                onDragEnd: _onDragEnd,
                                // Watches the hosted surface for a focused text
                                // input (#8072). Focusable itself only as an
                                // ancestor — it never takes focus or a traversal
                                // stop of its own.
                                child: Focus(
                                  canRequestFocus: false,
                                  skipTraversal: true,
                                  onFocusChange: _onCavityFocusChanged,
                                  child: CavityControls(
                                    expandToFull: () =>
                                        _openAt(NavCavityHeight.full),
                                    // The floor cavity's chevron drives these:
                                    // one control, two directions (#8816).
                                    toggleCollapse: _toggleCavity,
                                    expanded: _expanded,
                                    child: _scrollLinked(widget.cavityChild!),
                                  ),
                                ),
                              ),
                              builder: (context, animatedHeight, child) {
                                _drawnCavityPx = animatedHeight;
                                final trimmed =
                                    (animatedHeight - widget.keyboardInset)
                                        .clamp(0.0, animatedHeight);
                                // Hold the floor for every open cavity, so the
                                // trim can never unmount the hosted surface —
                                // and with it the field or overlay anchor whose
                                // keyboard caused the trim (#8072). A no-op
                                // whenever the trim leaves more than the floor.
                                final visible = baseCavityPx > 0
                                    ? max(
                                        trimmed,
                                        min(animatedHeight, _keyboardFloor),
                                      )
                                    : trimmed;
                                // While the height is on its way to a
                                // rest stop the hosted surface is laid
                                // out once, at the taller of where it is and
                                // where it is going, and the moving edge clips
                                // it. So it is not laid out again every frame,
                                // it is never squeezed into a few pixels, and a
                                // closing sheet keeps its content until it is
                                // shut.
                                final settledTrim =
                                    (baseCavityPx - widget.keyboardInset).clamp(
                                      0.0,
                                      baseCavityPx,
                                    );
                                final settled = baseCavityPx > 0
                                    ? max(
                                        settledTrim,
                                        min(baseCavityPx, _keyboardFloor),
                                      )
                                    : 0.0;
                                if (settled > 0) _lastOpenLayoutPx = settled;
                                final layoutPx = max(
                                  visible,
                                  settled > 0 ? settled : _lastOpenLayoutPx,
                                );
                                final showContent = visible > 0 && layoutPx > 0;
                                return SizedBox(
                                  key: _cavityBoxKey,
                                  height: visible,
                                  child: showContent
                                      ? ClipRect(
                                          child: OverflowBox(
                                            alignment: Alignment.topCenter,
                                            minHeight: layoutPx,
                                            maxHeight: layoutPx,
                                            child: child,
                                          ),
                                        )
                                      : null,
                                );
                              },
                            ),
                          // The activity plan hides the rail and owns the whole
                          // container ([hideRail]); its own close control brings
                          // the rail back. Section sheets keep it to stay
                          // navigable.
                          if (!widget.hideRail)
                            SizedBox(
                              height: _railHeight,
                              child: Semantics(
                                container: true,
                                label: l10n.navOptionsLabel,
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: [
                                    TutorialTarget(
                                      targetId: TutorialTargetIds.navWorld,
                                      child: PangeaIconButton(
                                        selected:
                                            widget.activeSection ==
                                            AppSection.world,
                                        tooltip: l10n.world,
                                        onPressed: () =>
                                            _onRailItemTap(AppSection.world),
                                      ),
                                    ),
                                    Semantics(
                                      container: true,
                                      selected:
                                          widget.activeSection ==
                                          AppSection.chats,
                                      onTap: () =>
                                          _onRailItemTap(AppSection.chats),
                                      child: _withChatsBadge(
                                        Tooltip(
                                          message: l10n.allChats,
                                          child: ExcludeSemantics(
                                            child: _withChatsBadge(
                                              _RailButton(
                                                icon: Icons.forum_outlined,
                                                selectedIcon: Icons.forum,
                                                selected:
                                                    widget.activeSection ==
                                                    AppSection.chats,
                                                tooltip: l10n.allChats,
                                                tutorialTargetId:
                                                    TutorialTargetIds.navChats,
                                                onTap: () => _onRailItemTap(
                                                  AppSection.chats,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (widget.showCoursesItem)
                                      // One node, so the course's number is
                                      // read with the button it sits on and
                                      // not with the bar.
                                      MergeSemantics(
                                        child: _withCoursesBadge(
                                          _RailButton(
                                            icon: Icons.map_outlined,
                                            selectedIcon: Icons.map,
                                            // The specific course's highlight (the
                                            // shortcut) outranks the section icon.
                                            selected:
                                                widget.activeSection ==
                                                    AppSection.courses &&
                                                !widget.courseShortcutSelected,
                                            tooltip: l10n.courses,
                                            tutorialTargetId:
                                                TutorialTargetIds.navCourses,
                                            onTap: () => _onRailItemTap(
                                              AppSection.courses,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (widget.showCourseShortcut)
                                      // With the Courses item hidden, the app
                                      // tour's Courses step points here.
                                      TutorialTarget(
                                        targetId: widget.showCoursesItem
                                            ? null
                                            : TutorialTargetIds.navCourses,
                                        child: _CourseShortcutButton(
                                          icon: widget.courseShortcutIcon,
                                          label: widget.courseShortcutLabel,
                                          selected:
                                              widget.courseShortcutSelected,
                                          onTap: _onCourseShortcutTap,
                                        ),
                                      ),
                                    // After the shortcut, so the two courses
                                    // keep the Courses list's order.
                                    if (widget.secondCourseSlot
                                        case final slot?)
                                      _CourseShortcutButton(
                                        icon: slot.icon,
                                        label: slot.label,
                                        selected: slot.selected,
                                        onTap: () {
                                          if (widget.cavityChild != null &&
                                              slot.hostsCavity) {
                                            _toggleCavity();
                                            return;
                                          }
                                          slot.onTap();
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // ),
      ],
    );
  }
}

/// One rail item styled like `MobileBottomNav`'s `_NavButton`: the selected
/// treatment tints the icon with the primary colour and swaps to its filled
/// variant.
class _RailButton extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final String? tooltip;
  final VoidCallback onTap;

  /// Registers this button as a tutorial spotlight target. Shares its id with
  /// the wide rail's equivalent item — only one layout is ever mounted.
  final String? tutorialTargetId;

  const _RailButton({
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    this.tooltip,
    required this.onTap,
    this.tutorialTargetId,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TutorialTarget(
      targetId: tutorialTargetId,
      child: IconButton(
        tooltip: tooltip,
        isSelected: selected,
        onPressed: onTap,
        icon: Icon(
          selected ? selectedIcon : icon,
          color: selected ? theme.colorScheme.primary : null,
        ),
      ),
    );
  }
}

/// The 4th rail slot: the shell-resolved course shortcut visual (an add icon,
/// a single course avatar, or the most-recently-opened course).
class _CourseShortcutButton extends StatelessWidget {
  final Widget? icon;
  final String label;
  final VoidCallback onTap;

  /// The shortcut's own course is the active workspace context — the mobile
  /// counterpart of the web rail highlighting the specific course avatar.
  final bool selected;

  const _CourseShortcutButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        // Announce the active-course state — the border alone is visual-only.
        selected: selected,
        // `container: true` forces the shortcut into its OWN standalone
        // semantics node instead of merging its tap + selected state up into
        // the rail's "Navigation options" node. The other three rail items are
        // IconButtons, which already stand alone; this custom InkWell did not,
        // so on Flutter web with the accessibility layer active (Firefox, and
        // release web builds generally) its tap dispatched to the merged rail
        // node and fell through to the live map behind — the course could be
        // collapsed but never re-expanded by tapping the shortcut (#7944; the
        // sibling web-semantics tap loss of #7927 / #7803). `label` gives the
        // now-standalone node its accessible name (the course), which it
        // previously borrowed from the merged rail node.
        container: true,
        button: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(6.0),
            decoration: selected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(12.0),
                    border: Border.all(
                      color: theme.colorScheme.primary,
                      width: 2,
                    ),
                  )
                : null,
            margin: const EdgeInsets.all(2.0),
            child: icon ?? const Icon(Icons.add),
          ),
        ),
      ),
    );
  }
}

/// The expandable cavity: a drag handle (also a labeled toggle button, the
/// #7128 pattern) above the hosted section/course content, scrollable. The
/// content brings its own header/close.
class _NavCavity extends StatelessWidget {
  final VoidCallback onHandleTap;

  /// Non-null while the sheet rests at peek: a tap anywhere on the cavity not
  /// claimed by a deeper hitbox (the X, share, the progress-bar tooltip)
  /// expands the sheet. Null once expanded — the detector then only absorbs
  /// stray taps so they can't fall through to the map behind and deselect the
  /// course (#7609).
  final VoidCallback? onBodyTap;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final Widget child;

  const _NavCavity({
    required this.onHandleTap,
    required this.onBodyTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    // The whole cavity resizes by drag, not just the 36px handle — deeper
    // scrollables (an expanded tab's list) still win their own drags in the
    // gesture arena, so this only claims drags the content doesn't. Opaque so
    // the cavity is always a hit target: without it, taps on the sheet's dead
    // space fell through to the world map behind and deselected the course
    // (#7609).
    // Excluded from semantics: with the a11y tree on, a tappable node becomes a
    // `pointer-events: all` DOM element on Flutter web that blankets the map and
    // swallows pin/empty-map clicks (the #8013 class). The body tap-to-expand is
    // a sighted-pointer convenience only — the drag handle below carries the
    // accessible expand (its own `Semantics(button, onTap: onHandleTap)`), so
    // dropping this node loses nothing for AT. The opaque hit-test (so dead-space
    // taps don't fall through and deselect, #7609) is unaffected.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: onBodyTap,
      onVerticalDragStart: onDragStart,
      onVerticalDragUpdate: onDragUpdate,
      onVerticalDragEnd: onDragEnd,
      child: _cavityColumn(theme, l10n),
    );
  }

  Widget _cavityColumn(ThemeData theme, L10n l10n) {
    return Column(
      children: [
        // Grab handle: drag to resize, tap to toggle half/full. Exposed to
        // assistive tech as a single named button that runs the toggle (the
        // drag is pointer-only) — mirrors `MobileCourseSheet`'s handle (#7128).
        //
        // `container: true` forces the handle into its OWN semantics node
        // instead of merging into the cavity's node. It matters because the
        // enclosing cavity GestureDetector carries the vertical-drag (scroll)
        // actions but, for a non-peek cavity (the activity plan), NO tap of its
        // own (`onBodyTap` is null unless it's a course at peek). Without this,
        // the handle's tap action merged INTO that scrollable node, producing a
        // single node that was both scrollable and tappable. On Flutter web
        // with the accessibility layer active, pointer events dispatch through
        // the semantics DOM, and a scrollable node does not reliably deliver a
        // tap — so clicking the handle did nothing (only manual dragging
        // worked), but only on browsers/OSes that turn the a11y layer on
        // (#7927; the sibling web-semantics fall-through of #7803). A course at
        // peek was unaffected only because its cavity node had its own
        // `onBodyTap`, which kept the handle a separate child node. Forcing the
        // container makes the handle that separate button in every cavity.
        Semantics(
          container: true,
          button: true,
          label: l10n.resizeCoursePanel,
          onTap: onHandleTap,
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onHandleTap,
              onVerticalDragStart: onDragStart,
              onVerticalDragUpdate: onDragUpdate,
              onVerticalDragEnd: onDragEnd,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10.0),
                child: Center(
                  child: Container(
                    width: 36.0,
                    height: 4.0,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.4,
                      ),
                      borderRadius: BorderRadius.circular(2.0),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // No header of its own: every cavity surface brings its own title and
        // close/back affordance (the chat list's and course card's panel
        // headers, the activity plan's contextual back/X — #7115), so the
        // cavity adds ONLY the handle. A second header here double-labelled
        // and double-X'd every surface (live QA).
        //
        // The child gets the BOUNDED cavity box directly — these are the same
        // WorkspaceLeftPanel surfaces the wide layout renders, and they own
        // their scrolling (the chat list's ListView, the hub's list, the
        // course card's per-tab scroll views). Wrapping them in an outer
        // scroll view hands them unbounded height and their internals
        // silently collapse to nothing (live QA: header-only empty panels).
        Expanded(child: child),
      ],
    );
  }
}

/// Holds the page's vertical scrolling still while its sheet is below full
/// height, so the drag goes to the sheet. Rows that scroll
/// sideways (the stars, the activity cards) keep scrolling.
class _NoVerticalScrollPhysics extends ScrollPhysics {
  const _NoVerticalScrollPhysics({super.parent});

  @override
  _NoVerticalScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _NoVerticalScrollPhysics(parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      position.axis == Axis.horizontal &&
      super.shouldAcceptUserOffset(position);
}
