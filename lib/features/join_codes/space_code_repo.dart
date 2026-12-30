import 'package:flutter/foundation.dart';

import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/pangea/common/constants/local.key.dart';

/// The join-code box, which doubles as the **login-bounce ferry**: the
/// workspace location a logged-out visitor opened is cached here when they
/// are bounced to login, and re-entered by the `/` auth guard on the next
/// logged-in landing (PAuthGaurd; routing.instructions.md § A signed-out
/// visitor's destination). TTL-stamped entries ride it — the
/// [destination] itself, the DM invite link's pending user id
/// ([dmInviteUserId]), a seat invitation's id ([pendingInvitation]) and a
/// course's ([pendingCourseInvitation]). The DM invite and the seat invitation
/// have their own consumer in the shell because they must act when tapped
/// logged in too.
class SpaceCodeRepo {
  static final GetStorage _spaceStorage = GetStorage('class_storage');

  /// How long a ferry entry stays actionable. A destination cached long ago
  /// must not carry a later login — possibly a different account on a shared
  /// browser — somewhere it never asked to go (#7524), so stale entries are
  /// ignored and cleared on read.
  static const Duration cacheTTL = Duration(hours: 1);

  /// Whether a cache entry stamped [writtenAtMillis] is still actionable at
  /// [now]. A missing stamp (an entry written before the TTL existed) counts
  /// as stale. Pure — unit-tested against the TTL boundary.
  static bool isFresh(int? writtenAtMillis, DateTime now) =>
      writtenAtMillis != null &&
      now.difference(DateTime.fromMillisecondsSinceEpoch(writtenAtMillis)) <=
          cacheTTL;

  /// Read a TTL-stamped ferry entry; a stale one is cleared and reads as
  /// absent.
  static String? _readFresh(String key, String stampKey) {
    final String? value = _spaceStorage.read(key);
    if (value == null) return null;
    final int? writtenAt = _spaceStorage.read(stampKey);
    if (!isFresh(writtenAt, DateTime.now())) {
      _clearStamped(key, stampKey);
      return null;
    }
    return value;
  }

  /// Write an entry and its stamp so a concurrent read can only see BOTH or
  /// NEITHER. `GetStorage.write` applies the value to memory synchronously and
  /// then awaits a flush, so awaiting the value write before stamping leaves a
  /// window where the entry is readable with no stamp — which [_readFresh]
  /// scores as stale and CLEARS, destroying an entry that was merely mid-write.
  /// A native cold start opens exactly that window: the shell's DM-invite
  /// consumer mounts and reads the ferry while the invite route's redirect is
  /// still writing it, so the link landed on the chat list with the invite
  /// already wiped and did nothing until it was tapped again (#8555). Issuing
  /// both writes in one synchronous step (they apply to memory as they are
  /// called, before either flush is awaited) leaves no window to read into.
  static Future<void> _writeStamped(
    String key,
    String stampKey,
    String value,
  ) async {
    if (value.isEmpty) return;
    await Future.wait([
      _spaceStorage.write(key, value),
      _spaceStorage.write(stampKey, DateTime.now().millisecondsSinceEpoch),
    ]);
    _changes.value++;
  }

  /// Clear both keys in one synchronous step, for the same reason
  /// [_writeStamped] writes them in one: a half-cleared entry is a readable
  /// state no reader should ever be able to observe.
  static Future<void> _clearStamped(String key, String stampKey) async {
    await Future.wait([
      _spaceStorage.remove(key),
      _spaceStorage.remove(stampKey),
    ]);
    _changes.value++;
  }

  /// Fires after an entry is stored or cleared, so a screen that shows one
  /// reads it again: a link opened while the welcome screen is up is stored
  /// after the screen was drawn, and an invitation the server no longer knows
  /// is dropped while it shows.
  static Listenable get changes => _changes;
  static final ValueNotifier<int> _changes = ValueNotifier(0);

  /// The workspace location ferried across the login bounce, exactly as the
  /// router resolved it (`/?<query>`), or null. Written by the bounce and
  /// consumed — read and cleared in one step — by the same guard's logged-in
  /// landing (PAuthGaurd); a brand-new user's onboarding reads a join code
  /// out of it first (ClientCourseProvider). A stored value that is not a
  /// valid destination ([isValidDestination]) reads as absent and is cleared:
  /// the bounce may never send anyone off the app.
  static String? get destination {
    final location = _readFresh(
      PLocalKey.cachedDestination,
      PLocalKey.cachedDestinationAt,
    );
    if (location == null) return null;
    if (isValidDestination(location)) return location;
    _clearStamped(PLocalKey.cachedDestination, PLocalKey.cachedDestinationAt);
    return null;
  }

  /// The class code in the stored [destination] — a visitor opened a class
  /// link before signing in — or null. Reading it never clears it: the
  /// signed-out screens show it (signup-and-login.instructions.md § Arriving
  /// with a class code) and a brand-new user's onboarding joins with it.
  static String? get pendingJoinCode {
    final location = destination;
    return location == null ? null : joinCodeFor(Uri.parse(location));
  }

  static Future<void> setDestination(String location) => _writeStamped(
    PLocalKey.cachedDestination,
    PLocalKey.cachedDestinationAt,
    location,
  );

  static Future<void> clearDestination() =>
      _clearStamped(PLocalKey.cachedDestination, PLocalKey.cachedDestinationAt);

  /// Whether [location] is somewhere the ferry may carry a login: a workspace
  /// URL — the world root with a non-empty query — and nothing else. The bare
  /// root is the default landing, so there is nothing to keep (and caching it
  /// would let a plain app open, or the native SSO callback, overwrite a real
  /// destination); any other path, and any absolute URL, is refused so the
  /// post-login redirect can only ever land inside the app. Pure —
  /// unit-tested (login_bounce_destination_test.dart).
  static bool isValidDestination(String location) {
    final uri = Uri.tryParse(location);
    if (uri == null) return false;
    return !uri.hasScheme &&
        !uri.hasAuthority &&
        uri.path == PRoutes.world &&
        uri.query.isNotEmpty;
  }

  /// The user id of a DM invite link (`/invite_user/<id>`) — its own entry,
  /// same box, same TTL; cached by the invite route's redirect on every
  /// landing (not only the login bounce, #8436) and consumed from inside the
  /// shell once the DM has actually opened (or definitively failed to),
  /// DmInviteController.consumePending.
  static String? get dmInviteUserId => _readFresh(
    PLocalKey.cachedDmInviteUserId,
    PLocalKey.cachedDmInviteUserIdAt,
  );

  static Future<void> setDmInviteUserId(String userId) => _writeStamped(
    PLocalKey.cachedDmInviteUserId,
    PLocalKey.cachedDmInviteUserIdAt,
    userId,
  );

  static Future<void> clearDmInviteUserId() => _clearStamped(
    PLocalKey.cachedDmInviteUserId,
    PLocalKey.cachedDmInviteUserIdAt,
  );

  /// The seat invitation a class link carried (`?inv=<id>`), cached by the
  /// `/` guard on every landing (PAuthGaurd.stashInvitation) and consumed
  /// once after sign-in by the shell (PendingClaimsConsumer). Same box, same
  /// TTL as [destination].
  static PendingInvitation? get pendingInvitation =>
      _readInvitation(PLocalKey.cachedInvitation, PLocalKey.cachedInvitationAt);

  static PendingInvitation? _readInvitation(String key, String stampKey) {
    final raw = _readFresh(key, stampKey);
    if (raw == null) return null;
    final pending = PendingInvitation.decode(raw);
    if (pending == null) _clearStamped(key, stampKey);
    return pending;
  }

  static Future<void> setPendingInvitation(PendingInvitation pending) =>
      _writeStamped(
        PLocalKey.cachedInvitation,
        PLocalKey.cachedInvitationAt,
        pending.encode(),
      );

  static Future<void> clearPendingInvitation() =>
      _clearStamped(PLocalKey.cachedInvitation, PLocalKey.cachedInvitationAt);

  /// Clears the stored invitation only while it is still [invitationId], so a
  /// newer link stored meanwhile is kept for its own open.
  static Future<void> clearPendingInvitationIf(String invitationId) async {
    if (pendingInvitation?.invitationId == invitationId) {
      await clearPendingInvitation();
    }
    if (pendingCourseInvitation?.invitationId == invitationId) {
      await clearPendingCourseInvitation();
    }
  }

  /// The course a teacher's claim link carried (`?cinv=<id>`), for as long as
  /// that link is the stored [destination]: another link opened since takes
  /// its place. Only the signed-out screens read it. Its code claims the
  /// course by joining after sign-in, so nothing opens it then and the landing
  /// clears it (PAuthGaurd.consumeCachedDestination).
  static PendingInvitation? get pendingCourseInvitation {
    // Read before the destination is compared, so that a stale entry is
    // cleared even when its destination went first.
    final pending = _readInvitation(
      PLocalKey.cachedCourseInvitation,
      PLocalKey.cachedCourseInvitationAt,
    );
    final code = pending?.claimCode;
    return code != null && code == pendingJoinCode ? pending : null;
  }

  static Future<void> setPendingCourseInvitation(PendingInvitation pending) =>
      _writeStamped(
        PLocalKey.cachedCourseInvitation,
        PLocalKey.cachedCourseInvitationAt,
        pending.encode(),
      );

  /// Every signed-in navigation asks for this, so storage is written only when
  /// there is an entry to clear.
  static Future<void> clearPendingCourseInvitation() async {
    if (!_spaceStorage.hasData(PLocalKey.cachedCourseInvitation)) return;
    await _clearStamped(
      PLocalKey.cachedCourseInvitation,
      PLocalKey.cachedCourseInvitationAt,
    );
  }

  /// The invitation the welcome, sign-up and login pages show. A claim link
  /// comes first, because it counts only while it is the last link opened.
  static PendingInvitation? get arrivedInvitation =>
      pendingCourseInvitation ?? pendingInvitation;

  /// Whether the last opened invitation went to the teacher for approval
  /// (the account's address did not match it). Onboarding reads it, with
  /// [pendingInvitation], so a student whose seat may still come is not
  /// offered the free trial meanwhile (TrialInfoProvider). Written by
  /// PendingClaimsFlow from the open's answer; same box, same TTL.
  static bool get seatApprovalPending =>
      _readFresh(
        PLocalKey.seatApprovalPending,
        PLocalKey.seatApprovalPendingAt,
      ) !=
      null;

  static Future<void> setSeatApprovalPending(bool pending) => pending
      ? _writeStamped(
          PLocalKey.seatApprovalPending,
          PLocalKey.seatApprovalPendingAt,
          'pending',
        )
      : _clearStamped(
          PLocalKey.seatApprovalPending,
          PLocalKey.seatApprovalPendingAt,
        );

  /// Whether a seat invitation is still unsettled for this sign-in: one is
  /// stored and not yet opened, or the opened one waits for approval.
  static bool get seatInvitationWaiting =>
      pendingInvitation != null || seatApprovalPending;
}
