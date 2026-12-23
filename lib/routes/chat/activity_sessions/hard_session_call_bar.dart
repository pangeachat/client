import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/bot_call/bot_call_repo.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/features/bot_call/live_voice_engine.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/user/direct_chat_contacts_extension.dart';
import 'package:fluffychat/features/user/widgets/user_result_tile.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/create_room_extension.dart';
import 'package:fluffychat/pangea/extensions/friend_dm_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_user_summaries_widget.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/microphone_off_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/pangea_search_bar.dart';

/// What sits where the composer would in a Hard session, which is played by
/// call with typing off: the way to call, "I'm done" after a dropped call,
/// and "Saving your call and checking your goals" once finishing is asked for
/// (activities-by-call plan, section 6).
class HardSessionCallBar extends StatefulWidget {
  final Room room;

  /// The app's active call; [MatrixState.activeCall] when null.
  final ValueNotifier<call_ui.CallSession?>? calls;

  /// How the partner's membership of a direct chat is read; [loadedMembership]
  /// by default.
  final PeerMembership membershipOf;

  const HardSessionCallBar({
    super.key,
    required this.room,
    @visibleForTesting this.calls,
    @visibleForTesting this.membershipOf = loadedMembership,
  });

  /// How long the saving message waits before it says the learner can leave.
  static const stillSavingAfter = Duration(seconds: 150);

  @override
  State<HardSessionCallBar> createState() => _HardSessionCallBarState();
}

class _HardSessionCallBarState extends State<HardSessionCallBar> {
  Timer? _stillSaving;
  bool _longSave = false;

  /// The partner's [PeerChat], read again on a sync that can change it (see
  /// [_onSync]), so the call button appears once they accept a chat request
  /// without leaving this screen.
  ({String peerId, PeerChat chat})? _peerChat;

  /// The partner the latest read was started for, null for none; a sync
  /// while a read is under way for the same partner reads nothing more.
  String? _readFor;

  /// The partner's direct chats as the latest read found them, so leaving one
  /// is known after the sync has dropped it from [Client.rooms].
  Set<String> _peerRooms = const {};
  StreamSubscription<SyncUpdate>? _sync;
  bool _reading = false;
  bool _readAgain = false;

  ActivityCallFinisher? get _finisher =>
      ActivityCallFinisher.forClient(widget.room.client);

  @override
  void initState() {
    super.initState();
    _sync = widget.room.client.onSync.stream.listen(_onSync);
    _readPeerChat();
  }

  @override
  void didUpdateWidget(covariant HardSessionCallBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room == widget.room) return;
    _sync?.cancel();
    _sync = widget.room.client.onSync.stream.listen(_onSync);
    _readPeerChat();
  }

  @override
  void dispose() {
    _stillSaving?.cancel();
    _sync?.cancel();
    super.dispose();
  }

  /// Reads the partner's [PeerChat] again only when [update] can change it:
  /// the partner changed, or the sync touches a direct chat with them or the
  /// list of direct chats. Every other sync costs nothing here.
  void _onSync(SyncUpdate update) {
    final peerId = _partner?.userId;
    if (peerId != _readFor ||
        (peerId != null &&
            syncTouchesPeerChat(
              widget.room.client,
              update,
              peerId,
              peerRooms: _peerRooms,
            ))) {
      _readPeerChat();
    }
  }

  /// Reads the partner's [PeerChat]; one read at a time, and once more after
  /// it when a sync landed meanwhile. A read that fails does not count as
  /// read: the next sync, whatever it touches, tries again.
  Future<void> _readPeerChat() async {
    if (_reading) {
      _readAgain = true;
      return;
    }
    _reading = true;
    try {
      do {
        _readAgain = false;
        final peerId = _readFor = _partner?.userId;
        _peerRooms = {
          if (peerId != null)
            for (final room in widget.room.client.rooms)
              if (room.directChatMatrixID == peerId) room.id,
        };
        try {
          final chat = peerId == null
              ? null
              : await peerChat(
                  widget.room.client,
                  peerId,
                  membershipOf: widget.membershipOf,
                );
          if (!mounted) return;
          setState(
            () => _peerChat = peerId == null || chat == null
                ? null
                : (peerId: peerId, chat: chat),
          );
        } catch (e, s) {
          _readFor = null;
          ErrorHandler.logError(e: e, s: s, data: {'roomId': widget.room.id});
        }
      } while (_readAgain);
    } finally {
      _reading = false;
    }
  }

  /// The way to reach the seated [partner]: Call through a chat both have
  /// joined; otherwise a chat request, sent or to send. Nothing until the
  /// first read.
  Widget? _partnerButton(BuildContext context, String partnerId, bool dropped) {
    final l10n = L10n.of(context);
    final read = _peerChat;
    if (read == null || read.peerId != partnerId) return null;
    if (read.chat.callable != null) {
      return ActivitySessionCTAButton(
        dropped ? l10n.activityCallAgain : l10n.activityCallPartner,
        () => placeActivityCall(context, widget.room, partnerId, video: false),
      );
    }
    if (read.chat.requestReceived) {
      return ActivitySessionCTAButton(
        l10n.activityCallAcceptChatRequest,
        () => _sendChatRequest(context, partnerId),
      );
    }
    if (read.chat.requestSent) {
      return ActivitySessionCTAButton(l10n.activityCallChatRequestSent, null);
    }
    return ActivitySessionCTAButton(
      l10n.activityCallSendChatRequest,
      () => _sendChatRequest(context, partnerId),
    );
  }

  /// Accepts the partner's chat request or sends one ([sendChatRequest]),
  /// then reads the chats again.
  Future<void> _sendChatRequest(BuildContext context, String partnerId) async {
    await showFutureLoadingDialog(
      context: context,
      future: () => sendChatRequest(widget.room.client, partnerId),
    );
    await _readPeerChat();
  }

  /// The other seated learner's seat, when the other seat is a person's.
  ActivityRoleModel? get _partner => widget.room.assignedRoles?.values
      .where((r) => r.userId != widget.room.client.userID)
      .where((r) => r.userId != BotName.byEnvironment)
      .firstOrNull;

  /// Whether the other seat is Pangea Bot's: the call is a live voice call
  /// with the bot (Phase 3).
  bool get _withBot =>
      widget.room.assignedRoles?.values.any(
        (r) => r.userId == BotName.byEnvironment,
      ) ??
      false;

  /// Measured from when finishing was asked for, not from when this screen
  /// opened, so leaving and coming back does not restart the wait.
  void _watchSaving(DateTime? since) {
    if (since == null) {
      _stillSaving?.cancel();
      _stillSaving = null;
      _longSave = false;
      return;
    }
    final left =
        HardSessionCallBar.stillSavingAfter - DateTime.now().difference(since);
    if (left <= Duration.zero) {
      _longSave = true;
      return;
    }
    _stillSaving ??= Timer(left, () {
      if (mounted) setState(() => _longSave = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final finisher = _finisher;
    if (finisher == null) return const SizedBox.shrink();
    final calls = widget.calls ?? Matrix.of(context).activeCall;
    return ValueListenableBuilder<call_ui.CallSession?>(
      valueListenable: calls,
      builder: (context, active, _) => ValueListenableBuilder(
        valueListenable: BotCallSession.active,
        builder: (context, botCall, _) => ListenableBuilder(
          listenable: Listenable.merge([finisher.revision, ?active, ?botCall]),
          builder: (context, _) => _buildBar(context, finisher, active),
        ),
      ),
    );
  }

  /// Whether a call for this session is live on this device: its screen or
  /// its docked tile is the way to it, so no other call is offered.
  bool _callLive(call_ui.CallSession? active) {
    final call = callPresentedIn(widget.room.id, active);
    if (call != null && !call.isOver) return true;
    // A call with Pangea Bot leaves [BotCallSession.active] as it ends.
    final bot = BotCallSession.presentedIn(widget.room.id);
    return bot != null && !bot.isOver;
  }

  Widget _buildBar(
    BuildContext context,
    ActivityCallFinisher finisher,
    call_ui.CallSession? active,
  ) {
    final l10n = L10n.of(context);
    // A finished seat is never offered a call, even for the moment before
    // the chat swaps this bar for the finished presentation.
    if (widget.room.hasCompletedRole) return const SizedBox.shrink();
    final since = finisher.savingSince(widget.room.id);
    _watchSaving(since);
    if (since != null) {
      // The summary's own waiting state, saying what is being waited on.
      return Padding(
        padding: const EdgeInsets.all(16),
        child: ActivitySummaryLoading(
          text: _longSave
              ? l10n.activityCallStillSaving
              : l10n.activityCallSaving,
        ),
      );
    }
    final dropped = finisher.hadDroppedCall(widget.room.id);
    final partner = _partner;
    // While this session's call is live, starting one is not offered.
    final callLive = _callLive(active);
    // A partner who has finished is never called: a call would earn them
    // nothing. This learner is then left to finish too.
    final partnerFinished = partner?.isFinished ?? false;
    // The activity screens' own full-width buttons: one voice call
    // (the camera can be turned on in the call), and "I'm done" after a
    // dropped call.
    final offersFinish = dropped || partnerFinished;
    if (callLive && !offersFinish) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: .min,
        spacing: 12,
        children: [
          // While the call is live, its screen or docked tile is the way to
          // it: no call is offered.
          if (!callLive) ...[
            if (_withBot)
              ActivitySessionCTAButton(
                dropped ? l10n.activityCallAgain : l10n.activityCallPangeaBot,
                () => startBotCall(context, widget.room),
              )
            else if (partner != null && !partnerFinished)
              ?_partnerButton(context, partner.userId, dropped)
            else if (partner == null && widget.room.canInvite)
              ActivitySessionCTAButton(
                l10n.activityCallAFriend,
                () => showCallAFriend(context, widget.room),
              ),
          ],
          if (offersFinish)
            ActivitySessionCTAButton(
              l10n.activityCallImDone,
              () => ActivityCallFinisher.requestDone(
                widget.room,
                liveCall: Matrix.of(context).activeCall.value,
              ),
            ),
        ],
      ),
    );
  }
}

/// Calls Pangea Bot for the Hard session [session]. Without Pro the
/// subscription page opens, as for any paid feature; a refusal is said the
/// way a failed friend call is, in a snackbar. A microphone the learner has not
/// allowed is explained in a dialog, as for a voice message.
Future<void> startBotCall(BuildContext context, Room session) async {
  final l10n = L10n.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final finisher = ActivityCallFinisher.forClient(session.client);
  void openSubscription() => context.go(
    WorkspaceNav.openSettings(
      GoRouter.of(context).routeInformationProvider.value.uri,
      page: 'subscription',
    ),
  );
  if (!MatrixState
      .pangeaController
      .subscriptionController
      .showSubscriptionGatedContent) {
    openSubscription();
    return;
  }
  if (finisher == null) return;
  // One call at a time: a friend call still running is not joined by a
  // second one.
  final friendCalls = Matrix.of(context).activeCall;
  bool friendCallUp() {
    final call = friendCalls.value;
    return call != null && !call.isOver;
  }

  if (friendCallUp()) {
    messenger.showSnackBarAnnounced(
      SnackBar(content: Text(l10n.callFailedBusy)),
    );
    return;
  }
  String? refused;
  try {
    await BotCallSession.start(
      finisher,
      session.id,
      // The ongoing-call notification's texts, as a friend call's.
      labels: (mute: l10n.callMute, channel: l10n.callOngoingChannel),
    );
  } on BotCallRefused catch (e) {
    switch (e.reason) {
      case BotCallRefusal.notSubscribed:
        if (context.mounted) openSubscription();
      case BotCallRefusal.dailyCap:
        refused = l10n.botCallDailyCap;
      case BotCallRefusal.notThisActivity:
        refused = l10n.botCallNotThisActivity;
      case BotCallRefusal.unavailable:
        refused = l10n.botCallUnavailable;
    }
  } on MicrophoneRefused {
    // silent-ok: the learner refused the microphone, which is an answer.
    if (context.mounted) {
      await MicrophoneOffDialog.show(
        context,
        webMessage: l10n.botCallMicrophoneOffWeb,
        appMessage: l10n.botCallMicrophoneOffApp,
      );
    }
  } catch (e, s) {
    ErrorHandler.logError(e: e, s: s, data: {'sessionRoomId': session.id});
    refused = l10n.botCallUnavailable;
  }
  if (refused != null && context.mounted) {
    messenger.showSnackBarAnnounced(SnackBar(content: Text(refused)));
  }
}

/// Places a call for the Hard session [session] to [peerId]: an ordinary call
/// in a direct chat both have joined ([peerChat]), tagged with the session,
/// over the activity. With [invite], they are invited to the session first
/// ("Call a friend"; the starter may invite). A learner without Pro is told
/// first that their speech will not be scored, and can still call (owner
/// decision D5).
Future<void> placeActivityCall(
  BuildContext context,
  Room session,
  String peerId, {
  required bool video,
  bool invite = false,
}) async {
  final l10n = L10n.of(context);
  final matrix = Matrix.of(context);
  final messenger = ScaffoldMessenger.of(context);
  if (!MatrixState
      .pangeaController
      .subscriptionController
      .showSubscriptionGatedContent) {
    final ok = await showOkCancelAlertDialog(
      context: context,
      title: l10n.activityCallNotScoredTitle,
      message: l10n.activityCallNotScoredMessage,
      okLabel: l10n.activityCallAnyway,
      cancelLabel: l10n.cancel,
    );
    if (ok != OkCancelResult.ok || !context.mounted) return;
  }
  final resp = await showFutureLoadingDialog<Room?>(
    context: context,
    future: () async {
      // Read again at the last moment: the other person may have left the
      // chat since the button was offered. Only then are they invited.
      final dm = (await peerChat(session.client, peerId)).callable;
      if (dm != null && invite) {
        final membership = await loadedMembership(session, peerId);
        if (membership != Membership.join && membership != Membership.invite) {
          await session.invite(peerId);
        }
      }
      return dm;
    },
  );
  if (resp.isError || !context.mounted) return;
  final dm = resp.result;
  if (dm == null) {
    messenger.showSnackBarAnnounced(
      SnackBar(content: Text(l10n.activityCallNotReachable)),
    );
    return;
  }
  // Read again at the last moment: a partner who finished while this was
  // being set up is not called, since the call would earn them nothing.
  if (session.activityRoles?.role(peerId)?.isFinished ?? false) {
    Logs().i('Not calling a partner whose seat has finished');
    return;
  }
  try {
    // Shown inside this activity's screen, not over the whole app.
    matrix.startCall(dm, video: video, activityRoomId: session.id);
  } on AlreadyInACall {
    // silent-ok: the call already running was brought forward instead.
    Logs().i('Already on a call; brought it forward');
  }
}

/// How a user's membership of a room is read: the member event loaded on
/// demand, since member events are loaded lazily and one not loaded yet is
/// not a member who left.
typedef PeerMembership = Future<Membership?> Function(Room room, String userId);

/// [userId]'s membership of [room], from memory, the local store or the
/// server; null when it could not be read. For a room never opened
/// (`partial`), the store comes first: sync writes member events there but
/// keeps them out of such a room's memory, so a member read from memory there
/// stays as first loaded, and an accepted chat request would still read as
/// "invited" (#10184).
Future<Membership?> loadedMembership(Room room, String userId) async {
  if (room.partial) {
    final stored = await room.client.database.getUser(userId, room);
    if (stored != null) return stored.membership;
  }
  final user = await room.requestUser(
    userId,
    ignoreErrors: true,
    requestProfile: false,
  );
  return user?.membership;
}

/// This learner's direct chats with one other person, as a call needs them:
/// [callable] is the newest chat both have joined, the only kind a call is
/// placed in, since a call in a chat the other person left or has not
/// accepted rings nobody (#10184). [requestSent] is whether, short of that,
/// a chat request to them is waiting: a chat this learner joined that they
/// are invited to. [requestReceived] is whether they sent this learner a chat
/// request not yet accepted ([isChatRequestFrom]).
typedef PeerChat = ({Room? callable, bool requestSent, bool requestReceived});

/// Whether [room] is a chat request from [peerId]: a direct chat with them
/// this learner is invited to.
bool isChatRequestFrom(Room room, String peerId) =>
    room.membership == Membership.invite && room.directChatMatrixID == peerId;

/// Whether [update] can change this learner's [PeerChat] with [peerId]: it
/// carries a joined or invited direct chat with them, leaves one of
/// [peerRooms] (a left room is gone from [Client.rooms] by the time [update]
/// is heard, so whose chat it was is remembered), or changes the list of
/// direct chats. Read on every sync, so it touches no store.
bool syncTouchesPeerChat(
  Client client,
  SyncUpdate update,
  String peerId, {
  required Set<String> peerRooms,
}) {
  if (update.accountData?.any((e) => e.type == 'm.direct') ?? false) {
    return true;
  }
  final rooms = update.rooms;
  if (rooms == null) return false;
  if (rooms.leave?.keys.any(peerRooms.contains) ?? false) return true;
  return [
    ...?rooms.join?.keys,
    ...?rooms.invite?.keys,
  ].any((id) => client.getRoomById(id)?.directChatMatrixID == peerId);
}

/// This learner's [PeerChat] with [peerId]. Each chat's membership of
/// [peerId] is loaded before it is judged.
Future<PeerChat> peerChat(
  Client client,
  String peerId, {
  PeerMembership membershipOf = loadedMembership,
}) async {
  final joined =
      client.rooms
          .where(
            (room) =>
                room.membership == Membership.join &&
                room.directChatMatrixID == peerId,
          )
          .toList()
        ..sort((a, b) => _lastActive(b).compareTo(_lastActive(a)));
  final requestReceived = client.rooms.any(
    (room) => isChatRequestFrom(room, peerId),
  );
  var requestSent = false;
  for (final room in joined) {
    final membership = await membershipOf(room, peerId);
    if (membership == Membership.join) {
      return (
        callable: room,
        requestSent: false,
        requestReceived: requestReceived,
      );
    }
    if (membership == Membership.invite) requestSent = true;
  }
  return (
    callable: null,
    requestSent: requestSent,
    requestReceived: requestReceived,
  );
}

DateTime _lastActive(Room room) =>
    room.lastEvent?.originServerTs ?? DateTime.fromMillisecondsSinceEpoch(0);

/// Sends [peerId] a chat request, the way a chat with someone new starts,
/// deciding from the chats as they are now, not as the button last showed
/// them. A request they sent first is accepted. A chat both have joined, or
/// a request already waiting, needs nothing new. Otherwise every chat this
/// learner is in with them is one they left, where they would get no
/// request, so a new direct chat invites them.
Future<void> sendChatRequest(
  Client client,
  String peerId, {
  PeerMembership membershipOf = loadedMembership,
}) async {
  final theirs = client.rooms.firstWhereOrNull(
    (room) => isChatRequestFrom(room, peerId),
  );
  if (theirs != null) {
    await theirs.join();
    return;
  }
  final chat = await peerChat(client, peerId, membershipOf: membershipOf);
  if (chat.callable != null || chat.requestSent) return;
  await client.createPangeaDirectChat(peerId, skipExistingChat: true);
}

/// The learner's contacts with a direct chat both have joined (D4), sorted by
/// name.
Future<List<User>> callableFriends(
  Client client, {
  PeerMembership membershipOf = loadedMembership,
}) async {
  final peers = {
    for (final room in client.rooms)
      if (room.isFriendDM && room.membership == Membership.join)
        room.directChatMatrixID!,
  };
  final friends = <User>[];
  for (final peerId in peers) {
    final dm = (await peerChat(
      client,
      peerId,
      membershipOf: membershipOf,
    )).callable;
    if (dm != null) friends.add(dm.unsafeGetUserFromMemoryOrFallback(peerId));
  }
  return friends.sortedByDisplayname();
}

/// "Call a friend": the learner's contacts whose direct chat both have joined
/// (D4); only they can be called. Tapping one invites them to [session] and
/// calls them.
Future<void> showCallAFriend(BuildContext context, Room session) async {
  final resp = await showFutureLoadingDialog<List<User>>(
    context: context,
    future: () => callableFriends(session.client),
  );
  final friends = resp.result;
  if (resp.isError || friends == null || !context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => CallAFriendSheet(
      friends: friends,
      // One voice call; the camera can be turned on in the call.
      onCall: (friend) {
        Navigator.of(sheetContext).pop();
        placeActivityCall(
          context,
          session,
          friend.id,
          video: false,
          invite: true,
        );
      },
    ),
  );
}

/// The people of [users] a search for [typed] keeps: by name or user id,
/// ignoring case. Everyone when nothing is typed.
List<User> peopleMatching(List<User> users, String typed) {
  final query = typed.trim().toLowerCase();
  if (query.isEmpty) return users;
  return users
      .where(
        (user) =>
            user.calcDisplayname().toLowerCase().contains(query) ||
            user.id.toLowerCase().contains(query),
      )
      .toList();
}

/// The "Call a friend" list, under the same search bar the chat list uses, so
/// the right person is found in a long list.
class CallAFriendSheet extends StatefulWidget {
  final List<User> friends;
  final void Function(User friend) onCall;

  const CallAFriendSheet({
    required this.friends,
    required this.onCall,
    super.key,
  });

  @override
  State<CallAFriendSheet> createState() => _CallAFriendSheetState();
}

class _CallAFriendSheetState extends State<CallAFriendSheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final nobody = widget.friends.isEmpty;
    final friends = peopleMatching(widget.friends, _search.text);
    return SafeArea(
      child: Padding(
        // The sheet stays above the keyboard while searching.
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  l10n.activityCallAFriend,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (nobody)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(l10n.activityCallNoFriends),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: PangeaSearchBar(
                    controller: _search,
                    labelText: l10n.searchUsersHint,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (friends.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(l10n.nothingFound),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final friend in friends)
                          UserResultTile(
                            profile: Profile(
                              userId: friend.id,
                              displayName: friend.calcDisplayname(),
                              avatarUrl: friend.avatarUrl,
                            ),
                            onTap: () => widget.onCall(friend),
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether this learner's call in [room] has ended and is being saved, for
/// the parts of the screen besides [HardSessionCallBar] (the goal header):
/// from a hang-up or the time limit until the finish lands, the session
/// looks finished-in-progress, not open. Only until the bar says the save is
/// taking longer than usual ([HardSessionCallBar.stillSavingAfter]): from
/// then on the screen offers what it always has, so a save that never lands
/// cannot leave the learner without "I'm done!".
class CallSavingGap extends StatefulWidget {
  final Room room;
  final Widget Function(BuildContext context, bool saving) builder;

  const CallSavingGap({required this.room, required this.builder, super.key});

  @override
  State<CallSavingGap> createState() => _CallSavingGapState();
}

class _CallSavingGapState extends State<CallSavingGap> {
  ActivityCallFinisher? _finisher;
  Timer? _until;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final finisher = ActivityCallFinisher.forClient(widget.room.client);
    if (identical(finisher, _finisher)) return;
    _finisher?.revision.removeListener(_changed);
    _finisher = finisher?..revision.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _finisher?.revision.removeListener(_changed);
    _until?.cancel();
    super.dispose();
  }

  bool _saving() {
    _until?.cancel();
    _until = null;
    final since = _finisher?.savingSince(widget.room.id);
    if (since == null || widget.room.hasCompletedRole) return false;
    final left =
        HardSessionCallBar.stillSavingAfter - DateTime.now().difference(since);
    if (left <= Duration.zero) return false;
    _until = Timer(left, _changed);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _saving());
}
