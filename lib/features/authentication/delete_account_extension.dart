import 'dart:convert';

import 'package:http/http.dart' hide Client;
import 'package:matrix/matrix_api_lite/generated/api.dart';

import 'package:fluffychat/features/authentication/delete_account_action_enum.dart';
import 'package:fluffychat/features/authentication/delete_account_exception.dart';
import 'package:fluffychat/features/authentication/delete_account_response_model.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';

extension DeleteAccountExtension on Api {
  Future<DeleteAccountResponseModel> deleteAccount({
    DeleteAccountAction? action,
    String? userId,
  }) async {
    final requestUri = Uri(path: '_synapse/client/pangea/v1/delete_user');
    final request = Request('POST', baseUri!.resolveUri(requestUri));
    request.headers['content-type'] = 'application/json';
    request.headers['authorization'] = 'Bearer ${bearerToken!}';
    request.bodyBytes = utf8.encode(
      jsonEncode({
        if (action != null) 'action': action.name,
        ModelKey.userId: ?userId,
      }),
    );
    final response = await httpClient.send(request);
    final responseBody = await response.stream.toBytes();
    if (response.statusCode != 200) {
      throw DeleteAccountException.fromBody(response.statusCode, responseBody);
    }
    final json = jsonDecode(utf8.decode(responseBody));
    return DeleteAccountResponseModel.fromJson(json as Map<String, Object?>);
  }
}
