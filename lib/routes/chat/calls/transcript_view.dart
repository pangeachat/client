import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:just_audio/just_audio.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_shared_player_tracker.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/overlay/message_card_clearance.dart';
import 'package:fluffychat/features/subscription/widgets/locked_preview_banner.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/full_width_dialog.dart';
import 'package:fluffychat/pangea/common/widgets/shimmer_box.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_closure.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_pending_store.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_repo.dart';
import 'package:fluffychat/routes/chat/calls/call_half_in_flight.dart';
import 'package:fluffychat/routes/chat/calls/call_half_reason.dart';
import 'package:fluffychat/routes/chat/calls/call_playback_controller.dart';
import 'package:fluffychat/routes/chat/calls/call_recordings_load.dart';
import 'package:fluffychat/routes/chat/calls/call_timeline_event.dart';
import 'package:fluffychat/routes/chat/calls/recording_transcription.dart';
import 'package:fluffychat/routes/chat/calls/transcript_assembly.dart';
import 'package:fluffychat/routes/chat/calls/transcript_provenance.dart';
import 'package:fluffychat/routes/chat/calls/transcript_repo.dart';
import 'package:fluffychat/routes/chat/calls/transcript_segments.dart';
import 'package:fluffychat/routes/chat/calls/transcript_tokens.dart';
import 'package:fluffychat/routes/chat/calls/turn_timeline.dart';
import 'package:fluffychat/routes/chat/calls/whole_call_transcriber.dart';
import 'package:fluffychat/utils/multi_platform_audio_player.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Opens the transcript of one finished call.
///
/// A dialog rather than a route: it is read from a card in the timeline and
/// dismissed back to it, and [FullWidthDialog] already gives a full screen on
/// a phone and a panel on a wide window.
Future<void> showCallTranscript(
  BuildContext context, {
  required Room room,
  required String callKey,
  bool allowSpeakerL1 = true,
}) => showDialog(
  context: context,
  useRootNavigator: false,
  builder: (_) => FullWidthDialog(
    maxWidth: 640,
    maxHeight: 800,
    dialogContent: CallTranscriptView(
      room: room,
      callKey: callKey,
      allowSpeakerL1: allowSpeakerL1,
    ),
  ),
);

/// Who could have written a half of THIS CALL, and whether that is an answer.
///
/// A 1:1 call has exactly two sides, and both are known locally: this account,
/// and the room's direct-chat peer. Nothing here comes from room content.
///
/// The card's `caller` field used to be consulted, to name a caller who had
/// since left the room. It was never needed: [peerId] is read from the m.direct
/// account data, which records who the conversation is with and does not change
/// when they leave. So the field bought nothing, and it is written by whoever
/// wrote the card.
///
/// Checking it harder was the wrong answer, and the first attempt shows why --
/// it asked whether the name had EVER been a member of this room, which is not
/// the same question as whether they were on this call. An attacker with a
/// second account could join it, leave it, and still satisfy that check, then
/// forge both a card naming it and a half from it: fabricated speech attributed
/// to somebody who was never on the call. The fix is not a better check on an
/// untrusted field. It is not to need the field.
///
/// This list matters in both directions, which is why it is derived and not
/// asserted: assembly reports a named participant who wrote nothing as ABSENT
/// rather than omitting them, and DROPS a half from anyone not named -- which
/// is what stops a stranger writing themselves a section.
///
/// The list and whether it is an ANSWER come back together, because they are
/// one fact read two ways and splitting them is how the second came to
/// contradict the first. The caller built the list from the peer AND this
/// account, then asked only whether the PEER was known -- so a null `userID`
/// produced a one-id list that reported itself authoritative, and an
/// authoritative list missing our own id is one assembly may DROP our own half
/// against: no section, on a read it calls complete. That is the failure
/// `assembleTranscript` exists to prevent, reached through the guard meant to
/// prevent it. Not provokable while a signed-in client renders a Room, which is
/// exactly how a guard that asserts more than it checks survives review.
@visibleForTesting
({List<String> ids, bool known}) callParticipants({
  required String? me,
  required String? peerId,
}) {
  final ids = <String>{?me, ?peerId};

  return (
    // Sorted, so the sections do not reorder between two reads of the same
    // call.
    ids: ids.toList()..sort(),
    // Every id this list is BUILT from, not only the one that is usually
    // missing. A list is an answer when nothing that goes into it was absent.
    known: me != null && peerId != null,
  );
}

/// Whether a live re-read of the transcript, [next], would render any
/// DIFFERENTLY from what is already shown, [shown] -- the live-refresh
/// change gate (see [_CallTranscriptViewState._refreshTranscript]), so a
/// sync that brings back byte-for-byte the same transcript never triggers a
/// rebuild.
///
/// [CallTranscript]/[TranscriptHalf] carry no value equality of their own --
/// both are assembled fresh on every read, over and over, for as long as the
/// dialog stays open -- so this compares exactly the fields the screen
/// itself draws from a half: [TranscriptHalf.segments] (each
/// [TranscriptSegment] does carry value equality), and the
/// state/arrival/issue/device-count/clock-anchor/language/positions-marked
/// [_HalfSection]/[_noteFor]/[_turnsOf]/[_timeKindOf] read to decide what a
/// half's section says and where and HOW its turns land -- plus the
/// whole-transcript [CallTranscript.readLimits] the top caveats are drawn
/// from.
///
/// [TranscriptHalf.issue] is a derived getter, not a stored field, but
/// comparing it here still earns its keep: it is the ONE value [_noteFor]
/// and [_HalfSection] actually branch on for everything accounting-shaped,
/// so two reads that agree on every displayed word but would explain an
/// empty half differently are still caught.
///
/// [TranscriptHalf.positionsMarked] gets its OWN comparison rather than
/// riding along with [issue]: a cold review found a concrete counterexample
/// where two reads share the identical `issue` (`timesApproximate`, which
/// [issue]'s own ordering checks before `timesUnstated`) while
/// `positionsMarked` flips false->true -- and [_timeKindOf] reads
/// `positionsMarked` DIRECTLY, forcing every turn to [TurnTime.unstated]
/// whenever it is false regardless of `issue`. Missing that flip would leave
/// a turn's printed time (or the caveat about it) stale.
@visibleForTesting
bool transcriptChanged(CallTranscript shown, CallTranscript next) {
  if (!setEquals(shown.readLimits, next.readLimits)) return true;
  if (shown.halves.length != next.halves.length) return true;
  for (var i = 0; i < shown.halves.length; i++) {
    final a = shown.halves[i];
    final b = next.halves[i];
    if (a.senderId != b.senderId ||
        a.state != b.state ||
        a.arrival != b.arrival ||
        a.issue != b.issue ||
        a.deviceCount != b.deviceCount ||
        a.clockAnchor != b.clockAnchor ||
        a.langCode != b.langCode ||
        a.positionsMarked != b.positionsMarked ||
        !listEquals(a.segments, b.segments)) {
      return true;
    }
  }
  return false;
}

class CallTranscriptView extends StatefulWidget {
  final Room room;
  final String callKey;

  /// Whether a half transcribed from this screen may come back in the
  /// speaker's L1: true for an ordinary call, false for a call played as an
  /// activity, the same rule the call itself followed.
  final bool allowSpeakerL1;

  /// Injected only by tests, which have no homeserver to read from.
  final RelationsFetcher? fetcher;

  /// Injected only by tests: resolves a peer-produced half's source recording
  /// by id. Production reads it off [room].
  @visibleForTesting
  final AudioEventFetcher? audioFetcher;

  /// Injected only by tests, so a widget test can drive the "Full call" slot's
  /// [CallRecordingsLoadState] deterministically (its own grace clock and
  /// timer) rather than waiting out a real ~30s window. Production always
  /// builds its own with a real monotonic clock.
  final CallRecordingsLoadController? recordingsLoadController;

  /// Injected only by tests, to stand in for the merged recording's
  /// [AudioPlayer] so a widget test can drive its position/playing streams --
  /// there is no audio backend under `flutter test`. Production creates a real
  /// [AudioPlayer].
  @visibleForTesting
  final AudioPlayer Function()? audioPlayerFactory;

  /// Injected only by tests, to supply the merged recording's bytes without a
  /// homeserver and to control WHEN they arrive (or the load fails). Production
  /// downloads and decrypts the attachment from the room.
  @visibleForTesting
  final Future<MatrixFile> Function(CallAudioMergedRecording row)?
  mergedFileLoader;

  /// The wall clock the "still transcribing" recency window is measured
  /// against. Injected only by tests (to place a recording just inside or well
  /// past the window deterministically); production reads `DateTime.now`.
  @visibleForTesting
  final DateTime Function()? now;

  /// Injected only by tests, standing in for the [WholeCallTranscriber] task
  /// 3's on-demand Transcribe button and language picker drive (#8792). Built
  /// the same way it is unit-tested (`whole_call_transcriber_test.dart`) --
  /// with plain fake seams, no server and no widgets -- so a widget test here
  /// controls exactly what the button produces without wiring a real STT
  /// pipeline or subscription controller. Production builds its own via
  /// [WholeCallTranscriber.forCall], reusing the same construction
  /// `matrix.dart` uses for the call-end auto-producer.
  @visibleForTesting
  final WholeCallTranscriber? transcriber;

  /// Injected only by tests. See [_CallTranscriptViewState._readStillSending].
  final CallAudioPendingStore? pendingStore;

  /// Injected only by tests, standing in for
  /// `MatrixState.pangeaController.pLanguageStore.targetOptions` -- the
  /// language list task 3's picker offers when a peer's languages do not
  /// resolve automatically -- so a test controls exactly which languages are
  /// on offer without needing a populated language store.
  @visibleForTesting
  final List<LanguageModel>? pickerLanguages;

  const CallTranscriptView({
    required this.room,
    required this.callKey,
    this.allowSpeakerL1 = true,
    this.fetcher,
    this.audioFetcher,
    this.recordingsLoadController,
    this.audioPlayerFactory,
    this.mergedFileLoader,
    this.now,
    this.transcriber,
    this.pendingStore,
    this.pickerLanguages,
    super.key,
  });

  @override
  State<CallTranscriptView> createState() => _CallTranscriptViewState();
}

class _CallTranscriptViewState extends State<CallTranscriptView> {
  late Future<CallTranscript> _transcript;

  /// The call's saved audio, fetched alongside the transcript rather than
  /// after it -- see [_load] -- so a slow recordings read never adds its own
  /// wait on top of the transcript's.
  ///
  /// Never fails: [_loadRecordings] catches and logs, because a recording is
  /// a bonus on top of the transcript and a hiccup fetching it must not take
  /// the (working) transcript down with it. See that method.
  late Future<List<CallAudioRecording>> _recordings;

  /// The call's merged, full-call recording(s), read alongside the halves --
  /// see [_load] -- so the "Full call" primary row and the per-device halves
  /// are fetched CONCURRENTLY rather than one after the other.
  ///
  /// Isolated from both the transcript AND the halves the same way [_recordings]
  /// is: [_loadMerged] catches and logs, so a slow or failed merged read never
  /// holds up -- or takes down -- either. The player picks ONE of these to show
  /// via [_trustedMergedRow]: a merge that is not a trusted merge of the whole
  /// call is never shown.
  late Future<List<CallAudioMergedRecording>> _merged;

  /// The "Full call" slot's loading state machine (spec section 3). Fed the
  /// recordings/merged reads' progress by [_feedLoadController]; drives the
  /// pinned bar's content via [state]. A test may inject one with a
  /// controllable clock (see [CallTranscriptView.recordingsLoadController]);
  /// production builds its own with a real monotonic clock. REPLACED on
  /// [_retry] (unless injected) so a re-load starts a fresh epoch rather than
  /// inheriting a latched terminal `ready`; disposed by [dispose] either way.
  late CallRecordingsLoadController _loadController =
      widget.recordingsLoadController ?? CallRecordingsLoadController();

  /// The per-device recordings section, collapsed by default behind the
  /// Full-call bar's chevron (spec section 2/D3: "Full call is the hero").
  bool _devicesExpanded = false;

  /// Karaoke sync (spec section 4), wired ONLY while a merged "Full call" row
  /// is actually on screen -- otherwise every field here stays null and
  /// [TurnTimeline] is handed null callbacks, so the transcript renders
  /// EXACTLY as it does today (the hard invariant). [_playbackMergedEventId]
  /// is the merged event the live [_playback] was built for, so a rebuild
  /// only rebuilds the controller when that identity changes, not on every
  /// frame.
  MatrixState? _matrix;
  CallPlaybackController? _playback;
  String? _playbackMergedEventId;

  /// Bridges the merged player's own `positionStream`/`playerStateStream` to
  /// the two stable streams [CallPlaybackController] subscribes to once at
  /// construction. Attached by [_attachObservation] to the SPECIFIC player
  /// [_startMergedPlayer] creates -- never guessed from `matrix.audioPlayer`,
  /// a field reassigned with no notification (see [_onVoiceOwnershipChanged]).
  StreamController<Duration>? _positionBridge;
  StreamController<bool>? _playingBridge;
  AudioPlayer? _observedPlayer;

  /// The listening measurement of the merged recording, alive as long as the
  /// observation of its player. Merged playback does not go through an
  /// [AudioPlayerWidget], so it measures here, on the same tracker.
  DosageSharedPlayerTracker? _mergedListening;
  StreamSubscription<Duration>? _observedPositionSub;
  StreamSubscription<PlayerState>? _observedStateSub;

  /// Follows room syncs so a merge, half, or transcript update that lands
  /// AFTER the screen opened is picked up live -- a sync ARMS
  /// [_refreshRequested] and [_transcriptRefreshRequested] and their TWO
  /// independent coalescers, [_drainRefreshes] and
  /// [_drainTranscriptRefreshes], each do their own work (see
  /// [_transcriptRefreshRequested]'s doc for why there are two rather than
  /// one). One subscription feeds both; cancelling it here in [dispose]
  /// stops both from being armed again. Uses `onSync` (not `onRoomState`)
  /// for the same reason `chat_call_buttons.dart` does -- it is the one
  /// stream every room change rides on.
  StreamSubscription<SyncUpdate>? _sync;

  /// Armed by EVERY sync (see [_requestRefresh]); consumed by the one
  /// trailing-edge coalescer [_drainRefreshes]. One flag, so a sync landing
  /// while a re-read is already running -- or before the initial reads settle --
  /// is REMEMBERED and drained exactly once, never dropped (the window an
  /// early-return "one at a time" guard used to lose) and never run twice over.
  bool _refreshRequested = false;

  /// True while [_drainRefreshes]'s loop is running, so a concurrent sync only
  /// re-arms [_refreshRequested] (which the running loop drains on its next
  /// pass) rather than starting a second overlapping drain. The "if not already
  /// running" half of the coalescer.
  bool _refreshDraining = false;

  /// The transcript's OWN analogue of [_refreshRequested], armed by every
  /// sync and consumed by its OWN coalescer, [_drainTranscriptRefreshes] --
  /// kept SEPARATE from the recordings/merged pair above rather than folded
  /// into one shared pass. A cold review caught the reason: even after the
  /// transcript and recordings/merged fetches were split into independent
  /// arms WITHIN one pass (so one arm's `setState` no longer waits on the
  /// other's), the two arms were still awaited together by [_refreshOnce],
  /// so a slow transcript relations walk (up to [kMaxRelationPages] pages)
  /// kept the SHARED coalescer busy and delayed the NEXT sync's recordings
  /// pass from even STARTING -- a cross-pass version of the same coupling
  /// bug, one level up. Two fully independent coalescers, sharing only the
  /// `onSync` subscription that arms them both, is what actually removes it.
  bool _transcriptRefreshRequested = false;

  /// True while [_drainTranscriptRefreshes]'s own loop is running. The
  /// transcript's OWN analogue of [_refreshDraining].
  bool _transcriptRefreshDraining = false;

  /// Bumped on every fresh [_load] epoch (a [_retry] included). Captured by
  /// [_refreshTranscript] before its own await and rechecked after, so a
  /// refresh pass STARTED in an OLDER epoch cannot adopt its now-stale
  /// result over -- or be overwritten by -- the epoch that superseded it
  /// mid-flight. A cold review found this window: [_load]'s own initial-read
  /// `.then()` already guards itself via future identity against
  /// [_transcript] (a [_retry] reassigns it), but a REFRESH pass has no
  /// future of its own to compare -- it reads [_shownTranscript] instead,
  /// and [_load] resets that to null on every epoch, so a stale pass
  /// completing after a retry would see `shown == null` and wrongly adopt
  /// its OWN (superseded) result as if it were the new epoch's first read.
  /// The transcript-side analogue of the `identical(controller,
  /// _loadController)` check [_refreshRecordingsAndMerged] already does for
  /// its own concern via [_loadController]'s own identity.
  int _transcriptEpoch = 0;

  /// The in-flight [_startMergedPlayer] load, or null when no start is running
  /// -- the "Full call" bar's play and a turn tap both reach the start. A
  /// re-entrant caller is handed THIS future rather than a no-op `return`, so
  /// it awaits the real load instead of proceeding to seek/play a player that
  /// is still loading (its ownership is claimed SYNCHRONOUSLY at the start of
  /// the load, so "owned" does not yet mean "loaded"). [_seekSharedPlayer]
  /// awaits it for the same reason. Returning the in-flight future also stops a
  /// concurrent fresh start from disposing the loading player and stranding its
  /// ownership claim.
  Future<void>? _mergedStartFuture;

  /// The merged event id THIS screen last claimed via [_startMergedPlayer], so
  /// [_releaseMergedPlayerIfOwned] can require we still OWN that id before
  /// releasing on dispose -- not merely that the shared player is the instance
  /// we observed. Without the ownership check, a per-device [AudioPlayerWidget]
  /// that took over (claiming its OWN id, and disposing but not yet nulling the
  /// old merged player it left in `matrix.audioPlayer`) would have its claim
  /// wrongly cleared when the dialog closes -- there is no karaoke ownership
  /// listener in the no-turns case to have detached us first.
  String? _startedMergedEventId;

  /// What the currently-DISPLAYED [_recordings]/[_merged] futures resolved to,
  /// so [_refreshRecordings] swaps in a fresh read (and rebuilds) only when it
  /// MATERIALLY changes what the bar/rows show -- a merge appearing, or the
  /// half count changing -- never on every sync. Set when the initial reads
  /// settle ([_feedLoadController]) and on every displayed swap.
  int _shownHalfCount = 0;
  bool _shownHasMerge = false;
  List<CallAudioRecording> _shownRecordings = const [];

  /// The two people a merge may cover, or fewer while the peer is unknown.
  Set<String> get _mergeParticipants => {
    ?widget.room.client.userID,
    ?callPeerOf(widget.room),
  };

  /// The ONE merged row to show: a trusted merge of the WHOLE call
  /// (client#9173) -- covering every half the room holds, each speaker's moved
  /// call included -- or null. A merge that covers less than every known half
  /// is never shown, so a moved call never plays as if half of it were all of
  /// it.
  CallAudioMergedRecording? _trustedMergedRow(
    List<CallAudioRecording> halves,
    List<CallAudioMergedRecording> merged,
  ) {
    final participants = _mergeParticipants;
    final closure = closeCall(halves, participants);
    if (closure is! ClosedCall) return null;
    return selectTrustedMerge(
      merged: merged,
      closed: closure,
      participants: participants,
      callKey: widget.callKey,
    );
  }

  /// Whether [halves] can never be merged into one whole call.
  bool _neverMergeable(List<CallAudioRecording> halves) =>
      closeCall(halves, _mergeParticipants) is BrokenCall;

  /// What the currently-DISPLAYED [_transcript] future resolved to, or null
  /// before the initial read has landed.
  ///
  /// The transcript's own live-refresh baseline -- the analogue of
  /// [_shownHalfCount]/[_shownHasMerge] above, kept separate because a
  /// transcript half and a recording/merge are independent facts about the
  /// call that can each arrive on their own schedule. [_refreshTranscript]
  /// swaps a fresh read into [_transcript] whenever there is nothing shown
  /// yet, or [transcriptChanged] says the new read would render differently
  /// from this.
  ///
  /// Fed twice: once by [_load] itself, the instant the INITIAL read lands
  /// (NOT by [_feedLoadController], which is deliberately decoupled from
  /// whether the transcript read even succeeds -- see its own doc), and again
  /// by every swap in [_refreshTranscript]. Reset to null at the start of
  /// every fresh [_load] epoch, so a [_retry] never compares a new call's
  /// first read against the previous one's last.
  ///
  /// DELIBERATELY has no "settled, stop checking" counterpart the way
  /// [_shownHalfCount]/[_shownHasMerge] do via [CallRecordingsLoadState]. An
  /// earlier version tried one (every half's `arrival != HalfArrival.none`)
  /// and a cold review found it unsound: a `rejected` arrival (malformed
  /// content, or an event naming a different call) does not mean the real
  /// half will never land, and a sender's [TranscriptHalf.deviceCount] can
  /// keep growing as more of their devices post -- both are cases the
  /// "settled" half already looked, on its own terms, like nothing more
  /// could arrive. [_refreshTranscript] therefore always re-reads on every
  /// live-refresh pass, for as long as the dialog stays open; the cost of
  /// that is bounded to an extra relations walk per sync (never a wrong
  /// answer), which is a straight trade against the alternative of a
  /// genuine update going unnoticed.
  CallTranscript? _shownTranscript;

  /// Whether the INITIAL [_load] reads have settled and fed the machine. Until
  /// then a sync only ARMS [_refreshRequested] and [_drainRefreshes] does NOT
  /// start: a pre-settle drain would swap [_recordings]/[_merged] out from under
  /// [_feedLoadController], whose future-identity guard would then reject the
  /// initial reads' OWN merge, dropping it until another sync or a retry. So the
  /// early sync is remembered, not dropped -- the initial reads do NOT guarantee
  /// they capture a merge published after their request went out (the read can
  /// return a stale empty snapshot), and [_feedLoadController] kicks the first
  /// drain the instant it settles. Reset by [_load] (a [_retry] starts a fresh
  /// epoch), set when [_feedLoadController]'s reads complete.
  bool _initialReadsSettled = false;

  /// Task 3's (#8792) on-demand Transcribe drive. Built once, from the SAME
  /// construction `matrix.dart` uses for the call-end auto-producer, so the
  /// button posts through the identical seams (subscription gate, peer
  /// language resolution, STT, send) the rest of the feature already trusts.
  /// [WholeCallTranscriber] needs no `BuildContext`, so this can be built
  /// eagerly rather than lazily on first tap.
  late final WholeCallTranscriber _transcriber =
      widget.transcriber ?? _buildTranscriber();

  /// Speakers for whom the on-demand Transcribe button is currently running
  /// (task 3). Shown as the [_Loading] shimmer in place of the button --
  /// purely a view-local flag: [WholeCallTranscriber]'s own in-flight guard is
  /// keyed by recording DEVICE and invisible from here, so this is what stops
  /// a second tap on the same half's button while the first is still running.
  final Set<String> _onDemandInFlight = {};

  /// Speakers whose most recent on-demand attempt reported the saved audio
  /// itself unusable (UNAVAILABLE-TERMINAL, spec section 4) -- the bytes would
  /// not download, or speech-to-text produced nothing.
  /// [WholeCallTranscriber.transcribeHalfOnDemand] now answers with a typed
  /// [OnDemandTranscriptionResult], so this is added ONLY for
  /// [OnDemandTranscriptionResult.audioUnavailable] and never for a transient
  /// (no manifest yet) or not-yet-possible (no recording, gate unsatisfied)
  /// outcome, which stay retryable. Terminal for this screen instance, matching
  /// the design's own "not a button that cannot work" -- a download that just
  /// failed is not retried by tapping again.
  final Set<String> _onDemandUnavailable = {};

  /// Speakers this screen has started filling in by itself, once per screen:
  /// a subscriber is not asked to press anything for a half whose recording is
  /// here. A failure leaves the button (#9485).
  final Set<String> _autoFilled = {};

  /// Fills in [half] from its recording, unasked, the first time it is drawn.
  /// Marked in flight at once so the note and the button never flash up first.
  /// Before [deadline], a fill that finds the merge not yet landed stays
  /// loading until the merge shows (it is tried again) or the deadline passes
  /// (the note and the button), whichever comes first (#9485).
  void _autoFill(TranscriptHalf half, {required DateTime? deadline}) {
    final speaker = half.senderId;
    if (!_autoFilled.add(speaker)) return;
    _onDemandInFlight.add(speaker);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        _transcribeHalf(speaker, ask: false, awaitMergeUntil: deadline),
      );
    });
  }

  /// Halves waiting on their merge, each with its deadline. A waiting half
  /// stays in [_autoFilled], so a redraw never asks again: only the merge
  /// showing does ([_retryWaitingFills]), or the deadline ends the wait.
  final Map<String, DateTime> _waitingOnMerge = {};

  /// One per half that has waited on its merge: ends the wait at its deadline.
  final Map<String, Timer> _mergeDeadlines = {};

  void _awaitMerge(String speaker, DateTime until) {
    _waitingOnMerge[speaker] = until;
    final now = (widget.now ?? DateTime.now)();
    _mergeDeadlines[speaker] ??= Timer(until.difference(now), () {
      _mergeDeadlines.remove(speaker);
      // A fill running now answers for itself when it comes back.
      if (!mounted || _waitingOnMerge.remove(speaker) == null) return;
      setState(() => _onDemandInFlight.remove(speaker));
    });
  }

  /// Records whether the merge is shown. The one place a merge appearing is
  /// noticed, from the first read or a later one: halves waiting on it ask
  /// once more, after the caller's own update.
  void _setMergeShown(bool shown) {
    final appeared = shown && !_shownHasMerge;
    _shownHasMerge = shown;
    if (appeared) scheduleMicrotask(_retryWaitingFills);
  }

  /// The merge has just shown: every half waiting on it asks once more.
  void _retryWaitingFills() {
    final waiting = Map.of(_waitingOnMerge);
    _waitingOnMerge.clear();
    waiting.forEach(
      (speaker, until) => unawaited(
        _transcribeHalf(speaker, ask: false, awaitMergeUntil: until),
      ),
    );
  }

  /// Whether this device has not finished sending this call yet. The room
  /// cannot know about it, so "no recording" and "no transcript" would be
  /// false; a slow connection holds it up for minutes (#3379).
  bool _stillSendingHere = false;

  Timer? _stillSendingCheck;

  Future<void> _readStillSending() async {
    final store = widget.pendingStore ?? pendingCallAudioStoreForPlatform();
    List<PendingCallAudio>? items;
    try {
      items = await store.recover();
    } catch (e, s) {
      Logs().w('Could not read the call recordings waiting to send', e, s);
    }
    if (!mounted) return;
    // A read that failed says nothing, so what was shown stands.
    final sending =
        CallHalfInFlight.finishing.contains(widget.callKey) ||
        (items ?? const []).any(
          (item) =>
              item.callKey == widget.callKey &&
              item.owner == widget.room.client.userID,
        ) ||
        (items == null && _stillSendingHere);
    if (sending != _stillSendingHere) {
      setState(() => _stillSendingHere = sending);
    }
    // Nothing announces the end of it, and the sync it lands in can arrive
    // first, so while it lasts this looks again by itself.
    _stillSendingCheck?.cancel();
    if (sending) {
      _stillSendingCheck = Timer(
        const Duration(seconds: 10),
        () => unawaited(_readStillSending()),
      );
    }
  }

  WholeCallTranscriber _buildTranscriber() => WholeCallTranscriber.forCall(
    room: widget.room,
    transcribe: callAudioTranscriberFor(widget.room.client),
    // Read at run time on every entry, never cached -- the root principle
    // that entitlement is checked at READ time (spec section 3).
    isSubscribed: () => MatrixState
        .pangeaController
        .subscriptionController
        .showSubscriptionGatedContent,
    peerLanguages: (userId) async {
      final profile = await MatrixState.pangeaController.userController
          .getPublicAnalyticsProfile(userId);
      return (l1: profile.baseLanguage, l2: profile.targetLanguage);
    },
    allowSpeakerL1: widget.allowSpeakerL1,
  );

  @override
  void initState() {
    super.initState();
    _load();
    _listenForSync();
    unawaited(_readStillSending());
  }

  /// Subscribes to the room's sync stream so a late merge/half is picked up
  /// live. Every sync just ARMS a re-read via [_requestRefresh]; the single
  /// coalescer [_drainRefreshes] does the work. Matches the idiom in
  /// `chat_call_buttons.dart`.
  void _listenForSync() {
    _sync?.cancel();
    _sync = widget.room.client.onSync.stream.listen((_) => _requestRefresh());
  }

  /// Arms a live re-read and kicks BOTH coalescers -- [_drainRefreshes] for
  /// recordings/merged and [_drainTranscriptRefreshes] for the transcript,
  /// entirely independent of each other (see [_transcriptRefreshRequested]'s
  /// doc for why they are not one shared pass). EVERY sync funnels through
  /// here, so a merge, half, or later device (or transcript update) that
  /// lands after the screen opened is always remembered.
  ///
  /// The transcript's own drain has no equivalent of [_initialReadsSettled]
  /// to wait on -- [_refreshTranscript] is safe to run from the very first
  /// sync onward, since it only ever ADOPTS a read (see [_shownTranscript])
  /// and never depends on the recordings/merged machine's own state. The
  /// recordings/merged drain keeps its EXISTING gate: before those initial
  /// reads settle it only sets the flag -- [_feedLoadController] kicks the
  /// first drain -- so an early sync can neither clobber that feed nor be
  /// lost.
  void _requestRefresh() {
    unawaited(_readStillSending());
    _transcriptRefreshRequested = true;
    unawaited(_drainTranscriptRefreshes());
    _refreshRequested = true;
    if (!_initialReadsSettled) return;
    unawaited(_drainRefreshes());
  }

  void _load() {
    // Worked out ONCE and both facts carried together: who we think took part,
    // and whether that is an answer or a guess. Read separately, the second
    // one is what gets forgotten -- and a guess presented as an answer is how
    // a real half comes to be discarded in silence. It was read separately
    // here, and the guess it presented as an answer was a list with no id of
    // our own in it.
    final me = widget.room.client.userID;
    final participants = callParticipants(
      me: me,
      peerId: callPeerOf(widget.room),
    );
    // ONE fetcher, reused for both relation types -- the seam is generic in
    // `relType` (see `RelationsFetcher`), and a second one here would be a
    // second thing a test double has to stand in for.
    final fetch = widget.fetcher ?? relationsFetcherFor(widget.room.client);
    final transcript = fetchCallTranscript(
      fetch: fetch,
      roomId: widget.room.id,
      callKey: widget.callKey,
      selfId: me,
      expectedSenders: participants.ids,
      participantsKnown: participants.known,
      encrypted: widget.room.encrypted,
      resolveProvenance: _provenanceResolver(fetch, participants.ids),
    );
    _transcript = transcript;
    // Feeds the transcript's OWN live-refresh baseline the instant this
    // initial read lands, so the very first sync after the screen opens can
    // already tell whether anything ACTUALLY changed. [_refreshTranscript]
    // adopts unconditionally while [_shownTranscript] is still null (it has
    // to, to close the race documented on that method), so without this seed
    // the first sync-triggered pass would find no baseline to compare
    // against and rebuild EVEN IF nothing changed since this initial read --
    // a spurious rebuild this seed is what avoids. Guarded by future identity,
    // the same guard
    // [_feedLoadController] uses for its own two reads, so a [_retry] that
    // replaces [_transcript] before this lands drops the now-superseded
    // result rather than stamping the baseline from a read the retried screen
    // never showed. A FAILED initial read is left alone -- [_shownTranscript]
    // simply stays null, and the `FutureBuilder`'s own error/retry path in
    // [build] is what the reader sees; this callback only ever writes on
    // success. The `onError` no-op is load-bearing, not decorative: the
    // `FutureBuilder` in [build] holds its OWN subscription to this same
    // [transcript] future and already turns a rejection into its error UI,
    // but THIS is a SECOND, independent subscription -- without a handler
    // here too, a failed initial read would leave THIS listener's own
    // derived future rejected with nobody awaiting it, a DUPLICATE unhandled
    // async error (which, left unhandled in a test run, can fail an
    // unrelated LATER test whose turn it is when the zone's error handler
    // fires). Swallowed, not logged: the same failure is already visible to
    // the reader via [build], and [fetchCallTranscript] itself is the one
    // real source worth logging from.
    transcript.then((t) {
      if (!mounted || !identical(transcript, _transcript)) return;
      _shownTranscript = t;
    }, onError: (Object _, StackTrace _) {});
    // Started here, alongside the transcript fetch, so the relation types are
    // read CONCURRENTLY rather than one after the other. The transcript fetch
    // stays FIRST so it is the read whose failure surfaces as the retryable
    // error state -- the two audio reads only ever add a row and never fail
    // the screen.
    _recordings = _loadRecordings(fetch);
    _merged = _loadMerged(fetch);

    // The reads are in flight: put the Full-call slot's machine into
    // [CallRecordingsLoadState.loading] until they both land. The true->false
    // edge that stamps the grace window is fed by [_feedLoadController] when
    // the reads complete.
    _loadController.update(readsInFlight: true, halfCount: 0, hasMerge: false);
    // A fresh read epoch: hold live refreshes until these initial reads settle
    // and feed the machine, so an early sync cannot clobber that feed (see
    // [_initialReadsSettled]). A stale armed request from a prior epoch is
    // dropped -- these fresh reads capture current state. A drain still running
    // from the prior epoch is left to finish; it re-captures [_loadController]
    // per pass, so it simply drops (controller identity) or adopts the new one.
    _initialReadsSettled = false;
    _refreshRequested = false;
    // Reset alongside the epoch above: a [_retry] must judge its OWN first
    // read against nothing, never against the previous call's last-shown
    // transcript.
    _shownTranscript = null;
    _transcriptRefreshRequested = false;
    // Bumped so a transcript refresh pass still running from the PRIOR epoch
    // discards its result instead of adopting it as (or overwriting) this
    // epoch's first read -- see [_transcriptEpoch]'s own doc.
    _transcriptEpoch++;
    _feedLoadController();
  }

  /// Feeds the load machine the outcome of the current [_recordings]/[_merged]
  /// reads once BOTH have landed (spec section 3: the grace window is stamped
  /// "the instant BOTH reads first complete"). Neither future ever rejects
  /// ([_loadRecordings]/[_loadMerged] turn a failure into an empty list), so
  /// this needs no error branch. Drops a superseded result by FUTURE IDENTITY:
  /// a [_retry] swaps in fresh futures, and only the latest pair may feed the
  /// machine.
  ///
  /// NOTE: this feeds the machine independently of whether the transcript read
  /// itself succeeded (the two are deliberately decoupled -- a recordings
  /// hiccup must not fail the transcript, and vice versa). [_retry] REPLACES
  /// the machine, so a merge that latched `ready` under a failed-transcript
  /// load never carries a stale `ready` into the retried screen.
  void _feedLoadController() {
    final recordings = _recordings;
    final merged = _merged;
    Future.wait<Object>([recordings, merged]).then((results) {
      if (!mounted ||
          !identical(recordings, _recordings) ||
          !identical(merged, _merged)) {
        return;
      }
      final recs = results[0] as List<CallAudioRecording>;
      final mergedList = results[1] as List<CallAudioMergedRecording>;
      final mergedRow = _trustedMergedRow(recs, mergedList);
      // Halves that can never be one whole call (two devices of one speaker
      // that both carried on, a broken chain) will never be merged: feed the
      // machine zero MERGEABLE halves so it resolves `none` (the note, at once)
      // rather than shimmering out the grace for a merge that cannot arrive.
      // Anything else feeds its real count and waits for a merge that may.
      final mergeableHalfCount = _neverMergeable(recs) ? 0 : recs.length;
      _loadController.update(
        readsInFlight: false,
        halfCount: mergeableHalfCount,
        hasMerge: mergedRow != null,
      );
      // What these DISPLAYED futures resolved to, so a later [_refreshRecordings]
      // only swaps (and rebuilds) on a material change (see that method).
      _shownHalfCount = recs.length;
      _shownRecordings = recs;
      _setMergeShown(mergedRow != null);
      // The initial reads have fed the machine; live refreshes may now run.
      _initialReadsSettled = true;
      // Kick the first drain if a sync armed a request while the reads were in
      // flight -- it may carry a merge these initial reads did not (a merge
      // published after their request went out returns in a later read, not this
      // one). It runs AFTER this feed, so it never clobbers it; if this feed
      // already latched `ready` the drain returns at its own `ready` guard.
      if (_refreshRequested) unawaited(_drainRefreshes());
    });
  }

  /// The ONE trailing-edge coalescer for live recordings re-reads. Runs at most
  /// one instance at a time ([_refreshDraining]) and loops for as long as a sync
  /// re-armed [_refreshRequested] during the previous pass -- so a sync that
  /// lands mid-read is drained on the NEXT pass rather than dropped (the F-1
  /// window an "already running -> return" guard lost), and a burst of syncs
  /// collapses to a single trailing pass rather than a stampede of concurrent
  /// reads.
  ///
  /// Deliberately does NOT re-run [_load]. [_load] stamps `readsInFlight: true`,
  /// whose true->false edge RE-STAMPS the controller's grace clock; doing that
  /// every sync means that under steady sync traffic the `unavailable` timeout
  /// would never fire (the race the earlier live-refresh attempt hit, then
  /// removed). Each pass FEEDS the controller with `readsInFlight: false`, so
  /// the monotonic grace keeps running and the timeout still fires on the
  /// ORIGINAL schedule. (>2 halves already resolves `none` immediately, so a
  /// switched call never sits here waiting.)
  Future<void> _drainRefreshes() async {
    if (_refreshDraining) return;
    _refreshDraining = true;
    try {
      // Trailing edge: clear the flag, do one pass; if a sync re-armed it while
      // that pass ran, loop and drain that one too. A single pass consumes any
      // number of syncs that arrived before it started.
      while (_refreshRequested) {
        // Honor the settle gate on EVERY pass, not only at the kick: a drain
        // still looping from a PRIOR epoch must not run a pass after a [_retry]
        // reset [_initialReadsSettled] -- that pass would swap the displayed
        // futures and make the retry's own initial feed fail its future-identity
        // guard, leaving [_initialReadsSettled] false forever and stranding all
        // later syncs. PRESERVE the request (do not clear it) and stop; the
        // retry's [_feedLoadController] kicks a fresh drain once it settles.
        if (!_initialReadsSettled) return;
        _refreshRequested = false;
        if (!mounted) return;
        // A pass that throws (unexpected -- [_refreshOnce]'s reads swallow their
        // own errors into empty lists) must NOT exit the loop and strand a
        // request a sync re-armed during it. Catch so the loop re-checks
        // [_refreshRequested] and drains a still-pending request on the next pass.
        try {
          await _refreshOnce();
        } catch (e, s) {
          Logs().w('Call recordings live-refresh pass failed', e, s);
        }
      }
    } finally {
      _refreshDraining = false;
    }
  }

  /// One recordings/merged re-read pass, driven by [_drainRefreshes]. A thin
  /// wrapper around [_refreshRecordingsAndMerged] -- kept as its own method
  /// (rather than inlined) only because [_drainRefreshes]'s own doc comments
  /// elsewhere in this file already refer to it by this name.
  ///
  /// The transcript is DELIBERATELY not part of this pass or this coalescer
  /// -- see [_drainTranscriptRefreshes] and [_transcriptRefreshRequested]'s
  /// doc for why a cold review found even a SHARED `Future.wait` between the
  /// two arms (an earlier version of this method) insufficient: it kept this
  /// coalescer busy for as long as the transcript's own relations walk took,
  /// which could delay the NEXT sync's recordings pass from starting at all.
  Future<void> _refreshOnce() async {
    final fetch = widget.fetcher ?? relationsFetcherFor(widget.room.client);
    await _refreshRecordingsAndMerged(_loadController, fetch);
  }

  /// The transcript's OWN trailing-edge coalescer, running entirely
  /// independently of [_drainRefreshes] (see [_transcriptRefreshRequested]'s
  /// doc). Mirrors that method's shape -- run at most one pass at a time;
  /// loop for as long as a sync re-armed the request during the previous
  /// pass, so a burst of syncs collapses to one trailing pass rather than a
  /// stampede of concurrent reads -- but has no settle gate to wait on (see
  /// [_requestRefresh]) and no "everything terminal, stop" exit: the
  /// transcript has no safe equivalent of [CallRecordingsLoadState.ready] to
  /// AND against (see [_shownTranscript]'s doc for why "every half has
  /// arrived" is not trustworthy as "nothing more ever will"). Looping
  /// forever here costs at most one relations walk per sync for a call whose
  /// transcript genuinely never completes -- never a missed update.
  Future<void> _drainTranscriptRefreshes() async {
    if (_transcriptRefreshDraining) return;
    _transcriptRefreshDraining = true;
    try {
      while (_transcriptRefreshRequested) {
        _transcriptRefreshRequested = false;
        if (!mounted) return;
        final fetch = widget.fetcher ?? relationsFetcherFor(widget.room.client);
        // A pass that throws (unexpected -- [_loadTranscript] swallows its own
        // errors into null) must NOT exit the loop and strand a request a
        // sync re-armed during it -- the same reasoning as [_drainRefreshes]'s
        // own catch.
        try {
          await _refreshTranscript(fetch);
        } catch (e, s) {
          Logs().w('Call transcript live-refresh pass failed', e, s);
        }
      }
    } finally {
      _transcriptRefreshDraining = false;
    }
  }

  /// The recordings/merged re-read, unchanged behavior from before the
  /// transcript existed on this screen at all -- its own standalone method
  /// only so [_refreshOnce] has a stable name to wrap (see that method's doc).
  Future<void> _refreshRecordingsAndMerged(
    CallRecordingsLoadController controller,
    RelationsFetcher fetch,
  ) async {
    // Skip the fetch entirely once the merge is already shown (terminal
    // `ready`): nothing more can change for this concern, and re-reading
    // forever after that point would be pure waste -- unlike the transcript
    // arm, which has no such safe stopping point (see [_shownTranscript]).
    if (controller.state.value == CallRecordingsLoadState.ready) return;
    final recordings = _loadRecordings(fetch);
    final merged = _loadMerged(fetch);
    final results = await Future.wait<Object>([recordings, merged]);
    // Drop a superseded pass: unmounted, the controller replaced by a
    // [_retry], OR the merge already shown (terminal `ready`). The `ready`
    // recheck matters because this read can overlap the INITIAL reads -- if
    // those finish first and latch `ready` (a merge), a stale pass landing
    // afterwards with a different half count (or a transient read failure ->
    // empty) would otherwise swap the displayed futures and YANK the shown
    // merge, and every later sync would then skip (still `ready`), stranding
    // the bar on a false "no recording".
    if (!mounted ||
        !identical(controller, _loadController) ||
        controller.state.value == CallRecordingsLoadState.ready) {
      return;
    }
    final recs = results[0] as List<CallAudioRecording>;
    final mergedList = results[1] as List<CallAudioMergedRecording>;
    // A refresh must never SHRINK what is shown. Halves only ACCUMULATE in
    // room history, so a smaller count than we already show is a transient
    // read failure ([_loadRecordings] turns any error into an empty list),
    // not a real deletion: adopting it would feed the controller a false
    // `none`/reduced count AND swap away per-device rows -- unmounting (and
    // thereby STOPPING) a per-device recording that might be playing.
    //
    // But a shrunk HALVES read must NOT suppress a merge the SAME sync read
    // successfully: evaluate the merge against the LAST-KNOWN count and still
    // feed and show it, so a real merge is not lost with a flaky halves read.
    // Only a grown/equal read may adopt the new count and swap in the new
    // per-device list; a shrunk one leaves the displayed rows untouched.
    final shrank = recs.length < _shownHalfCount;
    final effectiveHalfCount = shrank ? _shownHalfCount : recs.length;
    // A shrunk read is a failed read, not fewer halves: judge the merge
    // against the halves already shown in that case.
    final judged = shrank ? _shownRecordings : recs;
    final mergedRow = _trustedMergedRow(judged, mergedList);
    final mergeableHalfCount = _neverMergeable(judged) ? 0 : effectiveHalfCount;
    // FEED, never reset: `readsInFlight` stays false, so the true->false edge
    // that stamps the grace does NOT fire again and the monotonic grace keeps
    // running (see [CallRecordingsLoadController]'s own doc against re-stamps).
    controller.update(
      readsInFlight: false,
      halfCount: mergeableHalfCount,
      hasMerge: mergedRow != null,
    );
    // Swap the DISPLAYED futures only when the re-read MATERIALLY changes what
    // is shown -- a merge now present, or (for a non-shrunk read) the half
    // count changed. The build's "settle both reads" invariant means these
    // already-resolved futures never drop mergedRow to null for a frame the
    // way a live player would be yanked (and before a merge is shown there is
    // no player yet to yank); swapping on every sync would re-shimmer for
    // nothing.
    final mergeAppeared = mergedRow != null && !_shownHasMerge;
    final halfCountChanged = !shrank && recs.length != _shownHalfCount;
    if (mergeAppeared || halfCountChanged) {
      setState(() {
        // [SynchronousFuture], NOT the already-completed `recordings`/`merged`
        // read futures: a `FutureBuilder` handed a swapped-in ordinary future
        // still renders ONE `waiting` frame (its `.then` fires on a microtask,
        // AFTER the immediate `_subscribe`), during which the build's
        // "settle both reads" gate sees the reads unsettled and drops
        // `mergedRow` to null -- so the bar would flash the FALSE "No
        // recording" note (the controller already latched `ready`) for a frame
        // before the player appears. A [SynchronousFuture] resolves inside
        // `_subscribe`, so the FutureBuilder is `done` on the SAME frame and
        // there is no flash. See FutureBuilder's own SynchronousFuture note.
        //
        // A shrunk halves read never swaps its (shorter) list in -- that would
        // unmount a possibly-playing per-device row; only the merge is
        // adopted, and the displayed per-device rows stay exactly as they are.
        if (!shrank) {
          _recordings = SynchronousFuture(recs);
          _shownHalfCount = recs.length;
          _shownRecordings = recs;
        }
        _merged = SynchronousFuture(mergedList);
        _setMergeShown(mergedRow != null);
      });
    }
  }

  /// The transcript arm of a live-refresh pass. ALWAYS re-reads -- unlike
  /// [_refreshRecordingsAndMerged] above, the transcript has no safe "nothing
  /// more can ever arrive" signal to skip on (see [_shownTranscript]'s doc),
  /// so this keeps trying on every sync for as long as the dialog stays open.
  ///
  /// Adopts the read as the shown baseline whenever there is NOTHING shown
  /// yet ([_shownTranscript] null), not only when [transcriptChanged] fires.
  /// This is what closes a race a cold review found: the INITIAL read issued
  /// by [_load] can still be in flight when a sync-triggered pass here
  /// finishes first with the missing half already included. Discarding that
  /// result (the earlier behavior, gated on `shown != null`) left the screen
  /// waiting on the slower initial read, which -- having gone out before the
  /// half was posted -- would land without it and never re-arm a further
  /// pass. Adopting whichever read lands FIRST as the baseline removes the
  /// wait entirely; if the slower initial read then completes afterwards,
  /// [_load]'s own future-identity guard on its `.then()` sees `_transcript`
  /// has already moved on and drops it, so the two can never fight over which
  /// one is shown -- WITHIN one [_load] epoch. ACROSS a [_retry], that guard
  /// does not help a pass started here: a cold review found that a refresh
  /// begun before a retry, completing AFTER it, would see [_shownTranscript]
  /// reset to null by the new epoch and wrongly adopt its own now-STALE
  /// result as if it were that epoch's first read (or, completing first,
  /// overwrite the new epoch's own already-adopted read via
  /// [transcriptChanged]). [_transcriptEpoch] is the fix: captured before
  /// this method's own await, rechecked after, so a pass from a superseded
  /// epoch is dropped exactly like [_refreshRecordingsAndMerged] drops one
  /// via `identical(controller, _loadController)`.
  Future<void> _refreshTranscript(RelationsFetcher fetch) async {
    final epoch = _transcriptEpoch;
    final newTranscript = await _loadTranscript(fetch);
    if (!mounted || newTranscript == null || epoch != _transcriptEpoch) {
      return;
    }
    final shown = _shownTranscript;
    if (shown == null || transcriptChanged(shown, newTranscript)) {
      setState(() {
        _transcript = SynchronousFuture(newTranscript);
        _shownTranscript = newTranscript;
      });
    }
  }

  /// [fetchCallAudio], with a failure turned into an empty list rather than
  /// left to propagate.
  ///
  /// A recording is supplementary: the transcript is the primary content of
  /// this screen and already has its own retry path, and coupling its
  /// fate to a second relation fetch would let a recordings-only hiccup take
  /// a working transcript down too. So the failure is caught here rather
  /// than at the `FutureBuilder` -- but it is never swallowed BENIGNLY: it is
  /// logged, because "no recordings" and "could not read them" are different
  /// facts and only the log can still tell them apart afterwards.
  Future<List<CallAudioRecording>> _loadRecordings(
    RelationsFetcher fetch,
  ) async {
    try {
      return await fetchCallAudio(
        fetch: fetch,
        roomId: widget.room.id,
        callKey: widget.callKey,
      );
    } catch (e, s) {
      Logs().e('Could not load call recordings for ${widget.callKey}', e, s);
      return const <CallAudioRecording>[];
    }
  }

  /// [fetchCallAudioMerged], with a failure turned into an empty list rather
  /// than left to propagate -- the exact mirror of [_loadRecordings], and for
  /// the exact same reason: the merged "Full call" recording is supplementary
  /// to both the transcript and the per-device halves, so a hiccup reading it
  /// must not take either of them down. Never swallowed benignly: "no merge"
  /// and "could not read the merge" are different facts, and only the log can
  /// still tell them apart afterwards.
  Future<List<CallAudioMergedRecording>> _loadMerged(
    RelationsFetcher fetch,
  ) async {
    try {
      return await fetchCallAudioMerged(
        fetch: fetch,
        roomId: widget.room.id,
        callKey: widget.callKey,
      );
    } catch (e, s) {
      Logs().e(
        'Could not load merged call recording for ${widget.callKey}',
        e,
        s,
      );
      return const <CallAudioMergedRecording>[];
    }
  }

  /// Judges the peer-produced halves this screen reads, by the same rule and
  /// against the same manifest as the whole-call transcriber that wrote them.
  /// Without it every such half stays pending and the reader keeps seeing the
  /// speaker's own empty half (#8792).
  Future<Map<String, ProvenanceState>> Function(List<TranscriptCandidate>)
  _provenanceResolver(RelationsFetcher fetch, List<String> participants) =>
      transcriptProvenanceResolver(
        fetch: fetch,
        audioFetch: widget.audioFetcher ?? audioEventFetcherFor(widget.room),
        roomId: widget.room.id,
        callKey: widget.callKey,
        participants: participants.toSet(),
      );

  /// Re-reads the transcript for [_refreshTranscript]'s live-refresh pass. A
  /// failure is turned into `null` -- "nothing new to show this pass" --
  /// rather than left to propagate, the same shape as
  /// [_loadRecordings]/[_loadMerged]. UNLIKE those two, the safe default is
  /// null and never an empty [CallTranscript]: "no recordings" is a fact this
  /// screen may show, but an EMPTY transcript is a claim that nobody said
  /// anything, and a transient re-read hiccup must never manufacture that
  /// claim over a transcript that is already correctly shown. Logged for the
  /// same reason every other caught read failure in this feature is:
  /// "nothing changed" and "could not read it" are different facts, and only
  /// the log can still tell them apart afterwards.
  Future<CallTranscript?> _loadTranscript(RelationsFetcher fetch) async {
    final me = widget.room.client.userID;
    final participants = callParticipants(
      me: me,
      peerId: callPeerOf(widget.room),
    );
    try {
      return await fetchCallTranscript(
        fetch: fetch,
        roomId: widget.room.id,
        callKey: widget.callKey,
        selfId: me,
        expectedSenders: participants.ids,
        participantsKnown: participants.known,
        encrypted: widget.room.encrypted,
        resolveProvenance: _provenanceResolver(fetch, participants.ids),
      );
    } catch (e, s) {
      Logs().w(
        'Call transcript live-refresh pass failed for ${widget.callKey}',
        e,
        s,
      );
      return null;
    }
  }

  void _retry() {
    setState(() {
      // A fresh load epoch. The load machine latches `ready` terminally, so a
      // merge found under a PREVIOUS load (even one whose transcript failed,
      // leaving the bar unshown) would otherwise carry a stale `ready` into
      // the retried screen -- and if this re-read no longer selects a merge,
      // that stale `ready` has no player to show. Replacing the machine (never
      // a test-injected one) starts the retry cleanly at `loading`.
      if (widget.recordingsLoadController == null) {
        _loadController.dispose();
        _loadController = CallRecordingsLoadController();
      }
      _load();
    });
  }

  /// Runs task 3's on-demand Transcribe button for [speakerId] (#8792).
  ///
  /// Resolves the peer's languages FIRST, through the exact resolver
  /// [_transcriber] itself uses internally, so an unresolved pair opens the
  /// LANGUAGE PICKER (spec section 4 bullet 3) instead of calling
  /// [WholeCallTranscriber.transcribeHalfOnDemand] only to have it decline on
  /// a condition already known here. A produced half is picked up by
  /// re-reading the transcript through the same live-refresh path a sync
  /// would use ([_refreshTranscript]) rather than waiting for the next one --
  /// the learner just asked for this, and the half's event is already
  /// acknowledged by the server by the time `transcribeHalfOnDemand` returns.
  Future<void> _onTranscribeTapped(String speakerId) async {
    if (_onDemandInFlight.contains(speakerId)) return;
    setState(() {
      _onDemandInFlight.add(speakerId);
      _onDemandUnavailable.remove(speakerId);
    });
    await _transcribeHalf(speakerId, ask: true);
  }

  /// [ask] is whether the learner pressed the button: only then may this put a
  /// language picker in front of them. Unasked, an unresolved pair just leaves
  /// the button.
  Future<void> _transcribeHalf(
    String speakerId, {
    required bool ask,
    DateTime? awaitMergeUntil,
  }) async {
    var awaitingMerge = false;
    final mergeShownAtStart = _shownHasMerge;
    try {
      final resolved = await _transcriber.resolvePeerLanguages(speakerId);
      String? language;
      if (resolved.l1 == null || resolved.l2 == null) {
        if (!mounted || !ask) return;
        language = await _pickLanguage();
        // Dismissed without a choice: nothing to do, and this is not the
        // UNAVAILABLE-TERMINAL case, so the plain button stays offered.
        if (language == null) return;
      }
      final result = await _transcriber.transcribeHalfOnDemand(
        callKey: widget.callKey,
        speakerId: speakerId,
        language: language,
      );
      if (!mounted) return;
      switch (result) {
        // A half was produced, or one was already present: re-read so it shows.
        case OnDemandTranscriptionResult.produced:
        case OnDemandTranscriptionResult.alreadyPresent:
          final fetch =
              widget.fetcher ?? relationsFetcherFor(widget.room.client);
          await _refreshTranscript(fetch);
        // The saved audio itself is unusable (the bytes would not download, or
        // speech-to-text produced nothing). The ONLY outcome terminal for this
        // screen: the half is marked "audio unavailable" and the button is not
        // offered again. See [_onDemandUnavailable]'s own doc.
        case OnDemandTranscriptionResult.audioUnavailable:
          setState(() => _onDemandUnavailable.add(speakerId));
        // Transient or not-yet-possible -- a download that failed on a network
        // or homeserver blip, no manifest arrived yet, no recording names this
        // speaker, or the gate was not satisfied on this entry. Left RETRYABLE:
        // the ordinary button reappears rather than locking into a terminal note
        // over what a later tap may resolve.
        //
        // An unasked fill that found the merge not yet landed stays loading
        // until the merge shows or [awaitMergeUntil] passes (#9485).
        case OnDemandTranscriptionResult.manifestPending:
          final until = awaitMergeUntil;
          if (until != null && (widget.now ?? DateTime.now)().isBefore(until)) {
            awaitingMerge = true;
            if (_shownHasMerge && !mergeShownAtStart) {
              // The merge showed while this fill was asking, when nothing was
              // waiting for it to retry: ask again now.
              unawaited(
                _transcribeHalf(speakerId, ask: false, awaitMergeUntil: until),
              );
            } else {
              _awaitMerge(speakerId, until);
            }
          }
        case OnDemandTranscriptionResult.downloadFailed:
        case OnDemandTranscriptionResult.noRecording:
        case OnDemandTranscriptionResult.disabled:
          break;
      }
    } catch (e, s) {
      // A network hiccup resolving the peer's languages or posting the half --
      // distinct from `transcribeHalfOnDemand`'s own false, which never
      // throws (every fallible step inside it -- download, transcription --
      // already catches its own failure and answers false instead). Logged,
      // never swallowed benignly, and left RETRYABLE (unlike audio-
      // unavailable): the ordinary button reappears rather than locking into
      // a terminal note over what may only be transient.
      Logs().w('On-demand call transcription failed for $speakerId', e, s);
    } finally {
      if (!awaitingMerge) {
        _waitingOnMerge.remove(speakerId);
        _mergeDeadlines.remove(speakerId)?.cancel();
      }
      if (mounted && !awaitingMerge) {
        setState(() => _onDemandInFlight.remove(speakerId));
      }
    }
  }

  /// Task 3's LANGUAGE PICKER (spec section 4 bullet 3): shown when the
  /// peer's languages did not resolve automatically. Returns the chosen
  /// language code, or null when the picker was dismissed without a choice.
  Future<String?> _pickLanguage() {
    final languages =
        widget.pickerLanguages ??
        MatrixState.pangeaController.pLanguageStore.targetOptions;
    return showDialog<String>(
      context: context,
      builder: (context) => _LanguagePickerDialog(languages: languages),
    );
  }

  @override
  void dispose() {
    _sync?.cancel();
    // Stop a merged playback THIS screen started before tearing its wiring
    // down. The merged bar is our own control now, not an [AudioPlayerWidget]
    // (whose own dispose used to pause+dispose the owned player and clear
    // ownership); [_disposePlayback] only tears down observation/controllers,
    // so without this a bar-started merged recording would keep playing -- and
    // keep owning the shared player -- after the dialog closes.
    _releaseMergedPlayerIfOwned();
    _disposePlayback();
    _loadController.dispose();
    _stillSendingCheck?.cancel();
    for (final timer in _mergeDeadlines.values) {
      timer.cancel();
    }
    super.dispose();
  }

  /// Pauses, disposes and releases the shared player IF it is still the merged
  /// player this screen started/seeked ([_observedPlayer] is that player, or
  /// null). `identical`, so a shared player another surface has since taken
  /// over is left untouched. The dispose-time analogue of
  /// [AudioPlayerWidget]'s own teardown, which the merged bar no longer gets
  /// for free now that it is a custom control.
  void _releaseMergedPlayerIfOwned() {
    final matrix = _matrix;
    final player = _observedPlayer;
    if (matrix == null || player == null) return;
    // BOTH conditions: the shared player must be the instance we started AND we
    // must still own the merged id we claimed. The ownership check is what stops
    // us clearing a per-device widget's claim -- if one took over, it disposed
    // our player but may have left that same (now dead) instance in
    // `matrix.audioPlayer` while `voiceMessageEventId` moved to ITS id, so the
    // identity check alone would pass and wrongly null its ownership.
    if (!identical(matrix.audioPlayer, player) ||
        matrix.voiceMessageEventId.value != _startedMergedEventId) {
      return;
    }
    // Clear ownership FIRST, then tear the player down fire-and-forget with
    // error handlers -- a rejected pause/dispose on teardown must not surface as
    // an unhandled async error (G-3).
    matrix.audioPlayer = null;
    matrix.voiceMessageEventId.value = null;
    _fireAndForget(
      player.pause(),
      'Could not pause merged recording on release',
    );
    _fireAndForget(
      player.dispose(),
      'Could not dispose merged player on release',
    );
  }

  // ---- Karaoke wiring (spec section 4) ----------------------------------

  /// (Re)wires or tears down the [CallPlaybackController] for the merged row
  /// currently on screen. Called from [build] so the controller and
  /// [TurnTimeline] receive the same [displayTurns] in the SAME build (spec
  /// section 4's same-tick requirement, which the controller's index
  /// resolution relies on).
  ///
  /// Enabled ONLY while a merged "Full call" row is shown AND there are turns
  /// to highlight; otherwise every controller field stays null and
  /// [TurnTimeline] is handed null callbacks, so the screen renders EXACTLY as
  /// it does today (the hard invariant). The controller is rebuilt only when
  /// the merged event's IDENTITY changes, never on an ordinary rebuild -- a
  /// fresh (equal-content) [displayTurns] list each build just feeds
  /// [CallPlaybackController.updateTurns].
  void _syncPlayback(
    CallAudioMergedRecording? mergedRow,
    List<CallTurn> displayTurns,
  ) {
    final enabled = mergedRow != null && displayTurns.isNotEmpty;
    if (!enabled) {
      if (_playback != null) _disposePlayback();
      return;
    }

    if (_playback != null && _playbackMergedEventId == mergedRow.eventId) {
      _playback!.updateTurns(displayTurns);
      return;
    }

    // A new merged row (first appearance, or an identity change): tear down
    // any prior controller and build one over this row's own streams.
    _disposePlayback();
    final matrix = Matrix.of(context);
    _matrix = matrix;
    _playbackMergedEventId = mergedRow.eventId;
    _positionBridge = StreamController<Duration>.broadcast();
    _playingBridge = StreamController<bool>.broadcast();
    _playback = CallPlaybackController(
      position: _positionBridge!.stream,
      playing: _playingBridge!.stream,
      ownership: matrix.voiceMessageEventId,
      mergedEventId: mergedRow.eventId,
      turns: displayTurns,
      startMergedPlayer: () => _startMergedPlayer(mergedRow),
      seek: _seekSharedPlayer,
      play: _playSharedPlayer,
    );
    matrix.voiceMessageEventId.addListener(_onVoiceOwnershipChanged);
  }

  /// The controller reacts to ownership itself (clearing its active index).
  /// Here we only tear the position/playing observation DOWN once the merged
  /// recording is no longer the active shared player. Observation is only ever
  /// ATTACHED to a player we are ACTIVELY acting on while we own the merged
  /// event -- the one [_startMergedPlayer] creates, or (when a bar-started
  /// playback already owns the merged id) the one a turn tap seeks/plays via
  /// [_seekSharedPlayer]/[_playSharedPlayer]. It is never guessed from
  /// `matrix.audioPlayer` on a bare ownership edge, where that field can
  /// momentarily hold a stale (already-disposed) or foreign instance.
  ///
  /// KNOWN, DOCUMENTED GAPS (both narrow, both bar-initiated, neither affects
  /// the null-merge screen or a karaoke seek from a turn on a fresh load):
  /// - A playback the reader starts SOLELY by tapping the Full-call bar's OWN
  ///   play button, and never taps a turn, is not observed (the bar creates
  ///   its player inside `AudioPlayerWidget`, which this widget has no signal
  ///   for). The moment they tap any turn's time, the seek/play attaches to
  ///   that same player and the follow-along engages; the bar's own
  ///   pause/resume then drive that instance too, so they stay in sync.
  /// - A turn tapped in the brief window while a BAR-started playback is still
  ///   downloading (the bar owns the merged id, but its player is not ready)
  ///   may not seek -- the controller sees ownership held and does not reload,
  ///   and just_audio ignores a seek on an unready player. Tapping again once
  ///   it is playing seeks normally.
  /// - If the bar's OWN play button is tapped and its download FAILS,
  ///   `AudioPlayerWidget` leaves `voiceMessageEventId` claimed on the merged
  ///   event with no live player (a pre-existing behavior of that shared
  ///   widget's failure path). A turn tap then sees the merged event "owned"
  ///   and seeks a dead player. This is a rare shared-widget failure-path bug,
  ///   best fixed in `AudioPlayerWidget` (release ownership on failure) as its
  ///   own scoped change rather than worked around here.
  void _onVoiceOwnershipChanged() {
    if (_matrix?.voiceMessageEventId.value != _playbackMergedEventId) {
      _detachObservation();
    }
  }

  /// The ONE ownership predicate for the shared merged player: is [player]
  /// still THE current shared player AND do we still own [eventId]? Both the
  /// shared player instance ([MatrixState.audioPlayer]) and its owner
  /// ([MatrixState.voiceMessageEventId]) can change under ANY await -- another
  /// surface's play, a per-device widget's completed->stop+seek0, a takeover --
  /// so EVERY merged-player op that awaits captures its (player, eventId) BEFORE
  /// its first await and re-checks this AFTER each await, aborting if it fails.
  /// One predicate, checked uniformly, in place of the ad-hoc value/identity
  /// rechecks each op used to spell out (and, one round, forget). Reads the
  /// [_matrix] FIELD, which [dispose] nulls, so a disposed screen answers false.
  bool _isCurrentMerged(AudioPlayer player, String eventId) =>
      identical(_matrix?.audioPlayer, player) &&
      _matrix?.voiceMessageEventId.value == eventId;

  /// Fires a discarded player future on a teardown/abort path (stop, pause,
  /// dispose) with an error handler, so a rejected teardown never surfaces as an
  /// unhandled async error. Uniform across every fire-and-forget player future
  /// this screen leaves running -- awaiting them would serialise teardown for no
  /// benefit, but ignoring their rejection is an unhandled-error leak.
  void _fireAndForget(Future<void> future, String message) {
    unawaited(
      future.catchError((Object e, StackTrace s) => Logs().w(message, e, s)),
    );
  }

  /// Idempotent: re-attaching to the player already observed is a no-op, so
  /// [_startMergedPlayer] and every seek/play may call it freely.
  void _attachObservation(AudioPlayer player) {
    if (identical(player, _observedPlayer)) return;
    _detachObservation();
    _observedPlayer = player;
    _observedPositionSub = player.positionStream.listen(
      (position) => _positionBridge?.add(position),
    );
    final matrix = _matrix;
    final owner = matrix?.voiceMessageEventId.value;
    final listening = _mergedListening = matrix == null || owner == null
        ? null
        : DosageSharedPlayerTracker(
            category: DosageListeningCategory.callRecording,
            roomId: widget.room.id,
            ownerId: owner,
            userId: () => widget.room.client.userID,
            accessToken: () => widget.room.client.accessToken,
          );
    matrix?.voiceMessageEventId.addListener(_onMergedListeningOwnership);
    _observedStateSub = player.playerStateStream.listen((state) {
      _playingBridge?.add(state.playing);
      listening?.update(
        playing: state.playing,
        completed: state.processingState == ProcessingState.completed,
        currentOwnerId: matrix?.voiceMessageEventId.value,
      );
    });
  }

  /// Ends the merged recording's measurement when another surface takes the
  /// shared player. Registered with the observation, because it has to hold with
  /// no [CallPlaybackController], whose own listener is [_onVoiceOwnershipChanged].
  void _onMergedListeningOwnership() {
    final listening = _mergedListening;
    if (listening == null) return;
    if (_matrix?.voiceMessageEventId.value != listening.ownerId) {
      listening.close();
    }
  }

  void _detachObservation() {
    _observedPositionSub?.cancel();
    _observedPositionSub = null;
    _observedStateSub?.cancel();
    _observedStateSub = null;
    _observedPlayer = null;
    _matrix?.voiceMessageEventId.removeListener(_onMergedListeningOwnership);
    _mergedListening?.close();
    _mergedListening = null;
  }

  /// Claims the shared player for the merged recording and loads its source
  /// WITHOUT playing -- the controller seeks, then plays (see
  /// [CallPlaybackController.seekToTurn]). Mirrors the app's own reload dance
  /// (`select_mode_buttons.dart` `_reloadAndPlayAudio`, `audio_player.dart`
  /// `_onButtonTap`): dispose whatever is playing, create a fresh player,
  /// claim [MatrixState.voiceMessageEventId] SYNCHRONOUSLY (before the
  /// download await, so [CallPlaybackController]'s ownership recheck sees it),
  /// observe that fresh player, then load.
  ///
  /// A FAILED load RELEASES ownership (disposes the player, clears
  /// `voiceMessageEventId`) rather than returning as if it succeeded: the
  /// controller's post-await recheck then ABORTS the seek/play that would
  /// otherwise run on a source-less player, and a later tap re-enters here to
  /// reload instead of seeking a track that was never set.
  ///
  /// RE-ENTRANT callers get the SAME in-flight start's future, not a no-op: the
  /// bar's own play can race a turn tap, and a start that returned as a
  /// successful no-op would let its caller seek/play a player still loading (a
  /// no-op that returns success must still satisfy the caller's "player is
  /// loaded" prerequisite). Handing back the in-flight future makes the later
  /// caller await the real load -- then the controller's post-await recheck
  /// seeks the now-loaded player correctly -- and if the start throws/aborts,
  /// the awaiter throws and its transaction aborts too. This wrapper is the
  /// synchronous re-entrancy gate; [_startMergedPlayerImpl] does the work.
  Future<void> _startMergedPlayer(CallAudioMergedRecording row) {
    final inFlight = _mergedStartFuture;
    if (inFlight != null) return inFlight;
    final future = _startMergedPlayerImpl(row);
    _mergedStartFuture = future;
    // Cleared when it settles (success or failure), so the NEXT start is fresh;
    // guarded by identity so a start that somehow began after this one cleared
    // does not have its own future nulled here. The `.catchError` is on THIS
    // bookkeeping listener only -- it swallows nothing real, it just stops a
    // FAILED start surfacing as a DUPLICATE unhandled async error here: the
    // awaiting caller ([_startAndPlayMerged], [seekToTurn], [_seekSharedPlayer])
    // already receives and handles the same failure for its own transaction.
    future
        .whenComplete(() {
          if (identical(_mergedStartFuture, future)) _mergedStartFuture = null;
        })
        .catchError((Object _) {});
    return future;
  }

  /// The body of [_startMergedPlayer] -- see that wrapper's doc. Claims the
  /// shared player for the merged recording and loads its source WITHOUT
  /// playing -- the controller seeks, then plays (see
  /// [CallPlaybackController.seekToTurn]). Mirrors the app's own reload dance
  /// (`select_mode_buttons.dart` `_reloadAndPlayAudio`, `audio_player.dart`
  /// `_onButtonTap`): dispose whatever is playing, create a fresh player, claim
  /// [MatrixState.voiceMessageEventId] SYNCHRONOUSLY (before the download await,
  /// so [CallPlaybackController]'s ownership recheck sees it), observe that
  /// fresh player, then load.
  Future<void> _startMergedPlayerImpl(CallAudioMergedRecording row) async {
    final matrix = _matrix;
    if (matrix == null) return;
    final previous = matrix.audioPlayer;
    if (previous != null) {
      // Tear the previous player down fire-and-forget with error handlers so a
      // rejected stop/dispose does not surface as an unhandled async error (G-3).
      _fireAndForget(previous.stop(), 'Could not stop previous merged player');
      _fireAndForget(
        previous.dispose(),
        'Could not dispose previous merged player',
      );
    }
    final player = matrix.audioPlayer =
        (widget.audioPlayerFactory ?? AudioPlayer.new)();
    matrix.voiceMessageEventId.value = row.eventId;
    _startedMergedEventId = row.eventId;
    _attachObservation(player);
    try {
      final downloaded =
          await (widget.mergedFileLoader?.call(row) ??
              _mergedRecordingEvent(
                row,
                widget.room,
              ).downloadAndDecryptAttachment());
      // #Pangea
      // A call recording: an Ogg Opus mix plays as the WAV it decodes to.
      final file = await playableCallRecording(downloaded);
      // Pangea#
      // ABORT unless we are still mounted, still own the merged event, AND
      // [player] is still the current shared player. The IDENTITY check is
      // what the plain event-id check cannot do: a FRESH player started under
      // the SAME merged id during this download (or the load below) must not
      // be driven by this now-stale transaction -- seeking/playing it to this
      // turn's position would hijack it. When [player] is still ours,
      // [_releaseIfCurrent] returns the shared player to nobody (screen gone,
      // or ownership moved) so no source-less player is left owned and the
      // next tap reloads; when it is superseded, [_releaseIfCurrent] leaves
      // the newer player untouched. Either way we throw to abort the caller's
      // seek/play (see [_MergedStartAborted]).
      if (!mounted || !_isCurrentMerged(player, row.eventId)) {
        _releaseIfCurrent(matrix, player, row.eventId);
        throw const _MergedStartAborted();
      }
      await MultiPlatformAudioPlayer(
        audioPlayer: player,
        bytes: file.bytes,
        name: file.name,
        mimeType: file.mimeType,
      ).setAudioSource();
      // Re-check across the load await too: a same-id swap DURING
      // `setAudioSource` must not let this stale transaction drive the newer
      // player either.
      if (!mounted || !_isCurrentMerged(player, row.eventId)) {
        _releaseIfCurrent(matrix, player, row.eventId);
        throw const _MergedStartAborted();
      }
    } on _MergedStartAborted {
      // Already released above if it was still ours; nothing to log -- this is
      // a superseded/gone abort, not a load failure. Rethrow so the caller's
      // seek/play transaction stops.
      rethrow;
    } catch (e, s) {
      Logs().w('Could not load merged recording for karaoke seek', e, s);
      _releaseIfCurrent(matrix, player, row.eventId);
      // A failed start must ABORT the controller's seek transaction, never
      // return as if it succeeded: rethrow so `CallPlaybackController.seekToTurn`
      // (and the bar-play path) stop before seeking/playing. When the identity
      // guard in [_releaseIfCurrent] SKIPPED the release -- a FRESH merged
      // playback was started under the same event id during this slow failed
      // download -- returning normally would let this failed action seek+play
      // THAT newer player to the wrong position; rethrowing prevents the
      // hijack. Both the tap boundary ([_seekToTurnGuarded]) and the bar-play
      // path ([_startAndPlayMerged]) catch it.
      rethrow;
    }
  }

  /// Returns the shared player [player] created for [eventId] to nobody, but
  /// ONLY if it is still the current one -- `identical`, not merely the same
  /// event id, so a FRESH merged playback started under the same id during a
  /// slow load (a new [AudioPlayer] under that id) is left running. Clears both
  /// shared fields so the controller's post-await recheck aborts a pending seek
  /// and the next tap reloads. The one release both [_startMergedPlayer]'s
  /// post-load early return AND its catch use, so every exit path leaves
  /// ownership consistent -- a loaded owned player, or ownership released, never
  /// an owned player with no source.
  void _releaseIfCurrent(
    MatrixState matrix,
    AudioPlayer player,
    String eventId,
  ) {
    if (!identical(matrix.audioPlayer, player) ||
        matrix.voiceMessageEventId.value != eventId) {
      // We no longer hold the shared player (a fresh player took the same id,
      // or ownership moved), so clearing SHARED ownership is not ours to do --
      // but detaching OUR OWN observation of the player WE started IS, and is
      // independent of that. Without it, our position/playing subscriptions to
      // the superseded [player] leak: no ownership-VALUE change fires the
      // karaoke detach when the swap is under the same id. (Not reachable via
      // the normal single-owner bar + in-flight guard, where nothing swaps
      // `audioPlayer` under our id mid-load; the cheap honest guard for the
      // injected/foreign case, and exercised by that test.)
      if (identical(_observedPlayer, player)) _detachObservation();
      return;
    }
    _detachObservation();
    matrix.audioPlayer = null;
    matrix.voiceMessageEventId.value = null;
    // Fire-and-forget with an error handler -- a rejected dispose on this
    // release/abort path must not surface as an unhandled async error (G-3).
    _fireAndForget(
      player.dispose(),
      'Could not dispose merged player on abort',
    );
  }

  /// The "Full call" bar's own play: claim + load the merged player via
  /// [_startMergedPlayer] -- which attaches observation SYNCHRONOUSLY, so the
  /// karaoke highlight follows a BAR-started playback and not only a turn tap
  /// (a stock [AudioPlayerWidget] creates its player only after an async
  /// download, invisible to this widget) -- then play from the start.
  /// Propagates a load failure so the bar control surfaces a retry (F2).
  Future<void> _startAndPlayMerged(CallAudioMergedRecording row) async {
    final future = _startMergedPlayer(row);
    // Capture the player the start claimed SYNCHRONOUSLY (before the await) --
    // capturing AFTER the await would read whatever is current then, so a same-id
    // replacement would validate against ITSELF and be played. Validate THIS
    // captured player is still current after the load before playing it.
    final player = _matrix?.audioPlayer;
    await future;
    if (!mounted || player == null || !_isCurrentMerged(player, row.eventId)) {
      return;
    }
    await _playSharedPlayer();
  }

  /// Invoked when a turn's time is tapped. Runs the controller's seek
  /// transaction and handles any error HERE, at the tap boundary: the
  /// controller awaits [_seekSharedPlayer], so a seek that throws aborts the
  /// transaction before playback (rather than being swallowed and letting play
  /// proceed on a bad position) -- but its future is fire-and-forget from
  /// [TurnTimeline]'s tap handler, so it must be caught here or it surfaces as
  /// an unhandled async error.
  void _seekToTurnGuarded(int index) {
    final playback = _playback;
    if (playback == null) return;
    unawaited(
      playback
          .seekToTurn(index)
          .catchError(
            (Object e, StackTrace s) => Logs().w('Karaoke seek failed', e, s),
          ),
    );
  }

  Future<void> _seekSharedPlayer(Duration position) async {
    final matrix = _matrix;
    if (matrix == null) return;
    // Capture (player, eventId) BEFORE the first await. Ownership is claimed
    // SYNCHRONOUSLY at the top of [_startMergedPlayer]'s load, so when the bar's
    // own play is mid-download the controller sees the merged event owned and
    // routes here: the shared player and its owner already hold the merged
    // start's values, and this captures THEM.
    final eventId = matrix.voiceMessageEventId.value;
    final player = matrix.audioPlayer;
    // Wait out an in-flight start first, so we seek the now-LOADED player rather
    // than one with no source yet (just_audio ignores a seek on an unloaded
    // source, so the seek would be lost and playback would begin at 0 instead of
    // the tapped turn). If that start FAILED/aborted, this await throws, which
    // aborts the seek transaction (logged at [_seekToTurnGuarded]).
    final pending = _mergedStartFuture;
    if (pending != null) await pending;
    // Re-validate AFTER the await: the shared player may have been REPLACED, or
    // its ownership moved, in that window (another surface's play, a per-device
    // widget's completed->stop+seek0, a takeover). THROW (not return) when the
    // captured player is no longer the current merged player: the controller
    // that awaits this (see [CallPlaybackController.seekToTurn]) checks only
    // OWNERSHIP after the seek, which a SAME-ID player swap leaves unchanged --
    // so a silent return would let it play the replacement. Only an abort that
    // PROPAGATES stops the play (logged at [_seekToTurnGuarded]).
    if (eventId == null ||
        player == null ||
        !_isCurrentMerged(player, eventId)) {
      // Detach our observation of the captured player if it is still the one we
      // observe: a SAME-ID player swap fires no ownership notification, so
      // [_onVoiceOwnershipChanged] would not have detached it. Uniform with the
      // start path's release (unreachable in v1 -- only the guarded
      // [_startMergedPlayer] creates a merged-id player -- so this is defense in
      // depth for the "every abort leaves no stale observation" rule).
      if (player != null && identical(_observedPlayer, player)) {
        _detachObservation();
      }
      throw const _MergedStartAborted();
    }
    // Observe the player we are about to seek -- idempotent, so a karaoke-started
    // seek (already attached) re-attaches for free; a bar-started one attaches
    // here, which is what makes the turn tap follow along.
    _attachObservation(player);
    // The seek failure itself is deliberately NOT swallowed: it must ABORT the
    // transaction (the controller awaits this before play), logged at
    // [_seekToTurnGuarded]. But if a same-id swap superseded the captured player
    // during the (throwing) seek, detach our now-stale observation of it before
    // propagating -- uniform with the explicit aborts above/below, so EVERY
    // supersession exit of this method leaves no stale observation.
    try {
      await player.seek(position);
    } catch (_) {
      if (!_isCurrentMerged(player, eventId) &&
          identical(_observedPlayer, player)) {
        _detachObservation();
      }
      rethrow;
    }
    // Re-validate AFTER the seek await too (every await re-validates): a same-id
    // swap DURING the seek must abort the play, which the controller's
    // ownership-only post-seek check cannot see. Throw to propagate the abort.
    if (!_isCurrentMerged(player, eventId)) {
      if (identical(_observedPlayer, player)) _detachObservation();
      throw const _MergedStartAborted();
    }
  }

  Future<void> _playSharedPlayer() async {
    // Start playback and RETURN -- do NOT await the play() future, which
    // just_audio resolves only when playback COMPLETES/pauses/stops, not when
    // it starts. Awaiting it would hold [CallPlaybackController]'s seek lock
    // for the whole playback, so every later turn tap would be ignored. Errors
    // are logged off the fired future instead.
    final player = _matrix?.audioPlayer;
    if (player == null) return;
    unawaited(
      player.play().catchError(
        (Object e, StackTrace s) =>
            Logs().w('Could not play merged recording', e, s),
      ),
    );
  }

  void _disposePlayback() {
    _detachObservation();
    _matrix?.voiceMessageEventId.removeListener(_onVoiceOwnershipChanged);
    _playback?.dispose();
    _playback = null;
    _playbackMergedEventId = null;
    _positionBridge?.close();
    _positionBridge = null;
    _playingBridge?.close();
    _playingBridge = null;
    _matrix = null;
  }

  /// The vertical space the collapsed floating [_FullCallCard] occupies, used
  /// as the transcript's top padding so the first turns clear the overlay
  /// rather than sitting behind it. Scale-aware -- like the old pinned bar's
  /// own extent was -- and deliberately a little generous: an overlay that
  /// clips the first turn is worse than a small gap, and the gap reads as the
  /// card's own breathing room. The card itself sizes to its content; this only
  /// reserves room beneath it.
  double _fullCallCardInset(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return (132.0 * textScale).clamp(132.0, 300.0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.callTranscriptTitle),
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: l10n.close,
          onPressed: Navigator.of(context).pop,
        ),
      ),
      body: FutureBuilder<CallTranscript>(
        future: _transcript,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }

          // A failed read is its own answer. Showing "no transcript" here
          // would tell the learner nothing was said, when the truth is that
          // we could not find out.
          if (snapshot.hasError) {
            return _Message(
              icon: Icons.cloud_off_outlined,
              text: l10n.callTranscriptLoadFailed,
              action: TextButton(
                onPressed: _retry,
                child: Text(l10n.callTranscriptRetry),
              ),
            );
          }

          final transcript = snapshot.data!;

          // The screen has two shapes and takes the one the data supports.
          //
          // A conversation can only be drawn when EVERY displayed segment of
          // EVERY half carries a position and those positions run forwards.
          // Anything less and we would be ordering some turns against others
          // we cannot place, which reads as a record of who said what when
          // and is a guess. The per-speaker view claims nothing about
          // ordering, so it is what a partly-timed call gets.
          final turns = transcript.timelineEligible
              ? _turnsOf(transcript, l10n)
              : const <CallTurn>[];

          // Said once, at the top, and only about what is actually DRAWN.
          // The per-speaker view prints no times at all, so no caveat here has
          // anything to explain there -- and a caveat that fires when nothing
          // on screen shows the thing it describes is noise that teaches the
          // reader to skip the next one.
          //
          // The clock one is asked of the TRANSCRIPT rather than of the turns,
          // because it is why they carry no time: the two devices were never
          // put on one clock, so nothing here is measured against the origin
          // every printed time is a difference from.
          final clocksUnreconciled =
              turns.isNotEmpty && !transcript.turnsShareOneClock;
          final approximate = turns.any(
            (turn) => turn.time == TurnTime.atOrBefore,
          );

          // Suppressed when the clocks are the reason, and only then. Every
          // turn is unstated in that case, so this caveat would fire on all of
          // them while blaming a writer that never said how exact its times are
          // -- a confident, specific, wrong diagnosis, and the mistake the rest
          // of this feature is built to avoid. The two are never both shown:
          // the reader asked one question, and gets the operative answer.
          final unstated =
              !clocksUnreconciled &&
              turns.any((turn) => turn.time == TurnTime.unstated);

          // The conversation timeline and the recordings both read the call's
          // audio, and share ONE resolution of it here: the merged "Full call"
          // row is the pinned bar at the top, AND its start is the origin the
          // turns' times are measured from (see [_turnsOf]), so a printed time
          // is a position in that recording. Nested futures, each
          // `data ?? const []`, so the FIRST frame renders with no recording
          // and the first-turn origin -- the transcript is on screen at once,
          // and a slow or failed recordings/merged read never holds it up or
          // takes it down; the bar and the recording-anchored times just
          // appear when the read lands. See `_loadRecordings` / `_loadMerged`.
          return FutureBuilder<List<CallAudioRecording>>(
            future: _recordings,
            builder: (context, recordingsSnapshot) {
              final recordings =
                  recordingsSnapshot.data ?? const <CallAudioRecording>[];
              // The senders whose `pangea.call_audio` half is already in the
              // room. A transcript half absent for one of them is still being
              // produced -- a device publishes its transcript just after its
              // audio (see `call_record.dart`) -- not missing. Such a half reads
              // as loading rather than as "No transcript", which keeps the rule
              // that absence is concluded only from an exhausted read
              // (voice-video-calls.instructions.md): the read is not exhausted
              // while the transcript is one event behind its own recording.
              //
              // Keyed by the most recent recording's SERVER time per sender, so
              // the loading state can be BOUNDED: our own half reads as loading
              // only while its recording is recent (see `transcribing`). With
              // CALL_RECORDING_TRANSCRIPT off the transcript publishes BEFORE
              // the audio and nothing replays a failed send, so an OLD own
              // recording with no transcript is a publish that never landed --
              // it must settle to absent, not show "transcribing" forever.
              final recordingTimes = <String, DateTime>{};
              for (final recording in recordings) {
                final prev = recordingTimes[recording.senderId];
                if (prev == null || recording.originServerTs.isAfter(prev)) {
                  recordingTimes[recording.senderId] = recording.originServerTs;
                }
              }
              return FutureBuilder<List<CallAudioMergedRecording>>(
                future: _merged,
                builder: (context, mergedSnapshot) {
                  final mergedList =
                      mergedSnapshot.data ?? const <CallAudioMergedRecording>[];
                  // The ONE merged row to show: a trusted merge of every half
                  // the room actually shows (see [_trustedMergedRow]), or null.
                  //
                  // Deferred until BOTH reads are done: the halves are only
                  // trustworthy once `recordings` has landed. If the merged
                  // read finishes FIRST the halves are transiently none -- and
                  // a recordings read landing afterwards could withdraw it,
                  // unmounting a possibly-playing merged player mid-frame. Not
                  // showing it until the count is settled keeps the bar on its
                  // shimmer (the load machine is `loading` until both land) and
                  // never exposes then yanks the player.
                  final readsSettled =
                      recordingsSnapshot.connectionState ==
                          ConnectionState.done &&
                      mergedSnapshot.connectionState == ConnectionState.done;
                  final mergedRow = readsSettled
                      ? _trustedMergedRow(recordings, mergedList)
                      : null;

                  // Rebuilt here, not reused from above, because only here is
                  // the merged row known: with one on screen the turn times
                  // anchor to its start; without one they keep the first-turn
                  // origin. Re-anchoring shifts every time by one constant, so
                  // it changes no order and no time KIND -- the eligibility and
                  // the caveats worked out above still hold.
                  //
                  // Stably sorted by [CallTurn.at] HERE, once, so the SAME
                  // ordered list feeds both the playback controller and
                  // [TurnTimeline]. `_turnsOf` returns turns GROUPED by half,
                  // but [TurnTimeline] renders them re-sorted by time
                  // (`_byTime`) and its `activeIndex`/`onSeekTurn` are indices
                  // into THAT rendered order (its class doc's index-space
                  // contract). Handing the controller the unsorted grouped list
                  // would resolve an index against a different order -- an
                  // interleaved conversation would then highlight and seek the
                  // WRONG turn. Sorting once with the same stable rule keeps
                  // the two in lockstep; [TurnTimeline]'s own re-sort of an
                  // already-sorted list is a no-op.
                  final displayTurns = turns.isEmpty
                      ? const <CallTurn>[]
                      : _byCallTime(
                          _turnsOf(
                            transcript,
                            l10n,
                            recordingOriginMs:
                                mergedRow?.content.mergedStartSfuMs,
                            mergedRow: mergedRow,
                            recordings: recordings,
                          ),
                        );

                  // Karaoke: (re)wire, or tear down, the playback controller
                  // for the merged row on screen -- in the SAME build that
                  // hands [TurnTimeline] these same turns, since the
                  // controller's index resolution assumes the two move together
                  // (spec section 4). A no-op teardown when no merged row is
                  // shown, which is what keeps the null-recording screen
                  // rendering EXACTLY as it does today.
                  _syncPlayback(mergedRow, displayTurns);

                  // The "Full call" recording is a FLOATING card overlaying
                  // the transcript from the top -- so expanding the
                  // per-device rows is visible at ANY scroll position,
                  // including once karaoke has auto-scrolled DOWN into the
                  // turns. Inline at the top of the scroll content (the prior
                  // design) the rows opened off-screen and the chevron did
                  // nothing visible.
                  //
                  // The transcript stays a SINGLE [CustomScrollView] (spec
                  // section 2: [TurnTimeline]'s karaoke auto-scroll watches its
                  // NEAREST ancestor [Scrollable], so there must be exactly
                  // one). The card is a [Stack] SIBLING painted OVER it, never
                  // a second scrollable -- it does not intercept the
                  // transcript's own scroll (its footprint sits above the
                  // turns, which are pushed clear by the scroll view's top
                  // padding) and its expansion overlays rather than reflows the
                  // conversation.
                  return Stack(
                    children: [
                      // The transcript: the one scrollable. Its top padding
                      // clears the collapsed floating card so the first turns
                      // are not hidden behind the overlay. NON-LAZY body (a
                      // plain [SliverToBoxAdapter], matching today's eager
                      // build), so every turn keeps a live [BuildContext] for
                      // karaoke's `Scrollable.ensureVisible` (spec section 2).
                      CustomScrollView(
                        slivers: [
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                _fullCallCardInset(context),
                                16,
                                24,
                              ),
                              child: _bodySection(
                                transcript: transcript,
                                displayTurns: displayTurns,
                                recordingTimes: recordingTimes,
                                clocksUnreconciled: clocksUnreconciled,
                                approximate: approximate,
                                unstated: unstated,
                                theme: theme,
                                l10n: l10n,
                              ),
                            ),
                          ),
                        ],
                      ),
                      // The floating Full-call card, OVER the transcript. Its
                      // always-visible header is the merged player / load-state
                      // face plus the chevron; only the per-device rows BELOW
                      // it animate open/closed, overlaying the transcript when
                      // expanded (spec section 2/D3). The merged player is a
                      // SINGLE stateful instance kept in that header -- never
                      // duplicated across an expand/collapse -- see
                      // [_FullCallCard]'s own doc.
                      _FullCallCard(
                        theme: theme,
                        l10n: l10n,
                        state: _loadController.state,
                        stillSendingHere: _stillSendingHere,
                        mergedPlayer: mergedRow == null
                            ? null
                            : _mergedRecordingPlayer(mergedRow, theme),
                        hasDeviceRows: recordings.isNotEmpty,
                        expanded: _devicesExpanded,
                        onToggle: () => setState(
                          () => _devicesExpanded = !_devicesExpanded,
                        ),
                        onRetry: _retry,
                        deviceRows: recordings.isEmpty
                            ? const <Widget>[]
                            : _recordingsSection(recordings, theme, l10n),
                      ),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  /// The caveats, the conversation (one timeline, or the per-speaker sections
  /// when it cannot be placed) and the notes below it -- everything that used
  /// to sit in the dialog's [ListView] apart from the recording rows, which
  /// have moved to the pinned bar and the expandable per-device sliver above.
  Widget _bodySection({
    required CallTranscript transcript,
    required List<CallTurn> displayTurns,
    required Map<String, DateTime> recordingTimes,
    required bool clocksUnreconciled,
    required bool approximate,
    required bool unstated,
    required ThemeData theme,
    required L10n l10n,
  }) {
    // WHOLE-TRANSCRIPT PAYWALL (#8792 task 3). Read live here, at the top of
    // every build of this section, never cached in State: the root principle
    // is that entitlement is re-checked AT READ TIME on every derived
    // surface, so a subscribed->unsubscribed downgrade re-locks on the very
    // next rebuild (spec section "Root principle"). Replaces the WHOLE
    // conversation body -- caveats, turns/per-speaker sections, and the notes
    // below them -- with one banner, so neither half's words (nor the shape
    // of who said how much) render for an unsubscribed viewer. The
    // recordings/Full-call audio ABOVE this section is NOT gated: the paywall
    // audit (#8792) found only the transcript WORDS reachable outside
    // `transcript_view.dart`, never the raw audio, which already plays for
    // anybody in the room today. The gate is the app's, not cryptographic:
    // the words live in the room like the rest of the call.
    if (!MatrixState
        .pangeaController
        .subscriptionController
        .showSubscriptionGatedContent) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: LockedPreviewBanner(
          label: l10n.unlockCallTranscript,
          fontSize: 16,
        ),
      );
    }

    // A half with no transcript event of its own but WITH a saved recording is
    // not absent: its audio uploaded and the transcript of it is still being
    // produced (a device publishes its transcript just after its audio -- see
    // `call_record.dart`). Reporting "No transcript" here would break the rule
    // that absence is concluded only from an exhausted read
    // (voice-video-calls.instructions.md): the read is not exhausted while the
    // transcript is one event behind its own recording.
    //
    // ONLY our OWN half, and ONLY while its recording is RECENT. Two bounds,
    // because either alone still leaves a permanent loading state:
    //  - own only: a REMOTE (foreign or older client) can write audio and never
    //    a transcript, so "still transcribing" for it would hide a real absence
    //    forever.
    //  - recent only: with CALL_RECORDING_TRANSCRIPT off, `finish` publishes the
    //    transcript BEFORE the audio and nothing replays a failed send, so our
    //    OWN half can be absent-with-recording permanently when the publish
    //    failed all its attempts. Bounding to a recent recording lets that
    //    settle to the honest "No transcript" once the transcript has had time
    //    to arrive and did not.
    // The window is generous -- the transcript normally lands seconds after its
    // audio -- so a real in-flight half is never cut short.
    const transcribingWindow = Duration(minutes: 5);
    final me = widget.room.client.userID;
    final now = (widget.now ?? DateTime.now)();
    bool transcribing(TranscriptHalf half) {
      if (half.state != HalfState.absent || half.senderId != me) return false;
      if (_stillSendingHere) return true;
      final recordedAt = recordingTimes[half.senderId];
      return recordedAt != null &&
          now.difference(recordedAt) < transcribingWindow;
    }

    // Task 3 (#8792): the recordings the view already fetches name which
    // speakers have a manifest recording -- `recordingTimes` is keyed by sender
    // exactly for this (see its own doc above). Never on the VIEWER's OWN half:
    // the on-demand path only produces a PEER's half (`_produceOnePeer` refuses
    // `spokenBy == self`), so offering it on one's own half is a button that can
    // only no-op. The viewer's own half is the ordinary call-end flow's job.
    bool hasRecording(TranscriptHalf half) =>
        half.senderId != me && recordingTimes.containsKey(half.senderId);

    // Nothing left for the reader to do about these: their recording is here.
    for (final half in transcript.halves) {
      if (half.waitsOnItsRecording && hasRecording(half)) {
        final deadline = recordingTimes[half.senderId]!.add(transcribingWindow);
        _autoFill(half, deadline: now.isBefore(deadline) ? deadline : null);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // One caveat per REASON the read could not conclude, and every reason
        // that applies. They used to share a single line -- the one about a
        // call being too long -- so a room we could not decrypt and a peer we
        // could not name were both explained away as length. That is the
        // failure this whole feature is built against, reached from the only
        // direction still open: not a claim about what somebody said, but a
        // confident, specific, wrong account of why we cannot say.
        //
        // Not one winner. Unlike the clock caveats below, none of these makes
        // another WRONG -- they are independent facts about one read, and
        // suppressing a true one to keep the list short is the same collapse in
        // miniature. Ordered by how much of the screen each explains:
        // encryption accounts for the whole of it, an unnamed participant for a
        // person missing from it, our own ceiling for words missing from a
        // section that is there.
        if (transcript.readLimits.contains(TranscriptReadLimit.roomEncrypted))
          _Caveat(text: l10n.callTranscriptRoomEncrypted),
        if (transcript.readLimits.contains(
          TranscriptReadLimit.participantsUnknown,
        ))
          _Caveat(text: l10n.callTranscriptParticipantsUnknown),
        if (transcript.readLimits.contains(TranscriptReadLimit.readerCeiling))
          _Caveat(text: l10n.callTranscriptStoppedEarly),
        if (clocksUnreconciled)
          _Caveat(text: l10n.callTranscriptUnreconciledClocks),
        if (approximate) _Caveat(text: l10n.callTranscriptApproximateTimes),
        if (unstated) _Caveat(text: l10n.callTranscriptUnstatedTimes),

        if (displayTurns.isNotEmpty)
          // The karaoke wiring is null-safe: [_playback] is non-null only while
          // a merged "Full call" row is shown (see [_syncPlayback]), and while
          // it is null [TurnTimeline] renders EXACTLY as it does today.
          TurnTimeline(
            turns: displayTurns,
            activeIndex: _playback?.activeIndex,
            isPlaying: _playback?.isPlaying,
            onSeekTurn: _playback == null ? null : _seekToTurnGuarded,
          )
        else
          for (final half in transcript.halves)
            _HalfSection(
              half: half,
              name: _nameFor(half.senderId, l10n),
              transcribing: transcribing(half),
              theme: theme,
              l10n: l10n,
              hasRecording: hasRecording(half),
              onDemandInFlight: _onDemandInFlight.contains(half.senderId),
              onDemandUnavailable: _onDemandUnavailable.contains(half.senderId),
              onTranscribe: () => unawaited(_onTranscribeTapped(half.senderId)),
            ),

        // BELOW the conversation, never inside it. Absent, silent and
        // unreadable are facts about a HALF and have no moment they happened
        // at; a place in the timeline would invent one, at an instant nobody
        // spoke. The per-speaker view says these itself, so they are added out
        // here only when the timeline is what is drawn.
        if (displayTurns.isNotEmpty) ...[
          // Worked out here, where the recording set is in scope, so a half
          // still being transcribed drops out of the notes and shows as loading
          // instead. An absent half, and one whose chunks never came back,
          // carry the same on-demand offer the per-speaker view gives them
          // (#8792); every other note is text alone, as before.
          for (final half in transcript.halves)
            if (_noteFor(half, l10n, transcribing: transcribing(half))
                case final note?)
              if (half.state == HalfState.absent || half.waitsOnItsRecording)
                ..._onDemandOffer(
                  note: note,
                  name: _nameFor(half.senderId, l10n),
                  l10n: l10n,
                  hasRecording: hasRecording(half),
                  inFlight: _onDemandInFlight.contains(half.senderId),
                  unavailable: _onDemandUnavailable.contains(half.senderId),
                  onTranscribe: () =>
                      unawaited(_onTranscribeTapped(half.senderId)),
                )
              else
                _Muted(text: note),
          // A half still being transcribed is loading, not missing. The
          // per-speaker view says this in the half's own section; the timeline
          // says it here, below the conversation, beside the absent/silent
          // notes. See `transcribing` above.
          for (final half in transcript.halves)
            if (transcribing(half))
              _Loading(
                text: l10n.callTranscriptTranscribing(
                  _nameFor(half.senderId, l10n),
                ),
              ),
        ],
      ],
    );
  }

  /// The call's saved audio, one row per device that wrote a
  /// `pangea.call_audio` half -- or nothing at all when [recordings] is
  /// empty, which includes both "read, and there are none" and "still
  /// reading": the caller does not tell the two apart, and the answer is the
  /// same screen either way. See [_recordings].
  List<Widget> _recordingsSection(
    List<CallAudioRecording> recordings,
    ThemeData theme,
    L10n l10n,
  ) {
    if (recordings.isEmpty) return const [];

    return [
      Text(
        l10n.callTranscriptRecordings,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      for (final recording in recordings) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              // The speaker's OWN avatar, built from the room member -- its
              // name/letter is [_displayNameOf] (the real display name, never
              // the "You" label), for the same reason the timeline's avatars
              // are: the fallback would otherwise draw a "Y" for every one of
              // your own recordings.
              Avatar(
                userId: recording.senderId,
                mxContent: _avatarOf(recording.senderId),
                name: _displayNameOf(recording.senderId),
                size: 36,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  // The SAME name the transcript itself uses for this half's
                  // sender -- "You" for our own recording, the transcript's own
                  // fallback-to-Matrix-displayname for the other side -- so one
                  // person is never called two different things on one screen.
                  _nameFor(recording.senderId, l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        AudioPlayerWidget(
          // Keyed by the recording's own event id, NOT left to positional
          // reconciliation: [_refreshRecordings] can now swap in a longer
          // recordings list live (a late half), and relations arrive
          // newest-first, so an unkeyed list would re-associate an existing
          // player's State with a DIFFERENT recording on insertion --
          // hijacking an in-flight per-device download. A stable per-event key
          // keeps each player's State with its own recording across the swap.
          key: ValueKey(recording.eventId),
          // `AudioPlayerWidget` downloads and plays through
          // `Event.downloadAndDecryptAttachment`, which refuses any event
          // whose TYPE is not `m.room.message`/`m.sticker` before it looks
          // at content -- `pangea.call_audio` is neither, so the real event
          // cannot be handed to it directly. `_recordingEvent` relabels the
          // same url, mimetype and size this recording already carries as
          // an ordinary `m.audio` message; see its own doc for why that is
          // safe.
          _recordingEvent(recording, widget.room),
          color: theme.colorScheme.primary,
          linkColor: theme.colorScheme.primary,
          fontSize: 14,
          eventId: recording.eventId,
          roomId: widget.room.id,
          senderId: recording.senderId,
          listeningCategory: DosageListeningCategory.forCallRecording(
            senderId: recording.senderId,
            ownUserId: widget.room.client.userID,
          ),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  /// The merged, full-call recording's compact transport for the pinned
  /// Full-call bar's [CallRecordingsLoadState.ready] state (see
  /// [_MergedFullCallControl]). NOT a stock [AudioPlayerWidget]: that widget
  /// creates its own [AudioPlayer] only AFTER an async download
  /// (`audio_player.dart` `_onButtonTap`), so a bar-started playback is
  /// invisible to this widget at the ownership edge and never drove the karaoke
  /// highlight. This control's play/pause instead drives the transcript's OWN
  /// merged-playback path, which claims ownership and attaches observation
  /// synchronously.
  ///
  /// That path needs [_matrix] even when [_syncPlayback] built no controller (a
  /// merged recording with no timeline-eligible turns), so ensure it is set
  /// here -- this runs in the SAME build, right after [_syncPlayback].
  Widget _mergedRecordingPlayer(CallAudioMergedRecording row, ThemeData theme) {
    final matrix = _matrix ??= Matrix.of(context);
    return _MergedFullCallControl(
      matrix: matrix,
      row: row,
      theme: theme,
      l10n: L10n.of(context),
      onPlayFromStart: () => _startAndPlayMerged(row),
      onResume: _playSharedPlayer,
    );
  }

  /// Stably sorts [turns] by [CallTurn.at], ties broken by original index --
  /// the SAME rule [TurnTimeline] applies to `widget.turns` internally (its
  /// private `_byTime`), replicated here because it is private to
  /// `turn_timeline.dart`. The playback controller resolves an active/seek
  /// index against whatever list it is given, and [TurnTimeline] renders (and
  /// so numbers) turns in this sorted order -- feeding the two the same sorted
  /// list is what keeps a given index naming the same turn in both. See the
  /// sort site in [build]. Idempotent against [TurnTimeline]'s own re-sort (a
  /// stable sort of an already-sorted list preserves it).
  static List<CallTurn> _byCallTime(List<CallTurn> turns) {
    final indices = List<int>.generate(turns.length, (i) => i)
      ..sort((a, b) {
        final byTime = turns[a].at.compareTo(turns[b].at);
        return byTime != 0 ? byTime : a.compareTo(b);
      });
    return [for (final i in indices) turns[i]];
  }

  /// Both halves flattened into one column, in the order they were spoken.
  ///
  /// Only ever called once [CallTranscript.timelineEligible] has answered yes,
  /// which is what makes the `!` on each position safe: eligibility IS the
  /// promise that every displayed segment carries one. The widget sorts what
  /// it is given, so this does not.
  ///
  /// The two sides of this seam speak different units, and converting between
  /// them is this method's real job. A segment's `atMs` is an ABSOLUTE Unix
  /// millisecond -- that is what makes two devices comparable at all -- while
  /// a turn's `at` is time ELAPSED, and gets printed as `m:ss`. Handing the
  /// absolute value straight over renders a call that began in 2026 as some
  /// twenty-eight million minutes in.
  ///
  /// The other conversion is between two DEVICES. A position is stamped from
  /// the writing device's own wall clock, and merging both halves by comparing
  /// those absolute values compares two clocks: a constant skew shifts one
  /// speaker's whole half, so the transcript states the wrong person spoke
  /// first. Each half's [CallTranscript.clockShiftFor] moves it onto the one
  /// clock both devices observed -- the SFU's -- before anything is ordered.
  ///
  /// The shift is applied HERE and nothing on the wire is rewritten. What a
  /// device asserted stays what it asserted; putting two halves side by side
  /// is a reader's problem, which is also why no migration is needed for the
  /// calls already in people's rooms.
  /// [recordingOriginMs] is the merged "Full call" recording's start on the
  /// SFU clock ([CallAudioMergedContent.mergedStartSfuMs]), passed when such a
  /// recording is on screen so the turn times are measured from it and a
  /// printed time is a position in that recording. Null -- no merge, or a merge
  /// that carries no start -- keeps the origin at the first turn placed.
  ///
  /// [mergedRow] and [recordings] answer a DIFFERENT question from
  /// [recordingOriginMs]: not where the printed clock starts, but which turns
  /// may carry a recording-timeline window at all (see [CallTurn.audioStartMs]).
  /// That window is display-only and never feeds back into [CallTurn.at] or
  /// the standalone order, so it is computed from its own inputs rather than
  /// reusing [recordingOriginMs] -- [recordingOriginMs] is REFUSED (falls back
  /// to the first-turn origin) whenever the recording claims to start after
  /// somebody already spoke, a rule that protects the printed clock and must
  /// not also silently borrow a substitute origin for the window; the window
  /// has its own clamp for exactly that case instead. [recordings] is the same
  /// per-device `pangea.call_audio` list the "Recordings" rows below are built
  /// from -- needed because a [TranscriptHalf] carries no event id of its own
  /// once `_assembleDevices` (`transcript_assembly.dart`) has folded one
  /// sender's devices into it, so the only way to ask "is this half's audio
  /// part of the merge" is by the sender's RECORDING event id(s), read off
  /// this list, against [CallAudioMergedContent.sourceEventIds] -- ALL of
  /// them, when a sender has more than one; see the coverage check below for
  /// why.
  List<CallTurn> _turnsOf(
    CallTranscript transcript,
    L10n l10n, {
    int? recordingOriginMs,
    CallAudioMergedRecording? mergedRow,
    List<CallAudioRecording> recordings = const [],
  }) {
    final me = widget.room.client.userID;

    // Worked out once per HALF, not once per segment: one constant per half is
    // the whole correction, and that is also what keeps the render gate sound.
    // `timelineEligible` was answered on the raw positions, and subtracting a
    // single constant from all of a half's positions cannot reorder them, so a
    // half that was non-decreasing before the shift is non-decreasing after.
    final placed = [
      for (final half in transcript.halves)
        (half: half, shift: transcript.clockShiftFor(half)),
    ];

    // Asked once for the whole transcript, because that is its scope: a turn's
    // time is a difference against an origin taken across BOTH halves, so
    // whether it can be vouched for is a fact about the call, not about the
    // segment or the half it came from.
    final onOneClock = transcript.turnsShareOneClock;

    // The moment each segment is PLACED at, which for one that knows only its
    // chunk is the END of that chunk's audio rather than the estimate inside
    // it. That is the whole fix: placed at its estimate, a turn spoken forty
    // seconds into a chunk renders at the chunk's start and jumps ahead of the
    // other speaker's correctly timed question; placed at the latest moment it
    // could have been, it cannot render earlier than it was said.
    final keys = [
      for (final entry in placed)
        for (final segment in entry.half.segments)
          segment.orderKeyMs! - entry.shift,
    ];
    if (keys.isEmpty) return const [];

    // The keys we are prepared to STAND BEHIND: the ones from a half whose
    // writer says which of its positions are exact. Both kinds from such a half
    // qualify -- an exact key is a word's own start and an approximate one is
    // the end of a chunk of audio we captured, and both are real instants on
    // that device's clock.
    final vouched = [
      for (final entry in placed)
        if (entry.half.positionsMarked)
          for (final segment in entry.half.segments)
            segment.orderKeyMs! - entry.shift,
    ];

    // The earliest turn ANYWHERE in the transcript, not the earliest in each
    // half: the whole point is that one clock runs behind both columns, and
    // per-half origins would restart it for the second speaker.
    //
    // Taken over the VOUCHED keys, because every time on screen is a difference
    // from this one number and a difference is only as sound as both its ends.
    // An unmarked writer's position is a bare assertion -- it may be a word's
    // moment or a whole chunk's, and it never said which -- so letting one open
    // the transcript would have made every OTHER turn's plain `m:ss` an exact
    // offset from a number we had just told the reader we could not vouch for.
    // The stamp would look exact and be off by however wrong that half was.
    //
    // Falling back to every key when nothing is vouched costs nothing: a
    // transcript with no marked half prints no times at all, so the origin then
    // only orders turns, and ordering by an unvouched position is what such a
    // call has anyway.
    //
    // A turn from an unmarked half can therefore sit BEFORE the origin and take
    // a negative elapsed value. That is deliberate and it never reaches the
    // screen: such a turn prints no time, and a negative sorts it first, which
    // is where its own device put it.
    //
    // This origin is the first turn PLACED, not the moment the call connected,
    // and the two are different whenever a call opens with silence. Nothing on
    // the wire says when capture began -- each segment carries only its own
    // absolute time -- so the connect moment cannot be recovered here, and this
    // clock can therefore read a little short of the duration on the call card.
    // See `CallTurn.at`, which states the same contract.
    final firstPlaced = (vouched.isNotEmpty ? vouched : keys).reduce(
      (a, b) => a < b ? a : b,
    );

    // The origin every printed time is a difference from. Normally the first
    // turn placed, above -- but when a merged "Full call" recording is drawn,
    // its own start is used so a turn's time is where that turn sits in the
    // recording, and reading a time then scrubbing the player to it lands on
    // the same words. Both are on the SFU clock -- a segment's `orderKeyMs`
    // less its half's `shift` is on the SFU's clock, and so is
    // [CallAudioMergedContent.mergedStartSfuMs] -- so the difference is a real
    // elapsed. Only an origin AT OR BEFORE the first turn is taken: the
    // recording begins before anyone speaks, so a sound start is <= it; a
    // greater one (a foreign or malformed value) would push a real turn to a
    // negative time, so it is refused in favour of the first-turn origin.
    final start =
        (recordingOriginMs != null && recordingOriginMs <= firstPlaced)
        ? recordingOriginMs
        : firstPlaced;

    // A SEPARATE origin from [start] above, deliberately, even though both
    // read `mergedRow.content.mergedStartSfuMs` in production. [start] is
    // REFUSED (falls back to [firstPlaced]) whenever the recording claims to
    // begin after the first turn was placed -- a rule that protects the
    // PRINTED elapsed time and the standalone ORDER, both governed and
    // neither this window may perturb. The window below has no such
    // fallback to protect, and does not need [start]'s: a too-late origin
    // here simply clamps every window to its floor (see the loop below)
    // rather than silently borrowing an origin that was refused for an
    // unrelated reason.
    final windowOriginMs = mergedRow?.content.mergedStartSfuMs;
    final windowDurationMs = mergedRow?.content.durationMs;

    // Which senders' audio this merge actually covers. A `TranscriptHalf`
    // carries no event id of its own -- `_assembleDevices` folds however many
    // of one sender's `pangea.call_transcript` events into one half and keeps
    // none of their ids -- so the only id this reader can compare against
    // [CallAudioMergedContent.sourceEventIds] is that sender's
    // `pangea.call_audio` RECORDING event(s), read off [recordings]. A sender
    // with no recording at all is not covered, obviously; a sender with one
    // or more recordings is covered only when EVERY one of them is named by
    // this merge.
    //
    // SENDER-level, not event-level -- and deliberately conservative rather
    // than precise, CLOSED here rather than deferred. A sender can produce
    // more than one `pangea.call_audio` recording for one call -- two
    // devices, a capture drop-and-rejoin, or the ordinary convergence race
    // `CaptureElection`'s own doc describes (two of one account's devices can
    // each start capturing before their rosters converge, one then stopping)
    // -- and when this merge names only SOME of them, there is no way from
    // here to tell which of that sender's SEGMENTS came from the named
    // recording and which from the excluded one: `_assembleDevices` has
    // already folded a sender's several recordings into one half before this
    // method ever sees it, and kept no per-segment recording id to check
    // instead. Requiring EVERY recording of a sender to be named, rather than
    // ANY, is what keeps that unknown from ever reaching the screen: such a
    // sender gets NO window on ANY of their turns rather than a window that
    // might point at audio never mixed in -- no karaoke rather than wrong
    // karaoke. The ordinary two-party case (each sender exactly one
    // recording, both named) is unaffected: "every recording of one is
    // named" and "the one recording is named" are the same statement.
    //
    // A FUTURE per-segment, per-recording-precise coverage could still narrow
    // this to the exact stretch each recording actually contributed -- it
    // needs identity this layer does not carry, and belongs with the
    // >2-halves device-switch merge work, pangeachat/client#8878, which needs
    // the same identity. This is not that: it is the conservative rule that
    // makes today's coverage check HONEST rather than merely narrower than it
    // claims to be.
    final recordingsBySender = <String, List<CallAudioRecording>>{};
    for (final recording in recordings) {
      recordingsBySender
          .putIfAbsent(recording.senderId, () => [])
          .add(recording);
    }
    final mergeCoveredSenderIds = mergedRow == null
        ? const <String>{}
        : <String>{
            for (final entry in recordingsBySender.entries)
              if (entry.value.every(
                (recording) => mergedRow.content.sourceEventIds.contains(
                  recording.eventId,
                ),
              ))
                entry.key,
          };

    // Whether [half]'s turns may carry a recording-timeline window at all.
    // Every term is a reason the window would otherwise show a position
    // nothing backs: no recording on screen, or one that never declared its
    // own start; the transcript's two clocks never reconciled (asked exactly
    // as the printed-time caveat above asks it); THIS half's own clock never
    // compared to the SFU's, asked separately from `onOneClock` rather than
    // folded into it -- [CallTranscript.clockShiftFor] answers zero for both
    // "not reconciled" and "this half has no anchor", and treating either
    // zero as a real shift would place a window on a clock this half never
    // read; or this sender's audio simply is not part of the mix.
    bool windowEligible(TranscriptHalf half) =>
        windowOriginMs != null &&
        windowDurationMs != null &&
        onOneClock &&
        half.clockAnchor != null &&
        mergeCoveredSenderIds.contains(half.senderId);

    final turns = <CallTurn>[];
    // Shared across every half, deliberately: [_turnContentKey] already
    // embeds [senderId], so two different senders' segments never share a
    // content key and this one map naturally scopes each sender's own
    // ordinals without having to be reset per half.
    final identityOrdinals = <String, int>{};
    for (final entry in placed) {
      final eligible = windowEligible(entry.half);
      for (final segment in entry.half.segments) {
        // [audioStartMs] is this segment's own placement -- [atMs], never
        // [orderKeyMs] -- on the recording's clock: a precise segment's
        // window is a single instant ([spanMs] null makes [orderKeyMs] equal
        // [atMs] already), and an approximate one's window OPENS at the
        // earliest evidence of speech in its chunk, exactly where [atMs]
        // already places it for the same reason `_timeKindOf` reads it.
        // [audioEndMs] is [orderKeyMs] on that same clock: the end of the
        // window an approximate turn's estimate could fall anywhere in, and
        // equal to [audioStartMs] for a precise one. Neither ever substitutes
        // one for the other -- that substitution is exactly the defect
        // [orderKeyMs] exists to fix for [at] above, reintroduced here for a
        // different timeline if the two were ever swapped.
        int? audioStartMs;
        int? audioEndMs;
        if (eligible) {
          final rawStart = segment.atMs! - entry.shift - windowOriginMs!;
          audioStartMs = rawStart.clamp(0, windowDurationMs!);
          final rawEnd = segment.orderKeyMs! - entry.shift - windowOriginMs;
          audioEndMs = rawEnd.clamp(audioStartMs, windowDurationMs);
        }

        turns.add(
          CallTurn(
            senderId: entry.half.senderId,
            // The speaker's OWN name, not what the header will print. The
            // widget substitutes "You" for your own turns itself, and the
            // avatar needs the real one: handing it the label drew every
            // self-turn's avatar as the initial of the word "You".
            name: _displayNameOf(entry.half.senderId),
            avatarUrl: _avatarOf(entry.half.senderId),
            isMe: entry.half.senderId == me,
            at: Duration(
              milliseconds: segment.orderKeyMs! - entry.shift - start,
            ),
            time: _timeKindOf(segment, entry.half, onOneClock),
            text: segment.text,
            langCode: entry.half.langCode,
            audioStartMs: audioStartMs,
            audioEndMs: audioEndMs,
            identityKey: _turnIdentityKey(
              entry.half.senderId,
              segment,
              identityOrdinals,
            ),
          ),
        );
      }
    }
    return turns;
  }

  /// A [CallTurn.identityKey] for [segment] within [senderId]'s (already
  /// device-merged) half.
  ///
  /// Built from [segment]'s own content rather than its position in
  /// [TranscriptHalf.segments] -- which is what lets it survive a rebuild
  /// that inserts, removes or reorders a SIBLING segment in the same half.
  /// `atMs` is this segment's own absolute placement, untouched by anything
  /// else the half comes to contain, so the same spoken moment keeps the
  /// same key regardless of where it ends up in the list. A plain index
  /// cannot promise that: `_assembleDevices` (`transcript_assembly.dart`)
  /// PLACES a multi-device half's segments by position rather than
  /// concatenating them, so a second device's half joining the same sender
  /// -- a late recording finishing its own read after the dialog is already
  /// open -- can insert a new segment ahead of ones already on screen and
  /// shift their index, which would otherwise change their key and break a
  /// [GlobalKey] keyed on it (karaoke auto-scroll/highlight, #8797's own
  /// follow-on work).
  ///
  /// [senderId] is already unique across [CallTranscript.halves] --
  /// `assembleTranscript` groups every candidate into a half by a `Set` of
  /// sender ids, so no two halves in one transcript ever share one -- and
  /// `atMs` is unique WITHIN one half in the ordinary case. Two segments can
  /// still share an instant: one malformed chunk's shared fallback offset is
  /// stamped on every segment cut from it (see `_speechBeganAt` in
  /// `transcript_segments.dart`). [spanMs] -- null for a precise segment, the
  /// chunk's own delta for an approximate one -- and the segment's own
  /// [TranscriptSegment.text] break that tie before falling back to an
  /// accident.
  ///
  /// CONTENT alone is still not quite injective: two segments can share
  /// senderId, atMs, spanMs AND text all at once -- an approximate "yes", a
  /// pause, then another "yes" the writer estimated to the identical chunk,
  /// with nothing on the wire to tell the two apart. [ordinals] is what
  /// closes that gap. It counts occurrences PER content key -- the same
  /// string this method would otherwise return outright -- across every
  /// segment already keyed in this call to [_turnsOf], and the count is
  /// appended as one final field: the first segment with any given content
  /// key is `#0`, a genuine duplicate is `#1`, a third is `#2`, and so on.
  /// This is deliberately NOT a plain index into the half's segment list --
  /// see the doc above for why a bare position breaks a [GlobalKey] -- it is
  /// a position WITHIN one content-key GROUP, so it only moves when a
  /// SIBLING with the identical content is inserted ahead of it, never when
  /// an unrelated segment is: a later segment with fresh content leaves
  /// every existing key exactly as it was, and a later segment that happens
  /// to repeat an earlier one's content becomes the next ordinal in that
  /// group rather than colliding with it.
  ///
  /// The text is embedded VERBATIM, never hashed. A hash is lossy by
  /// construction -- two DIFFERENT texts can share one `hashCode`, which
  /// would silently reintroduce the same collision this key exists to rule
  /// out, only rarer and undetectable. `#` cannot appear in [senderId] (a
  /// Matrix user id) or in a formatted integer, so it never creates an
  /// ambiguous boundary among the first three fields. The ordinal is placed
  /// LAST, after the text, for the same reason the text used to be last:
  /// nothing reads this key back apart again, it is compared only for
  /// equality, and a `#` inside the text can only ever be part of the text
  /// because the ordinal that follows it is itself pure digits with no `#`
  /// of its own -- so reading from the end, the LAST `#` in the whole string
  /// is always this method's own final separator, whatever the text
  /// contains.
  ///
  /// [spanMs] is interpolated directly rather than defaulted to a sentinel
  /// integer: Dart prints a null `int?` as the literal string `null`, which
  /// no `int.toString()` output can ever equal, so a precise segment
  /// (`spanMs` absent) can never collide with an approximate one however
  /// that approximate segment's own span happens to be signed -- this holds
  /// without having to lean on [TranscriptSegment.spanMs] never being
  /// negative in practice.
  String _turnIdentityKey(
    String senderId,
    TranscriptSegment segment,
    Map<String, int> ordinals,
  ) {
    final contentKey = _turnContentKey(senderId, segment);
    final ordinal = ordinals.update(
      contentKey,
      (occurrences) => occurrences + 1,
      ifAbsent: () => 0,
    );
    return '$contentKey#$ordinal';
  }

  /// The content-derived portion of [_turnIdentityKey], broken out so the
  /// per-content-key ordinal counter there can group segments by this exact
  /// string without duplicating its derivation.
  String _turnContentKey(String senderId, TranscriptSegment segment) =>
      '$senderId#${segment.atMs!}#${segment.spanMs}#${segment.text}';

  /// What may be said about one segment's moment.
  ///
  /// The MARKER decides first, and it decides everything. A half that marks its
  /// positions has asserted which of them are a word's and which are a chunk's;
  /// a half that does not has asserted nothing, and NOTHING it carries can be
  /// labelled -- not its bare positions, and not its spans either. A "by T"
  /// from such a half would be a bound this app vouched for, resting on a
  /// position its own writer never characterised.
  ///
  /// The span is still honoured for ORDERING on an unmarked half, in
  /// [_turnsOf]. That is a different question with a different answer: a span
  /// can only move a turn LATER, so acting on one cannot invent precision, and
  /// a turn placed later than its device asked for is the safe direction. What
  /// may be SAID about the result is what the marker governs.
  ///
  /// The CLOCK decides before the marker, and it decides for the whole call.
  /// The marker is a claim by one writer about its own positions; it says
  /// nothing about whether that writer's clock was ever compared to the other
  /// speaker's. Our own writer sets `positions_marked` on every half while its
  /// anchor stays nullable -- `ClockAnchor.of` legitimately returns null when
  /// LiveKit's `joinedAt` is the unstamped protocol default of zero -- so the
  /// combination that defeats the marker is one we PRODUCE, not an exotic
  /// foreign client. Without this, two halves that were never reconciled printed
  /// plain `m:ss` while sitting on clocks that may disagree by minutes.
  ///
  /// Not corrected, and deliberately not: shifting one half by an offset
  /// measured for only one of them might invert an order that was already
  /// right, and we cannot say which. That trade is defensible. Presenting the
  /// uncorrected result as a time this app vouches for is not, and the choice
  /// between them is the same one already made for an unvouched origin: show
  /// no number rather than one that looks exact and is off by however far the
  /// two clocks stand apart.
  TurnTime _timeKindOf(
    TranscriptSegment segment,
    TranscriptHalf half,
    bool onOneClock,
  ) {
    if (!onOneClock) return TurnTime.unstated;
    if (!half.positionsMarked) return TurnTime.unstated;
    return segment.positionIsApproximate ? TurnTime.atOrBefore : TurnTime.exact;
  }

  /// What still needs saying about a half once its words are in the timeline,
  /// or null when the half is a clean record and needs nothing.
  String? _noteFor(
    TranscriptHalf half,
    L10n l10n, {
    required bool transcribing,
  }) {
    final name = _nameFor(half.senderId, l10n);
    // Still being transcribed -> shown as a loading row (see [_bodySection]),
    // never as a missing half.
    if (transcribing) return null;
    if (half.state == HalfState.absent) return l10n.callTranscriptNone(name);
    if (half.segments.isEmpty) return emptyHalfNote(half, name, l10n);
    if (half.state == HalfState.incomplete) {
      return partialHalfNote(half, name, l10n);
    }
    return null;
  }

  String _nameFor(String userId, L10n l10n) {
    if (userId == widget.room.client.userID) return l10n.you;
    return _displayNameOf(userId);
  }

  /// What this person is actually called, self included.
  ///
  /// Separate from [_nameFor] because the notes below the transcript address
  /// the reader ("You said nothing") while an avatar has to be the person's
  /// own, and one function cannot answer both.
  String _displayNameOf(String userId) =>
      widget.room.unsafeGetUserFromMemoryOrFallback(userId).calcDisplayname();

  Uri? _avatarOf(String userId) =>
      widget.room.unsafeGetUserFromMemoryOrFallback(userId).avatarUrl;
}

/// Presents one saved recording as an ordinary Matrix voice message, so
/// [AudioPlayerWidget] -- built to download and play an `m.room.message` of
/// type `m.audio` -- can do that for a `pangea.call_audio` half without
/// changing anything about the widget itself.
///
/// `pangea.call_audio`'s content is not that shape, and the mismatch is not
/// cosmetic. [CallAudioContent.toJson] writes [url], [mimetype] and [size]
/// at the TOP level of a `pangea.call_audio` EVENT, while the SDK's own
/// `Event.downloadAndDecryptAttachment` -- what the player calls on tap --
/// refuses any event whose TYPE is not `m.room.message` or `m.sticker`
/// before it ever looks at content:
/// ```
/// if (![EventTypes.Message, EventTypes.Sticker].contains(type)) {
///   throw ("This event has the type '$type' and so it can't contain an
///   attachment.");
/// }
/// ```
/// Handing the real event to the player would therefore throw on every tap,
/// caught by the player's own `catch` and surfaced as a download-failed
/// snackbar -- a control that renders and never plays.
///
/// So this relabels rather than reinvents. The mxc [url] this returns is the
/// SAME url the recorder already uploaded to and the writer already
/// published -- nothing is re-uploaded, re-sent, or copied -- and the
/// `info.size`/`info.mimetype` the player reads to size and decode the
/// download are the same facts [CallAudioContent] already carries, just
/// nested where a normal voice message keeps them. The room is unencrypted
/// (see [CallAudioContent]'s own docs), so there is no `file` block to
/// forge and nothing here decrypts anything either.
/// [_recordingEvent], for a test that the rows play what a call recording
/// plays ([isCallRecordingEvent]).
@visibleForTesting
Event halfRecordingPlaybackEvent(CallAudioRecording recording, Room room) =>
    _recordingEvent(recording, room);

Event _recordingEvent(CallAudioRecording recording, Room room) =>
    callRecordingPlaybackEvent(
      eventId: recording.eventId,
      senderId: recording.senderId,
      originServerTs: recording.originServerTs,
      room: room,
      url: recording.content.url,
      mimetype: recording.content.mimetype,
      size: recording.content.size,
      durationMs: recording.content.durationMs,
    );

/// [_mergedRecordingEvent], for a test that the merged file plays what a call
/// recording plays ([isCallRecordingEvent]).
@visibleForTesting
Event mergedRecordingPlaybackEvent(
  CallAudioMergedRecording recording,
  Room room,
) => _mergedRecordingEvent(recording, room);

/// The merged, full-call recording presented as an ordinary Matrix voice
/// message, so [AudioPlayerWidget] can play a `pangea.call_audio_merged` event
/// on the same terms [_recordingEvent] lets it play a `pangea.call_audio` half.
///
/// The reasoning is [_recordingEvent]'s exactly -- see it in full. The player's
/// `Event.downloadAndDecryptAttachment` refuses any event whose TYPE is not
/// `m.room.message`/`m.sticker`, and `pangea.call_audio_merged` is neither, so
/// handing the real event to the player throws on every tap. This relabels the
/// SAME url, mimetype and size [CallAudioMergedContent] already carries as an
/// ordinary `m.audio` message -- nothing is re-uploaded, and the room is
/// unencrypted (see [CallAudioMergedContent]'s own docs), so there is no `file`
/// block to forge and nothing here decrypts anything either.
Event _mergedRecordingEvent(CallAudioMergedRecording recording, Room room) =>
    callRecordingPlaybackEvent(
      eventId: recording.eventId,
      senderId: recording.senderId,
      originServerTs: recording.originServerTs,
      room: room,
      url: recording.content.url,
      mimetype: recording.content.mimetype,
      size: recording.content.size,
      durationMs: recording.content.durationMs,
    );

/// What to say about a half that carries no words.
///
/// ONE function for both shapes of this screen. The per-speaker sections and
/// the notes under the timeline ask exactly this question and each carried its
/// own copy of the ladder, which is a second place for a cause to be added to
/// only one of them.
///
/// **A `switch` over [HalfIssue] with no default, deliberately.** As a chain of
/// `if`s with a fallthrough this was a second inventory of the causes, kept by
/// hand beside the enum -- so a cause could be added to [HalfIssue], ranked in
/// [TranscriptHalf.issue], and never reach a sentence: `audioDroppedAtCapture`
/// and `audioHeldByAnotherDevice` both landed that way and both told the
/// learner their words could not be READ, about audio no reader ever saw. A
/// non-exhaustive switch does not compile, so the next cause added to the enum
/// cannot be silently absent from this screen: somebody has to decide what it
/// says.
///
/// Every branch below the first asks [TranscriptHalf.issue] rather than
/// re-deriving anything, so the sentence a person reads and the line a bug
/// report is diagnosed from can never name different reasons for the same half.
///
/// Public only so a test can hold it against every [HalfIssue] at once; nothing
/// outside this file calls it.
@visibleForTesting
String emptyHalfNote(TranscriptHalf half, String name, L10n l10n) {
  // Asked of the half rather than of [TranscriptHalf.issue], and ahead of it.
  // "They said nothing" is a definite claim about a person, the only thing
  // separating it from "we could not find out" is which STATE an empty half is
  // in, and that distinction is too easy to invert at each site that needs it.
  // A silent half is a clean record, so its issue is `none` -- or a fact about
  // the read, like an unknown participant list, which does not stop it having
  // been silence.
  //
  // Except when the writer itself said why its half is empty. A device whose
  // tap failed, that was not the one recording, or that died mid-call writes
  // a well-formed empty half, which reads as silence or as our failure to
  // read -- the generic answers below. Its own stated cause replaces only
  // those two; every specific cause in the switch keeps its own sentence.
  final stated = writerStatedReason(half, name, l10n);
  if (half.saidNothing) return stated ?? l10n.callTranscriptSaidNothing(name);

  return switch (half.issue) {
    // An empty half whose audio our own detector held back was never read by
    // anything, so neither silence nor a failure to read names its cause.
    HalfIssue.audioSuppressedLocally => l10n.callTranscriptNoSpeechDetected(
      name,
    ),

    // The writer had words and dropped every one of them to fit the event under
    // the server's size limit. Nothing about that is a reading failure: the
    // words existed, we read what arrived exactly as it was sent, and "nothing
    // could be read from what they said" points whoever chases it at the wrong
    // device. Taken from `issue` rather than from `accounting.truncated`,
    // because OUR own trim sets that flag too -- and that is `tooLongToRead`, a
    // different device and a different answer.
    HalfIssue.tooLongToSend => l10n.callTranscriptTooLongToSend(name),

    // Four failures of the WRITING device, each named as its own. All four
    // otherwise fall through to "nothing could be read", which points whoever
    // chases it at the reader -- and for the last two that is not merely vague
    // but wrong, because nothing ever reached a reader to fail at.
    HalfIssue.microphoneRefused => l10n.callTranscriptMicrophoneRefused(name),
    HalfIssue.audioLost => l10n.callTranscriptAudioLost(name),

    // Not a failure at all, so it must not read as one: transcription is paid,
    // and the transcriber refused every chunk this speaker's device sent.
    HalfIssue.notSubscribed => l10n.callTranscriptNotSubscribed(name),
    HalfIssue.audioDroppedAtCapture => l10n.callTranscriptAudioDropped(name),
    HalfIssue.audioHeldByAnotherDevice => l10n.callTranscriptHeldByOtherDevice(
      name,
    ),

    // Reachable here only in one narrow shape -- an empty half whose chunks
    // WERE transcribed and came back with no words, and which also deferred a
    // stretch no sibling's half holds. `audioHeldByAnotherDevice` above answers
    // every other empty half that deferred anything. Its ordinary home is a
    // half that still carries words, where the note under the timeline says
    // part of it may be missing; this is the sentence for the case where there
    // is nothing left to say that about.
    //
    // KNOWN COPY DRIFT, recorded rather than papered over. This sentence says
    // "nothing from that device arrived", which was the whole of the condition
    // while a sibling WRITING excused a discard. The condition is now
    // containment -- no half of theirs states it held that stretch -- and a
    // sibling that wrote a half of some other stretch reaches this branch with
    // its half very much here. The conclusion the sentence draws is still true
    // and it is the part a learner acts on; the middle clause is narrower than
    // what it now describes. Re-wording it is a translation across every locale
    // and is the owner's call, so it is flagged rather than made here.
    HalfIssue.audioLeftToADeviceThatDidNotHoldIt =>
      l10n.callTranscriptDeviceNeverWrote(name),

    // Everything else, and only here a true statement: something of theirs was
    // there and WE are the ones who could not make a record of it. Listed one
    // by one rather than under a wildcard, because a wildcard is exactly the
    // fallthrough this switch replaced -- it would swallow the next cause added
    // to the enum in silence.
    //
    // `neverWritten` is unreachable from both callers, which check for an
    // absent half first; it is answered rather than excepted because a reader
    // of this function should not have to prove that to know what it returns.
    HalfIssue.none ||
    HalfIssue.neverWritten ||
    HalfIssue.tooLongToRead ||
    HalfIssue.participantsUnknown ||
    HalfIssue.contentUnreadable ||
    HalfIssue.drainAbandoned ||
    HalfIssue.writerSaidNothing ||
    HalfIssue.accountingImpossible ||
    HalfIssue.timesApproximate ||
    HalfIssue.timesUnstated ||
    HalfIssue.assembledFromSeveralDevices ||
    HalfIssue.writerStatedLoss ||
    HalfIssue.couldNotRead => stated ?? l10n.callTranscriptNothingRead(name),
  };
}

/// What to say under a half that carries words but is known not to be
/// everything: the writer's own stated loss when it gave one (a tap that died
/// part way, an app that died mid-call), else the ordinary partial note.
@visibleForTesting
String partialHalfNote(TranscriptHalf half, String name, L10n l10n) =>
    switch (half.accounting.reason) {
      CallHalfReason.tapFailed => l10n.callTranscriptReasonTapFailedPartial(
        name,
      ),
      CallHalfReason.recoveredPartial =>
        l10n.callTranscriptReasonRecoveredPartial(name),
      CallHalfReason.notCarrier ||
      CallHalfReason.micRefused ||
      CallHalfReason.capped ||
      CallHalfReason.notSubscribed ||
      CallHalfReason.sttFailed ||
      CallHalfReason.noCallKey ||
      null => l10n.callTranscriptPartial(name),
    };

/// The sentence for the cause the WRITER stated on its own half (`reason`), or
/// null when it stated none. Only the causes no older field carries are ever
/// written (see `CallHalfReason.writtenOnHalf`); the rest have their own
/// [HalfIssue] and sentence above, so they answer null here.
@visibleForTesting
String? writerStatedReason(TranscriptHalf half, String name, L10n l10n) =>
    switch (half.accounting.reason) {
      CallHalfReason.notCarrier => l10n.callTranscriptReasonNotCarrier(name),
      CallHalfReason.tapFailed => l10n.callTranscriptReasonTapFailed(name),
      CallHalfReason.recoveredPartial =>
        l10n.callTranscriptReasonRecoveredPartial(name),
      CallHalfReason.micRefused ||
      CallHalfReason.capped ||
      CallHalfReason.notSubscribed ||
      CallHalfReason.sttFailed ||
      CallHalfReason.noCallKey ||
      null => null,
    };

/// One speaker's side of the call.
///
/// Per speaker, not interleaved. What this view is for is a call whose turns
/// cannot all be placed: the two halves are recorded independently on two
/// devices, and without a position on every displayed segment, ordering one
/// against the other would be a guess presented as a record of who said what
/// when. A call that CAN be placed is drawn as one conversation instead, with
/// each half moved onto the SFU's clock first.
class _HalfSection extends StatelessWidget {
  final TranscriptHalf half;
  final String name;

  /// Whether this half is still being transcribed -- its recording is in the
  /// room but its transcript is one event behind (see the `transcribing`
  /// predicate in [_CallTranscriptViewState._bodySection]). Shown as loading,
  /// never as an absent half.
  final bool transcribing;
  final ThemeData theme;
  final L10n l10n;

  /// Task 3 (#8792): whether a MANIFEST recording is known for this half's
  /// speaker -- read from the recordings the view already fetches -- which is
  /// what gates offering the on-demand Transcribe button in the ABSENT branch
  /// below. Absent + no recording gets the plain "No transcript" note only.
  final bool hasRecording;

  /// Whether task 3's on-demand Transcribe button is currently running for
  /// this speaker. Shown as the [_Loading] shimmer in its place.
  final bool onDemandInFlight;

  /// Whether the last on-demand attempt for this speaker came back unusable
  /// -- the saved audio could not be downloaded (UNAVAILABLE-TERMINAL). A
  /// terminal note in place of the button, never a silently-stuck spinner.
  final bool onDemandUnavailable;

  /// Runs task 3's on-demand Transcribe flow for this half's speaker.
  final VoidCallback onTranscribe;

  const _HalfSection({
    required this.half,
    required this.name,
    required this.transcribing,
    required this.theme,
    required this.l10n,
    required this.hasRecording,
    required this.onDemandInFlight,
    required this.onDemandUnavailable,
    required this.onTranscribe,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      // A word card opened from this half keeps clear of the whole half, its
      // name and every segment, not only the segment the word is in.
      child: MessageCardClearance(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            ..._body(),
          ],
        ),
      ),
    );
  }

  List<Widget> _body() {
    // Still being transcribed: this device's recording is in the room and its
    // transcript is one event behind. Not absent -- the read is not exhausted
    // while the transcript is still coming, so it must not read as missing.
    if (transcribing) {
      return [_Loading(text: l10n.callTranscriptTranscribing(name))];
    }

    // ABSENT is a statement about a half that was never written, and it is
    // only reachable from a read that reached the end. It is NOT "they were
    // silent": a silent speaker still writes an empty half, and that case is
    // the one below.
    if (half.state == HalfState.absent) {
      return _onDemandOffer(
        note: l10n.callTranscriptNone(name),
        name: name,
        l10n: l10n,
        hasRecording: hasRecording,
        inFlight: onDemandInFlight,
        unavailable: onDemandUnavailable,
        onTranscribe: onTranscribe,
      );
    }

    // A half whose chunks never came back was never produced from their audio,
    // so it is offered exactly as an absent half is (#8792): a subscribed
    // reader can have it transcribed from the recording.
    if (half.segments.isEmpty && half.waitsOnItsRecording) {
      return _onDemandOffer(
        note: emptyHalfNote(half, name, l10n),
        name: name,
        l10n: l10n,
        hasRecording: hasRecording,
        inFlight: onDemandInFlight,
        unavailable: onDemandUnavailable,
        onTranscribe: onTranscribe,
      );
    }

    // Shared with the notes drawn under the timeline, because it is the same
    // question. Two copies of this ladder is how the writer-side packing loss
    // came to read as a reading failure in the first place -- there is one
    // ladder now, and adding a cause to it reaches both shapes of the screen.
    if (half.segments.isEmpty) {
      return [_Muted(text: emptyHalfNote(half, name, l10n))];
    }

    return [
      for (final segment in half.segments)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: TranscriptTokens(
            text: segment.text,
            langCode: half.langCode,
            style: theme.textTheme.bodyMedium,
          ),
        ),

      // Said after the words, not instead of them: what we have is worth
      // reading, and the caveat is about what may be missing from it.
      if (half.waitsOnItsRecording && hasRecording) ...[
        const SizedBox(height: 4),
        ..._onDemandOffer(
          note: partialHalfNote(half, name, l10n),
          name: name,
          l10n: l10n,
          hasRecording: hasRecording,
          inFlight: onDemandInFlight,
          unavailable: onDemandUnavailable,
          onTranscribe: onTranscribe,
        ),
      ] else if (half.state == HalfState.incomplete) ...[
        const SizedBox(height: 4),
        _Caveat(text: partialHalfNote(half, name, l10n)),
      ],
    ];
  }
}

/// Task 3's (#8792) on-demand offer for a half nobody has transcribed from its
/// recording: [note], then the Transcribe button when [hasRecording].
///
/// Shared by an absent half and by one missing only chunks that never came
/// back, in both shapes of the screen, so the gating cannot drift
/// between them. A terminal note replaces the button once the audio proved
/// unusable ([unavailable]), and a loading row replaces it while a request
/// runs ([inFlight]) -- never a stuck button.
List<Widget> _onDemandOffer({
  required String note,
  required String name,
  required L10n l10n,
  required bool hasRecording,
  required bool inFlight,
  required bool unavailable,
  required VoidCallback onTranscribe,
}) {
  if (unavailable) {
    return [_Muted(text: l10n.callTranscriptAudioUnavailable(name))];
  }
  if (inFlight) {
    return [_Loading(text: l10n.callTranscriptTranscribing(name))];
  }
  return [
    _Muted(text: note),
    // A manifest recording exists for this speaker's unit but nobody has
    // transcribed it yet -- offer to on demand, rather than only ever waiting
    // for a subscriber to open this screen after the auto path already had its
    // chance (spec section 4 bullet 2).
    if (hasRecording) ...[
      const SizedBox(height: 4),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: onTranscribe,
          child: Text(l10n.callTranscriptTranscribeButton),
        ),
      ),
    ],
  ];
}

/// Task 3's (#8792) language picker: a plain list, shown when the peer's
/// languages did not resolve automatically (`getPublicAnalyticsProfile`
/// returned a null pair) and the viewer taps Transcribe anyway.
///
/// Deliberately NOT `PLanguageDropdown`/`PLanguageDialog` -- those save the
/// choice to the VIEWER'S OWN profile settings, which is not what this picker
/// is for: it names the language the TAPPED SPEAKER used on their saved
/// recording, a one-off choice for this transcription attempt only.
class _LanguagePickerDialog extends StatelessWidget {
  final List<LanguageModel> languages;

  const _LanguagePickerDialog({required this.languages});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return SimpleDialog(
      title: Text(l10n.callTranscriptChooseLanguage),
      children: [
        for (final language in languages)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(language.langCode),
            child: Text(language.getDisplayName(l10n)),
          ),
      ],
    );
  }
}

class _Muted extends StatelessWidget {
  final String text;

  const _Muted({required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        fontStyle: FontStyle.italic,
      ),
    );
  }
}

/// A half still being transcribed: a shimmering skeleton line above a muted
/// caption, shown where an absent half's "No transcript" note would otherwise
/// go. It says the transcript is on its way rather than missing -- the
/// recording is already in the room and its transcript publishes just behind
/// it.
///
/// Uses [ShimmerBox] -- the same loading face the "Full call" slot shows (see
/// [_FullCallCardState._shimmer]) -- deliberately, not a
/// [CircularProgressIndicator]. ShimmerBox's `Shimmer.fromColors` runs
/// `loop: 1`, so the animation ENDS and a test's `pumpAndSettle` settles; a
/// never-ending spinner would leave a live ticker after the widget tree is
/// torn down and fail the test at teardown.
class _Loading extends StatelessWidget {
  final String text;

  const _Loading({required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ShimmerBox(
            baseColor: theme.colorScheme.surfaceContainerHigh,
            highlightColor: theme.colorScheme.surfaceContainerHighest,
            width: double.infinity,
            height: 16,
            borderRadius: BorderRadius.circular(6),
          ),
          const SizedBox(height: 6),
          Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Caveat extends StatelessWidget {
  final String text;

  const _Caveat({required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;

  const _Message({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[const SizedBox(height: 8), action!],
          ],
        ),
      ),
    );
  }
}

/// The floating "Full call" card (spec section 2, item 1): always present once
/// the transcript has rendered, its content driven by the
/// [CallRecordingsLoadController]'s [state] -- the merged player when ready, a
/// shimmer while loading or preparing, a compact note (with retry when the
/// grace has elapsed) when there is none.
///
/// A floating card -- [Align] top-center, an
/// [AnimatedContainer]/[AnimatedSize] that is rounded, shadowed, bordered and
/// filled with opaque [ColorScheme.surface] -- so it OVERLAYS the transcript
/// rather than living inside the scroll content: expanding the per-device rows
/// is then visible at any scroll position, including after karaoke has
/// auto-scrolled down into the turns.
///
/// It deliberately does NOT reuse that card's [AnimatedCrossFade] between a
/// collapsed and an expanded FACE. The merged [mergedPlayer]
/// ([_MergedFullCallControl]) is STATEFUL and owns the shared audio player;
/// building it inside both faces of a crossfade would create two instances
/// fighting over that one player. Instead the header -- the label, the single
/// [mergedPlayer]/load-state face, and the chevron -- is ALWAYS shown, and only
/// the per-device rows BELOW it animate open/closed via [AnimatedSize]. The
/// player therefore stays a single instance at a stable position and never
/// rebuilds on a toggle.
class _FullCallCard extends StatelessWidget {
  const _FullCallCard({
    required this.theme,
    required this.l10n,
    required this.state,
    required this.stillSendingHere,
    required this.mergedPlayer,
    required this.hasDeviceRows,
    required this.expanded,
    required this.onToggle,
    required this.onRetry,
    required this.deviceRows,
  });

  final ThemeData theme;
  final L10n l10n;
  final ValueListenable<CallRecordingsLoadState> state;

  /// Whether this device has not finished sending the call yet.
  final bool stillSendingHere;

  /// The merged recording's player, pre-built by the state, or null when no
  /// merged row is on screen (so [CallRecordingsLoadState.ready] can never be
  /// reached without one). A SINGLE instance kept in the header -- see the
  /// class doc.
  final Widget? mergedPlayer;

  /// Whether there are per-device rows to reveal -- the chevron and the
  /// expandable section are shown only then (a call with zero halves has
  /// nothing to toggle).
  final bool hasDeviceRows;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onRetry;

  /// The per-device recording rows ([_recordingsSection]'s output), revealed by
  /// the chevron. Empty when [hasDeviceRows] is false.
  final List<Widget> deviceRows;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: FluffyThemes.columnWidth * 1.5,
          ),
          child: AnimatedContainer(
            duration: FluffyThemes.animationDuration,
            curve: Curves.easeInOut,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              // Opaque, so the card COVERS the transcript scrolling beneath it
              // rather than letting the turns show through the overlay.
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(AppConfig.borderRadius),
              border: Border.all(color: theme.dividerColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(30),
                  blurRadius: 8.0,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                children: [
                  // Swallow taps that land on the card's own footprint but miss
                  // a real control, so they never fall through to a transcript
                  // turn beneath the overlay (which would seek karaoke from a
                  // tap the reader meant for the card).
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {},
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The ALWAYS-visible header: label + the single
                      // player/load-state face + the chevron. Its
                      // ValueListenableBuilder is what re-renders the FACE on a
                      // state change; the [mergedPlayer] instance itself is
                      // stable across those rebuilds and across a toggle.
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                        child: ValueListenableBuilder<CallRecordingsLoadState>(
                          valueListenable: state,
                          builder: (context, loadState, _) => Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                l10n.callTranscriptFullCall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Expanded(child: _content(loadState)),
                                  if (hasDeviceRows)
                                    IconButton(
                                      onPressed: onToggle,
                                      tooltip: l10n.callTranscriptRecordings,
                                      icon: Icon(
                                        expanded
                                            ? Icons.expand_less
                                            : Icons.expand_more,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      // The per-device rows, revealed by the chevron and
                      // overlaying the transcript when open. Collapse HIDES them
                      // ([Offstage]) rather than removing them: the per-device
                      // [AudioPlayerWidget]s stay MOUNTED across expand/collapse,
                      // so a collapse never triggers their disposal. Removing
                      // them would (a) leak the shared-player listeners a
                      // non-owning AudioPlayerWidget's dispose does not clean up,
                      // and (b) for an actively-playing device row, clear
                      // `voiceMessageEventId` mid-unmount and setState during the
                      // locked build phase. Offstage keeps them alive and
                      // un-laid-out (so it still animates 0<->full and `find`
                      // skips them while collapsed).
                      if (hasDeviceRows)
                        AnimatedSize(
                          duration: FluffyThemes.animationDuration,
                          curve: FluffyThemes.animationCurve,
                          alignment: Alignment.topCenter,
                          child: Offstage(
                            offstage: !expanded,
                            // Cap the expanded rows to a fraction of the viewport
                            // and scroll them WITHIN the card (the activities
                            // ActivityDropdownContent pattern), so a short/
                            // landscape viewport -- or a many-device call --
                            // scrolls the rows here instead of overflowing the
                            // stationary overlay card, which cannot scroll and
                            // would clip the lower rows out of reach. This inner
                            // scrollable is NOT [TurnTimeline]'s ancestor: the
                            // transcript's single CustomScrollView is untouched,
                            // so karaoke auto-scroll still watches the right
                            // Scrollable. Short lists shrink-wrap below the cap
                            // (SingleChildScrollView sizes to min(content, max)),
                            // so there is no dead space when only a row or two.
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight:
                                    MediaQuery.sizeOf(context).height * 0.4,
                              ),
                              child: SingleChildScrollView(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    0,
                                    16,
                                    12,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: deviceRows,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(CallRecordingsLoadState loadState) {
    // The PLAYER is shown whenever there IS a merged row to play, driven by
    // the live [mergedPlayer] rather than the machine's `ready` -- the machine
    // latches `ready` terminally, but the selectable merged row can still go
    // away (a >2-half device switch is suppressed, a re-read flakes), and
    // rendering off the actual row keeps the two from diverging into an empty
    // "ready" slot. The machine's state only decides what to show when there
    // is NO player: a shimmer while still resolving, a note otherwise.
    final player = mergedPlayer;
    if (player != null) return player;
    // This device has not sent its own recording yet, so whatever the room
    // says about the full call is not the last word.
    if (stillSendingHere) {
      return _shimmer(l10n.callTranscriptPreparingRecording);
    }
    switch (loadState) {
      case CallRecordingsLoadState.loading:
        return _shimmer(null);
      case CallRecordingsLoadState.pendingMerge:
        return _shimmer(l10n.callTranscriptPreparingRecording);
      case CallRecordingsLoadState.none:
        return _note(retry: false);
      case CallRecordingsLoadState.unavailable:
      // `ready` with no player: the merge that latched it is no longer the
      // selectable row (suppressed, or a flaky re-read), so show the note with
      // a retry rather than a slot that can never fill.
      case CallRecordingsLoadState.ready:
        return _note(retry: true);
    }
  }

  Widget _shimmer(String? caption) {
    final child = ShimmerBox(
      baseColor: theme.colorScheme.surfaceContainerHigh,
      highlightColor: theme.colorScheme.surfaceContainerHighest,
      width: double.infinity,
      height: 40,
      borderRadius: BorderRadius.circular(12),
    );
    if (caption == null) return child;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        const SizedBox(height: 6),
        Text(
          caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _note({required bool retry}) {
    return Row(
      children: [
        Icon(
          Icons.mic_off_outlined,
          size: 20,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            l10n.callTranscriptNoRecording,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        if (retry)
          TextButton(onPressed: onRetry, child: Text(l10n.callTranscriptRetry)),
      ],
    );
  }
}

/// Thrown inside [_CallTranscriptViewState._startMergedPlayer] to ABORT a start
/// whose player was superseded (a fresh player claimed the SAME merged id) or
/// whose screen/ownership went away across an await -- as distinct from a
/// genuine load failure. The caller (a seek transaction, or the bar's play)
/// treats any throw as "abort", so both unwind identically; this type only lets
/// the catch tell an abort apart from a load error worth logging.
class _MergedStartAborted implements Exception {
  const _MergedStartAborted();
}

/// The merged "Full call" recording's compact transport (play/pause, a live
/// progress bar and elapsed time), shown in the pinned bar's
/// [CallRecordingsLoadState.ready] state in place of a stock
/// [AudioPlayerWidget].
///
/// A stock [AudioPlayerWidget] creates its own [AudioPlayer] only AFTER an
/// async download (`audio_player.dart` `_onButtonTap`), so the transcript can
/// never observe a bar-started playback from the shared-player ownership edge
/// -- the player does not exist yet when ownership flips. Pressing play on such
/// a bar therefore did NOT drive the karaoke highlight; it engaged only once a
/// transcript turn was tapped. This control instead drives the transcript's own
/// merged-playback path ([onPlayFromStart] -> `_startMergedPlayer`, which claims
/// ownership and attaches observation SYNCHRONOUSLY), so the
/// [CallPlaybackController] observes position from the first frame of a
/// bar-started playback and the highlight/auto-scroll follow. The per-device
/// rows keep their stock [AudioPlayerWidget]s -- only the MERGED bar is this
/// control.
class _MergedFullCallControl extends StatefulWidget {
  final MatrixState matrix;
  final CallAudioMergedRecording row;
  final ThemeData theme;
  final L10n l10n;

  /// Claims + loads the merged player and plays from the start. Throws on a
  /// load failure, so this control can surface a retry rather than wedge.
  final Future<void> Function() onPlayFromStart;

  /// Resumes the already-loaded, paused merged player.
  final Future<void> Function() onResume;

  const _MergedFullCallControl({
    required this.matrix,
    required this.row,
    required this.theme,
    required this.l10n,
    required this.onPlayFromStart,
    required this.onResume,
  });

  @override
  State<_MergedFullCallControl> createState() => _MergedFullCallControlState();
}

class _MergedFullCallControlState extends State<_MergedFullCallControl> {
  /// True while THIS control's own play-from-start is downloading -> a spinner
  /// in place of the play button.
  bool _starting = false;

  /// True when the last start FAILED to load -> a subtle retry rather than a
  /// wedged control. Cleared on the next tap.
  bool _loadFailed = false;

  /// Monotonic tap generation, bumped by EVERY [_onTap]. A tap expresses fresh
  /// intent; an in-flight op ([_replayFromStart]) captures the generation and,
  /// after its await, aborts if a newer tap bumped it -- so a pause tap that
  /// lands mid-replay is not overridden by the replay's resume (G-2). The
  /// analogue of the transcript's own await-then-recheck predicate, for the one
  /// await this control owns.
  int _tapGeneration = 0;

  MatrixState get _matrix => widget.matrix;
  String get _mergedId => widget.row.eventId;

  bool _isAtEnd(AudioPlayer player) {
    // End-of-track is recognised from the PROCESSING STATE first, not only
    // position>=duration: a track that reached [ProcessingState.completed] with
    // an unknown [AudioPlayer.duration] (which just_audio reports as null for
    // some sources) would otherwise read as "not at end", showing a pause icon
    // over silence and resuming at EOF on tap instead of replaying.
    if (player.playerState.processingState == ProcessingState.completed) {
      return true;
    }
    final duration = player.duration;
    return duration != null && player.position >= duration;
  }

  void _onTap() {
    if (_starting) return;
    // Every tap is fresh intent: bump the generation so any in-flight op
    // (a replay awaiting its seek) that captured an older one aborts its
    // continuation rather than overriding this tap (G-2).
    final generation = ++_tapGeneration;
    final owns = _matrix.voiceMessageEventId.value == _mergedId;
    final player = owns ? _matrix.audioPlayer : null;
    if (player != null) {
      if (player.playing && !_isAtEnd(player)) {
        // Fire-and-forget, but error-handled: an unhandled rejected pause()
        // would surface as an async error.
        unawaited(
          player.pause().catchError(
            (Object e, StackTrace s) =>
                Logs().w('Could not pause merged recording', e, s),
          ),
        );
      } else if (_isAtEnd(player)) {
        // Ran to the end: seek to 0 BEFORE resuming, awaited so a rejected seek
        // aborts the replay rather than resuming at EOF.
        unawaited(_replayFromStart(player, generation));
      } else {
        // Paused mid-track: resume via the transcript's play path (which keeps
        // observation attached to the shared player).
        unawaited(
          widget.onResume().catchError(
            (Object e, StackTrace s) =>
                Logs().w('Could not resume merged recording', e, s),
          ),
        );
      }
      return;
    }
    // Not started (or the shared player is on another surface): claim, load and
    // play from the start. A load failure surfaces as a retry rather than a
    // wedged control (F2).
    setState(() {
      _starting = true;
      _loadFailed = false;
    });
    widget
        .onPlayFromStart()
        .then((_) {
          if (mounted) setState(() => _starting = false);
        })
        .catchError((Object e, StackTrace s) {
          Logs().w('Could not start merged recording', e, s);
          if (mounted) {
            setState(() {
              _starting = false;
              _loadFailed = true;
            });
          }
        });
  }

  /// Replays [player] from the top: seek to zero, awaited inside a caught
  /// transaction, THEN resume. Seeking before resuming (and awaiting the seek)
  /// is what makes a replay start at 0 rather than resume at EOF; a rejected
  /// seek is caught and aborts the replay instead of surfacing as an unhandled
  /// async error. The seek is a real yield point, so after it we re-check --
  /// before resuming -- that (a) no NEWER tap superseded this replay
  /// ([generation]: a pause tap landing mid-seek must WIN, not be overridden by
  /// this resume -- G-2), and (b) the shared player is still ours (ownership +
  /// identity: it may have been taken over, or the control disposed, across the
  /// await).
  Future<void> _replayFromStart(AudioPlayer player, int generation) async {
    // Captured BEFORE the seek: this replay is for THIS row's merged event.
    // `_mergedId` reads `widget.row`, which the parent may rebind to a DIFFERENT
    // merge on this same State across the await (unreachable in v1 -- one stable
    // merge per call); comparing the captured id below, not the live `_mergedId`,
    // stops a stale replay resuming a different recording.
    final eventId = _mergedId;
    try {
      await player.seek(Duration.zero);
    } catch (e, s) {
      Logs().w('Could not restart merged recording', e, s);
      return;
    }
    if (!mounted) return;
    if (generation != _tapGeneration) return;
    if (_mergedId != eventId) return;
    if (_matrix.voiceMessageEventId.value != eventId) return;
    if (!identical(_matrix.audioPlayer, player)) return;
    try {
      await widget.onResume();
    } catch (e, s) {
      Logs().w('Could not resume merged recording', e, s);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild on ownership changes (another surface taking or returning the
    // shared player) and, while we own it, on the player's own position/state.
    return ValueListenableBuilder<String?>(
      valueListenable: _matrix.voiceMessageEventId,
      builder: (context, ownerId, _) {
        final player = ownerId == _mergedId ? _matrix.audioPlayer : null;
        if (player == null) {
          // The retry affordance belongs only here, where nothing is owned/
          // playing: a failed bar-start left [_loadFailed] set.
          return _row(playing: false, positionMs: 0, showRetry: _loadFailed);
        }
        // We own a live merged player again: any earlier bar-start failure is
        // STALE (playback recovered -- possibly via a turn tap this control
        // never saw), so drop the flag rather than leave the bar stuck on "Try
        // again" over a recording that is actually playing. Cleared after this
        // frame; the retry is already suppressed for this build via showRetry.
        if (_loadFailed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_loadFailed) setState(() => _loadFailed = false);
          });
        }
        return StreamBuilder<Object>(
          stream: StreamGroup.merge([
            player.positionStream,
            player.playerStateStream,
          ]),
          builder: (context, _) => _row(
            playing: player.playing && !_isAtEnd(player),
            positionMs: player.position.inMilliseconds,
            showRetry: false,
          ),
        );
      },
    );
  }

  Widget _row({
    required bool playing,
    required int positionMs,
    required bool showRetry,
  }) {
    final theme = widget.theme;
    final l10n = widget.l10n;
    final color = theme.colorScheme.primary;
    final durationMs = widget.row.content.durationMs;
    final clampedMs = durationMs <= 0 ? 0 : positionMs.clamp(0, durationMs);
    final progress = durationMs <= 0 ? 0.0 : clampedMs / durationMs;

    final Widget leading = _starting
        ? SizedBox(
            width: 48,
            height: 48,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            ),
          )
        : IconButton(
            onPressed: _onTap,
            color: color,
            tooltip: playing ? l10n.pause : l10n.resume,
            icon: Icon(playing ? Icons.pause_circle : Icons.play_circle),
          );

    final Widget middle = showRetry
        ? Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _onTap,
              child: Text(l10n.callTranscriptRetry),
            ),
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: color.withAlpha(40),
              color: color,
            ),
          );

    return Row(
      children: [
        leading,
        const SizedBox(width: 4),
        Expanded(child: middle),
        const SizedBox(width: 12),
        // "elapsed / total", not a bare "m:ss": a bare stamp would read as -- and
        // in a widget test collide with -- a turn's own printed time.
        Text(
          '${_fmt(clampedMs)} / ${_fmt(durationMs)}',
          style: theme.textTheme.bodySmall?.copyWith(color: color),
        ),
      ],
    );
  }

  /// `m:ss`, matching the stamps the rest of this feature prints.
  static String _fmt(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}
