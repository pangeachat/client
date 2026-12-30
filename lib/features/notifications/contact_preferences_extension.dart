import 'dart:convert';

import 'package:http/http.dart';
import 'package:matrix/matrix_api_lite/generated/api.dart';

import 'package:fluffychat/features/notifications/contact_preferences.dart';
import 'package:fluffychat/features/notifications/email_category.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';

/// The Synapse module's `contact_preferences` endpoint: what the person's CMS
/// contact refused, and lifting one refusal. The module reads the account's
/// confirmed addresses itself, so a request names none.
extension ContactPreferencesExtension on Api {
  static const String _path = '_synapse/client/pangea/v1/contact_preferences';

  Future<ContactPreferences> getContactPreferences() =>
      _contactPreferencesRequest('GET');

  Future<ContactPreferences> clearContactRefusal(EmailCategory category) =>
      _contactPreferencesRequest('POST', {'category': category.wireName});

  Future<ContactPreferences> clearContactAllOff() =>
      _contactPreferencesRequest('POST', {'all_off': true});

  Future<ContactPreferences> _contactPreferencesRequest(
    String method, [
    Map<String, Object?>? body,
  ]) async {
    final request = Request(method, baseUri!.resolveUri(Uri(path: _path)));
    request.headers['authorization'] = 'Bearer ${bearerToken!}';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    final response = await Response.fromStream(await httpClient.send(request));
    if (response.statusCode != 200) {
      // This call bypasses `Requests` (Synapse endpoint, Matrix SDK client and
      // token), so it raises the typed failure itself rather than throwing the
      // response — see repos-and-error-handling.instructions.md.
      throw PangeaHttpException.fromResponse(response);
    }
    return ContactPreferences.fromJson(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>,
    );
  }
}
