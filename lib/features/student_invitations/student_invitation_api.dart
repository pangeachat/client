import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/undecodable_response_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';

/// The Synapse module routes the student side calls (C2 open and H1), and the
/// hint of a teacher's claim link.
///
/// Ids, codes and bodies stay out of every error and log: an open carries an
/// invitation id, and the hint carries the invited email. Each failure is
/// therefore raised here, as the type the error handler knows how to class,
/// and names its route with `{id}` where the id was.
class StudentInvitationApi {
  final http.Client httpClient;
  final Uri homeserver;

  /// Each call's bound. The app's Matrix HTTP client waits up to 30 minutes
  /// (long sync polls), far too long for a sign-in step to hang on.
  final Duration requestTimeout;

  /// How long a [hint]'s answer is reused: long enough for one visitor to go
  /// from the welcome screen to the email form on one ask, and short enough
  /// that an invitation withdrawn or used meanwhile soon shows as gone.
  final Duration hintFreshFor;

  StudentInvitationApi({
    required this.httpClient,
    required this.homeserver,
    this.requestTimeout = const Duration(seconds: 30),
    this.hintFreshFor = const Duration(minutes: 2),
  });

  /// For the welcome, sign-up and login pages, before any client is signed
  /// in. They share one per homeserver, so they share its [hint]s.
  factory StudentInvitationApi.signedOut() {
    final homeserver = AppConfig.defaultHomeserverUri;
    return _signedOut[homeserver] ??= StudentInvitationApi(
      httpClient: http.Client(),
      homeserver: homeserver,
    );
  }

  static final Map<Uri, StudentInvitationApi> _signedOut = {};

  /// The hints asked for, by invitation, while in flight or fresh. The
  /// welcome screen, the sign-up page's card and its form each show the hint,
  /// and the claim hint is rate-limited per network address, which a class
  /// signing up at school shares. A failed ask is forgotten, so the next one
  /// asks again.
  final Map<String, Future<InvitationHint>> _hints = {};

  /// When each answer in [_hints] came.
  final Map<String, DateTime> _hintAnsweredAt = {};

  static const String _prefix = '/_synapse/client/pangea/v1';

  /// The module's errcode for a second open in a course this account has
  /// already claimed a seat in.
  static const String alreadyClaimedInCourse =
      'ORG.PANGEA.ALREADY_CLAIMED_IN_COURSE';

  /// The course name and invited address, no token: H1 for a seat, the claim
  /// hint for a teacher's claim link. That one takes the link's code as well,
  /// in the body because a request's address is logged. A failed ask is
  /// reported here once, however many pages wait on it, except the 404 of an
  /// invitation that was used or withdrawn.
  Future<InvitationHint> hint(PendingInvitation invitation) {
    final key = invitation.encode();
    final answeredAt = _hintAnsweredAt[key];
    if (answeredAt != null &&
        DateTime.now().difference(answeredAt) >= hintFreshFor) {
      _hints.remove(key);
      _hintAnsweredAt.remove(key);
    }
    return _hints[key] ??= _askHint(invitation, key);
  }

  Future<InvitationHint> _askHint(
    PendingInvitation invitation,
    String key,
  ) async {
    try {
      final json = invitation.claimCode == null
          ? await _send(
              'GET',
              'student_invitations/hint',
              query: {'invitation_id': invitation.invitationId},
            )
          : await _send(
              'POST',
              'course_invitations/hint',
              body: {
                'invitation_id': invitation.invitationId,
                'access_code': invitation.claimCode,
              },
            );
      final hint = InvitationHint(
        courseName: _nonEmpty(json['course_name']),
        invitedEmail: _nonEmpty(json['invited_email']),
      );
      _hintAnsweredAt[key] = DateTime.now();
      return hint;
    } catch (e, s) {
      _hints.remove(key);
      // A used or withdrawn invitation answers 404, which the card handles.
      if (e is! PangeaHttpException || e.statusCode != 404) {
        logInvitationError(e, s);
      }
      rethrow;
    }
  }

  /// Open an invitation as the signed-in student (`POST …/{id}/open`, body
  /// `{}`; idempotent server-side). It claims at once when the account has
  /// the invited address verified; otherwise it records a request for the
  /// teacher to grant. An existing account invited to a Protected course is
  /// answered [OpenOutcome.needsConsent] until it opens again with [consent]
  /// (body `{"consent": true}`, the only other body the module accepts).
  Future<({OpenOutcome outcome, String? roomId})> open({
    required String accessToken,
    required String invitationId,
    bool consent = false,
  }) async {
    final json = await _send(
      'POST',
      'student_invitations/{id}/open',
      id: invitationId,
      accessToken: accessToken,
      body: consent ? const {'consent': true} : const {},
    );
    final outcome = switch (json['result']) {
      'claimed' => OpenOutcome.claimed,
      'pending' || 'pending_approval' => OpenOutcome.pending,
      'denied' => OpenOutcome.denied,
      'needs_consent' => OpenOutcome.needsConsent,
      _ => throw const FormatException('An open answered an unknown result'),
    };
    final roomId = json['room_id'];
    return (outcome: outcome, roomId: roomId is String ? roomId : null);
  }

  Future<Map<String, Object?>> _send(
    String method,
    String route, {
    String? id,
    String? accessToken,
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    final path = '$_prefix/$route';
    final url = homeserver.replace(
      path:
          homeserver.path.replaceAll(RegExp(r'/$'), '') +
          path.replaceFirst('{id}', Uri.encodeComponent(id ?? '')),
      queryParameters: query,
    );
    final request = http.Request(method, url)
      ..headers['accept'] = 'application/json';
    if (accessToken != null) {
      request.headers['authorization'] = 'Bearer $accessToken';
    }
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await httpClient
          .send(request)
          .then(http.Response.fromStream)
          .timeoutNamed(requestTimeout, '$method $path');
    } on TimeoutException {
      rethrow;
    } on Exception {
      // Raised as the type the error handler reports once per session. The
      // original's message names the URL, which can carry an invitation id.
      throw http.ClientException('No response: $method $path');
    }
    if (response.statusCode != 200) {
      throw PangeaHttpException(
        statusCode: response.statusCode,
        method: method,
        path: path,
        detail: PangeaHttpException.detailFromResponse(response),
      );
    }
    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      // silent-ok: a body that is not JSON (a proxy's page) is thrown below.
      json = null;
    }
    if (json is! Map<String, Object?>) {
      throw UndecodableResponseException(
        statusCode: response.statusCode,
        method: method,
        path: path,
        bodyLength: response.bodyBytes.length,
      );
    }
    return json;
  }

  static String? _nonEmpty(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}

/// Reports a failed module call. [StudentInvitationApi] raised it, so it
/// carries no invitation id or body.
void logInvitationError(Object e, StackTrace s) => ErrorHandler.logError(
  e: e,
  s: s,
  data: const {'feature': 'student_invitations'},
);

class InvitationHint {
  final String? courseName;
  final String? invitedEmail;

  const InvitationHint({this.courseName, this.invitedEmail});
}

enum OpenOutcome { claimed, pending, denied, needsConsent }
