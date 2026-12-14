import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_filled_extension.dart';
import 'package:fluffychat/features/activity_sessions/bot_activty_role_room_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';

class PlayWithBotLoadingDialog extends StatefulWidget {
  final Room room;

  /// How long the dialog waits for the seat before asking the server.
  final Duration wait;

  /// How much longer it waits when the server holds the seat or could not be
  /// asked, before it shows the error anyway.
  final Duration hardLimit;

  const PlayWithBotLoadingDialog({
    super.key,
    required this.room,
    @visibleForTesting this.wait = const Duration(seconds: 5),
    @visibleForTesting this.hardLimit = const Duration(seconds: 25),
  });

  @override
  PlayWithBotLoadingDialogState createState() =>
      PlayWithBotLoadingDialogState();
}

class PlayWithBotLoadingDialogState extends State<PlayWithBotLoadingDialog> {
  static const _timeoutName = 'bot join: activity session';

  bool timeout = false;
  Object? error;

  /// The bot was not in the room and this dialog's invite failed. A seat the
  /// server's roles still list is then one the bot left behind (#8099), not
  /// one it holds, so the server check cannot vouch for it.
  bool _botInviteFailed = false;

  @override
  void initState() {
    super.initState();
    _execute();
  }

  Future<void> _execute() async {
    // Success is the bot holding a live seat, not the bot sending a fresh
    // activity-role event: on the recovery path (#8099 — re-invite after the
    // bot left mid-session) the bot resumes the role entry it left behind
    // without writing new role state, so an event-identity wait would time
    // out on a session that actually recovered. Re-checking seat state per
    // sync covers both that path and a fresh role claim.
    final future = widget.room.client.onSync.stream
        .where((_) => widget.room.botHasActivityRole)
        .first;

    try {
      // Mark the bot as a participant (#7027): the bot is auto-invited at room
      // creation but stays idle until this marker lands; writing it makes the bot
      // claim the open role and start playing. Re-invite defensively in case the
      // auto-invite never landed (harmless if the bot is already joined).
      await widget.room.addBotToActivity();
      // The launcher invites the bot too, but behind the chat (#9297), so a
      // session just started with the bot can have no bot here yet. Invite
      // only if it is absent (not yet invited, it left, or the launcher's
      // invite failed). Look up membership from the authoritative participant
      // list rather than possibly-stale in-memory state. A failed invite is
      // logged rather than silently swallowed; the 5s timeout below still
      // surfaces a stuck bot.
      final participants = await widget.room.requestParticipants();
      final botMembership = participants
          .firstWhereOrNull((u) => u.id == BotName.byEnvironment)
          ?.membership;
      if (botMembership != Membership.join &&
          botMembership != Membership.invite) {
        try {
          await widget.room.invite(BotName.byEnvironment);
        } catch (e, s) {
          // silent-ok: a refusal because the bot already joined (the
          // launcher's invite landed first) means the invite's work is done.
          if (!isBotAlreadyJoinedRefusal(e, BotName.byEnvironment)) {
            _botInviteFailed = true;
            ErrorHandler.logError(
              e: e,
              s: s,
              data: {'roomId': widget.room.id},
              level: SentryLevel.warning,
            );
          }
        }
      }
      await _waitForSeat(future);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
      if (mounted) setState(() => error = e);
    }
  }

  /// Closes the dialog once the app's own copy of the room shows the bot's
  /// seat ([seated] completes), and shows the error only when the seat is
  /// really missing.
  ///
  /// The app's copy can lag the server: on a busy main thread (slow desktop
  /// Safari, where the server held the seat 1–2 s into the wait) or right
  /// after a phone app returns from the background (#9885). So when
  /// [PlayWithBotLoadingDialog.wait] runs out, the server is asked once. A
  /// seat there means the bot joined: keep the spinner until the app's copy
  /// catches up, so the session page never shows the seat empty. A failed
  /// check keeps waiting too. Only the server's "no", or
  /// [PlayWithBotLoadingDialog.hardLimit] passing with no seat in the app,
  /// shows the error and reports it (CLIENT-ENE).
  Future<void> _waitForSeat(Future<void> seated) async {
    try {
      await seated.timeoutNamed(widget.wait, _timeoutName);
      return _close();
    } on TimeoutException {
      // silent-ok: the server check below decides whether this is a failure.
    }

    // Held while the phone may suspend the app, and asked again if a
    // suspension cut the check off: that failure says nothing about the seat.
    // A seat that reaches the app meanwhile closes the dialog at once, not
    // after a slow check returns.
    final check = await Future.any<(bool?, Object?, StackTrace?)?>([
      seated.then((_) => null),
      SuspensionGate.instance.run<(bool?, Object?, StackTrace?)>(
        _askServer,
        cutOff: (check) => check.$1 == null,
      ),
    ]);
    if (check == null) return _close();
    final (onServer, checkError, checkStack) = check;
    if (checkError != null) {
      // silent-ok: reported here, and the wait goes on to the hard limit.
      ErrorHandler.logError(
        e: checkError,
        s: checkStack,
        data: {'roomId': widget.room.id},
        level: SentryLevel.warning,
      );
    }

    final vouched = onServer == true && !_botInviteFailed;
    if (vouched || onServer == null) {
      try {
        await seated.timeoutNamed(
          widget.hardLimit,
          // A seat the server holds that the app never takes in is a
          // different failure from a bot that never sat down.
          vouched ? 'bot join: local copy of seat' : _timeoutName,
        );
        return _close();
      } on TimeoutException catch (e, s) {
        _showTimeout(e, s);
      }
    } else {
      _showTimeout(
        TimeoutException(_timeoutName, widget.wait),
        StackTrace.current,
      );
    }

    // The bot may still join late; the dialog closes when it does.
    await seated;
    _close();
  }

  /// [BotActivtyRoleRoomExtension.botSeatedOnServer], with a failed check as
  /// a null answer and its error.
  Future<(bool?, Object?, StackTrace?)> _askServer() async {
    try {
      return (await widget.room.botSeatedOnServer(), null, null);
    } catch (e, s) {
      // silent-ok: returned to [_waitForSeat], which reports it.
      return (null, e, s);
    }
  }

  void _showTimeout(TimeoutException e, StackTrace s) {
    ErrorHandler.logError(
      e: e,
      s: s,
      data: {'roomId': widget.room.id},
      level: SentryLevel.warning,
    );
    if (mounted) setState(() => timeout = true);
  }

  void _close() {
    // Announce before the mounted check: the bot joined either way, and
    // coursemates' course pages need the tick whether or not this dialog is
    // still up.
    _announceIfFilled();
    // The learner may have dismissed the dialog while waiting (CLIENT-EJY);
    // the bot still joins and the start page moves on without this pop.
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  /// The bot claims its seats server-side, so the client that asked it to play
  /// is the one that knows the session just filled (#8735). Fire-and-forget:
  /// the announcement is best-effort and must not hold this dialog open.
  ///
  /// Gated on the plan, not on the seat count alone: with no plan hydrated
  /// [Room.numRemainingRoles] is `max(0, 0 - assigned)`, which reads "unknown"
  /// as "no seat left" and announced a fill on rooms that are not sessions at
  /// all. Skipping is safe by design — a missed announcement only means
  /// coursemates correct on their next discovery pass — so an unhydrated plan
  /// waits, exactly as it does on the seat-claim path ([Room.joinActivity]).
  void _announceIfFilled() {
    if (widget.room.activityPlan == null || widget.room.numRemainingRoles > 0) {
      return;
    }
    unawaited(widget.room.announceActivitySessionFilled());
  }

  @override
  Widget build(BuildContext context) {
    final bool showErrorMessage = error != null || timeout;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12.0)),
      child: Container(
        width: 300.0,
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BotFace(
              width: 100,
              expression: showErrorMessage
                  ? BotExpression.addled
                  : BotExpression.gold,
            ),
            const SizedBox(height: 8),
            Text(
              showErrorMessage
                  ? L10n.of(context).botActivityJoinFailMessage
                  : L10n.of(context).waitingForBotToJoinActivity,
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 40.0,
              child: Center(
                child: showErrorMessage
                    ? TextButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                        },
                        child: Text(L10n.of(context).close),
                      )
                    : LinearProgressIndicator(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
