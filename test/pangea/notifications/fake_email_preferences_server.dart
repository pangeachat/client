import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Answers the requests the email preferences make: the account's addresses,
/// its preference store, its pushers, and the Synapse module's
/// `contact_preferences`. Everything else goes to a [FakeMatrixApi].
class FakeEmailPreferencesServer extends http.BaseClient {
  static const String _contactPath =
      '/_synapse/client/pangea/v1/contact_preferences';

  final FakeMatrixApi _fallback = FakeMatrixApi();

  List<String> addresses = ['learner@example.com'];
  Map<String, Object?>? accountPreferences;
  Map<String, Object?> contact = {
    'refused': <String>[],
    'all_off': false,
    'suppressed': false,
    'disabled': false,
  };
  bool contactUnavailable = false;
  bool addressesUnavailable = false;

  /// While set, a read of the contact waits for it.
  Completer<void>? holdContactRead;

  /// While set, a write to the account's store waits for it.
  Completer<void>? holdAccountWrite;

  final List<Map<String, Object?>> contactClears = [];
  final List<Map<String, Object?>> pusherPosts = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final body = request is http.Request && request.body.isNotEmpty
        ? jsonDecode(request.body) as Map<String, Object?>
        : <String, Object?>{};
    if (path == _contactPath) {
      if (request.method == 'GET') await holdContactRead?.future;
      return _contactRequest(request.method, body);
    }
    if (path.endsWith('/account/3pid')) {
      if (addressesUnavailable) return _json({'errcode': 'M_UNKNOWN'}, 500);
      return _json({
        'threepids': [
          for (final address in addresses)
            {
              'medium': 'email',
              'address': address,
              'validated_at': 0,
              'added_at': 0,
            },
        ],
      });
    }
    if (path.endsWith(
      '/account_data/${PangeaEventTypes.communicationPreferences}',
    )) {
      if (request.method == 'PUT') {
        await holdAccountWrite?.future;
        accountPreferences = body;
        return _json({});
      }
      final stored = accountPreferences;
      if (stored == null) return _json({'errcode': 'M_NOT_FOUND'}, 404);
      return _json(stored);
    }
    if (path.endsWith('/pushers')) return _json({'pushers': <Object>[]});
    if (path.endsWith('/pushers/set')) {
      pusherPosts.add(body);
      return _json({});
    }
    return _fallback.send(request);
  }

  http.StreamedResponse _contactRequest(
    String method,
    Map<String, Object?> body,
  ) {
    if (contactUnavailable) {
      return _json({
        'error': 'Contact preferences unavailable',
        'errcode': 'M_UNKNOWN',
      }, 502);
    }
    if (method == 'GET') return _json(contact);
    contactClears.add(body);
    final category = body['category'];
    contact = {
      ...contact,
      'refused': [
        for (final refused in contact['refused'] as List)
          if (refused != category) refused,
      ],
      if (body['all_off'] == true) 'all_off': false,
    };
    return _json({'cleared': true, ...contact});
  }

  http.StreamedResponse _json(Object body, [int status = 200]) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}
